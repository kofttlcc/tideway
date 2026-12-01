#!/usr/bin/env python3
"""Explicit non-secret production embeds/library, selected from pinned tree metadata."""
import hashlib,json
from acquire import BUILD,EVIDENCE,fetch,write
from acquire_deps import new_module

def asset(repo,commit,tree,path,target,role):
 entry=next(x for x in tree['tree'] if x['path']==path)
 if entry['type']!='blob' or entry['mode']=='120000':raise RuntimeError('regular explicit production asset required')
 url='https://raw.githubusercontent.com/'+repo+'/'+commit+'/'+path;data=fetch(url)
 if hashlib.sha1(b'blob '+str(len(data)).encode()+b'\0'+data).hexdigest()!=entry['sha']:raise RuntimeError('asset Git blob mismatch')
 target.parent.mkdir(parents=True,exist_ok=True)
 if not target.exists():target.write_bytes(data)
 elif target.read_bytes()!=data:raise RuntimeError('existing asset drift')
 return {'path':path,'destination':str(target),'url':url,'commit':commit,'gitBlob':entry['sha'],'bytes':len(data),'sha256':hashlib.sha256(data).hexdigest(),'role':role,'privateOrTestAsset':False}

def main():
 module='github.com/sagernet/cronet-go/lib/darwin_arm64';version='v0.0.0-20260912104006-c10c03c318db'
 new_module(module,version)
 binding=json.loads((BUILD/'inventory/github.com-sagernet-cronet-go-lib-darwin_arm64-binding.json').read_text());r=binding['receipt'];tree=json.loads((BUILD/'inventory'/('sagernet-cronet-go-'+r['commitTreeSHA']+'-verified-tree.json')).read_text())
 target=BUILD/'dependencies'/(module.replace('/','-')+'@'+version)
 rows=[asset('sagernet/cronet-go',r['resolvedCommit'],tree,'lib/darwin_arm64/libcronet.a',target/'libcronet.a','Pinned public darwin/arm64 production static library required by with_naive_outbound; no source/test archive extraction')]
 binding=json.loads((BUILD/'inventory/github.com-sagernet-tailscale-binding.json').read_text());r=binding['receipt'];repo='sagernet/tailscale';commit_info=json.loads(fetch('https://api.github.com/repos/'+repo+'/commits/'+r.get('resolvedCommit',r['requestedRef'])));commit=commit_info['sha'];tree=json.loads(fetch('https://api.github.com/repos/'+repo+'/git/trees/'+commit_info['commit']['tree']['sha']+'?recursive=1'))
 if tree['sha']!=commit_info['commit']['tree']['sha'] or tree.get('truncated'):raise RuntimeError('tailscale embed tree mismatch')
 write(BUILD/'inventory/tailscale-explicit-embeds-tree.json',tree)
 target=BUILD/'dependencies/github.com-sagernet-tailscale@v1.102.1-sing-box-1.14-mod.5'
 names=['ALPINE.txt','VERSION.txt','go.toolchain.rev','go.toolchain.next.rev','net/dnsfallback/dns-fallback-servers.json','util/eventbus/assets/event.html','util/eventbus/assets/htmx-websocket.min.js.gz','util/eventbus/assets/htmx.min.js.gz','util/eventbus/assets/main.html','util/eventbus/assets/monitor.html','util/eventbus/assets/style.css']
 for name in names:rows.append(asset(repo,commit,tree,name,target/name,'Non-secret production embed: Alpine version / public DNS fallback IPs / eventbus UI code'))
 write(BUILD/'inventory/explicit-production-assets.json',{'files':rows,'selectionBeforeBytes':True,'archiveExtracted':False,'privateKeyAssetsAccessed':False})
 print(json.dumps({'explicitProductionAssets':len(rows),'bytes':sum(x['bytes'] for x in rows)}),flush=True)

if __name__=='__main__':main()
