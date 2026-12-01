"""Strict independent artifact/occurrence/ref/hash validation. No core/Go/resource execution."""
import copy,collections
from common import *
from review_utils import original_identity,anchor_id,source_files
from reviewed import rules
from build import FORMAT,CONTRACT
def frozen_readback():
 b=read(EVIDENCE/'baseline.json')
 for rel,pin in b['inputs'].items():
  d=(ROOT/rel).read_bytes();assert sha(d)==pin['sha256'] and len(d)==pin['bytes'],rel
 assert sha((ROOT/'docs/evidence/v3-s0-a3/manifest.json').read_bytes())==MANIFEST_PIN
 return b
def validate(o):
 from seal_review_inputs import verify_pins
 verify_pins()
 b=frozen_readback();assert o['format']==FORMAT and o['contract']==CONTRACT and o['inputs']==b['inputs']
 assert set(o)=={'format','contract','inputs','source_evidence','patches','manual_registry_sha256','A3_non_target588_sha256','runtime'}
 assert o['runtime']=='unverified'
 expected=rules();er={r['original_identity']['original_id']:r for r in expected};origin={r['original_id']:r['A3'] for r in target_rows()}
 assert o['manual_registry_sha256']==identity(expected)
 ids=[r['original_id'] for r in o['patches']];assert len(ids)==len(set(ids))==120 and set(ids)==set(er)==set(origin)
 old=read(A3/'overlay.json');needed=set();anchors=0
 for p in o['patches']:
  id=p['original_id'];a=origin[id];r=er[id]
  assert set(p)=={'original_id','target_kind','symbol','json_pointer_pattern','group_owner','binding','sensitivity_and_read_policy','U_retained','constructor','runtime','GUI','before','after','A3_full_patch_sha256','A3_build_OS_conditions_preserved','A3_missing_evidence_conditions_preserved','reviewed_source_binding','build_OS_conditions','remaining_gap'}
  assert p['target_kind']==next(t['target_kind'] for t in target_rows() if t['original_id']==id)
  for key in ['symbol','json_pointer_pattern','group_owner','binding','sensitivity_and_read_policy','U_retained','constructor','runtime','GUI']:
   assert p[key]==a[key],(id,key)
  assert p['U_retained'] is True and p['constructor']==p['runtime']=='unverified' and p['GUI']=='unimplemented'
  assert p['before']==a['after'] and p['A3_full_patch_sha256']==identity(a)
  assert p['A3_build_OS_conditions_preserved']==a['build_OS_conditions']
  assert r['original_identity']==original_identity(a) and r['original_identity_sha256']==identity(original_identity(a))
  decl=a['declaration_refs'];refs=decl+[anchor_id(ev) for ev in r['ordered_chain']]
  rb=p['reviewed_source_binding'];assert rb=={'version':'s0-a4-exact-source-binding-v1','original_identity_sha256':identity(original_identity(a)),
   'manual_review_id':'a4r-'+identity(r),'context_selector':r['context_selector'],'required_ordered_evidence_refs':refs},(id,'review binding')
  for ref in decl:assert o['source_evidence'][ref]==old['source_evidence'][ref]
  for ev in r['ordered_chain']:assert o['source_evidence'][anchor_id(ev)]==ev
  needed.update(refs);after=p['after']
  assert after['evidence_refs']==refs and after['M_source'] is r['legacy_M_source']
  assert after['source_effect_status']==r['source_effect_status'] and after['specific_missing_evidence']==p['remaining_gap']==r['gap']
  assert after['effect_state']=='source_effect_'+r['source_effect_status']+'_runtime_unverified'
  assert after['effect_reason']==after['source_effect']==r['interpretation']
  conditions=[c for c in a['after']['conditions'] if c['layer']!='missing-evidence']+[{'layer':'A4_reviewed_value_branch_platform','condition':c} for c in r['conditions']]
  assert after['conditions']==conditions
  expected_after=copy.deepcopy(a['after'])
  expected_after.update({'M_source':r['legacy_M_source'],'classification':'A4_'+r['source_effect_status']+'_fixed_source_effect_review',
   'source_effect_status':r['source_effect_status'],'effect_state':'source_effect_'+r['source_effect_status']+'_runtime_unverified',
   'effect_reason':r['interpretation'],'source_effect':r['interpretation'],'conditions':conditions,'evidence_refs':refs,
   'evidence_level':'exact fixed declaration/conversion/consumer/effect manual review; source '+r['source_effect_status'],
   'specific_missing_evidence':copy.deepcopy(r['gap']),'runtime':'unverified',
   'execution_effect':'No actual core/constructor/timer/transport/network/backend/GUI execution; source closure alone is not execution proof'})
  assert after==expected_after,(id,'exact inherited and A4 decision fields/keys')
  assert p['A3_missing_evidence_conditions_preserved']==[c for c in a['after']['conditions'] if c['layer']=='missing-evidence']
  assert p['build_OS_conditions']=={'inherited_registry_and_candidate':a['build_OS_conditions']['inherited_registry_and_candidate'],'source_files':source_files(refs,o['source_evidence'])},(id,'complete build list')
  assert after['runtime']=='unverified' and 'No actual' in after['execution_effect']
  if r['source_effect_status']!='closed':
   assert r['gap'] and all(k in r['gap'] for k in ['remaining_effect_evidence','inspected_source_range','next_production_consumer'])
   if a['after']['M_source'] is None:assert after['M_source'] is None,'Unknown partial cannot promote'
  else:assert not r['gap']
 assert set(o['source_evidence'])==needed,'Exact evidence bank coverage'
 lock=locks();trees={}
 for ref,ev in o['source_evidence'].items():
  assert production(ev['path']);repo=ev['repository'];assert ev['commit']==lock[repo]['commit']
  if repo not in trees:trees[repo]={x['path']:x['sha'] for x in read(tree_path(repo))['tree'] if x['type']=='blob'}
  p=ROOT/ev['local_path'];assert p==source_path(repo,ev['path']) and not p.is_symlink()
  d=p.read_bytes();assert sha(d)==ev['sha256'] and blob(d)==ev['git_blob_sha1']==trees[repo][ev['path']]
  ls=d.decode().splitlines();assert 1<=ev['line_start']<=ev['line_end']<=len(ls)
  assert ev['excerpt']=='\n'.join(ls[ev['line_start']-1:ev['line_end']])
  anchors+=1
 non=[p for p in old['patches'] if p['original_id'] not in set(ids)];assert len(non)==588 and o['A3_non_target588_sha256']==identity(non)
 return {'exact_IDs':120,'source_anchors_verified':anchors,'non_target_rows_unchanged':588,'input_hash_readbacks':15,'actual_core_Go_resources_operations':0}
PACKAGE_NAMES=['contract.json','overlay.json','remaining.json','summary.json','manual-review-registry.json','A3-effective-source-layer.json']
def load_package(directory=OUT):return {name:read(directory/name) for name in PACKAGE_NAMES}
def validate_package(package):
 """Validate actual sidecars, including all588 actual non-target output rows."""
 assert set(package)==set(PACKAGE_NAMES),'Exact six-artifact package'
 o=package['overlay.json'];result=validate(o);patches=o['patches'];byid={p['original_id']:p for p in patches}
 assert package['contract.json']==CONTRACT,'Exact contract sidecar'
 assert package['manual-review-registry.json']==rules(),'Actual registry equals sealed reviewed code'
 old=read(A3/'overlay.json');expected_rows=[copy.deepcopy(byid.get(p['original_id'],p)) for p in old['patches']]
 assert len(expected_rows)==708
 assert package['A3-effective-source-layer.json']=={'A3_rows':expected_rows,'source_only':True,'not_functional_M_table':True},'Actual708 merged rows including588 non-target and source-only flags'
 effects=collections.Counter(p['after']['source_effect_status'] for p in patches)
 legacy=collections.Counter(str(p['after']['M_source']) for p in patches)
 expected_remaining={'format':FORMAT,'remaining':[{'original_id':p['original_id'],'symbol':p['symbol'],'target_kind':p['target_kind'],'json_pointer_pattern':p['json_pointer_pattern'],
  'legacy_M_source':p['after']['M_source'],'source_effect_status':p['after']['source_effect_status'],'binding':p['binding'],'gap':p['remaining_gap'],'evidence_refs':p['after']['evidence_refs'],'U_retained':True,'runtime':'unverified'} for p in patches if p['remaining_gap']],
  'includes_partial_legacy_true':True,'remaining_count':sum(v for k,v in effects.items() if k!='closed'),'no_completion_rate_gate':True}
 assert package['remaining.json']==expected_remaining,'Actual remaining IDs/gaps/count and policy'
 expected_summary={'format':FORMAT,'exact_set':{'target_count':120,'covered_count':120,'missing':[],'extra':[],'duplicates':[]},
  'source_effect_status_counts':dict(effects),'target_legacy_M_source_counts':dict(legacy),
  'A3_non_target_rows':588,'A3_non_target_unchanged':True,'known_A2_7799_plus2_unchanged':True,'catalog9506_U_retained':True,
  'A2_source_table8509_rows_retained':True,'final_functional_M_denominator':'not computed','runtime_constructor_GUI_R01_S4_S6':'unverified',
  'scope_claim':'Completed120-ID source investigation/overlay package with explicit remaining gaps; source closed != final product functional acceptance'}
 assert package['summary.json']==expected_summary,'Actual summary counts/full contract'
 return {**result,'package_artifacts_validated':6,'actual_effective_rows_validated':708,'actual_remaining_count':expected_remaining['remaining_count']}
def main():
 result=validate_package(load_package());save(EVIDENCE/'overlay-validation.json',{'result':'passed',**result});print(result)
if __name__=='__main__':main()
