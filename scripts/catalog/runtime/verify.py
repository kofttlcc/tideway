"""Independent frozen-source audit, GUI-contract cases and corruption mutants."""
import collections
import copy
import json
import time
from common import ROOT,OUT,EVIDENCE,BUILD,INPUTS,read,save,sha,now,verify_inputs
from exact import loads,dumps,ExactNumber
from reader import Catalog,CatalogError,presence,structured_value
from project import ROOTS

def fail_unless(condition,label):
    if not condition:raise AssertionError(label)

def expected():return {name:loads(path.read_bytes()) for name,path in INPUTS.items() if name not in {'schema','S0_manifest','A2_manifest'}}

def audit(c,source):
    base=source['base_catalog'];rows=base['entries']+base['source_omitted_occurrences'];byid={r['id']:r for r in rows}
    mr={r['id']:r for r in source['M-refinement']['occurrences']};sens={r['id']:r for r in source['sensitivity-refinement']['fields']}
    fixes={r['id']:r for r in source['source-resolution-reference-refinement']['corrections']}
    fail_unless(set(c.index['records'])==set(byid),'all original IDs')
    child=collections.defaultdict(list);paths=collections.defaultdict(list);kinds=collections.defaultdict(list)
    for id,row in byid.items():
        actual=c.lookup(id);fail_unless(actual['base']==row,'base occurrence '+id)
        effective=actual['effective'];correction=fixes.get(id)
        fail_unless(effective['editable'] is True and effective['U'] is row['U'],'U visibility '+id)
        fail_unless(effective['effective_source_fields']==(correction['effective_source_fields'] if correction else row['source_fields']),'direct-source precedence '+id)
        fail_unless(effective['effective_tag_reference_kinds']==(correction['effective_tag_reference_kinds'] if correction else row.get('tag_reference_kinds',[])),'reference precedence '+id)
        if id in mr:
            fail_unless(effective['M']==mr[id]['decision'],'M source '+id)
            fail_unless(effective['branch_evidence']==mr[id]['branch_evidence'],'branch build '+id)
            fail_unless(effective['build']==mr[id]['B_candidate_source'],'B source '+id)
        else:fail_unless(effective['M']['M_source'] is row['M'],'base M '+id)
        if id in sens:fail_unless(effective['sensitivity']==sens[id]['sensitivity'],'secret/read policy '+id)
        fail_unless(effective['status']['runtime']=='unverified' and effective['status']['GUI']=='unimplemented','proof tiers '+id)
        states=effective['presence'];fail_unless(len(set(states['states']))==8 and states['schema_required']==row.get('schema_required','unknown_source_only'),'presence/required '+id)
        fail_unless(states['schema_default']['status']==('stated' if 'default' in row['constraints'] else 'unstated'),'default fact '+id)
        if row.get('parent'):child[row['parent']].append(id)
        paths[row['json_pointer_pattern']].append(id);kinds[row['kind']].append(id)
    fail_unless(dict(child)==c.index['children'],'exact ordered graph')
    fail_unless(dict(paths)==c.index['by_path'] and dict(kinds)==c.index['by_kind'],'path/kind indexes')
    fail_unless(set(c.index['schema_nodes'])==set(base['schema_nodes']),'schema-node pointers')
    for pointer,value in base['schema_nodes'].items():fail_unless(c.schema_node(pointer)==value,'schema-node exact value '+pointer)
    for edge in base['cycles']:fail_unless(c._decode(c.index['recursive_edges'][edge['id']])==edge,'recursive edge')
    pending=sorted(id for id,row in mr.items() if row['decision']['M_source'] is None)
    fail_unless(pending==c.index['pending_source_M_IDs'],'all 708 pending M IDs')
    for reg in base['registry']:
        id=reg['id'];factory=c.factory(id);active=reg['status']=='effective_registered';at=ROOTS[reg['category']]
        fail_unless(factory['registry_evidence']==reg,'registry reversible '+id)
        fail_unless(factory['create_type_available']==active,'type menu state '+id)
        fail_unless(factory['initial_native_members']==([['type',reg['type']]] if active else []),'minimal factory: no implicit server/port/tag '+id)
        selected=[r for r in rows if any(b['at']==at and b.get('discriminators',{}).get('type')==reg['type'] for b in r['type_branches'])]
        fields=[r['id'] for r in selected if r['kind'] in {'field','source_omitted_field'}]
        fail_unless(factory['field_occurrence_ids']==fields,'factory completeness '+id)
        required=[r for r in selected if r['kind'] in {'field','source_omitted_field'} and r.get('schema_required') is True]
        fail_unless(factory['schema_required_field_ids']==[r['id'] for r in required],'all conditional required IDs '+id)
        facts=factory['schema_required_facts']
        fail_unless(len(facts)==len(required),'all required facts '+id)
        for fact,row in zip(facts,required):
            fail_unless(fact['occurrence_id']==row['id'] and fact['field_pattern']==row['json_pointer_pattern'] and
                fact['parent_pattern']==row['json_pointer_pattern'].rsplit('/',1)[0] and fact['schema_pointer']==row['schema_pointer'] and
                fact['branch_conditions']==row['type_branches'],'required fact conditions '+row['id'])
        fail_unless('unfinished' in factory['completion'],'unfinished form '+id)
    return {'all_IDs':len(byid),'schema_nodes':len(base['schema_nodes']),'registry':len(base['registry']),'pending_M':len(pending)}

def clone(c):
    new=copy.copy(c);new.nodes=list(c.nodes);new.index=copy.deepcopy(c.index);return new

def replace(c,node_id,path,replacement):
    """Append a valid topological node path; shared original fragments stay fixed."""
    if not path:
        if replacement is None:node=['z']
        elif type(replacement) is bool:node=['b',replacement]
        elif isinstance(replacement,str):node=['s',replacement]
        elif isinstance(replacement,ExactNumber):node=['n',replacement.lexeme]
        elif isinstance(replacement,list):node=['a',[replace(c,0,[],v) for v in replacement]]
        else:raise ValueError('mutant scalar')
        result=len(c.nodes);c.nodes.append(node);return result
    node=copy.deepcopy(c.nodes[node_id]);fail_unless(node[0]=='o','mutant object')
    for pair in node[1]:
        if c.nodes[pair[0]][1]==path[0]:pair[1]=replace(c,pair[1],path[1:],replacement);break
    else:raise KeyError(path[0])
    result=len(c.nodes);c.nodes.append(node);return result

def main():
    sources=verify_inputs();source=expected();checks=[];c=Catalog(OUT)
    def check(id,ok,detail=None):
        fail_unless(ok,id);checks.append({'id':id,'passed':True,'detail':detail})
    # Full metadata input reconstruction is stronger than a subset/spot sample.
    for name,value in source.items():
        actual=c.source(name);fail_unless(actual==value,'whole source semantic reversal '+name)
        data=(dumps(actual,indent=2,sort_keys=True)+'\n').encode()
        equal=sha(data)==sources[name]['sha256']
        check('whole-source-byte-reversal-'+name,equal,{'sha256':sha(data),'bytes':len(data)})
        print('source reversed '+name,flush=True)
    check('raw-schema-bytes',c.schema_bytes==INPUTS['schema'].read_bytes())
    check('all-ID-graph-registry-overlay-and-constraints-audit',bool(audit(c,source)))
    base=source['base_catalog'];rows=base['entries']+base['source_omitted_occurrences']
    declaration_count=0
    for group in ['source_fields','external_source_fields']:
        for id,declaration in base[group].items():
            fail_unless(c.source_field(id)==declaration,'source declaration lookup '+id);declaration_count+=1
    check('all-Go-and-external-declaration-lookups-reversible',True,{'declarations':declaration_count})
    for category,type in [('inbounds','mixed'),('outbounds','vmess'),('outbounds','selector'),('outbounds','tor'),('endpoints','openconnect'),('endpoints','wireguard'),('services','usbip-server'),('services','ccm'),('dns.servers','resolved')]:
        draft=c.factory_draft(c.factory_id(category,type));check('unfinished-factory-'+category+'-'+type,draft['native_members']==[['type',type]] and 'unfinished' in draft['completion'])
    for id in c.factories():
        factory=c.factory(id)
        if factory['create_type_available']:
            draft=c.factory_draft(id)
            check('factory-all-'+factory['category']+'-'+factory['type'],all(state['state']=='omitted' for field,state in draft['field_states'].items() if field not in factory['discriminator_field_ids']))
            check('factory-required-facts-retained-'+id,[f['occurrence_id'] for f in draft['schema_required_facts']]==factory['schema_required_field_ids'])
        else:
            try:c.factory_draft(id)
            except CatalogError:check('removed-factory-rejected-'+factory['category']+'-'+factory['type'],True)
            else:raise AssertionError('removed factory created')
    required_examples=[]
    def required_case(name,fid,value,pointer,selected,field,missing=None,pending=None):
        result=c.evaluate_required(fid,value,pointer,selected)
        if missing is not None:check(name+'-missing',(field in result['missing_schema_required_field_ids']) is missing)
        if pending is not None:check(name+'-pending',(field in result['pending_instance_evaluation_field_ids']) is pending)
        required_examples.append({'id':name,'registry_id':fid,'value':value,'instance_pointer':pointer,'selected_branches':selected,'field_ID':field,'result':result})
        return result
    http=c.factory_id('outbounds','http');server='sb142-74e6c6c8bc7eec1039f57b24';object_branch=c.lookup(server)['base']['parent']
    choose=[{'branch_id':object_branch,'instance_pointer':'/outbounds/0/domain_resolver'}]
    required_case('HTTP-empty-parent-absent',http,{'type':'http'},'/outbounds/0',[],server,False,False)
    check('HTTP-factory-draft-does-not-report-nested-server',server not in c.factory_draft(http)['missing_schema_required_field_ids'])
    required_case('HTTP-object-choice-unresolved',http,{'type':'http','domain_resolver':{}},'/outbounds/0',[],server,False,True)
    required_case('HTTP-object-choice-established-parent',http,{'type':'http','domain_resolver':{}},'/outbounds/0',choose,server,True,False)
    required_case('HTTP-object-server-present',http,{'type':'http','domain_resolver':{'server':'fixture_dns'}},'/outbounds/0',choose,server,False,False)
    string_branch=next(id for id in c.index['by_schema_pointer']['#/$defs/DomainResolver/anyOf/0'] if c.lookup(id)['base']['kind']=='branch' and c.lookup(id)['base']['json_pointer_pattern']=='/outbounds/*/domain_resolver' and any(b['discriminators'].get('type')=='http' for b in c.lookup(id)['base']['type_branches']))
    result=required_case('HTTP-incompatible-string-union',http,{'type':'http','domain_resolver':'fixture_dns'},'/outbounds/0',[{'branch_id':string_branch,'instance_pointer':'/outbounds/0/domain_resolver'}],server,False,False)
    check('HTTP-incompatible-union-required-fact-inactive',next(r for r in result['evaluations'] if r['occurrence_id']==server)['state']=='inactive_branch')
    derp=c.factory_id('services','derp');array_field='sb142-1a1bc54b066f72ce755c53af';array_row=c.lookup(array_field)['base'];selections=[]
    for condition in array_row['type_branches'][1:]:
        branch=next(id for id in c.index['by_schema_pointer'][condition['schema_pointer']] if c.lookup(id)['base']['kind']=='branch' and c.lookup(id)['base']['json_pointer_pattern']==condition['at'] and any(b['discriminators'].get('type')=='derp' for b in c.lookup(id)['base']['type_branches']))
        selections.append({'branch_id':branch,'instance_pointer':condition['at'].replace('*','0')})
    required_case('DERP-array-empty-no-item-required',derp,{'type':'derp','verify_client_url':[]},'/services/0',selections[:1],array_field,False,False)
    result=required_case('DERP-array-item-parent-established',derp,{'type':'derp','verify_client_url':[{'domain_resolver':{}}]},'/services/0',selections,array_field,True,False)
    check('DERP-missing-reports-concrete-array-item',any(r['occurrence_id']==array_field and r['instance_pointer']=='/services/0/verify_client_url/0/domain_resolver/server' for r in result['currently_missing']))
    required_case('DERP-array-item-optional-parent-absent',derp,{'type':'derp','verify_client_url':[{}]},'/services/0',selections[:2],array_field,False,False)
    (EVIDENCE/'required-instance-fixtures.json').write_text(dumps({'origin':'Agent-created non-sensitive drafts only; no core invocation','cases':required_examples},indent=2,sort_keys=True)+'\n')
    alias_id='sb142-d78de114943f286bc6874064'
    check('search-native-key-and-source-symbol',bool(c.search('domain_strategy')) and bool(c.search('VMessOutboundOptions')))
    alias={'alias':'原生結構提示','language':'zh-Hant','occurrence_IDs':[alias_id],'label_source':'Agent-created non-sensitive test alias; not shipped translation'}
    check('Chinese-alias-provenance',alias_id in c.search('原生結構',aliases=[alias]))
    for kind in ['array_item','map_value','branch']:
        id=c.of_kind(kind)[0]
        check('graph-entry-'+kind,c.lookup(id)['base']['kind']==kind and isinstance(c.children(id),list))
    form=c.form(c.at_path('/outbounds')[0]);check('array-map-branch-structured-operations',all(k in form for k in ['array','map','branch_choices','schema_constraints','presence']))
    for edge_id in c.index['recursive_edges']:
        instance=c.recursive_instance(edge_id,'/route/rules/0/rules/0/rules/0/rules/0/rules/0')
        check('recursive-lazy-template-'+edge_id,bool(instance['template_schema']) and 'no fixed' in instance['expansion'])
    values=[presence(state) for state in ['omitted','null','false','zero','empty_string','empty_array','empty_object']]
    check('omitted-null-false-zero-empty-distinct',len({dumps(v) for v in values})==7)
    number_fixture='[9007199254740993,18446744073709551615,-0,0.1000,1e+009,-1.25E-03]'
    check('synthetic-exact-number-lexemes',dumps(loads(number_fixture))==number_fixture,
        {'fixture_origin':'Agent-created non-sensitive JSON tokens; not schema maxima or core acceptance evidence'})
    check('synthetic-rounded-number-distinguished',loads('9007199254740993')!=loads('9007199254740992'))
    tree={'kind':'object','members':[{'key':k,'value':{'kind':'number','lexeme':'9007199254740993'}} for k in ['é','é','same','same']]}
    check('unknown-structured-Unicode-duplicates-number',structured_value(tree)==tree)
    for value in [0.1,{'nested':[0.1]}]:
        try:presence('explicit_value',value)
        except CatalogError:check('binary-float-rejected-'+str(len(checks)),True)
        else:raise AssertionError('binary float accepted')
    # Mutants modify only self-owned metadata in memory. The original artifacts
    # and sources remain fixed; raw mutation recipes are saved for review.
    reference_id='sb142-e1d59479fce886b01a3916c5';secret_id='sb142-240392dc855c1e3e3be9d82b';unknown_id=c.index['pending_source_M_IDs'][0]
    numeric=next(r for r in rows if r['constraints'].get('maximum')==ExactNumber('4294967295'))
    source_only_id=base['source_omitted_occurrences'][0]['id']
    branch_id=next(id for id,row in c.index['records'].items() if len(c.lookup(id)['effective']['branch_evidence'])>1)
    save(EVIDENCE/'semantic-mutation-fixtures.json',{'origin':'Agent-created in-memory copies of public metadata; no actual secret/resource targets',
      'implementation':'scripts/catalog/runtime/verify.py: mutations in main plus clone/replace helpers',
      'reference_ID':reference_id,'secret_reference_ID':secret_id,'unknown_M_ID':unknown_id,'source_only_ID':source_only_id,
      'nested_branch_evidence_ID':branch_id,'numeric_constraint_ID':numeric['id'],'numeric_constraint_pointer':numeric['json_pointer_pattern'],
      'numeric_original_lexeme':'4294967295','numeric_mutant_lexeme':'4294967296','HTTP_registry_ID':http,
      'Detour_reference_original':['outbound'],'Detour_reference_mutant':['inbound','outbound'],
      'recipes':'One tuple per named mutation; scalar/container node changes append topological paths without changing shared source roots. Index omission recipes edit a deep copied index.'})
    mutations=[('missing-field-ID',lambda x:x.index['records'].pop(secret_id)),
      ('missing-child-edge',lambda x:x.index['children'][next(k for k,v in x.index['children'].items() if secret_id in v)].remove(secret_id)),
      ('lost-M-unknown-index',lambda x:x.index['pending_source_M_IDs'].pop()),
      ('missing-source-only-ID',lambda x:x.index['records'].pop(source_only_id)),
      ('direct-Detour-reference-regression',lambda x:x.index['records'][reference_id].__setitem__(1,replace(x,x.index['records'][reference_id][1],['effective_tag_reference_kinds'],['inbound','outbound']))),
      ('nested-build-branch-evidence-lost',lambda x:x.index['records'][branch_id].__setitem__(1,replace(x,x.index['records'][branch_id][1],['branch_evidence'],[]))),
      ('conditional-required-facts-lost',lambda x:x.index['factories'].__setitem__(http,replace(x,x.index['factories'][http],['schema_required_facts'],[]))),
      ('unknown-hidden-from-editor',lambda x:x.index['records'][unknown_id].__setitem__(1,replace(x,x.index['records'][unknown_id][1],['editable'],False))),
      ('M-unknown-promoted',lambda x:x.index['records'][unknown_id].__setitem__(1,replace(x,x.index['records'][unknown_id][1],['M','M_source'],True))),
      ('secret-read-policy-lost',lambda x:x.index['records'][secret_id].__setitem__(1,replace(x,x.index['records'][secret_id][1],['sensitivity','resource_read_policy'],'ordinary_public_asset_auto_read'))),
      ('authentication-reference-unmasked',lambda x:x.index['records'][secret_id].__setitem__(1,replace(x,x.index['records'][secret_id][1],['sensitivity','display_policy'],'ordinary_value'))),
      ('actual-schema-constraint-corrupted',lambda x:x.index['records'][numeric['id']].__setitem__(0,replace(x,x.index['records'][numeric['id']][0],['constraints','maximum'],ExactNumber('4294967296')))),
      ('factory-fields-omitted',lambda x:x.index['factories'].__setitem__(x.factory_id('outbounds','vmess'),x.index['factories'][x.factory_id('outbounds','block')])),
      ('schema-node-omitted',lambda x:x.index['schema_nodes'].pop(next(iter(x.index['schema_nodes'])))),
      ('recursive-edge-omitted',lambda x:x.index['recursive_edges'].pop(next(iter(x.index['recursive_edges']))))]
    negatives=[]
    for id,mutate in mutations:
        mutant=clone(c);mutate(mutant)
        try:mutant._check_indexes();audit(mutant,source)
        except (AssertionError,CatalogError,KeyError,IndexError,ValueError) as e:
            negatives.append({'id':id,'rejected':True,'diagnostic':str(e),'modified':'Agent-created metadata only; no actual secret/file target read'})
        else:raise AssertionError('mutant passed '+id)
        print('mutant rejected '+id,flush=True)
    check('all-semantic-omission-and-corruption-mutants-rejected',len(negatives)==len(mutations))
    save(EVIDENCE/'validation.json',{'as_of':now(),'package':'S2-CATALOG-1','passed':len(checks),'failed':0,'checks':checks,
      'negative_cases':negatives,'all_original_IDs':17957,'all_field_occurrences':9506,'source_M_unknown_retained':708,
      'source_hashes':sources,'core_invocations':0,'actual_asset_or_secret_target_access':False,
      'runtime_GUI_constructor_R01_R13':'unverified','scope':'Python/runtime data contract; not Swift GUI or full S2 acceptance'})
    print(str(len(checks))+' checks passed; '+str(len(negatives))+' semantic mutants rejected',flush=True)

if __name__=='__main__':main()
