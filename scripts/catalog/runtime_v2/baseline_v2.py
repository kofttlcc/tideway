"""Once-only baseline; no source code/asset execution, no rebaseline after drift."""
from common_v2 import *
def main():
 assert not (EVIDENCE/'baseline.json').exists(),'Baseline exists; never overwrite'
 frozen={};superseded=[]
 for name,want in MANIFESTS.items():
  p=ROOT/'docs/evidence'/name/'manifest.json';assert sha(p.read_bytes())==want,(name,'manifest identity')
  frozen[str(p.relative_to(ROOT))]=pin(p)
  for r in read(p)['artifacts']:
   if r.get('kind','file')!='file':continue
   rel=r['path'];file=ROOT/rel;assert file.is_file() and not file.is_symlink(),rel
   # Current accepted lineage may supersede older manifest receipts; retain them.
   actual=pin(file)
   if actual['sha256']!=r['sha256']:superseded.append({'path':rel,'historical_manifest':name,'historical_sha256':r['sha256'],'current':actual})
   frozen[rel]=actual
 assert sha((OLD/'contract.json').read_bytes())=='529d3ecebbd56af037cca2d985d4b7b556c7aa72fd54c97f5f155bdbefb74ed9'
 protected=[]
 for p in [ROOT/'AGENTS.md',ROOT/'Package.swift',ROOT/'docs/plans/2026-09-10-macos代理App開發計劃.md',
  *[p for d in ['Sources','Tests','docs/implementation'] for p in (ROOT/d).rglob('*') if p.is_file()]]:
  if p.is_file():protected.append(pin(p))
 counts=read(OLD/'contract.json')['counts']
 value={'format':'s2-catalog-2-baseline-v1','own_scopes':SCOPES,'inputs':{n:pin(p) for n,p in INPUTS.items()},
  'frozen_files':list(sorted(frozen.values(),key=lambda r:r['path'])),'historically_superseded_receipts':superseded,'protected':protected,
  'legacy_counts':counts,'modules':{n:pin(ROOT/'scripts/catalog/runtime'/n) for n in ['reader.py','exact.py','format_contract.py']},
  'Git':'non-Git; no initialization/commit','deletion':'none; all test outputs retained','settings':'gpt-6.1-sol/ultra unchanged; children original settings unchanged; no Fast change'}
 save(EVIDENCE/'baseline.json',value)
 requirements=[
  'Preserve four legacy bytes, all17957 exact IDs,9506 fields,3924 branches,4790 schema nodes,3 recursive edges,72active+3removed factories, exact numbers and ordered graph',
  'Lossless base/A2→A3→A4 provenance: all708 effective rows,120exact patches,588non-target unchanged,7gaps; complete995-ref union and raw fixed metadata bytes',
  'Separate U/editability,Bsource candidate,legacyM,source effect and constructor/runtime/integration/GUI evidence; no additional review never closed/available/applied; no final M denominator',
  'Versioned portable reader/wire, occurrence/ref/gap/factory/form queries; preserve unknown/draft/removed/presence/required/read-policy; every newAPI returns safe copies; oldAPI frozen',
  'Full ID/content/graph/factory/708/120/588/7/ref/identity audit and targeted semantic/hash negative cases with exact reasons',
  'Isolation copies modules+complete new bundle; trap rejects any file outside them; data paths never executed/opened; byte-exact independent rebuild and observed Python-only cost',
  'Frozen input/protected/scope readback, retained real failures, sealed manifest and full readback; no core/Go/resources/secrets/network/settings/DB operations']
 save(EVIDENCE/'acceptance-contract.json',{'format':'s2-catalog-2-acceptance-v1','requirements':requirements,'counts':counts,
  'source_review':{'effective':708,'A4':120,'non_target':588,'remaining':7,'A4_closed':113,'evidence_union':995},
  'scope':'offline metadata/adapter only; source partial7 and all macOS/SwiftUI/runtime/product acceptance remain unverified'})
 # Frozen portable modules copied unchanged; current legacy paths untouched.
 for n in value['modules']:(CODE/n).write_bytes((ROOT/value['modules'][n]['path']).read_bytes())
 source_pins={n:{'bytes':r['bytes'],'sha256':r['sha256']} for n,r in value['inputs'].items()}
 (CODE/'pins_v2.py').write_text('"""Frozen byte identities; no filesystem paths or access."""\nPINS='+repr(source_pins)+'\n')
 print('baseline',len(frozen),'frozen files,',len(protected),'protected,',len(superseded),'historical supersessions retained')
if __name__=='__main__':main()
