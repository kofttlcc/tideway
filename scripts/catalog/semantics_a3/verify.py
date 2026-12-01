"""Independent source/data gates; no core/constructor/network verification."""
import collections
import copy
import json
import re
from common import ROOT,BASE,A2,OUT,EVIDENCE,BUILD,COMMIT,SING,read,save,sha,blob,production,locked_inputs
from reviewed import rules
from review_binding import binding as review_binding, source_files, matches, identity, anchor_id
from build import effect

class Invalid(ValueError):pass
def require(condition,message):
 if not condition:raise Invalid(message)

def verify(o):
 old=read(A2/'M-refinement.json');ledger=read(A2/'M-follow-up-refined.json');sr={r['id']:r for r in read(A2/'sensitivity-refinement.json')['fields']};orig={r['id']:r for r in old['occurrences']};cat=read(BASE/'catalog.json')
 expected={i for g in ledger['groups'] for i in g['occurrence_ids']};ids=[r['original_id'] for r in o['patches']]
 require(len(ids)==len(set(ids))==708 and set(ids)==expected,'exact708 bidirectional set/duplicate failure')
 c=o['contract'];require(c['effect_state_required'] and c['boolean_alone_may_show_effective'] is False and c['final_M_execution_denominator'].startswith('not computed'),'boolean must not imply effective/final M denominator')
 require(o['inputs']==locked_inputs(),'locked input drift')
 reports={r['symbol']:r for r in read(OUT/'investigations.json')['reports']};review=rules()
 require(o['new_source_review_inputs']=={'investigations.json':sha((OUT/'investigations.json').read_bytes()),'dependency-lock.json':sha((OUT/'dependency-lock.json').read_bytes()),'manual_review_registry_sha256':identity(review)},'new manual review/source input drift')
 bank=o['source_evidence'];trees={'sing-box':read(BASE/'metadata/root-tree.json'),'sing':read(BASE/'dependency/sing-tree.json')};locks=read(OUT/'dependency-lock.json')['repositories']
 for repo in locks:
  if repo not in trees:trees[repo]=read(OUT/'metadata'/repo/'tree.json')
 tree_blobs={repo:{i['path']:i['sha'] for i in tree['tree'] if i['type']=='blob'} for repo,tree in trees.items()}
 for ref,a in bank.items():
  require(ref=='a3e-'+sha(json.dumps(a,sort_keys=True,ensure_ascii=False).encode())[:24],'evidence descriptor identity mismatch')
  require(production(a['path']),'non-production source')
  p=ROOT/a['local_path'];require(p.is_file() and not p.is_symlink(),'source path must be regular fixed file')
  d=p.read_bytes();ls=d.decode().splitlines();repo=a['repository'];commit=COMMIT if repo=='sing-box' else SING if repo=='sing' else locks[repo]['commit']
  require(a['commit']==commit,'fixed source commit mismatch')
  require(sha(d)==a['sha256'] and blob(d)==a['git_blob_sha1']==tree_blobs[repo][a['path']],'source hash/tree blob mismatch')
  require(1<=a['line_start']<=a['line_end']<=len(ls),'source line range')
  require(a['excerpt']=='\n'.join(ls[a['line_start']-1:a['line_end']]),'source excerpt readback mismatch')
  require('/blob/'+commit+'/'+a['path']+'#L'+str(a['line_start']) in a['url'],'exact commit/path/line URL')
 for p in o['patches']:
  r=orig[p['original_id']];after=p['after'];symbol=p['symbol'];cls=after['classification'];state=after['effect_state'];refs=after['evidence_refs']
  require(p['before']==r['decision'],'before must equal accepted A2 decision')
  report=reports[r['symbol']];selected=[rule for rule in review if r['symbol'] in rule['symbols'] and matches(rule['context'],r)]
  require(len(selected)<=1,'manual review selection ambiguous');rule=selected[0] if selected else None
  expected_binding=review_binding(r,report,rule)
  require(p['reviewed_source_binding']==expected_binding,'occurrence/manual source review binding mismatch')
  required_refs=expected_binding['required_ordered_evidence_refs']
  require(refs==required_refs and p['investigation_evidence_refs']==required_refs,'complete ordered occurrence evidence coverage / direction mismatch')
  require(p['declaration_refs']==[anchor_id(a) for a in report['declarations']],'complete ordered declaration coverage')
  require(p['build_OS_conditions']['source_files']==source_files(required_refs,bank),'complete ordered build/OS source coverage mismatch')
  if rule:
   require(after['M_source'] is rule['M_source'] and cls==rule['classification'] and state==effect(rule,r['symbol']),'manual source decision/effect mismatch')
   require(after['source_effect']==after['effect_reason']==rule['interpretation'] and after['evidence_level']==rule['evidence_level'],'manual source interpretation/evidence level mismatch')
   require(after['conditions']==r['decision']['conditions']+[{'layer':'reviewed_source_condition','condition':v} for v in rule['conditions']],'complete ordered source conditions mismatch')
  else:
   require(after['M_source'] is None,'unreviewed symbol cannot promote M')
  require(symbol==r['symbol'] and p['json_pointer_pattern']==r['json_pointer_pattern'],'owner/pointer identity')
  require(p['binding']=={k:r[k] for k in p['binding']},'enclosing branch/build/effective source binding changed')
  require(set(p['binding'])=={'type_branches','branch_evidence','effective_source_field_ids','base_source_field_ids','external_source_field_ids','B_candidate_source','source_owner','source_only_disposition'},'binding keys dropped')
  require(p['sensitivity_and_read_policy']==sr[r['id']]['sensitivity'],'sensitivity/read policy downgraded')
  require(p['U_retained'] is True and p['constructor']==p['runtime']=='unverified' and p['GUI']=='unimplemented','U/runtime/GUI claim drift')
  require(refs and all(ref in bank for ref in refs),'missing source evidence')
  require(p['declaration_refs'] and all(bank[x]['role']=='declaration' for x in p['declaration_refs']),'exact declaration required')
  for ref in p['declaration_refs']:
   a=bank[ref];require(any(f['symbol']==symbol and f['path']==a['path'] and f['line']==a['line_start'] for f in cat['source_fields'].values()),'wrong same-name declaration owner')
  require(p['build_OS_conditions']['inherited_registry_and_candidate']==r['branch_evidence'],'registry/build inheritance removed')
  for f in p['build_OS_conditions']['source_files']:
   a=bank[f['evidence_ref']];txt=(ROOT/a['local_path']).read_text();require(f['go_build_expressions']==re.findall(r'^//go:build (.+)$',txt,re.M),'source build condition altered')
   require(f['repository']==a['repository'] and f['path']==a['path'] and f['role']==a['role'],'source build bound to wrong evidence')
   require(f['filename_OS']==[os for os in ['darwin','linux','windows','android','ios','freebsd','openbsd','netbsd'] if re.search(r'_'+os+r'(?:_|\.go$)',a['path'])],'OS suffix incorrectly bound')
  if after['M_source'] is None:
   require(state=='source_effect_unresolved' and p['remaining_gap'] and p['remaining_gap']['symbol']==symbol and p['remaining_gap']['next_step'],'unknown gap/next step must stay explicit')
   require(report['source_gap'] and p['remaining_gap']['field_specific_source_gap']==report['source_gap'] and p['remaining_gap']['next_step']==report['source_gap']['next_step'],'field-specific source gap/next consumer required')
  else:
   require(p['remaining_gap'] is None and after['specific_missing_evidence'] is None,'resolved/unknown consistency')
   require('discovery' not in after['evidence_level'],'syntax/name alone cannot promote M')
   roles={bank[x]['role'] for x in refs};require(('typed_consumer' in roles and roles&{'source_effect','Darwin_effect','dependency_effect','runtime_effect','lifecycle_dispatch','remote_effect'}) or ('noop' in cls and 'source_effect' in roles),'typed conversion/effect missing')
   if after['M_source'] is False:
    require((symbol=='DebugOptions.OOMKiller' and cls=='removed_legacy_rejected_when_present') or (symbol.startswith('BrutalOptions.') and r['json_pointer_pattern'].startswith('/inbounds/') and cls=='other_OS_only_enabled_server_effect'),'false from B/App or neighboring OS branch forbidden')
   if 'noop' in cls:require(state=='accepted_ignored_or_fallback_source','accepted no-op must not claim functional effect')
   if symbol=='BrutalOptions.UpMbps' and r['json_pointer_pattern'].startswith('/outbounds/'):
    require(state=='validation_negotiation_with_local_Darwin_send_tuning_unavailable' and 'unavailable' in after['effect_reason'],'Brutal local up rate not available from nonfatal connect')
   if symbol=='AbstractDialerOptions.TCPMultiPath':
    text='\n'.join(bank[x]['excerpt'] for x in refs);reason=after['effect_reason']
    require(after['M_source'] is True and 'AF_MULTIPATH' in text and 'DialSlowContext' in text and 'dialer4.SetMultipathTCP(true)' in text and 'len(b) == 0' in text,'Go-only MPTCP inference omits Darwin/TFO dispatch')
    require(all(w in reason for w in ['IPv4','non-empty','IPv6']),'MPTCP IPv4/TFO/data constraints omitted')
   if symbol=='ListenOptions.TCPMultiPath':require(state=='accepted_ignored_or_fallback_source','listener cannot borrow dialer AF_MULTIPATH functionality')
   if symbol=='V2RayHTTPOptions.PingTimeout' and r['json_pointer_pattern'].startswith('/inbounds/'):
    require(state=='accepted_ignored_or_fallback_source','server cannot borrow client ping timeout')
   if symbol in {'V2RayWebsocketOptions.Headers','V2RayHTTPUpgradeOptions.Headers'} and r['json_pointer_pattern'].startswith('/inbounds/'):
    require(state=='accepted_ignored_or_fallback_source','unused server headers cannot borrow client effect')
  require(after['runtime']=='unverified','source layer cannot claim runtime pass')
 # Known records remain byte-identical under exact overlay application.
 effective=copy.deepcopy(orig)
 for p in o['patches']:effective[p['original_id']]['decision']=copy.deepcopy(p['after'])
 known=[id for id,r in orig.items() if r['decision']['M_source'] is not None]
 require(len(known)==7801 and all(effective[id]==orig[id] for id in known),'known7799+2 changed')
 require(len(effective)==8509 and all(r['U_retained'] for r in effective.values()),'all8509 U retained')
 require(set(bank)=={ref for p in o['patches'] for ref in p['reviewed_source_binding']['required_ordered_evidence_refs']},'source bank must exactly cover occurrence requirements')
 return {'result':'passed','covered_ids':708,'groups':61,'symbols':171,'source_anchors_read_back':len(bank),'known_unchanged':7801,'effective_source_counts':dict(collections.Counter(str(r['decision']['M_source']) for r in effective.values())),'runtime':'unverified'}

def main():
 result=verify(read(OUT/'overlay.json'));save(EVIDENCE/'validation.json',result);print(json.dumps(result,sort_keys=True))

if __name__=='__main__':main()
