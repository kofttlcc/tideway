#!/usr/bin/env python3
"""Explicit fixed-version metadata and only missing production dependency blobs."""
import argparse,base64,concurrent.futures,hashlib,json,re,urllib.parse
from pathlib import Path
from acquire import ROOT,BUILD,EVIDENCE,acquire,fetch,production,write
from build_core import requirements

def escaped(module):return ''.join('!'+c.lower() if c.isupper() else c for c in module)

def module_metadata(module,version):
 base='https://proxy.golang.org/'+escaped(module)+'/@v/'+version
 info=json.loads(fetch(base+'.info'));mod=fetch(base+'.mod')
 checksum='h1:'+base64.b64encode(hashlib.sha256((hashlib.sha256(mod).hexdigest()+'  go.mod\n').encode()).digest()).decode()
 lines=(BUILD/'source/unpatched/go.sum').read_text().splitlines();expected=[s.split()[2] for s in lines if s.startswith(module+' '+version+'/go.mod ')]
 if expected and checksum!=expected[0]:raise RuntimeError('fixed module metadata checksum mismatch '+module)
 path=BUILD/'inventory/module-metadata'/(module.replace('/','-')+'@'+version);path.mkdir(parents=True,exist_ok=True)
 (path/'go.mod').write_bytes(mod);write(path/'info.json',info)
 write(path/'receipt.json',{'module':module,'version':version,'infoURL':base+'.info','modURL':base+'.mod','info':info,'goModSHA256':hashlib.sha256(mod).hexdigest(),'goModH1':checksum,'rootGoSumMatched':bool(expected),'assetOrArchiveFetched':False})
 return info,mod

def cached_legacy(module,version):
 cached=ROOT/'.build/go-mod'/(escaped(module)+'@'+version);target=BUILD/'dependencies'/(module.replace('/','-')+'@'+version)
 info,mod=module_metadata(module,version);selected=[]
 for p in sorted(cached.rglob('*')):
  rel=str(p.relative_to(cached))
  if p.is_file() and not p.is_symlink() and production(rel):
   data=p.read_bytes();out=target/rel;out.parent.mkdir(parents=True,exist_ok=True)
   if not out.exists():out.write_bytes(data)
   elif out.read_bytes()!=data:raise RuntimeError('cached production drift')
   selected.append({'path':rel,'bytes':len(data),'sha256':hashlib.sha256(data).hexdigest()})
 (target/'go.mod').write_bytes(mod)
 write(BUILD/'inventory'/(module.replace('/','-')+'-binding.json'),{'module':module,'version':version,'origin':'existing read-only cache production selection','metadata':info,'selection':selected,'privateOrTestAssetsCopied':False,'archiveRead':False})
 print(json.dumps({'cachedLegacy':module,'productionFiles':len(selected)}),flush=True)

def new_module(module,version):
 info,mod=module_metadata(module,version);origin=info.get('Origin',{})
 url=origin.get('URL','');ref=origin.get('Hash','')
 if not url:
  if module.startswith('github.com/'):
   url='https://github.com/'+'/'.join(module.split('/')[1:3]);ref=version.split('+')[0]
  else:raise RuntimeError('source origin unavailable '+module)
 m=re.fullmatch(r'https://github.com/([^/]+/[^/]+?)(?:\.git)?',url)
 if not m:raise RuntimeError('requires explicit primary source mapping '+module+' '+url)
 repo=m[1];prefix=origin.get('Subdir','')
 if not ref:
  ref=version.split('+')[0]
  if prefix:ref=prefix+'/'+ref
 target=BUILD/'dependencies'/(module.replace('/','-')+'@'+version)
 receipt=acquire(repo,ref,target,prefix=prefix)
 if re.search(r'-[0-9]{14}-[0-9a-f]{12}$',version) and not receipt['resolvedCommit'].startswith(version.rsplit('-',1)[1]):raise RuntimeError('pseudo-version commit mismatch '+module)
 p=target/'go.mod'
 if p.exists() and p.read_bytes()!=mod:raise RuntimeError('primary go.mod and pinned proxy metadata differ '+module)
 if not p.exists():p.write_bytes(mod)
 write(BUILD/'inventory'/(module.replace('/','-')+'-binding.json'),{'module':module,'version':version,'metadata':info,'receipt':receipt,'primaryGoModMatches':True})

def main():
 parser=argparse.ArgumentParser();parser.add_argument('phase',choices=['cached-legacy','needed']);args=parser.parse_args();_,mods=requirements()
 if args.phase=='cached-legacy':
  for module,version in mods:
   cached=ROOT/'.build/go-mod'/(escaped(module)+'@'+version)
   if cached.is_dir() and not (cached/'go.mod').exists():cached_legacy(module,version)
 else:
  report=json.loads((EVIDENCE/'latest-list-unpatched.json').read_text());packages=json.loads((Path(report['attempt'])/'packages.json').read_text());needed={}
  for p in packages:
   if not p.get('Error') or 'module lookup disabled' not in p['Error']['Err']:continue
   name=p['ImportPath'];matches=[(m,v) for m,v in mods if name==m or name.startswith(m+'/')]
   if not matches:raise RuntimeError('unbound production import '+name)
   module,version=max(matches,key=lambda x:len(x[0]));needed[module]=version
  print(json.dumps({'neededProductionModules':needed}),flush=True)
  # Network acquisition is independent; source mutation stays in disjoint new module directories.
  with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:
   futures=[pool.submit(new_module,m,v) for m,v in sorted(needed.items())]
   for f in futures:f.result()

if __name__=='__main__':main()
