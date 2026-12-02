"""Supplement missing production consumers at the accepted box commit only."""
import concurrent.futures
import urllib.request
from common import BASE, REFINEMENT, EVIDENCE, COMMIT, read, digest, blob_digest, immutable_bytes, save, now

PREFIXES=('common/mux/','common/netns/','common/uot/','common/proxybridge/',
          'protocol/openvpn/','protocol/openconnect/','transport/openvpn/','transport/openconnect/')
EXACT={'route/neighbor_resolver_darwin.go','route/neighbor_resolver_platform.go','route/platform_searcher.go',
       'route/network_environment.go','route/network_environment_darwin.go','route/network_environment_stub.go',
       'route/network_environment_linux.go','route/network_environment_windows.go'}

def main():
    tree=read(BASE/'metadata/root-tree.json')
    assert not tree.get('truncated')
    assert read(BASE/'metadata/commit.json')['sha']==COMMIT
    assert read(BASE/'metadata/commit.json')['tree']['sha']==tree['sha']
    selected=[e for e in tree['tree'] if e['type']=='blob' and e['path'].endswith('.go') and '_test' not in e['path']
       and (e['path'].startswith(PREFIXES) or e['path'] in EXACT) and not (BASE/'upstream'/e['path']).exists()]
    assert len(selected)==32
    immutable_bytes(REFINEMENT/'metadata/box-root-tree.json',(BASE/'metadata/root-tree.json').read_bytes())
    def fetch(e):
        path=REFINEMENT/'supplemental-source/sing-box'/e['path']
        url='https://raw.githubusercontent.com/SagerNet/sing-box/'+COMMIT+'/'+e['path']
        cached=path.exists()
        if cached: data=path.read_bytes()
        else:
            with urllib.request.urlopen(urllib.request.Request(url,headers={'User-Agent':'Tideway-S0-A2-source'}),timeout=20) as response:
                assert response.url==url
                data=response.read(512*1024+1)
        assert len(data)<=512*1024 and blob_digest(data)==e['sha'],e['path']
        immutable_bytes(path,data)
        return {'path':e['path'],'url':url,'sha256':digest(data),'git_blob_sha1':e['sha'],'bytes':len(data),'matches':True,'status':'cached' if cached else 'downloaded'}
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool: rows=list(pool.map(fetch,selected))
    save(EVIDENCE/'supplemental-box-acquisition.json',{'as_of':now(),'commit':COMMIT,'files':rows,'failures':[],
        'selection':'missing production mux/netns/uot/bridge/OpenVPN/OpenConnect and exact Darwin/adapter environment source; no tests/docs/examples',
        'key_operation':False})
    print(str(len(rows))+' fixed box source blobs verified')

if __name__=='__main__': main()
