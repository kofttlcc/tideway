#!/usr/bin/env python3
"""Full upstream build tags, pinned production replacements, no dependency downloads."""
from __future__ import annotations
import argparse,hashlib,json,os,re,subprocess,time,uuid
from pathlib import Path
from acquire import ROOT,BUILD,EVIDENCE,write

TAGS='with_gvisor,with_quic,with_dhcp,with_wireguard,with_utls,with_acme,with_clash_api,with_tailscale,with_ccm,with_ocm,with_cloudflared,with_naive_outbound,with_usbip,with_openvpn,with_openconnect,badlinkname,tfogo_checklinkname0'
GO=ROOT/'.build/toolchains/go1.26.7/go/bin/go'

def environment():
 return dict(os.environ,GOENV='off',GOTOOLCHAIN='local',GOPROXY='off',GOSUMDB='off',GOWORK='off',CGO_ENABLED='1',GOCACHE=str(BUILD/'go-cache'),GOMODCACHE=str(BUILD/'module-metadata-cache'),GOPATH=str(BUILD/'go-work'),GOTELEMETRY='off')

def requirements():
 text=(BUILD/'source/unpatched/go.mod').read_text();inside=False;modules=[]
 for line in text.splitlines():
  if line.startswith('require ('):inside=True;continue
  if inside and line==')':inside=False;continue
  m=re.match(r'\s*(\S+)\s+(v\S+)',line) if inside else None
  if m:modules.append(m.groups())
 return text,modules

def modfile(variant,attempt):
 text,modules=requirements();binding={};replacements={}
 for module,version in modules:
  escaped=''.join('!'+c.lower() if c.isupper() else c for c in module)
  cached=ROOT/'.build/go-mod'/(escaped+'@'+version)
  downloaded=BUILD/'dependencies'/(module.replace('/','-')+'@'+version)
  if module=='github.com/sagernet/sing':downloaded=BUILD/'dependencies'/('sing-corrected' if variant=='corrected' and (BUILD/'dependencies/sing-corrected').is_dir() else 'sing')
  if downloaded.is_dir():location=downloaded
  elif cached.is_dir() and (cached/'go.mod').is_file():location=cached
  else:continue
  binding[module]={'version':version,'path':str(location),'access':'new-selected-production' if location==downloaded else 'existing-read-only-module'}
  replacements[module]=location
 replacement_text='\nreplace (\n'+''.join('\t'+m+' => '+os.path.relpath(p,attempt)+'\n' for m,p in sorted(replacements.items()))+')\n'
 path=attempt/'build.mod';path.write_text(text+replacement_text);(attempt/'build.sum').write_bytes((BUILD/'source/unpatched/go.sum').read_bytes());write(attempt/'module-bindings.json',binding)
 return path

def main():
 parser=argparse.ArgumentParser();parser.add_argument('phase',choices=['list','build']);parser.add_argument('--variant',choices=['unpatched','corrected'],default='unpatched');parser.add_argument('--cgo',choices=['0','1'],default='1');parser.add_argument('--extra-tags',default='');args=parser.parse_args();tags=TAGS+(','+args.extra_tags if args.extra_tags else '')
 attempt=BUILD/'build-attempts'/(args.phase+'-'+args.variant+'-'+str(uuid.uuid4()));attempt.mkdir(parents=True,exist_ok=False)
 source=BUILD/'source'/args.variant;mod=modfile(args.variant,attempt);env=environment();env['CGO_ENABLED']=args.cgo
 from source_pins import snapshot
 source_before=snapshot(args.variant,attempt/'before-build-source')
 if args.phase=='list':command=[str(GO),'list','-e','-json','-deps','-mod=mod','-modfile='+str(mod),'-tags='+tags,'./cmd/sing-box']
 else:
  binary=attempt/'sing-box';command=[str(GO),'build','-mod=mod','-modfile='+str(mod),'-trimpath','-tags='+tags,'-ldflags=-X github.com/sagernet/sing-box/constant.Version=1.14.2 -checklinkname=0 -s -w -buildid=','-o',str(binary),'./cmd/sing-box']
 start=time.time();result=subprocess.run(command,cwd=source,env=env,capture_output=True);(attempt/'stdout.bytes').write_bytes(result.stdout);(attempt/'stderr.bytes').write_bytes(result.stderr)
 record={'phase':args.phase,'variant':args.variant,'start':start,'end':time.time(),'attempt':str(attempt),'command':command,'cwd':str(source),'exit':result.returncode,'tags':tags,'baseTagsPreserved':True,'extraTags':args.extra_tags,'environment':{k:env[k] for k in ['GOENV','GOTOOLCHAIN','GOPROXY','GOSUMDB','GOWORK','CGO_ENABLED','GOCACHE','GOMODCACHE','GOPATH','GOTELEMETRY']},'modfileSHA256':hashlib.sha256(mod.read_bytes()).hexdigest()}
 source_after=snapshot(args.variant,attempt/'after-build-source');record['sourceAndDependencyUnchangedDuringBuild']=source_before==source_after;record['unchangedFlagScope']=source_before['compilationInputScope'];record['listedProductionCompilationInputs']=len(source_before['listedProductionCompilationInputs']);record['explicitProductionLibrariesAndEmbeds']=len(source_before['explicitProductionLibrariesAndEmbeds']);record['sourcePinsBeforeSHA256']=hashlib.sha256((attempt/'before-build-source/source-pins.json').read_bytes()).hexdigest();record['sourcePinsAfterSHA256']=hashlib.sha256((attempt/'after-build-source/source-pins.json').read_bytes()).hexdigest()
 if source_before!=source_after:raise RuntimeError('source/dependency changed during build; result not accepted')
 if args.phase=='list':
  text=result.stdout.decode();decoder=json.JSONDecoder();pos=0;packages=[]
  while pos<len(text):
   while pos<len(text) and text[pos].isspace():pos+=1
   if pos==len(text):break
   obj,end=decoder.raw_decode(text,pos);packages.append(obj);pos=end
  write(attempt/'packages.json',packages)
  errors=[{'importPath':p.get('ImportPath'),'error':p.get('Error'),'depsErrors':p.get('DepsErrors',[])} for p in packages if p.get('Error') or p.get('DepsErrors')]
  write(attempt/'errors.json',errors);record['packageCount']=len(packages);record['errorCount']=len(errors)
  print(json.dumps({'attempt':str(attempt),'packages':len(packages),'errors':len(errors),'directErrors':[{'importPath':p.get('ImportPath'),'error':p.get('Error',{}).get('Err')} for p in packages if p.get('Error')]},ensure_ascii=False)[:5500],flush=True)
 else:
  if binary.is_file():
   record['binarySHA256']=hashlib.sha256(binary.read_bytes()).hexdigest();record['binaryBytes']=binary.stat().st_size
   for name,cmd in [('buildinfo',[str(GO),'version','-m',str(binary)]),('version',[str(binary),'version'])]:
    observation=subprocess.run(cmd,env=env,capture_output=True);(attempt/(name+'.txt')).write_bytes(observation.stdout);record[name+'Exit']=observation.returncode
  print(json.dumps({'attempt':str(attempt),'exit':result.returncode,'stderr':result.stderr.decode()[-5000:]}),flush=True)
 write(attempt/'receipt.json',record);write(EVIDENCE/('latest-'+args.phase+'-'+args.variant+('-noncgo' if args.cgo=='0' else '')+'.json'),record)
 if result.returncode:raise RuntimeError('build/list failed; exact failure retained')

if __name__=='__main__':main()
