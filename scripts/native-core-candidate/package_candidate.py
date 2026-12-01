#!/usr/bin/env python3
"""Create one explicit isolated local artifact; never select it or alter old Vendor."""
import hashlib,json,os,shutil,subprocess
from pathlib import Path
from acquire import ROOT,BUILD,EVIDENCE,CORE_COMMIT,SING_COMMIT,write
from build_core import GO,TAGS

EXPECTED='c027da3e8f431adeb7303dcba10caac5756205ac190868db255dc416d67f77f1'
NAME='sing-box-1.14.2-local-candidate-1'

def identify(path):
 if path.is_symlink():raise RuntimeError('symlink outside owned artifact')
 data=path.read_bytes();return {'bytes':len(data),'sha256':hashlib.sha256(data).hexdigest()}

def copy(source,target):
 data=source.read_bytes();target.parent.mkdir(parents=True,exist_ok=True)
 if target.exists():raise RuntimeError('artifact path already exists '+str(target))
 target.write_bytes(data)
 if source.stat().st_mode&0o111:target.chmod(0o755)
 if target.read_bytes()!=data:raise RuntimeError('artifact readback failed')

def main():
 directory=ROOT/'Vendor/candidates'/NAME
 if directory.exists():raise RuntimeError('explicit candidate already exists; inspect rather than overwrite')
 receipt=json.loads((EVIDENCE/'latest-build-corrected.json').read_text());attempt=Path(receipt['attempt']);binary=attempt/'sing-box'
 independent=BUILD/'build-attempts/build-corrected-4b41ef74-b705-4099-bcc5-59e424e98c94/sing-box'
 if identify(binary)['sha256']!=EXPECTED or binary.read_bytes()!=independent.read_bytes():raise RuntimeError('candidate independent rebuild mismatch')
 capability=json.loads((EVIDENCE/'capability-result.json').read_text());inspected=Path(capability['run'])/'corrected'
 if not all(capability['schemaByteEqualToOfficial'].values()) or not all(capability['baseTagsExact'].values()):raise RuntimeError('capability inspection failed')
 directory.mkdir(parents=True);copy(binary,directory/'binary/sing-box');copy(inspected/'schema.stdout',directory/'schema.json');copy(ROOT/'Vendor/candidates/sing-box-1.14.2/catalog.json',directory/'catalog-reference.json')
 for name in ['version','buildinfo','help','codesign']:
  for extension in ['stdout','stderr']:copy(inspected/(name+'.'+extension),directory/'inspection'/(name+'.'+extension))
 for p in sorted((EVIDENCE/'patches').glob('*.patch')):copy(p,directory/'patches'/p.name)
 source_manifest={}
 for name,origin in [('core',BUILD/'source/corrected'),('sing',BUILD/'dependencies/sing-corrected')]:
  files=[]
  for p in sorted(origin.rglob('*')):
   if not p.is_file():continue
   relative=p.relative_to(origin)
   if p.is_symlink() or p.name.endswith('_test.go') or any(x.lower() in ['tests','testdata','private','private-key','private-keys'] for x in relative.parts) or p.suffix in ['.key','.pem','.p12','.pfx']:raise RuntimeError('unclassified source artifact '+str(p))
   copy(p,directory/'source'/name/relative);files.append({'path':str(relative),**identify(p)})
  source_manifest[name]=files
 write(directory/'source-manifest.json',source_manifest)
 copy(BUILD/'source/unpatched/LICENSE',directory/'LICENSE');copy(BUILD/'dependencies/sing/LICENSE',directory/'licenses/sing-LICENSE')
 bindings=json.loads((attempt/'module-bindings.json').read_text());licenses={}
 for module,binding in sorted(bindings.items()):
  origin=Path(binding['path']);selected={}
  for p in sorted(origin.glob('*')):
   if p.is_file() and not p.is_symlink() and p.name.upper().startswith(('LICENSE','COPYING','NOTICE')):
    copy(p,directory/'licenses'/module.replace('/','--')/p.name);selected[p.name]=identify(p)
  licenses[module]={'version':binding['version'],'scope':'available public root license/notice files from bound module; unused platform modules may be included','files':selected}
 write(directory/'licenses/manifest.json',licenses)
 write(directory/'NOTICE',{'identity':'local corrected candidate, not official release','upstream':'SagerNet/sing-box '+CORE_COMMIT,'dependency':'SagerNet/sing '+SING_COMMIT,'upstreamLicenses':'LICENSE and licenses/manifest.json retain available public root notices','modifications':['STUN packet adapter and context/socket join','private SOCKS UDP peer lock/response-error close/first-buffer release','private Darwin unique-owner/context budget/cache bypass'],'existingOfficialUntouched':True})
 for p in sorted((BUILD/'inventory').rglob('*.json')):copy(p,directory/'provenance/inventory'/p.relative_to(BUILD/'inventory'))
 copy(attempt/'receipt.json',directory/'provenance/build-receipt.json');copy(attempt/'module-bindings.json',directory/'provenance/module-bindings.json');copy(attempt/'build.mod',directory/'provenance/build.mod');copy(attempt/'build.sum',directory/'provenance/build.sum');copy(attempt/'before-build-source/source-pins.json',directory/'provenance/source-pins-before.json');copy(attempt/'after-build-source/source-pins.json',directory/'provenance/source-pins-after.json')
 for name in ['capability-result.json','regression-final-decision.json','process-budget-refinement.json']:copy(EVIDENCE/name,directory/'provenance'/name)
 toolchain={}
 for name,command in [('go',[str(GO),'version']),('clang',['/usr/bin/clang','--version'])]:
  p=subprocess.run(command,capture_output=True,env=dict(os.environ,GOENV='off',GOTOOLCHAIN='local',GOPROXY='off',GOTELEMETRY='off'));(directory/'inspection'/(name+'-version.stdout')).write_bytes(p.stdout);(directory/'inspection'/(name+'-version.stderr')).write_bytes(p.stderr);toolchain[name]={'command':command,'exit':p.returncode,'version':p.stdout.decode(),'executable':identify(Path(command[0])) if not Path(command[0]).is_symlink() else {'scope':'system compiler symlink; version stdout retained'}}
 artifact={'formatVersion':1,'packet':'S4-NATIVE-CORE-CANDIDATE-1','candidateID':NAME,'candidateClass':'local-corrected-candidate','upstreamVersion':'1.14.2','upstreamCommit':CORE_COMMIT,'upstreamCommitTree':'d4edc37a0f8ea49f5307aefdbcaf67295c56c45c','singVersion':'v0.9.6-0.20260922013354-87c33f17688f','singCommit':SING_COMMIT,'singCommitTree':'417152b537e585fbe56268867618890a64eadfca','binary':{'path':'binary/sing-box',**identify(directory/'binary/sing-box')},'platform':'darwin/arm64','CGO':True,'tags':TAGS.split(','),'toolchain':toolchain,'actualVersion':capability['rows']['corrected']['version'],'actualVersionPrintsRevision':False,'commitProof':'fixed Git commit/tree/blob inventory plus modification patch hashes, not an embedded revision claim','schema':{'path':'schema.json',**identify(directory/'schema.json'),'byteEqualToOfficial':True},'structuralCatalogReference':{'path':'catalog-reference.json',**identify(directory/'catalog-reference.json'),'scope':'unchanged fixed-version source/schema inventory; full M runtime certification not implied'},'patches':{p.name:identify(p) for p in sorted((directory/'patches').glob('*.patch'))},'reproducibleLocalBuild':{'binaryBytesEqual':True,'attempts':[str(independent.parent),str(attempt)],'SHA256':EXPECTED,'scope':'two independent output directories, same local pinned production inputs/toolchain/module bindings; existing compiler/module cache preserved; not a fresh-host or full archive hash certification'},'buildSourceScope':receipt['unchangedFlagScope'],'sourceUnchangedDuringCanonicalBuild':receipt['sourceAndDependencyUnchangedDuringBuild'],'dependencyProofBoundary':'Acquired production bytes checked against exact Git blobs; proxy module metadata/go.mod checked where recorded. Existing read-only cache used production file hashes. Full module archive h1 content not reverified because test/private assets were excluded.','sourceFiles':{k:len(v) for k,v in source_manifest.items()},'moduleBindings':len(bindings),'defaultSelected':False,'AppSelected':False,'oldVendorPreserved':True,'helperInstalled':False,'dailyUseCertified':False,'nonCGODiagnosticSelected':False,'requiresExplicitSelectionInNextPacket':True,'runtimeLimits':['physical distinct-IP foreign UDP injection remains UNVERIFIED without additional loopback alias','exact actual OS PID reuse and real cross-user permissions remain UNVERIFIED; actual holder exit/socket generation plus controlled OS faults retained','CGO0 with_purego is diagnostic only; Naive dylib runtime and full M runtime equivalence UNVERIFIED','WAN NAT/platform/account/private-key/hardware/helper/TUN/signing/GUI daily-use acceptance not performed']}
 write(directory/'receipt.json',artifact);write(EVIDENCE/'candidate-receipt.json',artifact)
 print(json.dumps({'candidate':str(directory),'SHA256':EXPECTED,'source':artifact['sourceFiles'],'moduleBindings':len(bindings),'bytes':artifact['binary']['bytes']}),flush=True)

if __name__=='__main__':main()
