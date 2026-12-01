"""Versioned primitive inputs over the immutable OR-reviewed catalog plan.

Expected documents are comparison data only. No source/configuration runtime
is opened, and existing plans are never replaced by this writer.
"""
from pathlib import Path
import copy
import hashlib
import json

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / 'docs/evidence/v3-s2-forms-1'
REVIEW = ROOT / 'docs/evidence/v3-s2-operation-review-1/review.json'
PINS = {
    'docs/evidence/v3-s2-operation-review-1/review.json': '9945deaf05552cd6082f4a07eba9c912f827d5c30f314f22fee579b1cdaeb674',
    'docs/evidence/v3-s2-forms-1/accepted-operation-review-dependency.json': 'a1ddf6147b803cb5c3c58ba787cef0cb0e44e9f237ff120ebfcf1a91f466da71',
    'docs/evidence/v3-s2-forms-1/catalog-operations.json': '6145efa19a9d0820c966c026a85172b77617d6f2b5592b5eeb32d29c40e00d51',
    'docs/evidence/v3-s2-forms-1/registry-operations.json': '41def777367d7273e8e44ff7521f42d4c8c8b57d353923ed01c63a9346ac394c',
    'docs/evidence/v3-s2-form-expectations-1/expectations.json': 'd5f80cb648e0abcf4a5e947be3217da1f4a5ec142c225a2ac59ef2d270d52ff2',
    'scripts/native-forms/reference-location-policy.json': '7da22c96b681842e55fbfa1edd9433c9a08d953ec6c15185e0414e3f46ccc704',
}


def pin(path):
    if path.is_symlink() or not path.is_file() or not path.resolve().is_relative_to(ROOT):
        raise RuntimeError('regular fixed project input required')
    raw = path.read_bytes()
    return {'path': str(path.relative_to(ROOT)), 'bytes': len(raw), 'sha256': hashlib.sha256(raw).hexdigest()}


def write_new(name, value):
    path = OUT / name
    raw = (json.dumps(value, ensure_ascii=False, separators=(',', ':')) + '\n').encode()
    with path.open('xb') as file:
        file.write(raw)
    if path.read_bytes() != raw:
        raise RuntimeError('versioned input readback failed')
    return pin(path)


def main():
    pins = []
    for name, sha in PINS.items():
        actual = pin(ROOT / name)
        if actual['sha256'] != sha:
            raise RuntimeError('accepted fixed input changed: ' + name)
        pins.append(actual)
    review = json.loads(REVIEW.read_bytes())
    original = json.loads((OUT / 'catalog-operations.json').read_bytes())
    expected = json.loads((ROOT / 'docs/evidence/v3-s2-form-expectations-1/expectations.json').read_bytes())
    registry = json.loads((OUT / 'registry-operations.json').read_bytes())
    reference_policy = json.loads((ROOT / 'scripts/native-forms/reference-location-policy.json').read_bytes())
    source_shapes = {}
    for label in ['declared_shape_metadata_difference', 'source_declared_container_with_string_inputs']:
        for id in review['classification_id_sets'][label]:
            v = review['occurrence_reviews'][id]
            shape = v['shape']
            source_shapes[id] = {
                'kinds': shape['accepted_known_kinds'] or [shape['source_declared_container']['known_control_shape']],
                'sourceFieldIDs': review['identities'][id]['source_field_ids'],
                'sourceRefs': [expected['source_field_definitions'][x]['url'] for x in review['identities'][id]['source_field_ids']],
                'explanation': ('固定來源宣告此位置為純量或陣列；Schema 必填及 null 語意仍保留未知。' if label == 'declared_shape_metadata_difference'
                                else '固定來源宣告此位置為依 provider 選擇的物件；以已知子欄位操作，來源限定、核心解碼未驗證。'),
                'sourceVersion': 'v1.14.2', 'reviewSHA': PINS['docs/evidence/v3-s2-operation-review-1/review.json'],
            }
    namespace_profiles = {
        'outbound': ('outbounds', 'direct'), 'inbound': ('inbounds', 'mixed'),
        'dns_server': ('dns.servers', 'hosts'), 'certificate_provider': ('certificate_providers', 'cloudflare-origin-ca'),
        'resolved_service': ('services', 'resolved'),
    }
    families = set(namespace_profiles.values()) | {('endpoints', name) for name in ['openconnect', 'openvpn-client', 'tailscale']}
    samples = {row['sample_id']: row for row in registry['samples']}
    targets = {}
    for category, type in sorted(families):
        factory = next(row for row in expected['factories'] if row['category'] == category and row['type'] == type)
        sample = samples[factory['basic_sample_id']]
        if not sample['nonsecret'] or sample['expected_schema_state'] != 'conforms':
            raise RuntimeError('known-compatible nonsecret target prerequisite required')
        if any(op.get('prerequisites') for op in sample['operation_steps']):
            raise RuntimeError('target prerequisite unexpectedly requires another target')
        targets[category + ':' + type] = {'factoryID': factory['factory_id'], 'category': category, 'type': type,
            'basicSampleID': sample['sample_id'], 'operationSteps': sample['operation_steps'],
            'expectedInstanceForComparisonOnly': sample['expected_instance_native_json'],
            'tagOverride': 'explicit first/second nonsecret driver input; original field ID and controls retained',
            'scope': 'known schema-compatible basic state and exact collection/type; core executability and macOS availability are separate'}
    nonfactory = {
        'http_client': [
            ('sb142-bba2016d8f09b8da85d5b165', 'tag', None),
            ('sb142-71370f358d9dfaf00ade5e20', 'engine', {'kind': 'string', 'text': 'go'}),
            ('sb142-db3f8f3c6e47d56ab460368e', 'version', {'kind': 'number', 'text': '2'})],
        'network_namespace': [
            ('sb142-ba217aed28158e9703b72cc1', 'type', {'kind': 'string', 'text': 'default'}),
            ('sb142-89818d0eb0cdc9d1843591e3', 'tag', None),
            ('sb142-8d36c690c5ae0c7d249cbc22', 'path', {'kind': 'string', 'text': 'NON_SECRET_NAMESPACE_PATH_NOT_READ'})],
        'rule_set': [
            ('sb142-c5d3e9d09240a0d8349ecb41', 'type', {'kind': 'string', 'text': 'inline'}),
            ('sb142-b47e2705d773fa52297e8ba4', 'tag', None),
            ('sb142-9ddfcc23ceecdd2d75b7ef59', 'rules', {'kind': 'array', 'text': ''})],
    }
    roots = {'http_client': '/http_clients', 'network_namespace': '/network_namespaces', 'rule_set': '/route/rule_set'}
    for namespace, steps in nonfactory.items():
        for id, key, value in steps:
            if review['identities'][id]['pattern'] != roots[namespace] + '/*/' + key:
                raise RuntimeError('nonfactory fixed field ID/path changed')
        targets[namespace] = {'namespace': namespace, 'collection': roots[namespace],
            'fieldSteps': [{'id': id, 'key': key, 'input': value, 'tagOverride': key == 'tag'} for id, key, value in steps],
            'scope': 'explicit nonsecret known field inputs; namespace path is an inert string, platform/core status retained'}
    recipes = copy.deepcopy(original['recipes'])
    for row in recipes:
        id = row['id']; view = review['occurrence_reviews'][id]
        row['operationReview'] = {key: view[key] for key in ['primary_classification', 'create_known_constraints', 'modify_known_constraints',
            'same_native_value', 'fixed_legal_choice', 'known_pattern_rules', 'source_format_dependencies', 'B_native_observation_requirement_ids']}
        row['inputRevisionReasons'] = []
        if id in source_shapes:
            row['knownShapeKinds'] = source_shapes[id]['kinds']
            row['acceptedSourceShape'] = source_shapes[id]
            row['inputRevisionReasons'].append('accepted source-shape metadata; source-only required/null status remains unknown')
        if id in review['classification_id_sets']['source_declared_container_with_string_inputs']:
            children = view['children']
            api = next(x for x in children if review['identities'][x]['pattern'].endswith('/api_token'))
            provider = next(x for x in children if review['identities'][x]['pattern'].endswith('/provider') and
                            any(c.get('discriminators', {}).get('provider') == 'cloudflare' for c in expected['contexts'][x]['branch_conditions']))
            row['createInput'] = {'kind': 'object', 'text': ''}
            row['modifyInput'] = {'kind': 'object', 'text': ''}
            row['structuredChildOperations'] = [
                {'id': provider, 'createInput': {'kind': 'string', 'text': 'cloudflare'}, 'operation': 'select_known_provider'},
                {'id': api, 'createInput': {'kind': 'string', 'text': 'NON_SECRET_CATALOG_PROVIDER_FIRST'},
                 'modifyInput': {'kind': 'string', 'text': 'NON_SECRET_CATALOG_PROVIDER_SECOND'}, 'operation': 'edit_known_provider_child'}]
            row['inputRevisionReasons'].append('replace historical string draft with native object/provider/child inputs')
        namespaces = view['reference']['namespaces']
        if namespaces:
            if len(namespaces) != 1:
                raise RuntimeError('explicit multi-namespace reference selection required')
            namespace = namespaces[0]
            policy = reference_policy['references'].get(id)
            profile = ('endpoints:' + policy['requiredType']) if policy and policy['collection'] == '/endpoints' else (
                ':'.join(namespace_profiles[namespace]) if namespace in namespace_profiles else namespace)
            if profile not in targets:
                raise RuntimeError('fixed target profile missing: ' + profile)
            row['referenceOperation'] = {'namespace': namespace, 'targetProfile': profile,
                'collection': policy['collection'] if policy else (targets[profile].get('collection') or targets[profile]['operationSteps'][2]['collection_pointer']),
                'requiredType': policy['requiredType'] if policy else targets[profile].get('type'),
                'firstTag': 'NON_SECRET_CATALOG_REFERENCE_FIRST', 'secondTag': 'NON_SECRET_CATALOG_REFERENCE_SECOND',
                'inputKind': row['createInput']['kind'], 'actualTargetStatus': 'pending native creation and menu observation'}
            row['inputRevisionReasons'].append('actual namespace/type prerequisite and native search/select/use controls')
    ids = [row['id'] for row in recipes]
    if len(ids) != len(set(ids)) or set(ids) != set(review['all_occurrence_ids']):
        raise RuntimeError('complete immutable identity set changed')
    result = {'version': 'forms-catalog-operation-inputs-2', 'basisPins': pins,
              'originalInputVersion': original.get('version'), 'occurrenceCount': 17957, 'fieldCount': 9506,
              'targetProfiles': targets, 'recipes': recipes,
              'scope': 'revisioned primitive inputs only; historical negative draft classifications retained; all native F01-F08 checks remain required'}
    artifacts = [write_new('catalog-operations-v2.json', result),
                 write_new('source-shape-policy.json', {'version': 'forms-source-shape-policy-1', 'sourceVersion': 'v1.14.2',
                      'reviewSHA': PINS['docs/evidence/v3-s2-operation-review-1/review.json'], 'shapes': source_shapes})]
    artifacts.append(write_new('catalog-operations-v2-readback.json', {'version': 'forms-catalog-input-readback-2', 'artifacts': artifacts,
        'generator': pin(Path(__file__)), 'completeIDs': 17957, 'sourceShapes': len(source_shapes),
        'sourceContainers': 16, 'referenceLocations': sum('referenceOperation' in row for row in recipes),
        'nativeVerification': 'pending; input construction/readback is not native acceptance'}))
    print(json.dumps({'artifacts': artifacts, 'targetProfiles': len(targets)}))


if __name__ == '__main__':
    main()
