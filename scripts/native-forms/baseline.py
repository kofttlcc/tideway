"""One-time S2-FORMS-1 baseline. UI1 is history, never resealed here."""
from pathlib import Path
import datetime
import hashlib
import json

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / 'docs/evidence/v3-s2-forms-1'


def record(path):
    if path.is_symlink() or not path.is_file():
        raise RuntimeError('regular file required: ' + str(path))
    raw = path.read_bytes()
    return {'path': str(path.relative_to(ROOT)), 'bytes': len(raw),
            'sha256': hashlib.sha256(raw).hexdigest()}


def main():
    destination = OUT / 'baseline.json'
    if destination.exists():
        raise RuntimeError('baseline exists; never rebaseline')
    ui = ROOT / 'docs/evidence/v3-s2-ui-1'
    manifest = json.loads((ui / 'artifact-manifest.json').read_bytes())
    if record(ui / 'artifact-manifest.json')['sha256'] != '6413d96db923b8346f2485b176fbbd5e6abec6b5df372a267e96a0afe2eb512b':
        raise RuntimeError('accepted UI1 manifest mismatch')
    old = json.loads((ui / 'baseline.json').read_bytes())
    rows = {row['path']: row for row in old['protected']}
    for row in manifest['artifactFiles']:
        rows[row['path']] = row
    for path in [ui / 'artifact-manifest.json', ui / 'final-readback.json']:
        rows[str(path.relative_to(ROOT))] = record(path)
    for group in ['scripts/native-ui', 'Tests/TidewayNativeUIChecks']:
        for path in (ROOT / group).rglob('*'):
            if path.is_file() and not path.is_symlink():
                rows[str(path.relative_to(ROOT))] = record(path)
    for binaries in manifest['preservedBinaries'].values():
        for row in [binaries['buildCacheAtSeal'], binaries['preserved']]:
            rows[row['path']] = row
    # Inventory all regular UI1 build assets as well: no new runner can write here.
    for path in (ROOT / '.build/v3-s2-ui-1').rglob('*'):
        if path.is_file() and not path.is_symlink():
            rows[str(path.relative_to(ROOT))] = record(path)
    for row in rows.values():
        if record(ROOT / row['path']) != {key: row[key] for key in ['path', 'bytes', 'sha256']}:
            raise RuntimeError('protected input drift: ' + row['path'])
    mutable = [ROOT / 'Package.swift', ROOT / 'docs/implementation/decisions.md']
    for group in ['Sources/TidewayNativeUI', 'Sources/TidewayNativeEditorPreview']:
        mutable += sorted((ROOT / group).glob('*.swift'))
    backup = OUT / 'backups/before'
    for path in mutable:
        target = backup / path.relative_to(ROOT)
        target.parent.mkdir(parents=True, exist_ok=True)
        raw = path.read_bytes()
        with target.open('xb') as handle:
            handle.write(raw)
        if target.read_bytes() != raw:
            raise RuntimeError('backup readback')
    t0 = [record(ROOT / path) for path in ['docs/implementation/README.md', 'docs/implementation/acceptance.md']]
    if [row['sha256'] for row in t0] != ['334c427b63ccf6d4b5ae3b3ffb62880cbb36cb9c9ded4a94918421a15b71b3d7', 'dea37d52e23d7af7964c281328a415414a05b78974903b53b3f7eb18263b7b68']:
        raise RuntimeError('T0 contract version changed')
    value = {'version': 's2-forms-1-baseline-1', 'UTC': datetime.datetime.now(datetime.timezone.utc).isoformat(),
             'acceptedUI1': record(ui / 'artifact-manifest.json'), 'acceptedPins': old['accepted_pins'],
             'protected': list(rows.values()), 'mutableBefore': [record(path) for path in mutable],
             't0OwnedObserved': t0, 'ui1AuthorizedLineage': json.loads((ui / 't0-authorized-updates.json').read_bytes()),
             'nonGit': not (ROOT / '.git').exists(), 'childBudget': 0,
             'writeScopes': ['Sources/TidewayNativeUI', 'Sources/TidewayNativeEditorPreview', 'Tests/TidewayNativeFormsChecks',
                             'scripts/native-forms', 'docs/evidence/v3-s2-forms-1', '.build/v3-s2-forms-1',
                             'Package.swift: necessary internal target/dependencies', 'docs/implementation/decisions.md: append only'],
             'validationDependency': 'pending T0 acceptance and fixed manifest/API handoff; do not integrate yet'}
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_text(json.dumps(value, ensure_ascii=False, indent=2) + '\n')
    assert json.loads(destination.read_bytes()) == value
    contract = (ROOT / 'docs/implementation/README.md').read_text().split('## 2026-10-03 — S2-UI-1 接受與 S2-FORMS-1 續派', 1)[1]
    (OUT / 'acceptance-contract.md').write_text('# S2-FORMS-1 固定契約\n\n來源：T0 README 110740 bytes SHA334c427b63ccf6d4b5ae3b3ffb62880cbb36cb9c9ded4a94918421a15b71b3d7，2026-10-03 已授權續派。\n\n' + contract)
    assert (OUT / 'acceptance-contract.md').read_text().endswith(contract)
    print(json.dumps({'baseline': str(destination), 'protectedFiles': len(rows), 'mutableBackups': len(mutable),
                      'UI1Frozen': True, 'nonGit': value['nonGit']}, ensure_ascii=False))


if __name__ == '__main__':
    main()
