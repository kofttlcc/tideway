#!/usr/bin/env python3
"""Seal the completed, owned S2 validation evidence; never run a build or product."""
import datetime
import hashlib
import json
import re
import shutil
import sys
from pathlib import Path

sys.dont_write_bytecode = True
R = Path(__file__).resolve().parents[2]
E = R / 'docs/evidence/v3-s2-validation-1'
B = R / '.build/v3-s2-validation-1'
SCOPES = [
    R / 'Sources/TidewayNativeValidation',
    R / 'Tests/TidewayNativeValidationChecks',
    R / 'scripts/native-validation', E, B,
]
OS_SOURCES = [
    'Vendor/candidates/sing-box-1.14.2/upstream/docs/configuration/network-namespace/index.md',
    'Vendor/candidates/sing-box-1.14.2/refinements/s0-a2/supplemental-source/sing-box/common/netns/manager_linux.go',
    'Vendor/candidates/sing-box-1.14.2/refinements/s0-a2/supplemental-source/sing-box/common/netns/manager_stub.go',
]


def sha(p):
    return hashlib.sha256(p.read_bytes()).hexdigest()


def rel(p):
    return str(p.relative_to(R))


def entry(p):
    assert p.is_file() and not p.is_symlink(), ('not a regular file', rel(p))
    raw = p.read_bytes()
    return {'path': rel(p), 'byte_count': len(raw), 'sha256': hashlib.sha256(raw).hexdigest()}


def write_new(p, value):
    assert any(p.is_relative_to(s) for s in SCOPES), ('outside ownership', p)
    assert p.resolve().is_relative_to(R) and not p.exists(), ('refuse overwrite or escape', p)
    p.parent.mkdir(parents=True, exist_ok=True)
    raw = (json.dumps(value, ensure_ascii=False, indent=2, sort_keys=True) + '\n').encode('utf-8')
    with p.open('xb') as stream:
        stream.write(raw)
    assert p.read_bytes() == raw


def check_pins(pins):
    unique = {}
    for pin in pins:
        observed = entry(R / pin['path'])
        assert observed == pin, ('protected drift', pin['path'])
        if pin['path'] in unique:
            assert unique[pin['path']] == pin
        unique[pin['path']] = observed
    return [unique[key] for key in sorted(unique)]


def observed_concurrency(baseline):
    notifications = {
        'docs/implementation/README.md': {
            'owner': 'T0', 'notified_byte_count': 110740,
            'notified_sha256': '334c427b63ccf6d4b5ae3b3ffb62880cbb36cb9c9ded4a94918421a15b71b3d7',
        },
        'docs/implementation/acceptance.md': {
            'owner': 'T0', 'notified_byte_count': 33739,
            'notified_sha256': 'dea37d52e23d7af7964c281328a415414a05b78974903b53b3f7eb18263b7b68',
        },
        'docs/implementation/decisions.md': {
            'owner': 'B', 'notified_byte_count': 26847,
            'notified_sha256': 'be0b4dd3b926050609223f2a7aae5b9832236424042f2e1cce49c950e9b0e178',
        },
        'Package.swift': {'owner': 'B; S2-FORMS-1 Package changes explicitly active'},
    }
    out = []
    for path, notification in notifications.items():
        current = entry(R / path)
        out.append({
            **current, **notification,
            'not_A_written': True,
            'frozen_gate': False,
            'current_matches_notified_hash': (
                current['sha256'] == notification['notified_sha256']
                if 'notified_sha256' in notification else None),
            'attribution_scope': 'ownership declaration; no claim to audit all concurrent edits',
        })
    return {'dispatch_baseline_unchanged': baseline['concurrent_observations'], 'current_observations': out}


def main():
    assert not (E / 'manifest.json').exists(), 'fixed manifest already exists; do not reseal'
    for scope in SCOPES:
        assert scope.is_dir() and not scope.is_symlink() and scope.resolve() == scope
    baseline = json.loads((E / 'baseline.json').read_text())
    assert baseline['child_allowance'] == 0 and baseline['non_Git'] is True
    assert not (R / '.git').exists(), 'non-Git contract changed; do not initialize or commit'
    semantic = json.loads((E / 'semantic-source-pins.json').read_text())
    check_pins(baseline['fixed'] + baseline['protected'] + baseline['primary_sources'] + semantic)
    os_pins = [entry(R / name) for name in OS_SOURCES]
    write_new(E / 'os-source-pins.json', os_pins)
    all_pins = baseline['fixed'] + baseline['protected'] + baseline['primary_sources'] + semantic + os_pins
    current_pins = check_pins(all_pins)

    receipt_paths = sorted((B / 'logs').glob('*-receipt.json'))
    assert len(receipt_paths) == 10, ('unexpected receipt set', len(receipt_paths))
    batches, latest_checks, failures = [], {}, []
    for path in receipt_paths:
        receipt = json.loads(path.read_text())
        assert receipt['frozen_before_after_match'] is True
        assert receipt['external_dependencies'] == 0 and receipt['core_GUI_other_targets_executed'] == 0
        assert receipt['root_Package_written'] is False
        source_pin = entry(R / receipt['source_pins'])
        assert source_pin['sha256'] == receipt['source_pins_sha256']
        source_set = json.loads((R / receipt['source_pins']).read_text())
        assert len(source_set) == receipt['source_count']
        assert len({pin['source'] for pin in source_set}) == len(source_set)
        batch = {
            'UTC': receipt['UTC'], 'receipt': entry(path), 'source_set': source_pin,
            'source_count': receipt['source_count'], 'build_log': entry(R / receipt['build_log']),
            'build_exit': receipt['build_exit'], 'check_exit': receipt.get('check_exit'),
            'executed_binary_sha256': receipt.get('binary_sha256'),
            'executed_binary_byte_count': receipt.get('binary_byte_count'),
            'past_binary_bytes_retained': False,
            'frozen_before_after_match': True,
        }
        if 'check_log' in receipt:
            batch['check_log'] = entry(R / receipt['check_log'])
        if 'results' in receipt:
            result_pin = entry(R / receipt['results'])
            assert result_pin['sha256'] == receipt['results_sha256']
            results = json.loads((R / receipt['results']).read_text())
            assert results['core_executed'] is False and results['GUI_executed'] is False
            assert results['source_assets_read'] is False
            assert results['pass'] + results['fail'] == len(results['checks'])
            assert sum(c['status'] == 'pass' for c in results['checks']) == results['pass']
            assert sum(c['status'] == 'fail' for c in results['checks']) == results['fail']
            batch.update(results=result_pin, pass_count=results['pass'], fail_count=results['fail'])
            for c in results['checks']:
                record = {**c, 'receipt': rel(path), 'results': result_pin,
                          'source_set': source_pin, 'binary_sha256': receipt['binary_sha256']}
                latest_checks[c['name']] = record
                if c['status'] == 'fail':
                    failures.append(record)
        batches.append(batch)

    names = []
    for path in sorted((R / 'Tests/TidewayNativeValidationChecks').glob('*.swift')):
        names += re.findall(r'h\.check\("([^"\n]+)"', path.read_text())
    assert len(names) == len(set(names)) == 30
    assert set(names) == set(latest_checks)
    assert all(c['status'] == 'pass' for c in latest_checks.values())
    assert len(failures) == 2 and sum(b['build_exit'] != 0 for b in batches) == 3
    final = json.loads(receipt_paths[-1].read_text())
    assert final['UTC'] == '20261003T070219886219Z' and final['check_exit'] == 0
    assert final['source_count'] == 35
    source_copies = []
    for pin in json.loads((R / final['source_pins']).read_text()):
        src, copy = entry(R / pin['source']), entry(R / pin['copy'])
        assert src['sha256'] == copy['sha256'] == pin['sha256']
        assert src['byte_count'] == copy['byte_count']
        source_copies.append({'source': src, 'copy': copy})
    executable = Path(final['check_command'][0])
    assert executable.resolve().is_relative_to(B) and executable.name == 'NativeValidationChecks'
    assert sha(executable) == final['binary_sha256'] and executable.stat().st_size == final['binary_byte_count']
    binary = B / 'sealed-binaries' / (final['binary_sha256'] + '-NativeValidationChecks')
    assert not binary.exists()
    binary.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(executable, binary)
    assert sha(binary) == final['binary_sha256']
    batches[-1]['past_binary_bytes_retained'] = True
    projection = entry(B / 'inputs/catalog-projection.json')
    projection_receipt = json.loads((E / 'catalog-projection-receipt.json').read_text())
    assert projection['sha256'] == projection_receipt['projection_sha256']
    assert projection['byte_count'] == projection_receipt['bytes']
    fixed_schema = next(pin for pin in baseline['fixed'] if pin['path'].endswith('/schema.json'))
    schema_input = entry(B / 'inputs/schema.json')
    assert schema_input['sha256'] == fixed_schema['sha256'] and schema_input['byte_count'] == fixed_schema['byte_count']

    forbidden = re.compile(r'\b(?:Process\(|FileManager|FileHandle|URLSession|UserDefaults|SecKey|SecItem|getenv\(|setenv\(|socket\(|SQLite)|(?:Data|String)\(contentsOf|\b(?:Double|Float)\(')
    source_files = sorted((R / 'Sources/TidewayNativeValidation').glob('*.swift'))
    assert len(source_files) == 10
    violations = []
    for path in source_files:
        for lineno, line in enumerate(path.read_text().splitlines(), 1):
            if forbidden.search(line):
                violations.append({'path': rel(path), 'line': lineno})
    assert not violations, ('product IO/numeric primitive found', violations)
    model = (R / 'Sources/TidewayNativeValidation/Model.swift').read_text()
    assert 'package let coreChecked: Bool = false' in model and 'package let canApply: Bool = false' in model
    documentation = [E / name for name in ['README.md', 'acceptance.md', 'B-integration.md', 'decisions-proposals.md', 'source-proof.md']]
    doc_checks = []
    for path in documentation:
        text = path.read_text()
        assert text.count('```') % 2 == 0
        links = re.findall(r'\]\(([^()]+)\)', text)
        for link in links:
            if link.startswith(('http://', 'https://')):
                continue
            link_path = re.sub(r':\d+$', '', link)
            target = Path(link_path) if link_path.startswith('/') else path.parent / link_path
            if target.name not in {'verification.json', 'manifest.json', 'seal-readback.json', 'protection-readback.json'}:
                assert target.is_file(), ('broken local documentation link', rel(path), link)
        doc_checks.append({'file': entry(path), 'code_fences_balanced': True, 'local_links_checked': len(links)})
    readme = documentation[0].read_text()
    assert all(pin['sha256'] in readme for pin in baseline['fixed'])
    boundary = {
        'format': 's2-validation-boundary-readback-v1', 'product_files_scanned': [entry(p) for p in source_files],
        'static_forbidden_primitive_hits': violations,
        'static_scan_limit': 'Supplemental source readback; not a proof against every possible indirect effect',
        'frozen_public_signatures': 'Frozen NativeDocument/Core/RuntimeAgent source bytes match baseline; new package API is isolated',
        'coreChecked_constant_false': True, 'canApply_constant_false': True,
        'fixture_material': 'NON_SECRET_PLACEHOLDER or explicitly nonsecret test data only',
        'executed_scope': 'Only own isolated NativeValidationChecks; no sing-box/App/GUI/helper/system operations',
        'excluded_acceptance': ['R01-R13', 'M/core', 'core decode/check', 'GUI', 'runtime', 'helper', 'TUN', 'signing', 'daily release'],
        'deletions': 0, 'child_agents_spawned': 0, 'database_schema_operations': 0,
        'documentation_readback': doc_checks,
    }
    write_new(E / 'boundary-readback.json', boundary)
    protection = {
        'format': 's2-validation-protection-readback-v1', 'UTC': datetime.datetime.now(datetime.timezone.utc).isoformat(),
        'original_baseline': entry(E / 'baseline.json'),
        'counts': {'fixed': len(baseline['fixed']), 'protected': len(baseline['protected']),
                   'primary_sources': len(baseline['primary_sources']), 'semantic_supplement': len(semantic),
                   'os_supplement': len(os_pins), 'distinct_files': len(current_pins)},
        'baseline_original_pins_preserved': True, 'all_frozen_bytes_match': True,
        'final_pins': current_pins, 'write_scopes': [rel(s) for s in SCOPES],
        'non_Git_no_init_no_commit': True, 'concurrent_non_frozen': observed_concurrency(baseline),
        'limit': 'Checks the named protected files, not the whole user filesystem or actions of other actors',
    }
    write_new(E / 'protection-readback.json', protection)
    verification = {
        'format': 's2-validation-verification-v1', 'acceptance_contract': entry(E / 'acceptance-contract.json'),
        'batches': batches, 'latest_passing_evidence_per_distinct_check': [latest_checks[n] for n in sorted(names)],
        'distinct_checks': len(names), 'each_distinct_check_has_pass': True,
        'final_binary_single_batch_check_count': batches[-1]['pass_count'],
        'claims_final_binary_one_full_30_check_run': False,
        'first_failed_checks_retained': failures, 'initial_failed_build_count': 3,
        'final_receipt': entry(receipt_paths[-1]), 'final_source_copies': source_copies,
        'retained_final_executable': entry(binary), 'schema_input': schema_input, 'projection_input': projection,
        'past_evidence_limit': 'Earlier source sets and executable identities are pinned; all earlier source/executable bodies were not retained separately',
        'coverage_policy': 'Affected regression batches only after concrete changes/review defects; no repeat full suite solely for sealing',
        'whole_product_runtime_acceptance': 'unverified; no promotion',
    }
    write_new(E / 'verification.json', verification)

    include = SCOPES[:4] + [B / name for name in ['inputs', 'isolated-package', 'logs', 'generated', 'sealed-binaries']]
    omit = {E / 'manifest.json', E / 'seal-readback.json'}
    files = sorted({p for directory in include for p in directory.rglob('*') if p.is_file() and p not in omit})
    artifacts = [entry(p) for p in files]
    manifest = {
        'format': 's2-validation-manifest-v1', 'UTC': datetime.datetime.now(datetime.timezone.utc).isoformat(),
        'pack': 'S2-VALIDATION-1', 'artifact_count': len(artifacts), 'artifact_total_bytes': sum(x['byte_count'] for x in artifacts),
        'artifacts': artifacts, 'final_executable_sha256': final['binary_sha256'],
        'verification': entry(E / 'verification.json'), 'protection': entry(E / 'protection-readback.json'),
        'contract': entry(E / 'acceptance-contract.json'),
        'excluded_regenerable_build_state': [rel(B / n) for n in ['swiftpm', 'cache', 'module-cache', 'config', 'security']],
        'self_reference_exclusions': [rel(p) for p in sorted(omit)],
        'past_builds_preserved_as': 'receipts, source pins, build/check logs, original results; latest source bodies and binary retained',
        'is_runtime_or_GUI_acceptance': False,
    }
    write_new(E / 'manifest.json', manifest)
    stored = json.loads((E / 'manifest.json').read_text())
    assert stored == manifest
    for pin in stored['artifacts']:
        assert entry(R / pin['path']) == pin, ('seal artifact drift', pin['path'])
    assert check_pins(all_pins) == current_pins
    for pin in source_copies:
        assert entry(R / pin['source']['path']) == pin['source']
        assert entry(R / pin['copy']['path']) == pin['copy']
    for path in documentation:
        assert path.read_text() and any(p['path'] == rel(path) for p in artifacts)
    readback = {
        'format': 's2-validation-seal-readback-v1', 'UTC': datetime.datetime.now(datetime.timezone.utc).isoformat(),
        'manifest': entry(E / 'manifest.json'), 'artifacts_rehashed': len(artifacts), 'all_artifact_bytes_match': True,
        'protected_distinct_files_rehashed': len(current_pins), 'all_protected_bytes_match': True,
        'final_source_copy_pairs_rehashed': len(source_copies), 'source_copies_match': True,
        'retained_executable_matches_launched_pin': sha(binary) == final['binary_sha256'],
        'required_V01_V07_local_checks': 'pass', 'T0_full_pack_acceptance': 'pending',
        'core_GUI_runtime_acceptance': 'unverified', 'manifest_and_readback_are_not_self_hashed': True,
    }
    write_new(E / 'seal-readback.json', readback)
    print(json.dumps({'manifest': readback['manifest'], 'artifact_count': len(artifacts),
                      'protected_distinct_files': len(current_pins), 'source_copy_pairs': len(source_copies),
                      'distinct_passing_checks': len(names), 'final_binary_sha256': final['binary_sha256'],
                      'readback': entry(E / 'seal-readback.json')}, ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()
