"""S0-A2 scoped helpers. Never mutate the accepted S0-A package."""
import datetime
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
BASE = ROOT / 'Vendor/candidates/sing-box-1.14.2'
REFINEMENT = BASE / 'refinements/s0-a2'
EVIDENCE = ROOT / 'docs/evidence/v3-s0-a2'
BUILD = ROOT / '.build/v3-s0-a2'
CATALOG_SHA = '6200204000d1f293314b59d1d7bbec4445f11ee15d700e0cefad589f08bc11b9'
COMMIT = 'af6e64c3b69e6132ebaee0e1a3d24e93903f6709'
SING_COMMIT = '87c33f17688fe3dd80eeabef7c3f7a69152ccd42'

def digest(data):
    return hashlib.sha256(data).hexdigest()

def blob_digest(data):
    return hashlib.sha1(b'blob ' + str(len(data)).encode() + b'\0' + data).hexdigest()

def read(path):
    return json.loads(path.read_text(encoding='utf-8'))

def encoded(value):
    return (json.dumps(value, ensure_ascii=False, sort_keys=True, indent=2) + '\n').encode()

def save(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(encoded(value))

def immutable_bytes(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.exists():
        if path.read_bytes() != data:
            raise ValueError('different existing bytes: ' + str(path))
    else:
        with path.open('xb') as f:
            f.write(data)

def source(path, line=1, repository='sing-box'):
    commit = COMMIT if repository == 'sing-box' else SING_COMMIT
    return {'repository':repository, 'commit':commit, 'path':path, 'line':line,
            'url':'https://github.com/SagerNet/' + repository + '/blob/' + commit + '/' + path + '#L' + str(line)}

def now():
    return datetime.datetime.now(datetime.timezone.utc).isoformat()

def base_catalog():
    path = BASE / 'catalog.json'
    assert digest(path.read_bytes()) == CATALOG_SHA, 'accepted catalog changed'
    return read(path)
