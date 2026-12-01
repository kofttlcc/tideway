"""One-shot non-Git baseline; only fixed source/metadata paths, never resource paths."""
from pathlib import Path
import hashlib, json, os

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / 'docs/evidence/v3-s2-ui-1'
def digest(p):
    raw = p.read_bytes()
    return {'path': str(p.relative_to(ROOT)), 'bytes': len(raw), 'sha256': hashlib.sha256(raw).hexdigest()}
def main():
    destination = OUT / 'baseline.json'
    if destination.exists():
        raise RuntimeError('baseline already exists; do not rebaseline')
    pins = {
        'docs/evidence/v3-s1-doc-3/artifact-manifest.json': '750af88cf96f103b3a1572dbced7d2db17a4742f0226df72882f625a3f427506',
        'docs/evidence/v3-s2-catalog-2/manifest.json': 'f13a461c15972ed0043ec541439e9dfe81637589cb90748d768c8321fe23b23d',
        'Vendor/candidates/sing-box-1.14.2/runtime/s2-catalog-2/contract-v2.json': '63f5d0a2143a038005a4475e0eba337cad274d6d72eada6b622f7c3bf183a981',
        'scripts/catalog/runtime_v2/reader_v2.py': '8577074ca47e5052cae2a3b9b1f64c1891469525b7a42e7c0851754ddf757fa0'
    }
    for name, sha in pins.items():
        if digest(ROOT / name)['sha256'] != sha:
            raise RuntimeError('accepted pin mismatch: ' + name)
    backups = OUT / 'backups/before'
    backups.mkdir(parents=True, exist_ok=True)
    for name in ['Package.swift', 'docs/implementation/decisions.md']:
        dest = backups / Path(name).name
        with dest.open('xb') as f:
            f.write((ROOT / name).read_bytes())
    paths = [ROOT/'AGENTS.md', ROOT/'docs/plans/2026-09-10-macos代理App開發計劃.md']
    for group in ['Sources', 'Tests', 'scripts/catalog', 'Vendor/candidates/sing-box-1.14.2/runtime']:
        paths += [p for p in (ROOT/group).rglob('*') if p.is_file() and not p.is_symlink()]
    for folder in (ROOT/'docs/evidence').iterdir():
        if folder.is_dir() and folder.name != 'v3-s2-ui-1':
            paths += [p for p in folder.rglob('*') if p.is_file() and not p.is_symlink()]
    value = {'version':'s2-ui-1-baseline-1','accepted_pins':pins,
             'protected': [digest(p) for p in sorted(set(paths))],
             'mutable_before': [digest(ROOT/n) for n in ['Package.swift','docs/implementation/decisions.md']],
             't0_owned_observed': [digest(ROOT/n) for n in ['docs/implementation/README.md','docs/implementation/acceptance.md']],
             'non_git': not (ROOT/'.git').exists(), 'child_budget':0}
    destination.write_text(json.dumps(value,ensure_ascii=False,indent=2)+'\n')
    print(json.dumps({'baseline':str(destination),'protected_count':len(value['protected']),'non_git':value['non_git']}))
if __name__ == '__main__': main()
