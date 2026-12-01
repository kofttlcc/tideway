"""Rich forms adapter over the frozen UI1 producer and accepted CatalogV2.

Only fixed metadata is read. No source/resource path is opened, no schema/API
is changed, and no network is used. The old producer bytes stay immutable.
"""
from pathlib import Path
import hashlib
import base64
import json
import sys

ROOT = Path(__file__).resolve().parents[2]
old_path = ROOT / 'scripts/native-ui/catalog_bridge.py'
old = old_path.read_bytes()
if hashlib.sha256(old).hexdigest() != 'f21a32ffdb1da73d75746ecefab3e2e86ba48b59e6cbe66d8959c86c23899274':
    raise RuntimeError('frozen UI1 producer changed')
# Reuse exactly its setup/queries; replace only the STDIO dispatch loop here.
prefix = old.decode().split('for line in sys.stdin:\n', 1)[0]
environment = {'__file__': str(old_path), '__name__': 'frozen_ui1_metadata'}
exec(compile(prefix, str(old_path), 'exec'), environment)
catalog = environment['catalog']
tagged = environment['tagged']
old_handle = environment['handle']
validation_cache = None
shape_policy_raw = (ROOT / 'docs/evidence/v3-s2-forms-1/source-shape-policy.json').read_bytes()
if hashlib.sha256(shape_policy_raw).hexdigest() != 'a1440da9a623ff9826a156e4f17469c28959c866b3158b4fadfa74c2d8b49b23':
    raise RuntimeError('fixed accepted source-shape policy changed')
shape_policy = json.loads(shape_policy_raw)
if shape_policy['version'] != 'forms-source-shape-policy-1' or len(shape_policy['shapes']) != 34:
    raise RuntimeError('fixed source-shape denominator changed')
for occurrence_id, hint in shape_policy['shapes'].items():
    if occurrence_id not in catalog._legacy.index['records'] or not hint['sourceFieldIDs'] or not hint['sourceRefs']:
        raise RuntimeError('source shape missing exact catalog/source binding')
reference_policy = json.loads((ROOT / 'scripts/native-forms/reference-location-policy.json').read_bytes())
if reference_policy['version'] != 'forms-reference-location-policy-1' or reference_policy['sourceVersion'] != 'v1.14.2':
    raise RuntimeError('fixed forms-only reference policy version')
reference_public_sources = {
    'Vendor/candidates/sing-box-1.14.2/upstream/service/resolved/transport.go',
    'Vendor/candidates/sing-box-1.14.2/upstream/protocol/openconnect/dns_transport.go',
    'Vendor/candidates/sing-box-1.14.2/upstream/protocol/openvpn/dns_transport.go',
    'Vendor/candidates/sing-box-1.14.2/upstream/protocol/tailscale/dns_transport.go',
    'Vendor/candidates/sing-box-1.14.2/upstream/protocol/tailscale/certificate_provider.go',
}
for reference in reference_policy['references'].values():
    for source in reference['sources']:
        path = ROOT / source['path']
        if path.is_symlink() or source['path'] not in reference_public_sources:
            raise RuntimeError('forms-only reference source outside fixed public input')
        raw = path.read_bytes()
        if len(raw) != source['bytes'] or hashlib.sha256(raw).hexdigest() != source['sha256']:
            raise RuntimeError('fixed forms-only reference source changed')

resource_policy_path = ROOT / 'scripts/native-forms/resource-location-policy.json'
resource_policy = json.loads(resource_policy_path.read_bytes())
reviewed_public_paths = {
    'Vendor/candidates/sing-box-1.14.2/refinements/s0-a2/supplemental-source/sing-box/route/neighbor_resolver_darwin.go',
    'Vendor/candidates/sing-box-1.14.2/refinements/s0-a4/source/sing-box/route/neighbor_resolver_lease.go',
    'Vendor/candidates/sing-box-1.14.2/refinements/s0-a3/source/sing-box/log/log.go',
    'Vendor/candidates/sing-box-1.14.2/refinements/s0-a3/source/sing-box/log/observable.go',
}
if resource_policy['version'] != 'forms-resource-location-policy-1' or resource_policy['sourceVersion'] != 'v1.14.2':
    raise RuntimeError('fixed resource-location policy version')
for rule in resource_policy['rules']:
    for source in rule['sources']:
        path = ROOT / source['path']
        prefixes=('Vendor/candidates/sing-box-1.14.2/upstream/',
                  'Vendor/candidates/sing-box-1.14.2/refinements/s0-a3/source/sing/',
                  'Vendor/candidates/sing-box-1.14.2/refinements/s0-a4/source/openvpn/',
                  'Vendor/candidates/sing-box-1.14.2/refinements/s0-a4/source/openconnect/')
        if path.is_symlink() or '..' in Path(source['path']).parts or not (source['path'].startswith(prefixes) or source['path'] in reviewed_public_paths):
            raise RuntimeError('resource-location evidence outside fixed metadata')
        raw = path.read_bytes()
        if len(raw) != source['bytes'] or hashlib.sha256(raw).hexdigest() != source['sha256']:
            raise RuntimeError('fixed resource-location source changed: ' + source['path'])


def resource_location(pattern, branches, constraints, known_kinds, occurrence_id=None):
    if constraints.get('boolean_schema') is False:
        return None
    # Item/combination occurrences inherit a reviewed container's role. All
    # discriminator tests still use that occurrence's full fixed context.
    base = pattern
    while base.endswith('/*') or base.endswith('/{key}'):
        base = base.rsplit('/', 1)[0]
    for rule in resource_policy['rules']:
        s = rule['selector']
        if 'paths' in s and base not in s['paths']:
            continue
        if 'suffix' in s and not base.endswith(s['suffix']):
            continue
        if 'suffixes' in s and not any(base.endswith(x) for x in s['suffixes']):
            continue
        if known_kinds and 'allowedKinds' in s and not known_kinds.intersection(s['allowedKinds']):
            continue
        def has_branch(requirement):
            return any(b['at'] == requirement['at'] and b.get('discriminators', {}).get('type') in requirement['types'] for b in branches)
        if not all(has_branch(r) for r in s.get('branchRequirements', [])):
            continue
        if 'ownerScopes' in s and not any(scope['path'] == base and all(has_branch(r) for r in scope['branchRequirements']) for scope in s['ownerScopes']):
            continue
        if any(base.startswith(x) for x in s.get('excludePrefixes', [])):
            continue
        if 'branchAt' in s:
            at = base.rsplit('/', 1)[0] if s['branchAt'] == '@parent' else s['branchAt']
            if not any(b['at'] == at and b.get('discriminators', {}).get('type') in s['types'] for b in branches):
                continue
        unknown = occurrence_id in rule.get('sourceUnknownOccurrenceIDs', [])
        explanation = rule['description'] + (' '+rule['sourceUnknownExplanation'] if unknown else '')
        return {'role': rule['role'], 'ruleID': rule['id'], 'explanation': explanation,
                'sourceVersion': resource_policy['sourceVersion'],
                'allowedKinds': s.get('allowedKinds', ['string']),
                'excludedValues': rule.get('excludedValues', []),
                'sourceStatus': 'sourceSupportedInferenceOrUnknown' if unknown else rule.get('sourceStatus', 'reviewedSourceRole'),
                'sourceUnknowns': [rule['sourceUnknownExplanation']] if unknown else [],
                'sourceRefs': [r['path'] + ':' + str(r['startLine']) + '-' + str(r['endLine']) + ' SHA ' + r['sha256'] for r in rule['sources']]}
    key = base.rsplit('/', 1)[-1]
    if (key in ['path', 'external_ui'] or key.endswith(('_path', '_directory', '_file'))) and (not known_kinds or known_kinds.intersection({'string','array'})):
        return {'role': 'unknown', 'ruleID': '', 'explanation': '此位置參數的資源類別尚未由固定來源確認；保留自由文字，不推定為檔案或目錄。',
                'sourceVersion': resource_policy['sourceVersion'], 'sourceRefs': []}
    return None


def validation_inputs():
    global validation_cache
    if validation_cache is not None:
        return validation_cache
    legacy = catalog._legacy
    facts = []
    ids = legacy.of_kind('field') + legacy.of_kind('source_omitted_field')
    for id in ids:
        view = catalog.occurrence_view(id)
        snapshot = catalog.legacy_occurrence_snapshot(id)
        base = snapshot['base']
        sensitivity = snapshot['effective']['sensitivity']
        source = view['source_effect']
        facts.append({
            'id': id, 'pattern': base['json_pointer_pattern'],
            'branches': [{'at': branch['at'], 'type': branch.get('discriminators', {}).get('type', '')}
                         for branch in base.get('type_branches', [])],
            'sourceStatus': source['status'],
            'schemaCovered': bool(base.get('schema_pointer')) and base['kind'] != 'source_omitted_field',
            'operatingSystems': [], 'buildTags': [],
            'needsUser': bool(sensitivity.get('leaf_secret', False)) or sensitivity.get('classification') in
                         ['credential', 'key_material', 'file_path', 'certificate_material'],
            'evidenceRefs': source['ordered_evidence_refs'],
        })
    factories = []
    for id in catalog.factories():
        factory = legacy.factory(id)
        factories.append({'id': id, 'category': factory['category'], 'type': factory['type'],
                          'status': factory['registry_status'], 'root': factory['root_pattern']})
    projection = {
        'version': 'native-validation-catalog-projection-v1',
        'catalogManifestSHA256': 'f13a461c15972ed0043ec541439e9dfe81637589cb90748d768c8321fe23b23d',
        'outerContractSHA256': environment['PINS']['contract'],
        'schemaSHA256': '15133dc518142b7082f120fa7ed08dabb5b28768850e4bebcde67272cbd58d47',
        'facts': facts, 'factories': factories, 'preservedOccurrenceCount': len(legacy.index['records']),
        'preservedFieldCount': len(facts), 'sourceUnknownCount': len(catalog.index_view()['current_source_unknown7_IDs']),
    }
    schema = (ROOT / 'Vendor/candidates/sing-box-1.14.2/runtime/s2-catalog-2/schema.json').read_bytes()
    if len(schema) != 444895 or hashlib.sha256(schema).hexdigest() != projection['schemaSHA256']:
        raise RuntimeError('accepted schema pin changed')
    raw = json.dumps(projection, ensure_ascii=True, separators=(',', ':')).encode() + b'\n'
    validation_cache = {'schema': base64.b64encode(schema).decode(),
                        'projection': base64.b64encode(raw).decode(),
                        'schemaSHA': hashlib.sha256(schema).hexdigest(),
                        'projectionSHA': hashlib.sha256(raw).hexdigest(),
                        'producer': 'accepted CatalogV2 occurrence_view / legacy_occurrence_snapshot / factory workflow',
                        'contractSHA': environment['PINS']['contract']}
    return validation_cache


def form_specs():
    legacy = catalog._legacy
    specs = []
    resources = {}
    for id, (base, effective) in legacy.index['records'].items():
        def field(key, fallback=None):
            try:
                return legacy._field(base, key)
            except KeyError:
                return fallback
        patch = catalog._assembled[2].get(id)
        source = patch['after'].get('source_effect_status', 'reviewed_source_annotation') if patch else 'no_additional_review'
        constraints=field('constraints', {})
        kinds=set();seen=set();stack=[constraints]
        pointer=field('schema_pointer', '')
        if pointer:stack.append(legacy.schema_node(pointer))
        while stack:
            node=stack.pop()
            if not isinstance(node,dict):continue
            types=node.get('type',[])
            kinds.update([types] if isinstance(types,str) else types)
            ref=node.get('$ref')
            if ref and ref not in seen:
                seen.add(ref);stack.append(legacy.schema_node(ref))
            for keyword in ['oneOf','anyOf','allOf']:stack.extend(node.get(keyword,[]))
        resource = resource_location(field('json_pointer_pattern', ''), field('type_branches', []), constraints,kinds,id)
        if resource is not None:
            resources[id] = resource
        specs.append({'id': id, 'constraints': tagged(field('constraints', {})),
                      'contexts': [{'at': b['at'], 'keyword': b.get('keyword', 'source_context'), 'schemaPointer': b.get('schema_pointer', ''),
                                    'index': str(getattr(b.get('index'), 'lexeme', b.get('index', ''))),
                                    'discriminators': tagged(b.get('discriminators', {}))}
                                   for b in field('type_branches', [])],
                      'required': field('schema_required', False) is True,
                      'nullable': field('schema_nullable', False) is True,
                      'defaults': tagged(field('defaults', None)), 'refChain': field('ref_chain', []),
                      'sourceTypes': field('source_type_context', []),
                      'documentationIDs': field('documentation', []),
                      'sourceStatus': source, 'platformRequirements': tagged(field('platform_requirements', [])),
                      'buildConditions': tagged(legacy._field(effective, 'build')),
                      'presence': tagged(legacy._field(effective, 'presence')),
                      'disposition': tagged(field('disposition', None))})
    schemas = {pointer: tagged(legacy.schema_node(pointer)) for pointer in legacy.index['schema_nodes']}
    return {'version': 's2-forms-specifications-1', 'contractSHA': environment['PINS']['contract'],
            'specs': specs, 'schemas': schemas, 'recursiveEdges':
            {id: tagged(legacy._decode(node)) for id, node in legacy.index['recursive_edges'].items()},
            'resourceLocations': resources, 'sourceShapes': shape_policy['shapes'],
            'referenceLocations': reference_policy['references']}


def branch_draft(request):
    draft = catalog._legacy.branch_draft(request['arguments']['occurrence_id'])
    members = draft['native_discriminator_members']
    # The accepted reader returns Python dict.items tuples at this one field.
    # Normalize the pair container for exact wire data without changing the
    # accepted reader, discriminator values, order, or other result members.
    if not isinstance(members, list) or any(not isinstance(pair, tuple) or len(pair) != 2 or not isinstance(pair[0], str) for pair in members):
        raise ValueError('fixed discriminator pair shape changed')
    keys = [pair[0] for pair in members]
    if len(set(keys)) != len(keys):
        raise ValueError('duplicate discriminator key')
    draft = dict(draft, native_discriminator_members=[[key, value] for key, value in members])
    return {'value': tagged(draft)}


for line in sys.stdin:
    try:
        if '--fault-crash' in sys.argv:
            sys.exit(29)
        if '--fault-no-response' in sys.argv:
            environment['time'].sleep(300)
        request = json.loads(line)
        value = form_specs() if request['operation'] == 'forms-bootstrap' else (
            validation_inputs() if request['operation'] == 'validation-inputs' else (
                branch_draft(request) if request['operation'] == 'branch' else old_handle(request)))
        print(json.dumps({'ok': True, 'response': value}, ensure_ascii=True, separators=(',', ':')), flush=True)
    except Exception as exc:
        print(json.dumps({'ok': False, 'error': type(exc).__name__ + ': ' + str(exc)}, separators=(',', ':')), flush=True)
