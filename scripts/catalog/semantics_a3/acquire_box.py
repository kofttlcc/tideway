"""Fill exact production gaps from the already fixed sing-box Git tree."""
import concurrent.futures
from common import BASE,A2,OUT,EVIDENCE,COMMIT,production,read,save,sha,blob
from acquire import get

PREFIXES=('daemon/','transport/wireguard/','transport/trojan/','protocol/shadowsocks/','transport/v2ray','common/tlsspoof/','common/tlsfragment/',
          'log/','common/certificate/','experimental/cachefile/')
EXACT={'debug.go','debug_http.go','debug_stub.go','debug_unix.go','experimental/libbox/command_server.go',
       'experimental/libbox/command_server_handler.go','experimental/libbox/command.go','experimental/libbox/service.go',
       'experimental/libbox/platform.go','experimental/libbox/config.go','experimental/libbox/setup.go',
       'experimental/libbox/monitor.go','experimental/libbox/dns.go','experimental/libbox/connection_owner_darwin.go',
       'experimental/libbox/bridge_service_darwin.go','experimental/libbox/neighbor_darwin.go'}

def main():
    tree=read(BASE/'metadata/root-tree.json');items=[i for i in tree['tree'] if i['type']=='blob' and production(i['path']) and
        (i['path'].startswith(PREFIXES) or i['path'] in EXACT) and
        not (BASE/'upstream'/i['path']).exists() and not (A2/'supplemental-source/sing-box'/i['path']).exists()]
    def fetch(i):
        p=OUT/'source/sing-box'/i['path'];url='https://raw.githubusercontent.com/SagerNet/sing-box/'+COMMIT+'/'+i['path']
        d=p.read_bytes() if p.exists() else get(url,1024*1024);assert blob(d)==i['sha'];p.parent.mkdir(parents=True,exist_ok=True)
        if not p.exists():p.write_bytes(d)
        return {'path':i['path'],'commit':COMMIT,'url':url,'sha256':sha(d),'bytes':len(d),'git_blob_sha1':i['sha']}
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:rows=list(pool.map(fetch,items))
    save(EVIDENCE/'box-acquisition.json',{'fixed_commit':COMMIT,'files':rows,'failures':[],'reason':'Missing typed debug/log/certificate/cache/transport and actual route-option/WireGuard consumer source only',
        'core_invocations':0,'tests_fixtures_assets_keys_downloaded':False})
    print(str(len(rows))+' missing box production source blobs hash verified',flush=True)

if __name__=='__main__':main()
