#!/usr/bin/env python3
"""Acquire pinned production blobs only. Never fetch/extract a source archive."""
from __future__ import annotations
import argparse
import concurrent.futures
import hashlib
import json
import re
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path, PurePosixPath

ROOT = Path(__file__).resolve().parents[2]
BUILD = ROOT / '.build/v3-s4-native-core-candidate-1'
EVIDENCE = ROOT / 'docs/evidence/v3-s4-native-core-candidate-1'
CORE_COMMIT = 'af6e64c3b69e6132ebaee0e1a3d24e93903f6709'
SING_COMMIT = '87c33f17688fe3dd80eeabef7c3f7a69152ccd42'
ALLOWED_SUFFIXES = {'.go', '.c', '.h', '.s', '.S', '.m', '.mm', '.cc', '.cpp'}

def write(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2) + '\n')

def sha(data):
    return hashlib.sha256(data).hexdigest()

def fetch(url):
    for attempt in range(4):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers={'User-Agent': 'Tideway-pinned-production-inventory/1'}), timeout=30) as response:
                return response.read()
        except (urllib.error.URLError, TimeoutError):
            if attempt == 3:
                raise
            time.sleep(.5 * (attempt + 1))

def production(path):
    parts = PurePosixPath(path).parts
    if any(p.lower() in {'test', 'tests', 'testdata', 'testutil', 'examples', 'example', 'docs', '.git', '.github'} for p in parts):
        return False
    name = parts[-1]
    if name.endswith('_test.go'):
        return False
    return PurePosixPath(path).suffix in ALLOWED_SUFFIXES or name in {'go.mod', 'go.sum', 'LICENSE', 'LICENSE.txt', 'LICENSE.md', 'COPYING', 'NOTICE', 'README.md'}

def acquire(repo, ref, destination, prefix='', seed=None):
    commit_metadata = BUILD / 'inventory' / (repo.replace('/', '-') + '-' + ref.replace('/', '-') + '-commit.json')
    if commit_metadata.exists():
        commit_info = json.loads(commit_metadata.read_text())
    else:
        commit_info = json.loads(fetch('https://api.github.com/repos/' + repo + '/commits/' + urllib.parse.quote(ref, safe='')))
        write(commit_metadata, commit_info)
    commit = commit_info['sha']
    commit_tree = commit_info['commit']['tree']['sha']
    if re.fullmatch('[0-9a-f]{40}', ref) and commit != ref:
        raise RuntimeError('pinned commit resolution mismatch ' + repo)
    metadata = BUILD / 'inventory' / (repo.replace('/', '-') + '-' + commit_tree + '-verified-tree.json')
    if metadata.exists():
        tree = json.loads(metadata.read_text())
    else:
        tree = json.loads(fetch('https://api.github.com/repos/' + repo + '/git/trees/' + commit_tree + '?recursive=1'))
        if tree.get('truncated'):
            raise RuntimeError('truncated pinned tree ' + repo)
        write(metadata, tree)
    if tree['sha'] != commit_tree or tree.get('truncated'):
        raise RuntimeError('commit-tree identity mismatch ' + repo)
    earlier = BUILD / 'inventory' / (repo.replace('/', '-') + '-' + ref.replace('/', '-') + '.json')
    if earlier.exists():
        old = json.loads(earlier.read_text())
        if old['tree'] != tree['tree']:
            raise RuntimeError('previous pinned blob inventory differs from verified commit tree')
    entries = []
    excluded = []
    for item in tree['tree']:
        path = item['path']
        if item['type'] != 'blob' or prefix and not path.startswith(prefix.rstrip('/') + '/'):
            continue
        relative = path[len(prefix.rstrip('/')) + 1:] if prefix else path
        if not production(relative):
            excluded.append({'path': path, 'gitBlob': item['sha'], 'bytes': item.get('size')})
            continue
        if item.get('mode') == '120000' or '..' in PurePosixPath(relative).parts:
            raise RuntimeError('non-regular production blob ' + path)
        entries.append((item, relative))
    destination.mkdir(parents=True, exist_ok=True)
    def one(pair):
        item, relative = pair
        target = destination / relative
        origin = seed / relative if seed else None
        data = target.read_bytes() if target.exists() else origin.read_bytes() if origin and origin.is_file() and not origin.is_symlink() else None
        verified = data is not None and hashlib.sha1(b'blob ' + str(len(data)).encode() + b'\0' + data).hexdigest() == item['sha']
        access = 'existing-verified-production' if verified else 'exact-raw-production-blob'
        url = 'https://raw.githubusercontent.com/' + repo + '/' + commit + '/' + urllib.parse.quote(item['path'])
        if not verified:
            data = fetch(url)
            if hashlib.sha1(b'blob ' + str(len(data)).encode() + b'\0' + data).hexdigest() != item['sha']:
                raise RuntimeError('Git blob mismatch ' + relative)
        # Source code may implement key algorithms; this does not acquire any key asset.
        # Test files, testdata, all unknown non-code assets and archives are excluded.
        if not target.exists():
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
        elif target.read_bytes() != data:
            raise RuntimeError('existing acquisition drift ' + str(target))
        return {'path': relative, 'url': url, 'gitBlob': item['sha'], 'sha256': sha(data), 'bytes': len(data), 'access': access}
    with concurrent.futures.ThreadPoolExecutor(max_workers=16) as pool:
        acquired = list(pool.map(one, entries))
    receipt = {'repo': repo, 'requestedRef': ref, 'resolvedCommit': commit, 'commitTreeSHA': commit_tree, 'gitTreesResponseSHA': tree['sha'], 'treeEndpointRequestedRef': commit_tree, 'previousBlobInventoryMatched':earlier.exists(), 'prefix': prefix, 'destination': str(destination), 'productionFiles': sorted(acquired, key=lambda x:x['path']), 'excludedMetadataOnly': excluded, 'archiveFetched': False, 'testOrPrivateKeyAssetFetched': False}
    write(BUILD / 'inventory' / (destination.name + '-production.json'), receipt)
    print(json.dumps({'repo': repo, 'commit': commit, 'tree': commit_tree, 'production': len(acquired), 'excluded': len(excluded)}), flush=True)
    return receipt

def baseline():
    EVIDENCE.mkdir(parents=True, exist_ok=True)
    target = EVIDENCE / 'baseline.json'
    if target.exists():
        raise RuntimeError('baseline already fixed; do not overwrite')
    paths = [ROOT/'AGENTS.md', ROOT/'Package.swift', ROOT/'docs/plans/2026-09-10-macos代理App開發計劃.md', ROOT/'docs/implementation/README.md', ROOT/'docs/implementation/acceptance.md']
    paths += sorted((ROOT/'Sources').rglob('*.swift'))
    paths += sorted((ROOT/'Vendor/patches').glob('*.patch'))
    paths += [ROOT/'Vendor/candidates/sing-box-1.14.2/binary/sing-box', ROOT/'Vendor/candidates/sing-box-1.14.2/catalog.json', ROOT/'Vendor/candidates/sing-box-1.14.2/schema.json', ROOT/'Vendor/candidates/sing-box-1.14.2/patch-regression.json']
    rows = {str(p.relative_to(ROOT)):{'sha256':sha(p.read_bytes()),'bytes':p.stat().st_size} for p in paths if p.is_file()}
    frozen = {}
    for name in ['v3-s4-native-data-1','v3-s4-native-assets-1','v3-s4-native-control-2','v3-s4-native-endpoints-1']:
        directory = ROOT/'docs/evidence'/name
        if directory.is_dir():
            frozen[name] = {str(p.relative_to(ROOT)):{'sha256':sha(p.read_bytes()),'bytes':p.stat().st_size} for p in sorted(directory.rglob('*')) if p.is_file() and not p.is_symlink()}
    write(target, {'packet':'S4-NATIVE-CORE-CANDIDATE-1','at':time.time(),'existingProtected':rows,'frozenEvidence':frozen,'productEditsAuthorized':False,'candidateOnly':True,'parentOwnsRootDocumentation':True,'privateKeyAssetsAccessed':False,'existingGoModuleCacheReadOnly':True})
    print(json.dumps({'baseline':str(target),'protected':len(rows),'frozenFiles':sum(map(len,frozen.values()))}),flush=True)

def main():
    parser=argparse.ArgumentParser()
    parser.add_argument('phase', choices=['baseline','core','sing','module'])
    parser.add_argument('--module');parser.add_argument('--version');parser.add_argument('--repo');parser.add_argument('--ref');parser.add_argument('--prefix',default='')
    args=parser.parse_args()
    if args.phase=='baseline':baseline()
    elif args.phase=='core':acquire('SagerNet/sing-box',CORE_COMMIT,BUILD/'source/unpatched',seed=ROOT/'Vendor/candidates/sing-box-1.14.2/upstream')
    elif args.phase=='sing':acquire('SagerNet/sing',SING_COMMIT,BUILD/'dependencies/sing',seed=ROOT/'Vendor/candidates/sing-box-1.14.2/dependency/sing')
    else:
        if not all([args.module,args.version,args.repo,args.ref]):raise RuntimeError('explicit pinned module metadata required')
        receipt=acquire(args.repo,args.ref,BUILD/'dependencies'/(args.module.replace('/','-')+'@'+args.version),prefix=args.prefix)
        write(BUILD/'inventory'/(args.module.replace('/','-')+'-binding.json'), {'module':args.module,'version':args.version,'receipt':receipt})

if __name__=='__main__':main()
