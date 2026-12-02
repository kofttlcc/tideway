"""Fetch only pinned official Git metadata and necessary production Go blobs."""
import concurrent.futures
import json
import re
import urllib.request
from common import BASE,OUT,EVIDENCE,COMMIT,SING,read,save,sha,blob,production

DEPENDENCIES={
 'certmagic':('caddyserver/certmagic','60d9d8b415d6','github.com/caddyserver/certmagic'),
 'tfo':('database64128/tfo-go','v2.3.2','github.com/database64128/tfo-go/v2'),
 'mux':('SagerNet/sing-mux','v0.3.8','github.com/sagernet/sing-mux'),
 'tun':('SagerNet/sing-tun','ddaa4ca25e3b','github.com/sagernet/sing-tun'),
 'acmez':('mholt/acmez','v3.1.6','github.com/mholt/acmez/v3'),
 'snell':('SagerNet/sing-snell','20f2eaec77c3','github.com/sagernet/sing-snell'),
 'go':('golang/go','go1.26.8','candidate Go toolchain, not just module minimum')}

def get(url,limit=8*1024*1024):
    request=urllib.request.Request(url,headers={'User-Agent':'Tideway-S0-A3-public-source','Accept':'application/vnd.github+json'})
    with urllib.request.urlopen(request,timeout=30) as response:
        if response.url!=url:raise ValueError('unexpected source redirect')
        data=response.read(limit+1)
    if len(data)>limit:raise ValueError('source response limit')
    return data

def pin(name,repo,ref):
    if len(ref)==12:
        # The list endpoint is metadata only (no patch/file payload); unlike
        # git/commits it resolves a 12-character pseudo-version commit prefix.
        raw=get('https://api.github.com/repos/'+repo+'/commits?sha='+ref+'&per_page=1');rows=json.loads(raw)
        assert len(rows)==1 and 'files' not in rows[0];commit=rows[0]['sha'];assert commit.startswith(ref)
    else:
        raw=get('https://api.github.com/repos/'+repo+'/git/ref/tags/'+ref);obj=json.loads(raw)['object']
        if obj['type']=='tag':
            tag=get('https://api.github.com/repos/'+repo+'/git/tags/'+obj['sha']);obj=json.loads(tag)['object'];save(OUT/'metadata'/name/'tag.json',json.loads(tag))
        assert obj['type']=='commit';commit=obj['sha']
    save(OUT/'metadata'/name/'ref.json',json.loads(raw))
    tree_data=get('https://api.github.com/repos/'+repo+'/git/trees/'+commit+'?recursive=1')
    tree=json.loads(tree_data);assert not tree.get('truncated');save(OUT/'metadata'/name/'tree.json',tree)
    return commit,tree

def selected(name,path):
    if not production(path):return False
    if name=='sing':return path.startswith('common/control/') or path in {'go.mod'}
    if name in {'tfo','mux'}:return '/' not in path
    if name=='tun':return '/' not in path and (path.endswith('.mod') or any(word in path for word in ['tun','options','redirect','monitor','interface','route']))
    if name=='go':return path in {'src/net/dial.go','src/net/tcpsock.go','src/net/tcpsock_posix.go'} or path.startswith('src/net/mptcp') and path.endswith('.go')
    if name=='acmez':return path in {'go.mod','acme/account.go','acme/jws.go'}
    if name=='certmagic':return path in {'go.mod','acmeclient.go','acmeissuer.go'}
    if name=='snell':return '/' not in path
    return False

def main():
    lock_path=OUT/'dependency-lock.json';existing=read(lock_path) if lock_path.exists() else {'repositories':{}};repositories=existing['repositories'];failures=[]
    go_mod=(BASE/'upstream/go.mod').read_text();candidate=read(BASE/'catalog.json')['identities']['candidate'];assert candidate['go_version']=='go1.26.8'
    for name,(repo,ref,module) in DEPENDENCIES.items():
        if name!='go':
            line=next(line for line in go_mod.splitlines() if line.strip().startswith(module+' '));assert ref in line
        else:line='candidate.go_version = go1.26.8; module minimum go1.25.5 remains distinct'
        if name in repositories:
            info=repositories[name];tree=read(OUT/'metadata'/name/'tree.json');commit=info['commit']
        else:
            commit,tree=pin(name,repo,ref);info={'github_repository':repo,'ref':ref,'commit':commit,'module':module,'fixed_version_evidence':line};repositories[name]=info
            save(lock_path,{'repositories':repositories})
        files=[item for item in tree['tree'] if item['type']=='blob' and selected(name,item['path'])]
        print(name+' pinned '+commit+' selected '+str(len(files)),flush=True)
        def fetch(item):
            path=OUT/'source'/name/item['path'];url='https://raw.githubusercontent.com/'+repo+'/'+commit+'/'+item['path']
            data=path.read_bytes() if path.exists() else get(url,1024*1024)
            assert blob(data)==item['sha'],item['path'];path.parent.mkdir(parents=True,exist_ok=True)
            if not path.exists():path.write_bytes(data)
            return {'repository':name,'path':item['path'],'commit':commit,'url':url,'bytes':len(data),'sha256':sha(data),'git_blob_sha1':item['sha']}
        with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:rows=list(pool.map(fetch,files))
        info['files']=sorted(rows,key=lambda r:r['path']);save(lock_path,{'repositories':repositories})
    tree=read(BASE/'dependency/sing-tree.json');repo='SagerNet/sing';rows=[]
    for item in tree['tree']:
        if item['type']=='blob' and selected('sing',item['path']):
            path=OUT/'source/sing'/item['path'];url='https://raw.githubusercontent.com/'+repo+'/'+SING+'/'+item['path']
            data=path.read_bytes() if path.exists() else get(url,1024*1024);assert blob(data)==item['sha'];path.parent.mkdir(parents=True,exist_ok=True)
            if not path.exists():path.write_bytes(data)
            rows.append({'repository':'sing','path':item['path'],'commit':SING,'url':url,'bytes':len(data),'sha256':sha(data),'git_blob_sha1':item['sha']})
    repositories['sing']={'github_repository':repo,'commit':SING,'module':'github.com/sagernet/sing','fixed_version_evidence':'v0.9.6-0.20260922013354-87c33f17688f in fixed box go.mod','files':rows}
    save(lock_path,{'repositories':repositories});save(EVIDENCE/'acquisition.json',{'dependencies':repositories,'failures':failures,'network':'Fixed official Git source only','excludes':'tests, fixtures, testdata, examples, assets, credential/key material','core_invocations':0})
    # go.sum was not part of the original declaration bundle; obtain just this
    # fixed module-hash text, never a module archive containing fixtures/keys.
    tree=read(BASE/'metadata/root-tree.json');item=next(x for x in tree['tree'] if x['path']=='go.sum')
    path=OUT/'source/sing-box/go.sum';url='https://raw.githubusercontent.com/SagerNet/sing-box/'+COMMIT+'/go.sum'
    data=path.read_bytes() if path.exists() else get(url);assert blob(data)==item['sha'];path.parent.mkdir(parents=True,exist_ok=True)
    if not path.exists():path.write_bytes(data)
    save(EVIDENCE/'go-sum-acquisition.json',{'url':url,'commit':COMMIT,'sha256':sha(data),'git_blob_sha1':blob(data),'bytes':len(data),'archive_downloaded':False})
    print('official pinned production acquisition complete',flush=True)

if __name__=='__main__':main()
