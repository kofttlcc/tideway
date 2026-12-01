"""Snapshot selected production source identities/differences without copying caches."""
import hashlib,json
from pathlib import Path
from acquire import ROOT,BUILD,EVIDENCE,write

def snapshot(variant,destination):
 inventory=json.loads((BUILD/'inventory/unpatched-production.json').read_text());source=BUILD/'source'/variant;rows={};differences=[]
 names={x['path']:x for x in inventory['productionFiles']}
 paths=[source/name for name in names]
 paths.extend(p for p in source.rglob('*') if p.is_file() and str(p.relative_to(source)) not in names and p.suffix in {'.go','.c','.h'} and not p.name.endswith('_test.go'))
 for path in paths:
  relative=str(path.relative_to(source));data=path.read_bytes();value={'bytes':len(data),'sha256':hashlib.sha256(data).hexdigest()};rows[relative]=value
  if relative not in names or value['sha256']!=names[relative]['sha256']:
   out=destination/'changed-source'/relative;out.parent.mkdir(parents=True,exist_ok=True);out.write_bytes(data);differences.append(relative)
 deps={}
 for binding in sorted((BUILD/'inventory').glob('*-binding.json')):
  value=json.loads(binding.read_text());module=value['module'];version=value['version'];directory=BUILD/'dependencies'/(module.replace('/','-')+'@'+version)
  if module=='github.com/sagernet/sing':directory=BUILD/'dependencies'/('sing-corrected' if variant=='corrected' and (BUILD/'dependencies/sing-corrected').exists() else 'sing')
  if not directory.exists():continue
  files={}
  for path in sorted(directory.rglob('*')):
   if path.is_file() and path.suffix in {'.go','.c','.h','.s','.S','.m','.mm','.cc','.cpp'} and not path.name.endswith('_test.go'):
    data=path.read_bytes();files[str(path.relative_to(directory))]={'bytes':len(data),'sha256':hashlib.sha256(data).hexdigest()}
  deps[module]={'version':version,'directory':str(directory),'source':files,'bindingReceiptSHA256':hashlib.sha256(binding.read_bytes()).hexdigest()}
 sing=BUILD/'dependencies'/('sing-corrected' if variant=='corrected' and (BUILD/'dependencies/sing-corrected').exists() else 'sing');singrows={}
 for path in sorted(sing.rglob('*')):
  if path.is_file():
   data=path.read_bytes();singrows[str(path.relative_to(sing))]={'bytes':len(data),'sha256':hashlib.sha256(data).hexdigest()}
 deps['github.com/sagernet/sing']={'version':'v0.9.6-0.20260922013354-87c33f17688f','directory':str(sing),'source':singrows}
 compilation={};list_receipt=EVIDENCE/'latest-list-unpatched.json'
 if list_receipt.exists():
  saved=json.loads(list_receipt.read_text());packages=json.loads((Path(saved['attempt'])/'packages.json').read_text())
  for package in packages:
   if not package.get('Dir'):continue
   directory=Path(package['Dir'])
   if directory.is_relative_to(BUILD/'source/unpatched'):directory=source/directory.relative_to(BUILD/'source/unpatched')
   elif variant=='corrected' and directory.is_relative_to(BUILD/'dependencies/sing'):directory=sing/directory.relative_to(BUILD/'dependencies/sing')
   selected=[]
   for key in ['GoFiles','CgoFiles','CFiles','CXXFiles','MFiles','HFiles','FFiles','SFiles','SysoFiles','EmbedFiles']:selected.extend(package.get(key,[]))
   for name in selected:
    path=directory/name;relative=str(path)
    if any(part.lower() in {'testdata','private','private-key','private-keys'} for part in path.parts) or path.suffix in {'.key','.p12','.pfx'}:raise RuntimeError('protected compilation input requires explicit resolution '+str(path))
    if path.suffix=='.pem' and not (package['ImportPath']=='github.com/sagernet/sing-cloudflared/internal/transport' and name=='cloudflare_ca.pem'):raise RuntimeError('unclassified PEM compilation asset')
    if path.is_symlink():raise RuntimeError('compilation input symlink')
    if not path.is_file():raise RuntimeError('listed compilation source absent '+str(path))
    data=path.read_bytes();compilation[package['ImportPath']+'/'+name]={'path':relative,'bytes':len(data),'sha256':hashlib.sha256(data).hexdigest(),'scope':'listed production compilation source/embed; tests excluded','publicCAPEM':path.suffix=='.pem'}
 extra_assets={}
 assets=BUILD/'inventory/explicit-production-assets.json'
 if assets.exists():
  for asset in json.loads(assets.read_text())['files']:
   path=Path(asset['destination']);data=path.read_bytes();extra_assets[asset['path']]={'path':str(path),'sha256':hashlib.sha256(data).hexdigest(),'bytes':len(data),'pinnedBlob':asset['gitBlob']}
 value={'variant':variant,'coreSource':rows,'changedCoreSource':differences,'newSelectedDependencies':deps,'listedProductionCompilationInputs':compilation,'explicitProductionLibrariesAndEmbeds':extra_assets,'compilationInputScope':'baseline successful full-tag Go list plus all selected core/new dependency source; pre-existing cache production files/std files and listed embeds included; no test/key assets','originalInventorySHA256':hashlib.sha256((BUILD/'inventory/unpatched-production.json').read_bytes()).hexdigest(),'readOnlyModuleCacheCopied':False}
 destination.mkdir(parents=True,exist_ok=True);write(destination/'source-pins.json',value)
 return value

def main():
 for variant in ['unpatched','corrected']:
  receipt=json.loads((EVIDENCE/('latest-build-'+variant+'.json')).read_text());attempt=Path(receipt['attempt']);value=snapshot(variant,attempt/'after-build-source-observation')
  write(attempt/'source-observation-supplement.json',{'status':'after-build observation before subsequent C03 source edits','observedAtBuildStart':False,'receiptPreserved':True,'binarySHA256':receipt['binarySHA256'],'sourcePinsSHA256':hashlib.sha256((attempt/'after-build-source-observation/source-pins.json').read_bytes()).hexdigest(),'knownCoreDifferences':value['changedCoreSource'],'limits':'Original receipt did not capture pre-build hashes; this supplement preserves currently observed bytes and does not backfill a past observation.'})
  print(variant,value['changedCoreSource'])

if __name__=='__main__':main()
