"""Fixed Git/module metadata and individual necessary production files only."""
import json,urllib.request,concurrent.futures
from common import *
DEPS={
 'gliderssh':('SagerNet/gliderssh','2194faca5648','github.com/sagernet/gliderssh'),
 'openvpn':('SagerNet/sing-openvpn','103eb5fe5eb6','github.com/sagernet/sing-openvpn'),
 'openconnect':('SagerNet/sing-openconnect','53aa8058f8df','github.com/sagernet/sing-openconnect'),
 'anytls':('anytls/sing-anytls','v0.0.11','github.com/anytls/sing-anytls'),
 'shadowtls':('SagerNet/sing-shadowtls','v0.2.1','github.com/sagernet/sing-shadowtls'),
 'quic':('SagerNet/sing-quic','6a3a24d65b99','github.com/sagernet/sing-quic'),
 'shadowsocks':('SagerNet/sing-shadowsocks','v0.2.8','github.com/sagernet/sing-shadowsocks'),
 'vmess':('SagerNet/sing-vmess','v0.2.8','github.com/sagernet/sing-vmess'),
 'net':('golang/net','v0.57.0','golang.org/x/net'),
 'wireguard':('SagerNet/wireguard-go','v0.0.7','github.com/sagernet/wireguard-go'),
 'tailscale':('SagerNet/tailscale','v1.102.1-sing-box-1.14-mod.5','github.com/sagernet/tailscale'),
 'dhcp':('insomniacslk/dhcp','5adc3eb26f91','github.com/insomniacslk/dhcp'),
 'bine':('cretz/bine','v0.2.0','github.com/cretz/bine'),
 'quic-go':('SagerNet/quic-go','v0.61.0-sing-box-mod.7','github.com/sagernet/quic-go')}
def get(url,limit=8*1024*1024):
 req=urllib.request.Request(url,headers={'User-Agent':'Tideway-S0-A4-public-source','Accept':'application/vnd.github+json'})
 with urllib.request.urlopen(req,timeout=30) as r:
  assert r.url==url,'unexpected redirect';d=r.read(limit+1)
 assert len(d)<=limit;return d
def pin(name,repo,ref):
 if len(ref)==12:
  raw=get('https://api.github.com/repos/'+repo+'/commits?sha='+ref+'&per_page=1');rows=json.loads(raw);assert len(rows)==1 and 'files' not in rows[0];commit=rows[0]['sha'];assert commit.startswith(ref)
 else:
  raw=get('https://api.github.com/repos/'+repo+'/git/ref/tags/'+ref);obj=json.loads(raw)['object']
  if obj['type']=='tag':tag=get('https://api.github.com/repos/'+repo+'/git/tags/'+obj['sha']);save(OUT/'metadata'/name/'tag.json',json.loads(tag));obj=json.loads(tag)['object']
  assert obj['type']=='commit';commit=obj['sha']
 save(OUT/'metadata'/name/'ref.json',json.loads(raw));tree=json.loads(get('https://api.github.com/repos/'+repo+'/git/trees/'+commit+'?recursive=1'));assert not tree.get('truncated');save(OUT/'metadata'/name/'tree.json',tree)
 return commit,tree
def metadata():
 existing=read(OUT/'dependency-lock.json')['repositories'] if (OUT/'dependency-lock.json').exists() else {};mod=source_path('sing-box','go.mod').read_text()
 for name,(repo,ref,module) in DEPS.items():
  line=next(l for l in mod.splitlines() if l.strip().startswith(module+' '));assert ref in line
  if name in existing:continue
  commit,tree=pin(name,repo,ref);existing[name]={'github_repository':repo,'ref':ref,'commit':commit,'module':module,'fixed_version_evidence':line}
  save(OUT/'dependency-lock.json',{'repositories':existing});print(name+' pinned '+commit,flush=True)
 return existing
def acquire_files(repo,paths):
 info=locks()[repo];tree=read(tree_path(repo));index={x['path']:x['sha'] for x in tree['tree'] if x['type']=='blob'};rows=[]
 def fetch(path):
  assert production(path) and path in index,path
  try:p=source_path(repo,path);d=p.read_bytes();existing=True
  except FileNotFoundError:p=OUT/'source'/repo/path;d=get('https://raw.githubusercontent.com/'+info['github_repository']+'/'+info['commit']+'/'+path,1024*1024);existing=False
  assert blob(d)==index[path],path
  if not existing:p.parent.mkdir(parents=True,exist_ok=True);p.write_bytes(d)
  return {'repository':repo,'path':path,'local_path':str(p.relative_to(ROOT)),'commit':info['commit'],'sha256':sha(d),'git_blob_sha1':blob(d),'bytes':len(d),'existing_frozen_source_reused':existing and not p.is_relative_to(OUT),'existing_A4_source_reused':existing and p.is_relative_to(OUT),'url':'https://raw.githubusercontent.com/'+info['github_repository']+'/'+info['commit']+'/'+path}
 with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:rows=list(pool.map(fetch,paths))
 dest=EVIDENCE/'acquisition-files.json';old=read(dest)['files'] if dest.exists() else [];merged={(r['repository'],r['path']):r for r in old}
 for r in rows:merged[(repo,r['path'])]=r
 save(dest,{'files':sorted(merged.values(),key=lambda r:(r['repository'],r['path'])),'source_only':True,'core_invocations':0,'archive_tests_fixtures_keys_assets':False})
 print(repo+' verified '+str(len(rows))+' selected production files',flush=True)
if __name__=='__main__':metadata()
