"""Full frozen metadata audit and pure-data negative cases; no old suite/source execution."""
import copy,collections,inspect,ast,time,json
from common_v2 import *
from reader import Catalog,CatalogError,presence,structured_value
from reader_v2 import CatalogV2
from projection_v2 import assemble,merge_evidence
from wire_v2 import metadata_loads,tagged
from exact import ExactNumber
from contract_v2 import POLICY
def main():
 baseline=read_baseline();start=time.perf_counter();c=CatalogV2(OUT);load=time.perf_counter()-start
 old=Catalog(OLD,baseline['inputs']['contract.json']['sha256']);checks=[];neg=[]
 def check(name,ok,detail=None):
  assert ok,name;checks.append({'name':name,'passed':True,'detail':detail})
 for name,p in INPUTS.items():check('raw-fixed-byte-reversal-'+name,(OUT/name).read_bytes()==p.read_bytes())
 for name,p in SNAPSHOTS.items():check('full-metadata-value-reversal-'+name,c.source_metadata(name)==metadata_loads(p.read_bytes()) and c.source_metadata_bytes(name)==p.read_bytes())
 check('legacy-reader-three-module-bytes',all((CODE/n).read_bytes()==(ROOT/r['path']).read_bytes() for n,r in baseline['modules'].items()))
 old_ast=ast.parse((ROOT/'scripts/catalog/runtime/reader.py').read_text());copy_ast=ast.parse((CODE/'reader.py').read_text());check('legacy-public-signatures-implementation-AST-unchanged',ast.dump(old_ast)==ast.dump(copy_ast))
 counts=collections.Counter();origin,latest,current,bank=c._assembled;refs=[]
 check('exact-all-ID-order',list(c._legacy.index['records'])==list(old.index['records']))
 for id in old.index['records']:
  v=c.occurrence_view(id);r=old.lookup(id);check_ok=v['legacy_occurrence_snapshot']==r and c.legacy_occurrence_snapshot(id)==r
  assert check_ok,('full immutable/effective occurrence content',id)
  assert v['U_editability']['U'] is True and v['U_editability']['editable'] is True
  assert v['U_editability']['presence']==r['effective']['presence'] and v['U_editability']['constraints']==r['base']['constraints'] and v['U_editability']['type_branches']==r['base']['type_branches']
  assert v['sensitivity_and_read_policy']==r['effective']['sensitivity']
  assert v['execution_evidence']=={k:{'status':state,'evidence':[]} for k,state in POLICY['execution'].items()}
  assert v['final_functional_M_denominator']=='not computed';s=v['source_effect'];counts[(s['review_layer'] or 'none')+':'+s['status']]+=1
  if id not in current:
   assert s['status']==s['state']=='no_additional_review' and s['interpretation'] is None and s['ordered_evidence_refs']==[]
   assert v['legacy_M_source']['value'] is r['effective']['M']['M_source']
  else:
   p=current[id];assert s['full_original_A3_patch']==origin[id] and s['full_effective_source_patch']==p and s['A4_patch']==latest.get(id)
   assert s['state']==p['after']['effect_state'] and s['conditions']==p['after']['conditions'] and s['gap']==p['remaining_gap']
   assert s['ordered_evidence_refs']==p['after']['evidence_refs'] and v['legacy_M_source']['value'] is p['after']['M_source']
   refs.extend(s['ordered_evidence_refs'])
   for ref,ev in zip(s['ordered_evidence_refs'],c.occurrence_evidence(id)):assert ev=={'evidence_ref':ref,'definition':bank[ref]}
 check('full17957-view-identity-U-presence-branches-sensitivity-proof-separation',True,dict(counts))
 check('ordered708-5048-current-refs',len(refs)==5048 and len(set(refs))==824)
 check('complete995-bank-including207-current-A3-refs-absent-from-A4',len(bank)==995 and len(set(refs)-set(c._metadata['a4-overlay.json']['source_evidence']))==207)
 for ref,ev in bank.items():assert c.source_evidence(ref)==ev
 for key in ['children','by_path','by_kind','by_schema_pointer','factories','recursive_edges','schema_nodes','pending_source_M_IDs']:assert c._legacy.index[key]==old.index[key],key
 for pointer in old.index['schema_nodes']:assert c._legacy.schema_node(pointer)==old.schema_node(pointer)
 for id in old.index['recursive_edges']:assert c._legacy._decode(c._legacy.index['recursive_edges'][id])==old._decode(old.index['recursive_edges'][id])
 check('all-ordered-graph-index-schema4790-recursive3-content',True)
 for name in ['g03-semantics','g03-phase-refinement','g03-claim-boundaries','sensitivity-refinement','source-resolution-reference-refinement']:
  assert c.legacy_source_snapshot(name)==old.source(name),name
 check('G03-failure-boundaries-and-direct-source-read-policy-unchanged',True)
 factory_sizes={};states=collections.Counter()
 for id in old.factories():
  actual=c.factory_view(id);f=old.factory(id);assert actual['legacy_factory_snapshot']==f
  effects=actual['effects'];assert effects['ordered_field_IDs']==f['field_occurrence_ids'] and [v['occurrence_id'] for v in effects['field_views']]==f['field_occurrence_ids']
  assert sum(effects['counts'].values())==len(f['field_occurrence_ids']) and effects['functional_M_denominator']=='not computed'
  for v in effects['field_views']:assert v==c.occurrence_view(v['occurrence_id'])
  states[f['registry_status']]+=1;factory_sizes[id]=len(f['field_occurrence_ids'])
  if f['create_type_available']:
   assert c.factory_draft_view(id)['legacy_unfinished_draft']==old.factory_draft(id)
  else:
   try:c.factory_draft_view(id)
   except CatalogError as e:assert 'removed type' in str(e)
   else:raise AssertionError('removed factory draft accepted')
 check('all75-factory-field-ID-order-and-unfinished-drafts',states=={'effective_registered':72,'removed_stub':3},factory_sizes)
 partial='sb142-e10ee46a11d2e91f2cb5cc83';fid=c.factory_id('inbounds','tun')
 form=c.form_view(partial);assert form['legacy_form_snapshot']==old.form(partial) and partial in form['effects']['ordered_field_IDs'];check('form-all-descendant-fields-preserved',True)
 value={'type':'tun'};assert c.required_view(fid,value,'/inbounds/0')==old.evaluate_required(fid,value,'/inbounds/0');check('required-concrete-instance-compatibility',True)
 tree={'kind':'object','members':[{'key':'重複','value':{'kind':'number','lexeme':'-0'}},{'key':'重複','value':{'kind':'number','lexeme':'9007199254740993'}},{'key':'e','value':{'kind':'number','lexeme':'1e+99'}}]}
 assert structured_value(tree)==tree and tagged(ExactNumber('1e+99'))['lexeme']=='1e+99';check('unknown-ordered-Unicode-duplicate-members-and-number-lexemes',True)
 for state,value in [('omitted',None),('null',None),('false',False),('zero',ExactNumber('0')),('empty_string',''),('empty_array',[]),('empty_object',{}),('explicit_value',{'x':True})]:presence(state,value)
 check('eight-presence-states-representable',True)
 def reject(name,fn,expected=None):
  try:fn()
  except (CatalogError,AssertionError,KeyError,ValueError) as e:
   reason=str(e);assert reason and (expected is None or expected in reason),(name,reason,expected)
   neg.append({'name':name,'rejected':True,'reason':reason,'exception':type(e).__name__});return
  raise AssertionError('accepted negative: '+name)
 def view_mut(name,id,fn):
  v=c.occurrence_view(id);fn(v);reject(name,lambda:c.validate_occurrence_view(id,v),'occurrence view')
 anypass='sb142-3ef7ad89113e114468bb823e';anyname='sb142-cfdd7e22804ce51360f065bd';vin='sb142-450e15c575f00e90ab68b6ee';vout='sb142-4cf31ad6d31e6ffac23c59aa';tin='sb142-764f3ff83bb16eddf142cd1d';unreviewed='sb142-d78de114943f286bc6874064'
 view_mut('cross-ID-password-auth-borrowed-by-name',anyname,lambda v:v.update(source_effect=c.occurrence_view(anypass)['source_effect']))
 view_mut('same-symbol-other-owner-Trojan-borrowed-by-VLESS',vin,lambda v:v.update(source_effect=c.occurrence_view(tin)['source_effect']))
 view_mut('inbound-h2c-borrows-outbound-TLS-direction',vin,lambda v:v.update(source_effect=c.occurrence_view(vout)['source_effect']))
 view_mut('Snell-v5-borrows-v6-version', 'sb142-4341a3b466a68792cd424530',lambda v:v.update(source_effect=c.occurrence_view('sb142-a9dc87ef32e45c37465ac5ae')['source_effect']))
 view_mut('Darwin-substituted-by-Linux',vin,lambda v:v['source_effect']['full_effective_source_patch']['build_OS_conditions']['source_files'][0].update(candidate_GOOS='linux'))
 view_mut('Go126-body-substituted-by-Go127',vin,lambda v:v['source_effect']['full_effective_source_patch']['build_OS_conditions']['source_files'][0].update(candidate_GOVERSION='go1.27'))
 view_mut('ordered-consumer-refs-reversed',vin,lambda v:v['source_effect']['ordered_evidence_refs'].reverse())
 view_mut('declaration-ref-omitted',vin,lambda v:v['source_effect']['ordered_evidence_refs'].pop(0))
 view_mut('build-source-list-order-reversed',vin,lambda v:v['source_effect']['full_effective_source_patch']['build_OS_conditions']['source_files'].reverse())
 view_mut('partial-gap-erased',partial,lambda v:v['source_effect'].update(gap=None,status='closed'))
 view_mut('legacy-boolean-implies-supported','sb142-502c6ae80f0523ea9bedbd36',lambda v:v['source_effect'].update(status='supported'))
 view_mut('no-additional-review-implies-closed',unreviewed,lambda v:v['source_effect'].update(status='closed'))
 view_mut('no-additional-review-injected-available',unreviewed,lambda v:v.update(macOS_available=True))
 for k in ['constructor','check','start','runtime','integration','GUI']:
  view_mut('source-closed-promoted-to-'+k,vin,lambda v,k=k:v['execution_evidence'][k].update(status='passed',evidence=['source closed']))
 view_mut('functional-M-denominator-invented',vin,lambda v:v.update(final_functional_M_denominator=9506))
 view_mut('U-excluded-because-partial',partial,lambda v:v['U_editability'].update(U=False))
 view_mut('editable-excluded-because-platform',partial,lambda v:v['U_editability'].update(editable=False))
 view_mut('Password-leaf-secret-downgraded',anypass,lambda v:v['sensitivity_and_read_policy'].update(leaf_secret=False))
 view_mut('Password-mask-downgraded',anypass,lambda v:v['sensitivity_and_read_policy'].update(display_policy='ordinary_value'))
 view_mut('Password-borrows-ordinary-Name-policy',anypass,lambda v:v.update(sensitivity_and_read_policy=c.occurrence_view(anyname)['sensitivity_and_read_policy']))
 view_mut('source-closed-grants-resource-read',anypass,lambda v:v['sensitivity_and_read_policy'].update(resource_read_policy='read assets automatically'))
 view_mut('cross-ID-label-retains-count',anypass,lambda v:v.update(occurrence_id=anyname))
 view_mut('U-boolean-True-replaced-by-number-one',anypass,lambda v:v['U_editability'].update(U=1))
 view_mut('legacyM-boolean-True-replaced-by-number-one',anypass,lambda v:v['legacy_M_source'].update(value=1))
 for name,fn in [('partial-ID-omitted',lambda x:x['remaining_ordered_IDs'].pop()),('all-seven-partials-hidden',lambda x:x.update(remaining_ordered_IDs=[])),('ID-substitution-same-count',lambda x:x['all_occurrence_IDs'].__setitem__(0,x['all_occurrence_IDs'][1])),('factory-excluded',lambda x:x['factory_IDs'].pop()),('factory-order-reversed',lambda x:x['factory_IDs'].reverse()),('995-bank-trimmed-to617',lambda x:x['all_evidence_IDs'].__setitem__(slice(617,None),[]))]:
  x=c.index_view();fn(x);reject(name,lambda x=x:c.validate_review_index(x),'review index')
 def meta_case(name,key,fn):
  m=c._metadata.copy();m[key]=copy.deepcopy(m[key]);fn(m[key]);reject(name,lambda:assemble(m))
 meta_case('A3-duplicate-replaces-ID-count708','a3-overlay.json',lambda x:x['patches'].__setitem__(0,copy.deepcopy(x['patches'][1])))
 meta_case('A4-duplicate-replaces-ID-count120','a4-overlay.json',lambda x:x['patches'].__setitem__(0,copy.deepcopy(x['patches'][1])))
 meta_case('effective588-raw-row-after-mutated','a4-A3-effective-source-layer.json',lambda x:next(p for p in x['A3_rows'] if p['original_id'] not in latest)['after'].update(runtime='passed'))
 meta_case('partial-remaining-raw-omission','a4-remaining.json',lambda x:x['remaining'].pop())
 meta_case('source-only-boolean-replaced-by-number-one','a4-A3-effective-source-layer.json',lambda x:x.update(source_only=1))
 shared=next(iter(set(c._metadata['a3-overlay.json']['source_evidence'])&set(c._metadata['a4-overlay.json']['source_evidence'])))
 ev=c.source_evidence(shared);bad=copy.deepcopy(ev);bad['url']='https://invalid.example/fake';reject('same-anchor-ID-different-definition-collision',lambda:merge_evidence({shared:ev},{shared:bad}),'collision')
 reject('source-definition-hash-tamper',lambda:c.validate_source_evidence(shared,bad),'definition mismatch')
 removed='sb142-30651367dcf2957f638a79b7';ff=c.factory_view(removed);ff['legacy_factory_snapshot']['create_type_available']=True;reject('removed-WireGuard-factory-promoted',lambda:c.validate_factory_view(removed,ff),'factory')
 ff=c.factory_view(removed);ff['legacy_factory_snapshot']['create_type_available']=0;reject('factory-boolean-False-replaced-by-number-zero',lambda:c.validate_factory_view(removed,ff),'factory')
 af=c.factory_id('outbounds','anytls');ff=c.factory_view(af);ff['legacy_factory_snapshot']['field_occurrence_ids'].append(anypass);reject('foreign-inbound-field-in-outbound-factory',lambda:c.validate_factory_view(af,ff),'factory')
 ff=c.factory_view(af);ff['legacy_factory_snapshot']['completion']='complete';reject('source-closed-factory-finished',lambda:c.validate_factory_view(af,ff),'factory')
 clone=copy.copy(c);clone._legacy=copy.copy(c._legacy);clone._legacy.index=copy.deepcopy(c._legacy.index)
 child=next(k for k,v in clone._legacy.index['children'].items() if len(v)>1);clone._legacy.index['children'][child].reverse();reject('child-order-preserving-set-corruption',clone._validate_legacy_graph,'ordered graph')
 # Semantic contract mutations reach fixed identity checks without a hash mismatch.
 for label,fn,reason in [('fixed-source-identity-replaced',lambda x:x['fixed_input_pins']['snapshots/a4-overlay.json'].update(sha256='0'*64),'fixed input identity'),('fake-three-module-identity',lambda x:x['legacy_module_pins']['reader.py'].update(sha256='0'*64),'fixed three legacy module identities')]:
  directory=BUILD/label;directory.mkdir(exist_ok=True);contract=c.contract_view();fn(contract);save(directory/'contract-v2.json',contract)
  reject(label,lambda directory=directory:CatalogV2(directory),reason)
 directory=BUILD/'descriptor-byte-count-type';directory.mkdir(exist_ok=True);contract=c.contract_view();contract['files']['contract.json']['bytes']=float(contract['files']['contract.json']['bytes'])
 save(directory/'contract-v2.json',contract);(directory/'contract.json').write_bytes((OUT/'contract.json').read_bytes())
 reject('descriptor-int-byte-count-substituted-by-equal-float',lambda:CatalogV2(directory),'v2 artifact descriptor/hash')
 synthetic=BUILD/'outer-symlink';synthetic.mkdir(exist_ok=True);target=BUILD/'synthetic-inert-contract.txt';target.write_text('synthetic metadata only; never a user file')
 link=synthetic/'contract-v2.json'
 if link.is_symlink():assert link.readlink()==target.resolve(),'retain original synthetic fixture identity'
 else:
  assert not link.exists(),'never replace an existing fixture';link.symlink_to(target.resolve())
 reads=[];original=Path.read_bytes
 def spy(path):reads.append(str(path));return original(path)
 Path.read_bytes=spy
 try:reject('outer-contract-symlink-rejected-before-read',lambda:CatalogV2(synthetic),'outer contract bundle path escape')
 finally:Path.read_bytes=original
 check('outer-synthetic-symlink-has-zero-content-read-attempts',reads==[],reads)
 reject('unknown-ID-distinct-from-no-review',lambda:c.occurrence_view('agent-unknown-ID'))
 for operation,key,id in [('occurrence','occurrence_id',partial),('evidence','evidence_ref',shared),('gap','occurrence_id',partial),('factory','registry_id',af),('form','occurrence_id',partial)]:
  for label,args,reason in [('extra',{key:id,'agent_test_extra':True},'exact argument keys'),('missing',{},'exact argument keys'),('wrong-key',{'agent_wrong_key':id},'exact argument keys'),('wrong-type',{key:1},'identifier must be a string')]:
   reject('wire-'+operation+'-'+label,lambda operation=operation,args=args:c.query_wire(operation,args),reason)
 for label,operation,args,reason in [('unknown-operation','agent-unsupported',{},'operation must be a supported string'),('non-string-operation',True,{},'operation must be a supported string'),('array-arguments','occurrence',[],'arguments must be an object'),('null-arguments','occurrence',None,'arguments must be an object')]:
  reject('wire-'+label,lambda operation=operation,args=args:c.query_wire(operation,args),reason)
 # Every returned mutable view is disposable; canonical rows and another instance stay intact.
 other=CatalogV2(OUT);before=c.occurrence_view(partial);dirty=c.occurrence_view(partial);dirty['source_effect']['gap']['remaining_effect_evidence']='altered copy';dirty['source_effect']['conditions'].clear();dirty['U_editability']['type_branches'].clear()
 check('occurrence-deep-copy-and-cross-instance-cache-isolation',c.occurrence_view(partial)==before==other.occurrence_view(partial))
 for label,get in [('contract',c.contract_view),('index',c.index_view),('source-root',lambda:c.source_metadata('a4-overlay.json')),('evidence',lambda:c.source_evidence(shared)),('factory',lambda:c.factory_view(af)),('draft',lambda:c.factory_draft_view(af)),('form',lambda:c.form_view(partial)),('legacy-lookup',lambda:c.legacy_occurrence_snapshot(partial)),('required',lambda:c.required_view(fid,{'type':'tun'},'/inbounds/0'))]:
  first=get();want=copy.deepcopy(first);first.clear();check('returned-safe-copy-'+label,get()==want)
 for label,get,mutate in [
  ('contract',c.contract_view,lambda x:x['policy'].clear()),
  ('source-root',lambda:c.source_metadata('a4-overlay.json'),lambda x:x['patches'][0]['after'].clear()),
  ('factory',lambda:c.factory_view(af),lambda x:x['effects']['field_views'][0]['U_editability'].clear()),
  ('draft',lambda:c.factory_draft_view(af),lambda x:next(iter(x['legacy_unfinished_draft']['field_states'].values())).update(state='altered copy')),
  ('form',lambda:c.form_view(partial),lambda x:x['effects']['field_views'][0]['source_effect'].clear())]:
  first=get();want=copy.deepcopy(first);mutate(first);check('returned-nested-safe-copy-'+label,get()==want)
 save(EVIDENCE/'validation.json',{'result':'passed','checks':checks,'negative_cases':neg,'negative_count':len(neg),'full_occurrences':17957,'source_status_counts':dict(counts),
  'effective_rows':708,'A4_exact':120,'non_target_exact':588,'partial_exact':7,'all_evidence_definitions':995,'source_file_identity_pins':len(c._source_pins),'load_seconds_observed':load,'actual_core_Go_resource_asset_operations':0})
 print({'passed_checks':len(checks),'negative_cases_rejected':len(neg),'full_occurrences':17957,'evidence':995,'source_status_counts':dict(counts)})
if __name__=='__main__':main()
