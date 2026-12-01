"""Final scoped frozen/readback audit and external-pin manifest; no deletion."""
import ast,collections,datetime,os
from common_v2 import *
from pins_v2 import PINS,MODULE_PINS
MODULES=['format_contract','exact','reader','pins_v2','contract_v2','wire_v2','projection_v2','reader_v2']
def inventory():
 rows=[];link=BUILD/'outer-symlink/contract-v2.json';target=BUILD/'synthetic-inert-contract.txt'
 for scope in SCOPES:
  base=ROOT/scope;assert base.is_dir() and not base.is_symlink(),scope
  for p in sorted(base.rglob('*')):
   if p==EVIDENCE/'manifest.json':continue
   if p.is_symlink():
    assert p==link and p.readlink()==target.resolve(),'unexpected symlink: '+str(p)
    rows.append({'path':str(p.relative_to(ROOT)),'kind':'symlink','target':str(p.readlink()),'target_is_Agent_inert_fixture':True,'content_read':False});continue
   if p.is_file():
    assert p.resolve().is_relative_to(base.resolve()),str(p)
    assert p.suffix!='.pyc' and '__pycache__' not in p.parts,'unexpected bytecode'
    rows.append({'kind':'file',**pin(p)})
 return sorted(rows,key=lambda r:r['path'])
def readback(rows):
 checked=[];kinds=collections.Counter()
 for row in rows:
  if row['kind']=='symlink':continue
  p=ROOT/row['path'];data=p.read_bytes();assert sha(data)==row['sha256'] and len(data)==row['bytes'];suffix=p.suffix
  if suffix=='.json':read(p);kind='JSON'
  elif suffix=='.py':ast.parse(data.decode('utf-8'),filename=str(p));kind='Python_AST'
  else:
   text=data.decode('utf-8');kind='UTF8'
   if suffix=='.md':assert sum(line.startswith('```') for line in text.splitlines())%2==0,('Markdown fences',str(p))
  kinds[kind]+=1;checked.append({'path':row['path'],'sha256':row['sha256'],'readback':kind})
 return {'result':'passed','checked_files':len(checked),'types':dict(kinds),'full_files':checked,'synthetic_symlink_content_read':False,'source_or_asset_paths_followed':False}
def main():
 assert not (EVIDENCE/'manifest.json').exists(),'already sealed; do not silently overwrite accepted manifest'
 b=read_baseline();assert not (ROOT/'.git').exists(),'non-Git expectation changed'
 checked=[]
 for group in ['frozen_files','protected']:
  for r in b[group]:
   p=ROOT/r['path'];assert p.is_file() and not p.is_symlink() and pin(p)==r,('frozen/protected drift',r['path']);checked.append(r)
 protected=[p for p in [ROOT/'AGENTS.md',ROOT/'Package.swift',ROOT/'docs/plans/2026-09-10-macos代理App開發計劃.md',*[p for d in ['Sources','Tests','docs/implementation'] for p in (ROOT/d).rglob('*') if p.is_file()]] if p.is_file()]
 assert {str(p.relative_to(ROOT)) for p in protected}=={r['path'] for r in b['protected']},'protected additions/removals'
 for name,r in b['modules'].items():assert pin(ROOT/r['path'])==r and (CODE/name).read_bytes()==(ROOT/r['path']).read_bytes(),name
 for name,r in b['inputs'].items():
  assert pin(INPUTS[name])==r and (OUT/name).read_bytes()==INPUTS[name].read_bytes(),name
 assert PINS=={n:{k:r[k] for k in ['bytes','sha256']} for n,r in b['inputs'].items()}
 assert MODULE_PINS=={n:{k:r[k] for k in ['bytes','sha256']} for n,r in b['modules'].items()}
 for name,want in MANIFESTS.items():assert sha((ROOT/'docs/evidence'/name/'manifest.json').read_bytes())==want,name
 v=read(EVIDENCE/'validation.json');iso=read(EVIDENCE/'standalone-validation.json');repro=read(EVIDENCE/'reproduction.json');wire=read(EVIDENCE/'wire-validation.json')
 assert all(x['result']=='passed' for x in [v,iso,repro,wire])
 assert len(v['checks'])==61 and v['negative_count']==76 and all(x['passed'] for x in v['checks']) and all(x['rejected'] for x in v['negative_cases'])
 assert iso['reader_phase_forbidden_attempts']==iso['positive_outside_opens']==iso['reader_resource_process_write_attempts']==0
 assert len(iso['trap_probe_rejections'])==4 and len(iso['synthetic_resource_write_control_rejections'])==7 and iso['actual_underlying_probe_resource_operations']==0
 assert iso['copied_fixed_file_count']==20 and set(iso['copied_fixed_file_names'])==set(INPUTS)|{'contract-v2.json','review-index.json'}
 assert set(iso['module_origins'])==set(MODULES)
 for n,r in iso['module_origins'].items():
  p=Path(r['path']);assert p.is_relative_to(BUILD/'isolated-wire-final/modules') and p.read_bytes()==(CODE/(n+'.py')).read_bytes() and sha(p.read_bytes())==r['sha256'],('actual module identity',n)
 assert repro['all_bundle_files']==20
 for r in repro['files']:assert (OUT/r['name']).read_bytes()==(BUILD/'reproduction'/r['name']).read_bytes() and sha((OUT/r['name']).read_bytes())==r['sha256']
 scope={'result':'passed','own_write_scopes':SCOPES,'frozen_files_checked':len(b['frozen_files']),'protected_files_checked':len(b['protected']),
  'distinct_existing_paths_checked':len({r['path'] for r in checked}),'baseline_sha256':sha((EVIDENCE/'baseline.json').read_bytes()),'frozen_drift':[],'protected_additions_removals':[],
  'fixed_direct_input_files':18,'actual_legacy_module_bytes_checked':3,'accepted_manifest_pins_checked':MANIFESTS,'historical_superseded_receipts_retained':len(b['historically_superseded_receipts']),
  'whole_machine_audit':'not claimed; checked named frozen/protected files and allowed scopes','no_Git_initialization':True,'no_deletions':True,
  'source_core_asset_or_system_operations':'none in this task; isolation separately instruments the copied metadata reader',
  'model_reasoning_Fast':'unchanged; inherited session settings','synthetic_symlink_exception':str((BUILD/'outer-symlink/contract-v2.json').relative_to(ROOT))}
 save(EVIDENCE/'scope-validation.json',scope)
 report=readback(inventory());save(EVIDENCE/'readback.json',report)
 requirements=read(EVIDENCE/'acceptance-contract.json')['requirements'];evidence=[['validation.json','reproduction.json'],['validation.json','baseline.json','reproduction.json'],['validation.json','README.md'],['validation.json','wire-validation.json','wire-contract.json','wire-swift.md','query-examples.json'],['validation.json','failure-history.json'],['standalone-validation.json','reproduction.json'],['scope-validation.json','readback.json','failure-history.json','manifest.json']]
 acceptance={'format':'s2-catalog-2-acceptance-report-v1','package_result':'通過','requirements':[{'id':'S2-CATALOG-2-'+str(i+1),'requirement':r,'status':'通過','evidence':evidence[i]} for i,r in enumerate(requirements)],
  'all_required_package_items_passed':True,'validation_checks':len(v['checks']),'negative_cases':v['negative_count'],'bundle_files':20,'bundle_bytes':repro['total_bundle_bytes'],
  'source_review_counts':{'no_additional_review':17249,'A3_reviewed_source_annotation':588,'A4_source_closed':113,'A4_source_partial':7,'anchors_union':995},
  'source_partial7':'未驗證，完整保留；不是此 metadata package 的來源調查完成聲明',
  'constructor_check_start_runtime_integration':'未驗證','GUI':'未實作／未驗證','Swift_compile_Codable_and_SwiftUI_performance':'未驗證','R01_S4_S6_daily_product_acceptance':'未驗證',
  'manifest_trust':'manifest excludes itself; external SHA returned only after exact artifact-set/hash/readback verification; T0 independently pins/accepts',
  'no_functional_M_denominator':True,'T0_acceptance':'待獨立覆核'}
 save(EVIDENCE/'acceptance-report.json',acceptance)
 rows=inventory();readback(rows)
 manifest={'format':'s2-catalog-2-sealed-manifest-v1','sealed_at_UTC':datetime.datetime.now(datetime.timezone.utc).isoformat(),'scope':SCOPES,
  'package':'offline metadata adapter only','contract_v2_sha256':sha((OUT/'contract-v2.json').read_bytes()),'baseline_sha256':sha((EVIDENCE/'baseline.json').read_bytes()),
  'acceptance_report_sha256':sha((EVIDENCE/'acceptance-report.json').read_bytes()),'external_manifest_pins':MANIFESTS,
  'artifacts':rows,'artifact_count':len(rows),'regular_file_count':sum(r['kind']=='file' for r in rows),'regular_file_bytes':sum(r.get('bytes',0) for r in rows),
  'self_excluded':True,'synthetic_link_content_not_read':True,'final_reader_benchmark':'Python only; not SwiftUI/runtime proof'}
 save(EVIDENCE/'manifest.json',manifest);sealed=read(EVIDENCE/'manifest.json');assert sealed==manifest and sealed['artifacts']==inventory(),'exact final manifest/artifact set'
 assert read(EVIDENCE/'acceptance-report.json')==acceptance;readback(sealed['artifacts'])
 print({'package_result':'通過','requirements':7,'frozen_checked':len(b['frozen_files']),'protected_checked':len(b['protected']),
  'readback_files':report['checked_files'],'artifact_count':len(rows),'retained_scope_bytes':manifest['regular_file_bytes'],'manifest_sha256':sha((EVIDENCE/'manifest.json').read_bytes()),
  'contract_v2_sha256':manifest['contract_v2_sha256'],'T0_acceptance':'pending','source_remaining':7,'SwiftUI_runtime':'unverified'})
if __name__=='__main__':main()
