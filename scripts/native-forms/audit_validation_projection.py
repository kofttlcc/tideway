"""Independent per-fact readback of B's caller projection, using accepted API.

Only the fixed catalog metadata and an isolated producer subprocess are read.
No accepted A/UI1 artifact is written or executed as a test runner.
"""
from pathlib import Path
import base64
import datetime
import hashlib
import json
import subprocess
import sys
import uuid

ROOT = Path(__file__).resolve().parents[2]


def digest(raw):
    return hashlib.sha256(raw).hexdigest()


def encoded(value):
    return json.dumps(value, ensure_ascii=True, sort_keys=True, separators=(',', ':')).encode()


def main():
    pins = json.loads((ROOT / 'scripts/native-ui/catalog-pins.json').read_bytes())
    for row in pins['modules']:
        raw = (ROOT / row['path']).read_bytes()
        if len(raw) != row['bytes'] or digest(raw) != row['sha256']:
            raise RuntimeError('accepted reader pin drift: ' + row['path'])
    sys.path.insert(0, str(ROOT / 'scripts/catalog/runtime_v2'))
    from reader_v2 import CatalogV2
    reader = CatalogV2(ROOT / 'Vendor/candidates/sing-box-1.14.2/runtime/s2-catalog-2',
                       expected_contract_sha256=pins['contract'])
    producer = ROOT / 'scripts/native-forms/catalog_bridge.py'
    producer_pin = digest(producer.read_bytes())
    completed = subprocess.run([sys.executable, '-I', '-B', str(producer)], cwd=ROOT,
                               input=b'{"operation":"validation-inputs"}\n', capture_output=True, check=True)
    response = json.loads(completed.stdout)
    if response['ok'] is not True:
        raise RuntimeError(response['error'])
    wire = response['response']
    raw = base64.b64decode(wire['projection'], validate=True)
    schema = base64.b64decode(wire['schema'], validate=True)
    projection = json.loads(raw)
    if digest(raw) != wire['projectionSHA'] or digest(schema) != wire['schemaSHA']:
        raise RuntimeError('IPC digest mismatch')
    expected_schema = (ROOT / 'Vendor/candidates/sing-box-1.14.2/runtime/s2-catalog-2/schema.json').read_bytes()
    if schema != expected_schema or wire['schemaSHA'] != '15133dc518142b7082f120fa7ed08dabb5b28768850e4bebcde67272cbd58d47':
        raise RuntimeError('fixed schema changed')
    expected_ids = reader._legacy.of_kind('field') + reader._legacy.of_kind('source_omitted_field')
    facts = {fact['id']: fact for fact in projection['facts']}
    if len(facts) != 9506 or len(projection['facts']) != 9506 or set(facts) != set(expected_ids):
        raise RuntimeError('fact denominator/identity mismatch')
    run = ROOT / 'docs/evidence/v3-s2-forms-1/projection-audits' / str(uuid.uuid4())
    run.mkdir(parents=True)
    ledger = run / 'facts.jsonl'
    mismatches = []
    with ledger.open('xb') as out:
        for identity in expected_ids:
            view = reader.occurrence_view(identity)
            base = reader.legacy_occurrence_snapshot(identity)['base']
            sensitivity = reader.legacy_occurrence_snapshot(identity)['effective']['sensitivity']
            source = view['source_effect']
            expected = {
                'id': identity, 'pattern': base['json_pointer_pattern'],
                'branches': [{'at': branch['at'], 'type': branch.get('discriminators', {}).get('type', '')}
                             for branch in base.get('type_branches', [])],
                'sourceStatus': source['status'],
                'schemaCovered': bool(base.get('schema_pointer')) and base['kind'] != 'source_omitted_field',
                'operatingSystems': [], 'buildTags': [],
                'needsUser': bool(sensitivity.get('leaf_secret', False)) or sensitivity.get('classification') in
                             ['credential', 'key_material', 'file_path', 'certificate_material'],
                'evidenceRefs': source['ordered_evidence_refs'],
            }
            actual = facts[identity]
            different = sorted(key for key in set(expected) | set(actual) if expected.get(key) != actual.get(key))
            if different:
                mismatches.append({'id': identity, 'keys': different})
            out.write(encoded({'id': identity, 'kind': base['kind'], 'pattern': base['json_pointer_pattern'],
                               'expectedSHA': digest(encoded(expected)), 'wireSHA': digest(encoded(actual)),
                               'status': 'fail' if different else 'pass', 'differentKeys': different}) + b'\n')
    expected_factories = []
    for identity in reader.factories():
        factory = reader._legacy.factory(identity)
        expected_factories.append({'id': identity, 'category': factory['category'], 'type': factory['type'],
                                   'status': factory['registry_status'], 'root': factory['root_pattern']})
    factory_pass = encoded(expected_factories) == encoded(projection['factories'])
    counts_pass = projection['preservedOccurrenceCount'] == 17957 and projection['preservedFieldCount'] == 9506 and \
        projection['sourceUnknownCount'] == len(reader.index_view()['current_source_unknown7_IDs']) == 7
    identity_pass = projection['catalogManifestSHA256'] == 'f13a461c15972ed0043ec541439e9dfe81637589cb90748d768c8321fe23b23d' and \
        projection['outerContractSHA256'] == pins['contract'] and projection['schemaSHA256'] == digest(schema)
    stable = producer_pin == digest(producer.read_bytes())
    receipt = {'version': 'forms-caller-projection-per-fact-audit-1', 'UTC': datetime.datetime.now(datetime.timezone.utc).isoformat(),
               'producerSHA': producer_pin, 'projectionSHA': digest(raw), 'schemaSHA': digest(schema),
               'contractSHA': pins['contract'], 'factCount': len(expected_ids), 'factoryCount': len(expected_factories),
               'ledgerSHA': digest(ledger.read_bytes()), 'mismatches': mismatches, 'factoryPass': factory_pass,
               'countsPass': counts_pass, 'identityPass': identity_pass, 'producerStable': stable,
               'limitations': 'OS/build lists intentionally unknown; audit verifies caller wire against accepted metadata, not runtime support',
               'passed': not mismatches and factory_pass and counts_pass and identity_pass and stable}
    (run / 'receipt.json').write_bytes(encoded(receipt) + b'\n')
    print(json.dumps({'run': str(run), 'passed': receipt['passed'], 'facts': len(expected_ids), 'factories': len(expected_factories)}))
    raise SystemExit(0 if receipt['passed'] else 1)


if __name__ == '__main__':
    main()
