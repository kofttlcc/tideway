"""Explicit missing production bridges; no archives, assets or core commands."""
from common import BASE,OUT,EVIDENCE,COMMIT,SING,read,save,sha,blob,production
from acquire import get

FILES={
 'sing-box':['dns/transport_manager.go','dns/client.go','experimental/clashmode/manager.go','adapter/outbound/manager.go','route/route.go','route/conn.go','protocol/bridge/backend_darwin.go','service/ccm/service_user.go','service/ocm/service_user.go','experimental/libbox/report.go','experimental/libbox/oom_report.go','experimental/libbox/log.go'],
 'sing':['common/metadata/addr.go','common/metadata/socksaddr.go','protocol/socks/packet.go','common/ntp/service.go']}

def main():
 rows=[]
 for repo,paths in FILES.items():
  tree=read(BASE/('metadata/root-tree.json' if repo=='sing-box' else 'dependency/sing-tree.json'))
  remote='SagerNet/'+('sing-box' if repo=='sing-box' else 'sing');commit=COMMIT if repo=='sing-box' else SING
  for rel in paths:
   assert production(rel);item=next(x for x in tree['tree'] if x['path']==rel and x['type']=='blob')
   path=OUT/'source'/repo/rel;url='https://raw.githubusercontent.com/'+remote+'/'+commit+'/'+rel
   data=path.read_bytes() if path.exists() else get(url,1024*1024);assert blob(data)==item['sha']
   path.parent.mkdir(parents=True,exist_ok=True)
   if not path.exists():path.write_bytes(data)
   rows.append({'repository':repo,'commit':commit,'path':rel,'local_path':str(path),'url':url,'sha256':sha(data),'git_blob_sha1':blob(data),'bytes':len(data)})
 save(EVIDENCE/'explicit-acquisition.json',{'files':rows,'core_invocations':0,'assets_or_keys_or_tests':False})
 print(len(rows),'explicit production blobs verified')

if __name__=='__main__':main()
