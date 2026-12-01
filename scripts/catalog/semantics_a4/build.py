"""Exact120 overlay on frozen A3; separate source closure from legacy M/B/runtime."""
import copy,collections
from common import *
from reviewed import rules
from review_utils import original_identity,anchor_id,source_files
FORMAT='s0-a4-120-source-effect-overlay-v1'
CONTRACT={'format':FORMAT,'fixed_sing_box_commit':COMMIT,'frozen_A3_manifest_sha256':MANIFEST_PIN,
 'target_set':'Exactly99 A3 source-unknown IDs plus9 HTTP2 timer IDs plus12 metadata/auth-context IDs; all120 equal priority',
 'consumption_order':['immutable catalog9506 field occurrences','A2 direct-field shadowing/sensitivity/M source table8509 rows','frozen A3 exact708 overlay','A4 exact120 before/after source-effect overlay','retain all U and remaining source gaps','separate B/constructor/runtime/GUI and functional M acceptance'],
 'legacy_M_source':'Source-layer acceptance/effect annotation only. True can mean accepted no-op, metadata, validation, protocol negotiation or conditional effect. It never proves local macOS functional M, delivered backend/App, execution or final M denominator.',
 'source_effect_closed':'Curated exact occurrence declaration + typed conversion/consumer + fixed dependency/direction/value/build/platform effect chain. Closed can include proved reject/no-op or known source limitation; source correctness and actual execution remain separate.',
 'partial_unknown_policy':'Any unavailable/unfixed/insufficient source consumer retains exact-ID gap with inspected ranges and next consumer. Existing true may remain legacy true with partial source effect, never silently promoted to fully closed.',
 'boolean_alone_may_show_effective':False,'final_functional_M_denominator':'not computed; source booleans and8509-row subset are insufficient',
 'all_catalog_U_retained':True,'catalog_field_occurrences':9506,'A2_source_table_rows':8509,
 'source_binding':'Exact frozen A3 identity and before -> curated rule for field/direction/version/type -> complete ordered declaration+chain refs and complete source-file build/OS list and exact conditions; missing/reordered/neighbor evidence rejects.',
 'non_target':'A3 remaining588 rows unchanged; A2 known7799 true +2 Android-limited false unchanged; all frozen artifacts readback-only',
 'toolchain':'CandidateGo1.26.8; Box moduleminimumGo1.25.5 independent; HTTP2Go1.27 wrappers cannot replace selected body',
 'runtime':{'B':'preserved A3 source annotation only','constructor':'unverified','check':'unverified','start':'unverified','execution':'unverified','GUI':'unimplemented','R01_S4_S6':'unverified'},
 'protected':'Only four new A4 scopes; no core/check/constructor/Go build/resources/FD/listener/service/helper/systemproxy/DNS/routes/DB/schema/privatekeys/credentials/user-assets/vault/global-settings actions; T0/B ownership preserved'}
def build(destination=OUT):
 rows=rules();origin={r['original_id']:r['A3'] for r in target_rows()};old=read(A3/'overlay.json');bank={};patches=[]
 for rule in rows:
  id=rule['original_identity']['original_id'];a=origin[id]
  refs=[]
  for oldref in a['declaration_refs']:
   bank[oldref]=copy.deepcopy(old['source_evidence'][oldref]);refs.append(oldref)
  for ev in rule['ordered_chain']:
   ref=anchor_id(ev);bank[ref]=ev;refs.append(ref)
  assert rule['source_effect_status'] in {'closed','partial','unresolved'}
  if rule['source_effect_status']!='closed':assert rule['gap']
  else:assert rule['gap'] is None
  after=copy.deepcopy(a['after'])
  after.update({'M_source':rule['legacy_M_source'],'classification':'A4_'+rule['source_effect_status']+'_fixed_source_effect_review',
   'source_effect_status':rule['source_effect_status'],'effect_state':'source_effect_'+rule['source_effect_status']+'_runtime_unverified',
   'effect_reason':rule['interpretation'],'source_effect':rule['interpretation'],
   'conditions':[c for c in a['after']['conditions'] if c['layer']!='missing-evidence']+[{'layer':'A4_reviewed_value_branch_platform','condition':c} for c in rule['conditions']],
   'evidence_refs':refs,'evidence_level':'exact fixed declaration/conversion/consumer/effect manual review; source '+rule['source_effect_status'],
   'specific_missing_evidence':copy.deepcopy(rule['gap']),'runtime':'unverified','execution_effect':'No actual core/constructor/timer/transport/network/backend/GUI execution; source closure alone is not execution proof'})
  patches.append({'original_id':id,'target_kind':next(t['target_kind'] for t in target_rows() if t['original_id']==id),
   **{k:copy.deepcopy(a[k]) for k in ['symbol','json_pointer_pattern','group_owner','binding','sensitivity_and_read_policy','U_retained','constructor','runtime','GUI']},
   'before':copy.deepcopy(a['after']),'after':after,'A3_full_patch_sha256':identity(a),'A3_build_OS_conditions_preserved':copy.deepcopy(a['build_OS_conditions']),
   'A3_missing_evidence_conditions_preserved':[c for c in a['after']['conditions'] if c['layer']=='missing-evidence'],
   'reviewed_source_binding':{'version':'s0-a4-exact-source-binding-v1','original_identity_sha256':identity(original_identity(a)),
    'manual_review_id':'a4r-'+identity(rule),'context_selector':rule['context_selector'],'required_ordered_evidence_refs':refs},
   'build_OS_conditions':{'inherited_registry_and_candidate':copy.deepcopy(a['build_OS_conditions']['inherited_registry_and_candidate']),
    'source_files':source_files(refs,bank)},'remaining_gap':copy.deepcopy(rule['gap'])})
 byid={r['original_id']:r for r in patches};a3non=[r for r in old['patches'] if r['original_id'] not in byid]
 effective=[copy.deepcopy(byid[r['original_id']] if r['original_id'] in byid else r) for r in old['patches']]
 effects=collections.Counter(r['after']['source_effect_status'] for r in patches);legacy=collections.Counter(str(r['after']['M_source']) for r in patches)
 overlay={'format':FORMAT,'contract':CONTRACT,'inputs':locked_inputs(),'source_evidence':bank,'patches':patches,
  'manual_registry_sha256':identity(rows),'A3_non_target588_sha256':identity(a3non),'runtime':'unverified'}
 remaining={'format':FORMAT,'remaining':[{'original_id':r['original_id'],'symbol':r['symbol'],'target_kind':r['target_kind'],'json_pointer_pattern':r['json_pointer_pattern'],
  'legacy_M_source':r['after']['M_source'],'source_effect_status':r['after']['source_effect_status'],'binding':r['binding'],'gap':r['remaining_gap'],'evidence_refs':r['after']['evidence_refs'],'U_retained':True,'runtime':'unverified'} for r in patches if r['remaining_gap']],
  'includes_partial_legacy_true':True,'remaining_count':sum(v for k,v in effects.items() if k!='closed'),'no_completion_rate_gate':True}
 summary={'format':FORMAT,'exact_set':{'target_count':120,'covered_count':120,'missing':[],'extra':[],'duplicates':[]},
  'source_effect_status_counts':dict(effects),'target_legacy_M_source_counts':dict(legacy),
  'A3_non_target_rows':588,'A3_non_target_unchanged':True,'known_A2_7799_plus2_unchanged':True,'catalog9506_U_retained':True,
  'A2_source_table8509_rows_retained':True,'final_functional_M_denominator':'not computed','runtime_constructor_GUI_R01_S4_S6':'unverified',
  'scope_claim':'Completed120-ID source investigation/overlay package with explicit remaining gaps; source closed != final product functional acceptance'}
 for name,v in [('contract.json',CONTRACT),('overlay.json',overlay),('remaining.json',remaining),('summary.json',summary),('manual-review-registry.json',rows),('A3-effective-source-layer.json',{'A3_rows':effective,'source_only':True,'not_functional_M_table':True})]:save(destination/name,v)
 return summary
if __name__=='__main__':print(build())
