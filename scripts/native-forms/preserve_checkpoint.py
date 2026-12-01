"""Preserve source and binary for a completed Forms run without sealing scope."""
from pathlib import Path
import hashlib
import json
import os
import stat
import sys
import uuid

ROOT = Path(__file__).resolve().parents[2]


def sha(raw):
    return hashlib.sha256(raw).hexdigest()


def main():
    identity = sys.argv[1]
    receipt = ROOT / '.build/v3-s2-forms-1/runs' / identity / 'receipt.json'
    build = json.loads(receipt.read_bytes())
    if build['buildExit'] != 0 or build['sourceDriftDuringBuild'] or build.get('sourceDriftDuringRun'):
        raise RuntimeError('stable successful build required')
    source_rows = build['sources']
    for row in source_rows:
        path = ROOT / row['path']
        if path.is_symlink() or not stat.S_ISREG(path.stat().st_mode):
            raise RuntimeError('source must be regular')
        raw = path.read_bytes()
        if len(raw) != row['bytes'] or sha(raw) != row['sha256']:
            raise RuntimeError('source changed before preservation: ' + row['path'])
    executable = ROOT / '.build/v3-s2-forms-1/swiftpm/debug' / build['target']
    binary = executable.read_bytes()
    if sha(binary) != build['executableSHA']:
        raise RuntimeError('build binary changed before preservation')
    destination = ROOT / 'docs/evidence/v3-s2-forms-1/checkpoints' / str(uuid.uuid4())
    destination.mkdir(parents=True)
    for row in source_rows:
        path = destination / 'sources' / row['path']
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open('xb') as out:
            out.write((ROOT / row['path']).read_bytes())
        if sha(path.read_bytes()) != row['sha256']:
            raise RuntimeError('source copy readback failed')
    preserved = destination / build['target']
    with preserved.open('xb') as out:
        out.write(binary)
    os.chmod(preserved, 0o555)
    if sha(preserved.read_bytes()) != build['executableSHA']:
        raise RuntimeError('binary copy readback failed')
    value = {'version': 'forms-incremental-checkpoint-1', 'buildReceipt': str(receipt.relative_to(ROOT)),
             'buildReceiptSHA': sha(receipt.read_bytes()), 'target': build['target'], 'sources': source_rows,
             'sourceCopiesReadback': True, 'binarySHA': sha(binary), 'binaryMode': '0555',
             'scope': 'incremental source/binary preservation; does not declare F01-F08 complete'}
    (destination / 'receipt.json').write_text(json.dumps(value, indent=2) + '\n')
    print(json.dumps({'checkpoint': str(destination), 'sources': len(source_rows), 'binarySHA': sha(binary)}))


if __name__ == '__main__':
    main()
