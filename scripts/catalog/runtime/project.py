"""Lossless source pool plus GUI indexes; no upstream code or asset execution."""
import collections
import json
from pathlib import Path
from common import ROOT,BASE,OUT,EVIDENCE,INPUTS,VERSION,read,save,sha,now,verify_inputs
from exact import loads,Pool

ROOTS={'inbounds':'/inbounds/*','outbounds':'/outbounds/*','endpoints':'/endpoints/*','services':'/services/*',
       'dns.servers':'/dns/servers/*','certificate_providers':'/certificate_providers/*'}
STATES=['omitted','null','false','zero','empty_string','empty_array','empty_object','explicit_value']

def project(output=OUT):
    inputs=verify_inputs();pool=Pool();data={name:loads(path.read_bytes()) for name,path in INPUTS.items() if name not in {'schema','S0_manifest','A2_manifest'}}
    cat=data['base_catalog'];rows=cat['entries']+cat['source_omitted_occurrences']
    roots={name:pool.intern(value) for name,value in sorted(data.items())}
    # Copy the fixed schema byte-for-byte. It is also already represented inside
    # base schema_nodes; this file preserves the original lexical source itself.
    output.mkdir(parents=True,exist_ok=True);(output/'schema.json').write_bytes(INPUTS['schema'].read_bytes())
    source_inventory={}
    for name in ['S0_manifest','A2_manifest']:
        for item in read(INPUTS[name])['artifacts']:
            rel=item['path']
            if item.get('kind','file')=='file' and ('/upstream/' in rel or '/dependency/sing/' in rel or '/supplemental-source/' in rel):
                source_inventory[rel]={k:item[k] for k in ['bytes','sha256']}
    roots['source_file_hashes']=pool.intern(source_inventory)
    corrections={r['id']:r for r in data['source-resolution-reference-refinement']['corrections']}
    m={r['id']:r for r in data['M-refinement']['occurrences']};s={r['id']:r for r in data['sensitivity-refinement']['fields']}
    effective={};children=collections.defaultdict(list);by_path=collections.defaultdict(list);by_kind=collections.defaultdict(list)
    records={};search={};by_schema=collections.defaultdict(list)
    for row in rows:
        id=row['id'];correction=corrections.get(id);mr=m.get(id);sr=s.get(id);constraints=row['constraints']
        view={'id':id,'U':row['U'],'editable':True,'execution_membership_does_not_filter_editor':True,
          'effective_source_fields':correction['effective_source_fields'] if correction else row['source_fields'],
          'effective_tag_reference_kinds':correction['effective_tag_reference_kinds'] if correction else row.get('tag_reference_kinds',[]),
          'source_resolution_correction':correction,'M':mr['decision'] if mr else {'M_source':row['M'],'basis':row['M_basis'],'runtime':'unverified'},
          'build':mr['B_candidate_source'] if mr else {'basis':'base evidence and selected registry branches; not inferred from U','runtime':'unverified'},
          'branch_evidence':mr['branch_evidence'] if mr else [],'consumer_evidence_refs':mr['consumer_evidence_refs'] if mr else row['source_fields'],
          'sensitivity':sr['sensitivity'] if sr else {'leaf_secret':None,'classification':'structural_node; child field policies authoritative',
              'resource_read_policy':'classification_only; no implicit file or Keychain read authorization'},
          'presence':{'states':STATES,'legality':'separate from representability; invalid/incomplete states remain drafts',
             'schema_required':row.get('schema_required','unknown_source_only'),'schema_nullable':row.get('schema_nullable','unknown_source_only'),
             'schema_default':{'status':'stated','value':constraints['default']} if 'default' in constraints else {'status':'unstated'},
             'core_required':'unverified unless cited exact validator; schema-required is separate','core_default':'unverified; omitempty is not a default',
             'core_decode':'field/codec-specific; only named G03 cases observed'},
          'status':{'GUI':'unimplemented','constructor':'unverified','runtime':'unverified','retention':'S1 document behavior separate'},
          'label':{'native_key':row['json_pointer_pattern'].rsplit('/',1)[-1],'source':'base occurrence key and source declarations',
              'translated_aliases':[],'translation_authority':'metadata only; aliases never rename native keys or IDs'}}
        effective[id]=pool.intern(view);records[id]=[pool.intern(row),effective[id]]
        parent=row.get('parent')
        if parent:children[parent].append(id)
        by_path[row['json_pointer_pattern']].append(id);by_kind[row['kind']].append(id)
        if row.get('schema_pointer'):by_schema[row['schema_pointer']].append(id)
        terms=list(row.get('gui_contract',{}).get('search_keys',[]))+[row.get('symbol','')]
        for sid in view['effective_source_fields']:
            if sid in cat['source_fields']:terms+=[cat['source_fields'][sid]['symbol'],cat['source_fields'][sid]['json_key']]
        search[id]=sorted({term for term in terms+[row['json_pointer_pattern'],id] if term})
    row_byid={r['id']:r for r in rows};factories={}
    for reg in cat['registry']:
        at=ROOTS[reg['category']]
        branch_roots=[r['id'] for r in rows if r['kind']=='branch' and r['json_pointer_pattern']==at and
            any(b['at']==at and b.get('discriminators',{}).get('type')==reg['type'] and b['schema_pointer']==r.get('schema_pointer') for b in r['type_branches'])]
        matching=[r for r in rows if any(b['at']==at and b.get('discriminators',{}).get('type')==reg['type'] for b in r['type_branches'])]
        field_ids=[r['id'] for r in matching if r['kind'] in {'field','source_omitted_field'}]
        description={'registry_id':reg['id'],'category':reg['category'],'type':reg['type'],'registry_status':reg['status'],
          'editable_metadata':True,'create_type_available':reg['status']=='effective_registered','M_does_not_filter_type_menu':True,
          'initial_native_members':[['type',reg['type']]] if reg['status']=='effective_registered' else [],
          'branch_roots':branch_roots,'field_occurrence_ids':field_ids,
          'discriminator_field_ids':[id for id in field_ids if row_byid[id]['json_pointer_pattern']==at+'/type' and row_byid[id]['constraints'].get('const')==reg['type']],
          'schema_required_field_ids':[id for id in field_ids if row_byid[id].get('schema_required') is True],
          'schema_required_facts':[{'occurrence_id':id,'schema_required':True,
              'parent_pattern':row_byid[id]['json_pointer_pattern'].rsplit('/',1)[0],
              'field_pattern':row_byid[id]['json_pointer_pattern'],'schema_pointer':row_byid[id]['schema_pointer'],
              'branch_conditions':row_byid[id]['type_branches'],
              'activation':'existing concrete object parent + applicable selected branches; absent optional parents/array items do not create missing fields'}
              for id in field_ids if row_byid[id].get('schema_required') is True],
          'root_pattern':at,
          'unselected_branch_occurrence_ids':[r['id'] for r in matching if r['kind']=='branch' and r['id'] not in branch_roots],
          'default_policy':'only selected type discriminator is materialized; other fields stay omitted, no universal server/port/tag injection',
          'completion':'unfinished_structured_form; source/dependency-required and constructor validation not complete',
          'required_facts':'schema-required fields are facts; source-only/custom decode/conditional/core-required values remain unverified',
          'required_evaluation':'facts retain all conditions; current missing fields require concrete parent instances and branch selection; unresolved branch choices are pending, never currently missing',
          'removed_policy':'migration/inspection only; no new executable node' if reg['status']=='removed_stub' else None,
          'registry_evidence':reg}
        factories[reg['id']]=pool.intern(description)
    index={'format_version':VERSION,'sources':inputs,'composition_precedence':['immutable base','authorized direct source/reference corrections',
      'per-ID source M + build + all nested branch evidence','per-leaf/container sensitivity and read policy','G03 facts + two phase refinements; observed cases only'],
      'source_roots':roots,'records':records,'children':dict(children),'by_path':dict(by_path),'by_kind':dict(by_kind),
      'by_schema_pointer':dict(by_schema),'search_terms':search,'factories':factories,
      'schema_nodes':{pointer:pool.intern(value) for pointer,value in cat['schema_nodes'].items()},
      'recursive_edges':{edge['id']:pool.intern(edge) for edge in cat['cycles']},
      'pending_source_M_IDs':sorted(r['id'] for r in data['M-refinement']['occurrences'] if r['decision']['M_source'] is None),
      'alias_extension_contract':{'fields':['alias','language','occurrence_IDs','label_source'],'scope':'display/search metadata; cannot change native key or execute/read assets'},
      'unknown_value_contract':'ordered structured object members/array elements; exact-number lexemes, Unicode/duplicate names preserved; never require JSON text editing',
      'runtime':'unverified','GUI':'unimplemented'}
    payload=json.dumps({'format_version':VERSION,'node_tags':{'z':'null','b':'boolean','n':'exact numeric token','s':'string','a':'ordered array of node IDs','o':'ordered key/value node IDs'},
      'nodes':pool.nodes},ensure_ascii=False,separators=(',',':')).encode()+b'\n'
    (output/'pool.json').write_bytes(payload)
    (output/'index.json').write_bytes(json.dumps(index,ensure_ascii=False,separators=(',',':')).encode()+b'\n')
    contract={'format_version':VERSION,'files':{'pool.json':{'sha256':sha(payload),'bytes':len(payload)},
      'index.json':{'sha256':sha((output/'index.json').read_bytes()),'bytes':(output/'index.json').stat().st_size},
      'schema.json':{'sha256':inputs['schema']['sha256'],'bytes':inputs['schema']['bytes']}},
      'counts':read(EVIDENCE/'acceptance-contract.json')['counts'],'sources':inputs,'pool_calls':pool.calls,'unique_nodes':len(pool.nodes),
      'data_number_encoding':'tag n + original lexeme string; all pool/index numeric IDs are generated bounded indexes, never source constraints',
      'claim':'self-contained offline GUI metadata and unfinished factory descriptions; no renderer/core/asset access proof'}
    save(output/'contract.json',contract)
    print({'pool_bytes':len(payload),'index_bytes':contract['files']['index.json']['bytes'],'unique_nodes':len(pool.nodes),'intern_calls':pool.calls,
      'records':len(records),'factories':len(factories),'active_factories':sum(r['status']=='effective_registered' for r in cat['registry'])})
    return contract

if __name__=='__main__':project()
