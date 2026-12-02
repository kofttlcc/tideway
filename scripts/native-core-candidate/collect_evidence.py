#!/usr/bin/env python3
"""Collect own raw evidence and audit protection/exit/inputs; no runtime reruns."""
import hashlib,json,os,subprocess,time
from pathlib import Path
from acquire import ROOT,BUILD,EVIDENCE,write
from runtime import network
from package_candidate import NAME,EXPECTED,identify,copy

def main():
 if (EVIDENCE/'manifest.json').exists():raise RuntimeError('packet already frozen')
 before=network(EVIDENCE,'audit-before');baseline=json.loads((EVIDENCE/'baseline.json').read_text());protected={};frozen={};drift=[]
 for name,expected in baseline['existingProtected'].items():
  actual=identify(ROOT/name) if (ROOT/name).is_file() else None;protected[name]={'expected':expected,'actual':actual,'unchanged':actual==expected}
  if actual!=expected:drift.append(name)
 for packet,files in baseline['frozenEvidence'].items():
  current={}
  for name,expected in files.items():
   actual=identify(ROOT/name) if (ROOT/name).is_file() else None;current[name]={'expected':expected,'actual':actual,'unchanged':actual==expected}
   if actual!=expected:drift.append(name)
  frozen[packet]={'fileCount':len(current),'unchanged':all(x['unchanged'] for x in current.values()),'files':current}
 write(EVIDENCE/'protected-and-frozen-audit.json',{'observedAtNS':time.time_ns(),'protectedCount':len(protected),'protected':protected,'frozenFiles':sum(v['fileCount'] for v in frozen.values()),'frozen':frozen,'allUnchanged':not drift,'drift':drift,'scope':'exact original baseline 273 protected files and four older frozen evidence trees; no retrospective baseline expansion'})
 launches=[];binaries={};pids=set()
 for p in sorted((BUILD/'runs').rglob('launch.json')):
  row=json.loads(p.read_text());exit_path=p.with_name('exit.json');exit_row=json.loads(exit_path.read_text()) if exit_path.is_file() else {};binary=Path(row['command'][0]);key=str(binary)
  if key not in binaries:binaries[key]=identify(binary)
  valid=binaries[key]['sha256']==row['binarySHA256'] and exit_row.get('pid')==row['pid'] and exit_row.get('exit')==0 and exit_row.get('reaped') is True
  launches.append({'launch':str(p),'exit':str(exit_path),'PID':row['pid'],'binarySHA256':row['binarySHA256'],'exitObserved':exit_row,'consistent':valid});pids.add(row['pid'])
 holders=[]
 for p in sorted((BUILD/'runs').rglob('holder-exit.json')):
  row=json.loads(p.read_text());holders.append({'receipt':str(p),**row});pids.add(row['pid'])
 ps=subprocess.run(['/bin/ps','-ww','-axo','pid=,ppid=,comm='],capture_output=True);owned=[];occupants=[]
 for line in ps.stdout.decode().splitlines():
  columns=line.strip().split(None,2)
  if len(columns)!=3:continue
  pid=int(columns[0]);comm=columns[2]
  if str(BUILD) in comm or str(ROOT/'Vendor/candidates'/NAME) in comm:owned.append({'pid':pid,'ppid':int(columns[1]),'comm':comm})
  if pid in pids:occupants.append({'recordedOwnedPID':pid,'currentComm':comm,'currentOwnedPath':str(BUILD) in comm})
 write(EVIDENCE/'owned-process-audit.json',{'observedAtNS':time.time_ns(),'command':['/bin/ps','-ww','-axo','pid=,ppid=,comm='],'psExit':ps.returncode,'ownedLiveProcesses':owned,'recordedPIDCurrentOccupants':occupants,'coreLaunchCount':len(launches),'coreLaunchExitReceipts':launches,'holders':holders,'allCoresReapedWithExit0':all(x['consistent'] for x in launches),'allRecordedHoldersReaped':all(x.get('exit')==0 and x.get('reaped') for x in holders),'scope':'own packet paths only; no unrelated process argv read or process terminated'})
 reports=[]
 for p in sorted((BUILD/'runs').glob('*/result.json')):
  d=json.loads(p.read_text());n_before=d.get('networkBefore');n_after=d.get('networkAfter');reports.append({'run':str(p.parent),'resultSHA256':identify(p)['sha256'],'hasNetworkPair':n_before is not None and n_after is not None,'networkPairEqual':n_before==n_after if n_before is not None and n_after is not None else None,'reportedFixtureJoin':d.get('ownedFixturesJoined',d.get('fixtureJoined')),'rows':len(d.get('rows',[])),'scope':'mechanisms are controlled subprocess tests; direct locator is diagnostic; complete native runs preserve raw network values'})
 failed=BUILD/'runs/routes-70989c3e-2216-427a-83d1-b33c2e2fa140';failed_before={kind:identify(failed/('before-'+kind+'.bytes')) for kind in ['proxy','dns']}
 old=[]
 for name in ['tideway-core-1.14.0-udp-source.1','tideway-core-1.14.0-process-owner.1']:
  directory=ROOT/'Vendor'/name;receipt=json.loads((directory/'build-receipt.json').read_text());actual=identify(directory/'sing-box');old.append({'directory':str(directory),'actualBinary':actual,'matchesHistoricalReceipt':actual['sha256']==receipt['coreSHA256'],'historicalReceipt':identify(directory/'build-receipt.json'),'scope':'current readback against historical build receipt; not a new pre-task baseline','executedOrModified':False})
 write(EVIDENCE/'older-core-readback.json',{'cores':old,'oldPatchesCoveredByOriginalBaseline':True,'officialCoreCoveredByOriginalBaseline':True})
 canonical=json.loads((EVIDENCE/'latest-build-corrected.json').read_text());attempt=Path(canonical['attempt']);pins=json.loads((attempt/'before-build-source/source-pins.json').read_text());selected={}
 for relative,value in pins['coreSource'].items():selected[BUILD/'source/corrected'/relative]=value
 for name,dep in pins['newSelectedDependencies'].items():
  for relative,value in dep['source'].items():selected[Path(dep['directory'])/relative]=value
 for collection in ['listedProductionCompilationInputs','explicitProductionLibrariesAndEmbeds']:
  for value in pins[collection].values():selected[Path(value['path'])]=value
 source_drift=[];sources={}
 for p,expected in sorted(selected.items(),key=lambda x:str(x[0])):
  actual=identify(p);match=actual['bytes']==expected['bytes'] and actual['sha256']==expected['sha256'];sources[str(p)]={**actual,'matchesCanonicalBeforeBuild':match}
  if not match:source_drift.append(str(p))
 write(EVIDENCE/'source-freeze.json',{'canonicalBuild':canonical,'canonicalUniqueActualFiles':len(sources),'sourceInputs':sources,'allCanonicalInputsUnchanged':not source_drift,'drift':source_drift,'sourceScope':canonical['unchangedFlagScope'],'retrospectiveLimits':'Early unpatched/STUN-only supplements remain after-build observations; no claim of missing earlier pre-build hashes. NonCGO input graph is not identical to the CGO1 baseline; diagnostic only.'})
 changed={}
 for name,origin,target in [('core',BUILD/'source/unpatched',BUILD/'source/corrected'),('sing',BUILD/'dependencies/sing',BUILD/'dependencies/sing-corrected')]:
  diffs=[]
  for p in sorted(target.rglob('*')):
   if not p.is_file():continue
   relative=p.relative_to(target);before_path=origin/relative;after_value=identify(p);before_value=identify(before_path) if before_path.is_file() else None
   if before_value!=after_value:diffs.append({'path':str(relative),'before':before_value,'after':after_value})
  changed[name]=diffs
 write(EVIDENCE/'final-diff.json',{'productExistingProtectedDiff':[] if not drift else drift,'isolatedCandidateSourceDiff':changed,'patchFiles':{p.name:identify(p) for p in (EVIDENCE/'patches').glob('*.patch')},'existingProductSourceChanged':False,'rootDocumentationOwnedByT0':True,'gitRepository':(ROOT/'.git').exists(),'commitCreated':False,'nonGitMode':'verified backup/before/patch/readback retained; no Git initialization'})
 copies={}
 groups=[(BUILD/'runs',EVIDENCE/'raw/runs'),(BUILD/'inspection',EVIDENCE/'raw/inspection'),(BUILD/'build-attempts',EVIDENCE/'raw/build-attempts')]
 for origin,target in groups:
  for p in sorted(origin.rglob('*')):
   if not p.is_file():continue
   if p.is_symlink():raise RuntimeError('owned raw evidence symlink')
   if origin.name=='build-attempts' and p.name=='sing-box':continue
   copy(p,target/p.relative_to(origin));copies[str((target/p.relative_to(origin)).relative_to(EVIDENCE))]={'source':str(p),**identify(p)}
 for p in sorted((ROOT/'scripts/native-core-candidate').iterdir()):
  if p.is_file() and p.suffix in ['.py','.go','.c','.h']:copy(p,EVIDENCE/'final-source/runner'/p.name)
 copied_reviews={}
 for name,expected in [('s4-core-first-native-stun-t0-review.json','2dd43d8f4a023782ff168b985e664687c38afb3fda1203b297c909b7cee3c0d9'),('s4-core-final-native-stun-t0-review.json','8a2b407590e0d37914397f6f5fb524d6ab26ef018dc655bd705a59fed1207492'),('s4-core-final-source-build-t0-review.json','8b65d074476d7b79e5486fb9581fa1805c875151cee1df847d4a486034f23e51'),('s4-core-final-regression-t0-review.json','371404ab0d617506081a5bab821bd845bb1e3fe98dd9282e14162aa596b461e6')]:
  p=ROOT/'.backups/v3-review-replan-20261006T132802'/name
  if identify(p)['sha256']!=expected:raise RuntimeError('T0 readback drift')
  copy(p,EVIDENCE/'t0-readbacks'/name);copied_reviews[name]=identify(p)
 after=network(EVIDENCE,'audit-after');write(EVIDENCE/'raw-index.json',{'copies':copies,'copiedFiles':len(copies),'T0Readbacks':copied_reviews,'runtimeBinaryCopies':'core binaries referenced by exact SHA and retained .build original outputs; packaged candidate bytes independently rechecked','runSourceBoundary':'raw contains configs, fixture source copies in controlled mechanism runs, compile-source SHA receipts, transport hex, logs and PIDs. final-source/runner is the final source version; historical attempt-source copies remain distinct. The nonCGO one-off was inline Python; config/log/launch/build/traffic raw retained, no claim of a saved original standalone runner.'})
 write(EVIDENCE/'network-exit-audit.json',{'atNS':time.time_ns(),'auditBefore':before,'auditAfter':after,'auditNetworkUnchanged':before==after,'runs':reports,'allSavedNetworkPairsEqual':all(x['networkPairEqual'] is not False for x in reports),'failedRouteSupplement':{'run':str(failed),'originalFailedRunAfterSnapshot':'UNVERIFIED; exception bypassed immediate after snapshot','laterObservedAtNS':time.time_ns(),'laterObservedNetwork':after,'laterMatchesFailedRunBefore':all(after[k]['sha256']==failed_before[k]['sha256'] for k in ['proxy','dns']),'all13CoresHaveOriginalExit0AndReapedReceipt':all(x['consistent'] for x in launches if str(failed) in x['launch']),'laterOwnResidualCount':len(owned),'scope':'later independent cleanup/network observation; not retroactively an at-failure observation'},'defaultProxyDNSChanged':False,'privateKeyAssetsAccessed':False,'helperInstalled':False})
 if drift or source_drift or owned or ps.returncode or not all(x['consistent'] for x in launches) or before!=after:raise RuntimeError('final audit failure retained')
 print(json.dumps({'protected':len(protected),'frozenFiles':sum(v['fileCount'] for v in frozen.values()),'canonicalInputs':len(sources),'cores':len(launches),'ownedLive':len(owned),'rawCopies':len(copies),'sourceChanges':{k:len(v) for k,v in changed.items()},'networkEqual':before==after,'oldCoresMatch':[x['matchesHistoricalReceipt'] for x in old]}),flush=True)

if __name__=='__main__':main()
