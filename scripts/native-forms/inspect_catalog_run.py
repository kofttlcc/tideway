"""Read actual agent-created stores after a terminal catalog native run."""
from pathlib import Path
import argparse
import collections
import datetime
import hashlib
import json
import re
import struct

ROOT = Path(__file__).resolve().parents[2]
OPERATIONS_SHA = '73ecba1e416c33272eb6d2906e55cbc4dc5be1cccea0270b8d790cbe945386c5'
POLICY_SHA = '7da22c96b681842e55fbfa1edd9433c9a08d953ec6c15185e0414e3f46ccc704'
REFERENCE_ROOTS = {
    'outbound': ['/outbounds', '/endpoints'], 'inbound': ['/inbounds'],
    'dns_server': ['/dns/servers'], 'rule_set': ['/route/rule_set'],
    'http_client': ['/http_clients'], 'certificate_provider': ['/certificate_providers'],
    'network_namespace': ['/network_namespaces'], 'resolved_service': ['/services'],
}


class NumberLexeme(str):
    pass


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def pin(path):
    return {'path': str(path.relative_to(ROOT)), 'bytes': path.stat().st_size, 'sha256': sha(path)}


def unique_pairs(pairs):
    assert len(pairs) == len({key for key, _ in pairs}), 'ambiguous member in generated fixture'
    return dict(pairs)


def source_json(raw):
    return json.loads(raw, object_pairs_hook=unique_pairs, parse_int=NumberLexeme, parse_float=NumberLexeme)


def at(document, pointer):
    value = document
    for escaped in pointer.strip('/').split('/') if pointer else []:
        key = escaped.replace('~1', '/').replace('~0', '~')
        value = value[int(key)] if isinstance(value, list) else value[key]
    return value


def declarations(document, namespace):
    result = []
    for collection in REFERENCE_ROOTS[namespace]:
        try:
            items = at(document, collection)
        except (KeyError, IndexError):
            continue
        assert isinstance(items, list), 'reference collection shape'
        for index, item in enumerate(items):
            if not isinstance(item, dict):
                continue
            if namespace == 'resolved_service' and item.get('type') != 'resolved':
                continue
            tag = item.get('tag', '')
            if type(tag) is not str:
                continue
            if not tag and namespace in ['outbound', 'inbound', 'dns_server', 'certificate_provider', 'resolved_service']:
                tag = str(index)
            if tag:
                result.append((collection, index, tag, item.get('type')))
    return result


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--run', required=True)
    parser.add_argument('--output', required=True)
    args = parser.parse_args()
    run = (ROOT / args.run).resolve()
    destination = (ROOT / args.output).resolve()
    assert run.is_relative_to(ROOT / '.build/v3-s2-forms-1/preview-runs')
    assert destination.is_relative_to(ROOT / 'docs/evidence/v3-s2-forms-1') and not destination.exists()
    receipt_path = run / 'receipt.json'
    receipt = json.loads(receipt_path.read_bytes())
    assert receipt['phase'] == 'catalog' and receipt['semanticPassed'] and receipt['hostExit'] == 0
    assert receipt['sourceDrift'] == [] and receipt['semanticFailures'] == []
    operation_path = ROOT / 'docs/evidence/v3-s2-forms-1/catalog-operations-v2.json'
    assert sha(operation_path) == OPERATIONS_SHA
    plan = json.loads(operation_path.read_bytes())
    requested = receipt['sampleSelection']['selected']
    requested_set = set(requested)
    fixed = [row for row in plan['recipes'] if row['id'] in requested_set]
    assert len(requested_set) == len(requested) == len(fixed)
    assert [row['id'] for row in fixed] == requested
    ledger_path, fresh_path = run / 'registry-results.json', run / 'reopen-host/reopen-results.json'
    ledger, fresh = json.loads(ledger_path.read_bytes()), json.loads(fresh_path.read_bytes())
    assert [row['occurrenceID'] for row in ledger] == requested
    assert [row['sampleID'] for row in ledger] == [row['sampleID'] for row in fresh]
    policy_path = ROOT / 'scripts/native-forms/reference-location-policy.json'
    assert sha(policy_path) == POLICY_SHA
    policies = json.loads(policy_path.read_bytes())['references']
    cases, menus = [], []
    for recipe, creation, reopened in zip(fixed, ledger, fresh):
        assert creation['status'] == 'operatedSaved' and reopened['status'] == 'pass'
        assert creation['documentID'] == reopened['documentID']
        assert creation['creationProcessID'] != reopened['processID']
        assert reopened['formsJournalRecoveryRequired'] is False
        workspace = Path(creation['workspace']).resolve()
        assert workspace.is_relative_to(run / 'stores')
        work = workspace / 'work/config.jsonc'
        commits = list((workspace / 'revisions').glob('*/config.jsonc'))
        assert len(commits) == 1
        raw = work.read_bytes()
        assert raw == commits[0].read_bytes()
        assert sha(work) == creation['savedSourceSHA'] == reopened['sourceSHA']
        document = source_json(raw)
        artifact = Path(creation['operationArtifact']).resolve()
        assert artifact.is_relative_to(run / 'catalog-evidence')
        operations = json.loads(artifact.read_bytes())
        assert operations['occurrenceID'] == recipe['id'] and operations['inputRecipe'] == recipe
        assert operations['firstCommand'] == creation['firstCommand']
        assert operations['lastCommand'] == creation['lastCommand']
        comparison = 'container/constraint round trip only; no whole-parent or literal-empty equivalence inference'
        if 'referenceOperation' in recipe:
            reference = recipe['referenceOperation']
            expected = [reference['firstTag']] if reference['inputKind'] == 'array' else reference['firstTag']
            assert at(document, creation['checkedOccurrences'][0]['pointer']) == expected
            comparison = 'fixed reference firstTag recreated input'
        elif creation['checkedOccurrences'] and not creation['checkedConstraints']:
            input_value = recipe['createInput']
            kind = input_value['kind']
            if kind in ['string', 'number', 'bool', 'null']:
                if kind == 'string':
                    expected = input_value['text']
                elif kind == 'number':
                    expected = NumberLexeme(input_value['text'])
                elif kind == 'null':
                    expected = None
                else:
                    expected = json.loads(input_value['text'])
                actual = at(document, creation['checkedOccurrences'][0]['pointer'])
                assert type(actual) == type(expected) and actual == expected, recipe['id']
                comparison = 'fixed scalar exact type, code points or number lexeme'
        cases.append({'id': recipe['id'], 'work': pin(work), 'committed': pin(commits[0]),
                      'operation': pin(artifact), 'documentID': creation['documentID'],
                      'sourceEqual': True, 'recreatedInputComparison': comparison,
                      'checkedOccurrences': creation['checkedOccurrences']})
        menu_path = run / 'catalog-reference-menus' / (recipe['id'] + '.json')
        if 'referenceOperation' not in recipe:
            assert not menu_path.exists()
            continue
        menu = json.loads(menu_path.read_bytes())
        source_path = Path(menu['sourceArtifact']).resolve()
        assert source_path.is_relative_to(run / 'catalog-reference-menus')
        assert sha(source_path) == menu['sourceSHA']
        menu_source = source_json(source_path.read_bytes())
        namespace = recipe['referenceOperation']['namespace']
        entries = declarations(menu_source, namespace)
        frequencies = collections.Counter(entry[2] for entry in entries)
        consumer = policies.get(recipe['id'])
        candidates = [entry[2] for entry in entries if frequencies[entry[2]] == 1 and
                      (not consumer or entry[0] == consumer['collection'] and entry[3] == consumer['requiredType'])]
        assert candidates == menu['actualNativeOptions'] == menu['independentExpectation']['sourceDerivedCandidates']
        assert menu['observedReferenceNamespaces'] == [namespace]
        menus.append({'id': recipe['id'], 'menu': pin(menu_path), 'source': pin(source_path),
                      'independentlyDerivedCandidates': candidates, 'exactOrderMatched': True,
                      'specificConsumerType': consumer['requiredType'] if consumer else None})
    assert len(cases) == len(fixed) == len(fresh)
    assert len(menus) == sum('referenceOperation' in row for row in fixed)
    build_path = Path(receipt['buildReceipt'])
    build = json.loads(build_path.read_bytes())
    assert build['buildExit'] == 0 and build['sourceDriftDuringBuild'] == []
    assert all(sha(ROOT / row['path']) == row['sha256'] for row in build['sources'])
    assert sha(ROOT / build['preservedExecutable']) == receipt['executableSHA']
    assert receipt['freshProcessReopen']['samePreservedBinarySHA'] == receipt['executableSHA']
    layouts, control_count, vertical_partial = [], 0, 0
    for path in sorted(list(run.glob('layout-*.json')) + list((run / 'reopen-host').glob('layout-*.json'))):
        layout = json.loads(path.read_bytes())
        assert layout['failures'] == []
        control_count += len(layout['controls'])
        for control in layout['controls']:
            bounds = [float(v) for v in re.findall(r'-?\d+(?:\.\d+)?', control['bounds'])]
            visible = [float(v) for v in re.findall(r'-?\d+(?:\.\d+)?', control['visible'])]
            assert len(bounds) == len(visible) == 4 and bounds[2] - visible[2] < 0.01
            vertical_partial += int(bounds[3] - visible[3] > 0.01)
        layouts.append(pin(path))
    interactions = []
    for path in [run / 'forms-interaction.json', run / 'reopen-host/forms-interaction.json']:
        native = json.loads(path.read_bytes())
        assert native['windowVisible'] is True and not native['failure']
        interactions.append(pin(path) | {'pid': native['processID'], 'window': native['windowNumber'],
                                         'commands': len(native['commands'])})
    images = [pin(path) | {'pixels': list(struct.unpack('>II', path.read_bytes()[16:24])), 'pixelReview': 'pending'}
              for path in sorted(list(run.glob('*.png')) + list((run / 'reopen-host').glob('*.png')))]
    result = {'UTC': datetime.datetime.now(datetime.timezone.utc).isoformat(),
              'status': 'nativeDataReadbackPassPixelQAPending', 'run': str(run.relative_to(ROOT)),
              'receipt': pin(receipt_path), 'operationsPlan': pin(operation_path), 'consumerPolicy': pin(policy_path),
              'ledger': pin(ledger_path), 'freshResults': pin(fresh_path), 'nativeInteractions': interactions,
              'cases': cases, 'fullNativeReferenceMenus': menus, 'sourcePinsUnchanged': len(build['sources']),
              'layouts': layouts, 'controlCount': control_count, 'horizontalDeficits': 0,
              'verticalPartialControls': vertical_partial, 'images': images, 'inspectorSource': pin(Path(__file__)),
              'scope': 'Selected fixed catalog IDs: actual native saved/new-process data; exact complete menu order and saved full source bytes independently read back. Pixels, physical Desktop, core/network and full F01-F08 remain separate.'}
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_text(json.dumps(result, ensure_ascii=True, indent=2) + '\n')
    assert json.loads(destination.read_bytes()) == result
    print(json.dumps(pin(destination) | {'cases': len(cases), 'menus': len(menus), 'images': len(images),
                                         'layouts': len(layouts), 'controls': control_count, 'verticalPartial': vertical_partial}))


if __name__ == '__main__':
    main()
