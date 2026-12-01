# -*- coding: utf-8 -*-
"""Seal exact scoped metadata artifacts, then verify without any later write."""
import json,re
from common import ROOT,EVIDENCE,SCOPES,read,sha,pin,save,stamp,S2C2_MANIFEST

TARGET=EVIDENCE/'manifest.json'
def inventory():
 out=[]
 for scope in SCOPES:
  for p in (ROOT/scope).rglob('*'):
   assert not p.is_symlink(),('new-scope symlink',str(p))
   if not p.is_file() or p==TARGET:continue
   out.append({'kind':'file',**pin(p)})
 return sorted(out,key=lambda r:r['path'])

def verify(value):
 assert value['scope']==SCOPES and value['self_excluded']==str(TARGET.relative_to(ROOT))
 assert value['artifacts']==inventory(),'sealed scope inventory differs'
 assert value['regular_file_count']==value['artifact_count']==len(value['artifacts'])
 assert value['regular_file_bytes']==sum(r['bytes'] for r in value['artifacts'])
 validation=read(EVIDENCE/'validation.json')
 assert validation['failed_checks']==0 and validation['check_count']==10 and validation['negative_cases']==44 and validation['runtime_executed']==0
 assert all(x['source_design_delivery'] in {'passed','passed-with-documented-source-gap'} for x in validation['source_design_requirements'])
 assert value['validation_sha256']==sha((EVIDENCE/'validation.json').read_bytes())
 assert sha((ROOT/'docs/evidence/v3-s2-catalog-2/manifest.json').read_bytes())==S2C2_MANIFEST
 for target in re.findall(r'\]\(([^)]+)\)',(EVIDENCE/'README.md').read_text()):
  if target.startswith(('https://','#')):continue
  assert (EVIDENCE/target).is_file() or (target=='manifest.json' and not TARGET.exists()),('missing final report target',target)

def main():
 if TARGET.exists():
  verify(read(TARGET))
 else:
  entries=inventory()
  value={'format':'s0-backend-1-sealed-manifest-v1','package':'S0-BACKEND-1 source research/private design','sealed_at_UTC':stamp(),'scope':SCOPES,'artifacts':entries,'artifact_count':len(entries),'regular_file_count':len(entries),'regular_file_bytes':sum(r['bytes'] for r in entries),'self_excluded':str(TARGET.relative_to(ROOT)),'validation_sha256':sha((EVIDENCE/'validation.json').read_bytes()),'baseline_sha256':sha((EVIDENCE/'baseline.json').read_bytes()),'external_manifest_pins':{'S2C2':S2C2_MANIFEST},'runtime_executed':0,'verification':'exact inventory checked immediately before write and after readback; final README local targets checked including validation and manifest. No output artifact written after this manifest. The manifest excludes only itself to avoid a hash cycle.'}
  verify(value);save(TARGET,value);assert read(TARGET)==value;verify(read(TARGET))
  # From this point onward only read and print. stdout is a native tool receipt,
  # deliberately not a still-open log file inside the inventory being sealed.
 value=read(TARGET)
 print(json.dumps({'manifest_sha256':sha(TARGET.read_bytes()),'artifacts':value['artifact_count'],'regular_bytes':value['regular_file_bytes'],'scope_counts':{s:sum(r['path'].startswith(s+'/') for r in value['artifacts']) for s in SCOPES},'validation_sha256':value['validation_sha256'],'readback':'passed','runtime_executed':0}))

if __name__=='__main__':main()
