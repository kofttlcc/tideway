#!/usr/bin/env python3
"""Acquire immutable, scoped S0-A inputs. No clone, test fixture, run, or key generation.

Only upstream option/registry/schema/constant source, selected implementation files,
and configuration documentation are read. Known key-bearing document families are
not fetched; their tree paths remain in exclusions.json for an explicit evidence gap.
"""
import argparse
import concurrent.futures
import datetime
import hashlib
import json
import pathlib
import tarfile
import urllib.error
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parents[2]
CANDIDATE = ROOT / 'Vendor/candidates/sing-box-1.14.2'
EVIDENCE = ROOT / 'docs/evidence/v3-s0-a'
TAG = 'v1.14.2'
API = 'https://api.github.com/repos/SagerNet/sing-box'

def digest(data):
    return hashlib.sha256(data).hexdigest()

def blob_digest(data):
    return hashlib.sha1(b'blob '+str(len(data)).encode()+b'\0'+data).hexdigest()

def save(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.exists():
        if path.read_bytes() != data:
            raise RuntimeError('refusing to overwrite existing input: ' + str(path))
        return
    with path.open('xb') as f:
        f.write(data)

def encode(value):
    return (json.dumps(value, indent=2, ensure_ascii=False, sort_keys=True) + '\n').encode()

def retrieve(url, path, limit=16*1024*1024):
    row = {'url': url, 'path': str(path.relative_to(ROOT))}
    if path.exists():
        data = path.read_bytes()
        row.update(status='cached', sha256=digest(data), bytes=len(data))
        return data, row
    try:
        request = urllib.request.Request(url, headers={'User-Agent':'Tideway-S0-A-catalog', 'Accept':'application/vnd.github+json'})
        with urllib.request.urlopen(request, timeout=40) as response:
            data = response.read(limit+1)
            row.update(http_status=response.status, final_url=response.url)
        if len(data) > limit:
            raise RuntimeError('bounded download exceeded')
        save(path, data)
        row.update(status='downloaded', sha256=digest(data), bytes=len(data))
        return data, row
    except Exception as error:
        row.update(status='failed', error_type=type(error).__name__, error=str(error))
        if isinstance(error, urllib.error.HTTPError):
            row['http_status'] = error.code
            row['error_body'] = error.read(4096).decode('utf-8', 'replace')
        return None, row

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--binary', action='store_true')
    args = parser.parse_args()
    EVIDENCE.mkdir(parents=True, exist_ok=True)
    # The only pre-existing content copied is this non-secret authorized document.
    baseline = ROOT / 'docs/implementation/capabilities.md'
    backup = EVIDENCE / 'backups/capabilities.pre-s0-a.md'
    if not backup.exists():
        save(backup, baseline.read_bytes())
    protected = ['Vendor/product-core.json', 'Vendor/patches/sing-v0.9.0-beta.4-udp-source.patch',
                 'Vendor/patches/sing-box-v1.14.0-libproc-owner.patch',
                 'docs/plans/2026-09-10-macos代理App開發計劃.md', 'AGENTS.md', 'Package.swift']
    if not (EVIDENCE/'baseline.json').exists():
        save(EVIDENCE/'baseline.json', encode({'sha256':{p:digest((ROOT/p).read_bytes()) for p in protected},
                                              'capabilities_sha256':digest(backup.read_bytes()),
                                              'non_git':not (ROOT/'.git').exists()}))
    rows = []
    tag, r = retrieve(API+'/git/ref/tags/'+TAG, CANDIDATE/'metadata/tag.json'); rows.append(r)
    release, r = retrieve(API+'/releases/tags/'+TAG, CANDIDATE/'metadata/release.json'); rows.append(r)
    if tag is None or release is None:
        commit = None
    else:
        obj = json.loads(tag)['object']
        if obj['type'] == 'tag':
            annotated, r = retrieve(obj['url'], CANDIDATE/'metadata/annotated-tag.json'); rows.append(r)
            obj = json.loads(annotated)['object'] if annotated else {'type':'unresolved'}
        if obj['type'] != 'commit':
            raise RuntimeError('tag does not resolve to commit')
        commit = obj['sha']
        commit_meta,r=retrieve(API+'/git/commits/'+commit,CANDIDATE/'metadata/commit.json');rows.append(r)
        tree, r = retrieve(API+'/git/trees/'+commit+'?recursive=1', CANDIDATE/'metadata/tree.json'); rows.append(r)
        if tree is None:
            raise RuntimeError('missing source tree')
        tree = json.loads(tree)
        if tree.get('truncated'):
            raise RuntimeError('GitHub tree is truncated; no completeness claim allowed')
        if commit_meta is None:raise RuntimeError('missing commit identity')
        root_sha=json.loads(commit_meta)['tree']['sha']
        root_tree,r=retrieve(API+'/git/trees/'+root_sha+'?recursive=1',CANDIDATE/'metadata/root-tree.json');rows.append(r)
        if root_tree is None or json.loads(root_tree)['sha']!=root_sha or json.loads(root_tree)['tree']!=tree['tree']:
            raise RuntimeError('commit-selected and root-tree-selected contents mismatch')
        paths = [s['path'] for s in tree['tree'] if s['type']=='blob']
        selected, exclusions = [], []
        exact = {'go.mod', 'Makefile', '.goreleaser.yaml', 'LICENSE',
                 'experimental/libbox/platform.go', 'experimental/libbox/service.go',
                 'experimental/libbox/config.go', 'experimental/libbox/setup.go',
                 'adapter/platform.go', 'adapter/inbound.go', 'adapter/endpoint.go',
                 'common/process/searcher_darwin.go', 'common/process/searcher.go',
                 'route/process_cache.go', 'route/network.go', 'route/network_darwin.go',
                 'protocol/tun/inbound.go', 'protocol/mixed/inbound.go',
                 'daemon/started_service.proto', 'docs/installation/build-from-source.md',
                 'docs/deprecated.md', 'docs/migration.md'}
        exact |= {'protocol/openconnect/dns_transport.go', 'protocol/openvpn/dns_transport.go',
                  'common/process/searcher_darwin_shared.go', 'box.go', 'dns/router.go',
                  'route/router.go', 'common/dialer/default.go', 'common/listener/listener.go',
                  'common/listener/listener_tcp.go', 'common/listener/listener_udp.go',
                  'experimental/libbox/tun.go', 'experimental/libbox/tun_darwin.go',
                  'experimental/libbox/connection_owner_darwin.go', 'experimental/libbox/monitor.go',
                  'experimental/libbox/dns.go', 'experimental/libbox/neighbor.go',
                  'experimental/libbox/neighbor_darwin.go', 'experimental/libbox/bridge_service_darwin.go'}
        supplemental = ('dns/transport/', 'protocol/group/', 'protocol/redirect/', 'protocol/tailscale/',
                        'service/resolved/', 'service/usbip/', 'protocol/hysteria2/', 'common/tls/',
                        'transport/v2raygrpc/', 'common/httpclient/', 'service/oomkiller/',
                        'service/api/', 'service/ssmapi/', 'experimental/clashapi/', 'route/rule/',
                        'dns/rule/', 'experimental/cachefile/', 'common/dialer/')
        # No TLS/WireGuard/OpenVPN docs are fetched: fields come from source/schema.
        key_docs = ('/tls', '/wireguard', '/openvpn', '/reality')
        for p in paths:
            if '_test' in pathlib.PurePosixPath(p).name or '/testdata/' in p or p.startswith('test/'):
                if p.startswith(('option/','include/','schema/')):
                    exclusions.append({'path':p,'reason':'test fixture boundary'})
                continue
            source = p.startswith(('option/','include/','schema/','constant/')) and p.endswith('.go')
            cli = p.startswith('cmd/sing-box/') and p.endswith('.go') and ('/' not in p[len('cmd/sing-box/'):])
            registration = p.startswith(('protocol/', 'dns/transport/', 'service/')) and p.endswith('.go') and pathlib.PurePosixPath(p).name in ('inbound.go','outbound.go','endpoint.go','service.go','transport.go')
            doc = p.startswith('docs/configuration/') and p.endswith('.md') and not p.endswith('.zh.md')
            if doc and any(k in p for k in key_docs):
                exclusions.append({'path':p,'reason':'potential private key examples; option/schema coverage retained'})
                doc = False
            extra = p.startswith(supplemental) and p.endswith(('.go','.m','.h'))
            if source or cli or registration or doc or extra or p in exact:
                selected.append(p)
        # Keep the original selection receipt immutable across later scope refinement.
        selection=encode(sorted(selected))
        save(CANDIDATE/'metadata'/('selected-'+digest(selection)[:16]+'.json'), selection)
        exclusions_data=encode(exclusions)
        save(CANDIDATE/'metadata'/('exclusions-'+digest(exclusions_data)[:16]+'.json'), exclusions_data)
        def fetch(p):
            return retrieve('https://raw.githubusercontent.com/SagerNet/sing-box/'+commit+'/'+p,
                            CANDIDATE/'upstream'/p)[1]
        with concurrent.futures.ThreadPoolExecutor(max_workers=6) as pool:
            rows += list(pool.map(fetch, sorted(selected)))
        if args.binary:
            rel = json.loads(release)
            asset = next(a for a in rel['assets'] if a['name']=='sing-box-1.14.2-darwin-arm64.tar.gz')
            data, r = retrieve(asset['browser_download_url'], CANDIDATE/'download'/asset['name'], limit=100*1024*1024); rows.append(r)
            if data is not None:
                expected = asset.get('digest')
                if expected != 'sha256:'+digest(data):
                    raise RuntimeError('release asset digest mismatch')
                extracted = []
                with tarfile.open(CANDIDATE/'download'/asset['name'], 'r:gz') as archive:
                    for member in archive:
                        name = pathlib.PurePosixPath(member.name)
                        if name.name not in ('sing-box','LICENSE') or len(name.parts)!=2:
                            continue
                        if not member.isfile() or member.size>150*1024*1024:
                            raise RuntimeError('invalid release member')
                        content = archive.extractfile(member).read()
                        target = CANDIDATE/'binary'/name.name
                        save(target, content)
                        if name.name=='sing-box':
                            target.chmod(0o755)
                        extracted.append({'member':member.name,'path':str(target.relative_to(ROOT)), 'sha256':digest(content),'bytes':len(content)})
                save(CANDIDATE/'metadata/binary-extraction.json', encode({'asset':asset, 'extracted':extracted}))
    dependency_blobs=[]
    if commit:
        # Source-only dependency scope used by UDP comparison and reflected User.
        sing_commit='87c33f17688fe3dd80eeabef7c3f7a69152ccd42'
        if sing_commit[:12] not in (CANDIDATE/'upstream/go.mod').read_text():
            raise RuntimeError('selected dependency commit is not the fixed go.mod dependency')
        dep_data,r=retrieve('https://api.github.com/repos/SagerNet/sing/git/trees/'+sing_commit+'?recursive=1',CANDIDATE/'dependency/sing-tree.json');rows.append(r)
        if dep_data is None:raise RuntimeError('missing dependency tree')
        dep_tree=json.loads(dep_data)
        if dep_tree['sha']!=sing_commit or dep_tree.get('truncated'):raise RuntimeError('dependency identity/truncated tree')
        dep_paths=['common/auth/auth.go','common/bufio/addr_conn.go','common/bufio/bind.go','common/bufio/bind_wait.go',
          'common/bufio/conn.go','common/bufio/counter_conn.go','common/bufio/counter_packet_conn.go',
          'common/bufio/deadline/conn.go','common/bufio/deadline/packet_conn.go','common/bufio/deadline/packet_reader.go',
          'common/bufio/deadline/packet_reader_fallback.go','common/bufio/packet_batch.go','common/bufio/packet_batch_mmsg.go',
          'common/bufio/packet_batch_msgx_darwin.go','common/bufio/packet_batch_stub.go','common/bufio/packet_batch_syscall.go',
          'protocol/socks/client.go','protocol/socks/handshake.go','protocol/socks/handshake_tor.go','protocol/socks/lazy.go',
          'protocol/socks/packet.go','protocol/socks/packet_vectorised.go','protocol/socks/packet_wait.go',
          'protocol/socks/socks4/protocol.go','protocol/socks/socks5/protocol.go']
        save(CANDIDATE/'dependency/selection.json',encode({'commit':sing_commit,'paths':dep_paths,'scope':'production source only; no tests/key fixtures'}))
        dep_expected={b['path']:b['sha'] for b in dep_tree['tree'] if b['type']=='blob'}
        for p in dep_paths:
            data,r=retrieve('https://raw.githubusercontent.com/SagerNet/sing/'+sing_commit+'/'+p,CANDIDATE/'dependency/sing'/p);rows.append(r)
            if data is not None:dependency_blobs.append({'path':p,'sha256':digest(data),'git_blob_sha1':blob_digest(data),
             'expected_git_blob_sha1':dep_expected.get(p),'matches':blob_digest(data)==dep_expected.get(p)})
    now = datetime.datetime.now(datetime.timezone.utc).astimezone(datetime.timezone(datetime.timedelta(hours=8)))
    blobs=[]
    if commit:
        expected={s['path']:s for s in tree['tree'] if s['type']=='blob'}
        for f in sorted((CANDIDATE/'upstream').rglob('*')):
            if not f.is_file():continue
            p=f.relative_to(CANDIDATE/'upstream').as_posix()
            data=f.read_bytes();observed=blob_digest(data)
            blobs.append({'path':p,'git_blob_sha1':observed,'expected_git_blob_sha1':expected.get(p,{}).get('sha'),
                          'matches':observed==expected.get(p,{}).get('sha'),'sha256':digest(data)})
    receipt = {'as_of':now.isoformat(), 'tag':TAG, 'commit':commit, 'requests':rows,
               'failures':[r for r in rows if r['status']=='failed'],
               'git_blobs':blobs,'git_blob_mismatches':[b for b in blobs if not b['matches']],
               'dependency_git_blobs':dependency_blobs,
               'key_generation':False,'proxy_run':False,'full_archive_source_extraction':False}
    path = EVIDENCE/('acquisition-'+now.strftime('%Y%m%dT%H%M%S%f')+'.json')
    save(path, encode(receipt))
    print(json.dumps({'receipt':str(path.relative_to(ROOT)),'commit':commit,'requests':len(rows),
                      'failures':receipt['failures']},ensure_ascii=False))
    if receipt['failures'] or receipt['git_blob_mismatches'] or any(not b['matches'] for b in dependency_blobs):
        raise SystemExit(1)

if __name__=='__main__':
    main()
