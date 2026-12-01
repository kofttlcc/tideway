#!/usr/bin/env python3
"""Reclassify retained raw reports without rewriting or rerunning them."""
import hashlib,json,re
from pathlib import Path
from acquire import BUILD,EVIDENCE,write

def main():
 saved=EVIDENCE/'wildcard-result.json';original=json.loads(saved.read_text());rows=[]
 for old in original['rows']:
  row=dict(old);logs=row['processLogs'];found=[x for x in logs if 'found process path:' in x];unknown=[x for x in logs if 'failed to search process' in x]
  row['originalReportedPassed']=old['passed'];row['anyExecutablePathAttributed']=bool(found);row['unknownLogged']=bool(unknown)
  if row['mode']=='multiple-wildcard':row['passed']=not found and bool(unknown) and not row['traffic']['reply'] and not row['traffic']['endpointReceived'] and row['healthyBeforeStop']
  rows.append(row)
 write(EVIDENCE/'wildcard-derived.json',{'sourceResult':str(saved),'sourceSHA256':hashlib.sha256(saved.read_bytes()).hexdigest(),'run':original['run'],'reason':'Multiple holders require no found process path and an explicit unknown log; absence of Python alone does not prove conservative behavior','rawPreserved':True,'rows':rows,'counts':{variant:{'PASS':sum(x['passed'] for x in rows if x['variant']==variant),'FAIL':sum(not x['passed'] for x in rows if x['variant']==variant)} for variant in ['official','unpatched','corrected']}})
 audit=[]
 for p in sorted((BUILD/'runs').glob('mechanisms-*/result.json')):
  value=json.loads(p.read_text());directory=p.parent/'unpatched';stdout=(directory/'stdout.txt').read_text();stderr=(directory/'stderr.txt').read_text();executed=re.findall(r'^=== RUN\s+(\S+)',stdout,re.M);signatures=['owned UDP socket survived response-error','first packet buffer retained in invalid-first','first packet buffer retained in timeout']
  audit.append({'source':str(p),'sourceSHA256':hashlib.sha256(p.read_bytes()).hexdigest(),'originalReportedFailureRetained':value.get('originalFailureRetained'),'buildFailure':not executed,'testsExecuted':executed,'behaviorFailureReproduced':len(executed)>=3 and all(x in stdout for x in signatures),'stderrSHA256':hashlib.sha256(stderr.encode()).hexdigest(),'rule':'Compilation failure is not behavior evidence; actual executed tests and specific failure messages required'})
 write(EVIDENCE/'mechanisms-history-derived.json',{'rawPreserved':True,'attempts':audit})
 old=EVIDENCE/'regression-patch-decision.json';refinement=EVIDENCE/'process-budget-refinement.json'
 write(EVIDENCE/'regression-final-decision.json',{'historicalDecision':str(old),'historicalDecisionSHA256':hashlib.sha256(old.read_bytes()).hexdigest(),'historicalRawPreserved':True,'supersededFields':['processCooldownLimit','processPatchSHA256'],'currentProcessRule':'context-aware, single observer; at most 16 active/waiting lookups; total queue+scan 100ms; no miss cooldown or positive cache','refinement':json.loads(refinement.read_text()),'currentProcessPatchSHA256':hashlib.sha256((EVIDENCE/'patches/sing-box-1.14.2-libproc-validation.patch').read_bytes()).hexdigest(),'currentUDPPatchSHA256':hashlib.sha256((EVIDENCE/'patches/sing-1.14.2-udp-peer-close.patch').read_bytes()).hexdigest(),'preservedPublicSignatures':True,'nonCGODiagnostic':'CGO0 plus with_purego; full M runtime equivalence is unverified'})

if __name__=='__main__':main()
