"""Independent versioned overlay; accepted A2/S2/catalog bytes never changed."""
import collections
import copy
import json
import re
from pathlib import Path
from common import ROOT,BASE,A2,OUT,EVIDENCE,BUILD,COMMIT,read,save,sha,locked_inputs,evidence
from reviewed import rules
from review_binding import binding as review_binding, source_files, matches, identity

FORMAT='s0-a3-708-overlay-v1'
CONTRACT={
 'format':FORMAT,'fixed_commit':COMMIT,'base_sha256':'021316bd049f2a961f608127817c700ecc0f51c0e2c7355c09267c8e2b22c603',
 'pending_ledger_sha256':'58a5242e3d3fa05a01ed9f670d79506e9bd806046088d4e4baecf6fac020210e',
 'coverage':{'exact_pending_ids':708,'original_groups':61,'independent_symbols':171,'original_occurrences':8509},
 'consumption_order':['immutable catalog','A2 direct-field shadowing correction-1','A2 per-ID source M','A2 sensitivity/read policy','S0-A3 exact 708 before/after overlay and effect_state','retain all U and unresolved effect/integration/runtime work'],
 'M_source_semantics':'Legacy source-layer annotation only: exact declaration, acceptance/conversion/consumer and reviewed source conditions. True may mean accepted no-op/fallback/metadata/remote negotiation. It is not macOS functional availability, delivered B/App support, execution proof, or the final plan M execution denominator.',
 'effect_state_required':True,'boolean_alone_may_show_effective':False,'final_M_execution_denominator':'not computed; derive only from separate approved per-value/platform/backend effects plus execution contract; never count true blindly',
 'unknown_policy':'Each unknown retained by original ID, specific source gap and next source step; no invented completion-rate gate',
 'U_policy':'All U retained, including declared/rejected legacy and foreign-OS paths; no shrinking from B/App/permissions',
 'known_policy':'7799 true conditional source and 2 Android-limited false unchanged; any future change requires exact versioned correction, never write A2',
 'runtime':{'constructor':'unverified','check':'unverified','start':'unverified','execution':'unverified','GUI':'unimplemented','R01_S4_S6':'unverified'},
 'source_discovery':'Syntax candidates (local/range/callback/whole-cast/nested/embedded) never auto-promote M; manual field/direction/platform effect chain required',
 'source_citation':'Exact fixed commit + file Git blob/SHA256 + excerpt/line readback; dependency modules/toolchain separately pinned',
 'occurrence_source_binding':'Exact accepted A2 identity -> manual rule selected by field and direction/enclosing type -> full ordered required evidence and complete source-file build/OS coverage. Any missing/reordered/neighbor-direction source must be rejected.',
 'protected':'No old artifact/API/schema/key/user assets/core/helper/proxy/DNS/routes operations; only new four S0-A3 scopes'}

def effect(rule,symbol):
 cls=rule['classification']
 if cls=='removed_legacy_rejected_when_present':return 'rejected_legacy_when_non_nil'
 if cls=='other_OS_only_enabled_server_effect':return 'unavailable_local_Darwin_Brutal_server'
 if 'noop' in cls:return 'accepted_ignored_or_fallback_source'
 if symbol=='BrutalOptions.UpMbps':return 'validation_negotiation_with_local_Darwin_send_tuning_unavailable'
 if symbol=='BrutalOptions.DownMbps':return 'remote_rate_request_conditional_on_supported_server'
 if symbol=='BrutalOptions.Enabled':return 'negotiation_conditional_with_local_Darwin_tuning_unavailable'
 if cls=='conditional_metadata_source':return 'conditional_local_metadata_effect_auth_context_unverified'
 if symbol in {'V2RayHTTPOptions.IdleTimeout','V2RayHTTPOptions.PingTimeout'}:return 'passed_to_HTTP2_component_timer_effect_unverified'
 return 'conditional_source_effect_runtime_unverified'

def build(destination=OUT):
 locked_inputs();old=read(A2/'M-refinement.json');ledger=read(A2/'M-follow-up-refined.json');sens=read(A2/'sensitivity-refinement.json');reports=read(OUT/'investigations.json')
 mr={r['id']:r for r in old['occurrences']};sr={r['id']:r for r in sens['fields']};ir={r['symbol']:r for r in reports['reports']}
 ids=[i for g in ledger['groups'] for i in g['occurrence_ids']];assert len(set(ids))==len(ids)==708
 assert set(ids)=={r['id'] for r in old['occurrences'] if r['decision']['M_source'] is None}
 review=rules();bank={};over=[];group_by_id={i:g['owner'] for g in ledger['groups'] for i in g['occurrence_ids']}
 def anchor(a):
  ident='a3e-'+sha(json.dumps(a,sort_keys=True,ensure_ascii=False).encode())[:24]
  bank[ident]=a;return ident
 for id in sorted(ids):
  before=mr[id];report=ir[before['symbol']];found=[r for r in review if before['symbol'] in r['symbols'] and matches(r['context'],before)]
  assert len(found)<=1,(id,before['symbol'],[r['context'] for r in found])
  declarations=[anchor(a) for a in report['declarations']];after=copy.deepcopy(before['decision']);old_conditions=copy.deepcopy(after['conditions'])
  if found:
   rule=found[0];refs=[anchor(a) for a in rule['chain']];after.update({'M_source':rule['M_source'],'classification':rule['classification'],
    'conditions':old_conditions+[{'layer':'reviewed_source_condition','condition':c} for c in rule['conditions']],
    'evidence_refs':declarations+refs,'evidence_level':rule['evidence_level'],'source_effect':rule['interpretation'],'effect_state':effect(rule,before['symbol']),
    'effect_reason':rule['interpretation'],'specific_missing_evidence':None,'runtime':'unverified','execution_effect':'source-layer effect annotation only; actual effect and integration unverified'})
   investigation_refs=declarations+refs;gap=None
  else:
   refs=[anchor(a) for a in report['candidate_anchors']+report['manual_context'] if 'sha256' in a]
   gap={'symbol':before['symbol'],'investigated':report['investigation_note'],'remaining_source_gap':before['symbol']+': '+report['investigation_note'],
    'next_step':'Acquire/review only the pinned production consumer/dependency specified in investigation_note; follow '+before['symbol']+' exact typed input to value/branch/Darwin effect, retaining this occurrence enclosing conditions. Keep unknown until this is shown.',
    'original_missing_evidence':before['decision']['specific_missing_evidence'],'investigation_ref':{'file':'investigations.json','symbol':before['symbol']},'source_field_ids':report['source_field_ids']}
   if report['source_gap']:
    gap.update({'field_specific_source_gap':copy.deepcopy(report['source_gap']),'next_step':report['source_gap']['next_step']})
   after.update({'M_source':None,'classification':'investigated_specific_source_effect_gap','effect_state':'source_effect_unresolved','effect_reason':gap['remaining_source_gap'],
    'specific_missing_evidence':gap,'evidence_refs':declarations+refs,'evidence_level':'exact declarations + inspected source context / typed syntax candidates; downstream effect not closed','runtime':'unverified'})
   investigation_refs=declarations+refs
  over.append({'original_id':id,'group_owner':group_by_id[id],'symbol':before['symbol'],'json_pointer_pattern':before['json_pointer_pattern'],
   'before':copy.deepcopy(before['decision']),'after':after,'U_retained':True,
   'binding':{k:copy.deepcopy(before[k]) for k in ['type_branches','branch_evidence','effective_source_field_ids','base_source_field_ids','external_source_field_ids','B_candidate_source','source_owner','source_only_disposition']},
   'sensitivity_and_read_policy':copy.deepcopy(sr[id]['sensitivity']),'declaration_refs':declarations,'investigation_evidence_refs':investigation_refs,'remaining_gap':gap,
   'reviewed_source_binding':review_binding(before,report,found[0] if found else None),
   'build_OS_conditions':{'inherited_registry_and_candidate':copy.deepcopy(before['branch_evidence']),
    'source_files':[]},'constructor':'unverified','runtime':'unverified','GUI':'unimplemented'})
  over[-1]['build_OS_conditions']['source_files']=source_files(investigation_refs,bank)
 overlay={'format':FORMAT,'contract':CONTRACT,'inputs':locked_inputs(),'source_evidence':bank,'patches':over,'known_original_counts':{'True':7799,'False':2},
  'before_unknown':708,'covered_exactly':708,'all_original_IDs_U_retained':True,'runtime':'unverified',
  'new_source_review_inputs':{'investigations.json':sha((OUT/'investigations.json').read_bytes()),'dependency-lock.json':sha((OUT/'dependency-lock.json').read_bytes()),'manual_review_registry_sha256':identity(review)}}
 counts=collections.Counter(str(r['after']['M_source']) for r in over);effects=collections.Counter(r['after']['effect_state'] for r in over)
 groups=[]
 for g in ledger['groups']:
  rows=[r for r in over if r['group_owner']==g['owner']];groups.append({'owner':g['owner'],'policy_id':g['policy_id'],'original_occurrence_ids':g['occurrence_ids'],
   'covered_ids':sorted(r['original_id'] for r in rows),'source_resolved':sum(r['after']['M_source'] is not None for r in rows),'remaining_ids':sorted(r['original_id'] for r in rows if r['after']['M_source'] is None),'U_retained':True,'runtime':'unverified'})
 summary={'format':FORMAT,'exact_set':{'original':708,'covered':708,'missing':[],'extra':[],'duplicates':[]},'groups':61,'symbols':171,
  'source_annotation_counts_delta':dict(counts),'source_annotations_resolved':708-counts['None'],'remaining_source_unknown':counts['None'],
  'effective_8509_source_annotation_counts':{'True':7799+counts['True'],'False':2+counts['False'],'None':counts['None']},'effect_state_counts':dict(effects),
  'known_7799_plus_2_unchanged':True,'all_U_retained':True,'final_M_execution_denominator':'not computed; source annotation true is insufficient',
  'scope_claim':'Complete investigation/overlay package for all 708 IDs, with explicit unresolved gaps; not complete functional M/runtime/GUI/R01/S4/S6'}
 pending={'format':FORMAT,'groups':groups,'remaining':[{'original_id':r['original_id'],'symbol':r['symbol'],'json_pointer_pattern':r['json_pointer_pattern'],'binding':r['binding'],'gap':r['remaining_gap'],'U_retained':True,'runtime':'unverified'} for r in over if r['remaining_gap']],
  'remaining_count':counts['None'],'no_unknown_ID_silently_removed':True}
 for name,value in [('contract.json',CONTRACT),('overlay.json',overlay),('M-follow-up.json',pending),('summary.json',summary)]:save(destination/name,value)
 return summary

if __name__=='__main__':print(json.dumps(build(),ensure_ascii=False,sort_keys=True))
