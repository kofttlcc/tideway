"""Project valid schema-omitted fields at every concrete object/ref/type use.

This keeps Go type spelling, JSON tag omission semantics, explicit union branches,
source URLs and unknown validator semantics. It never fabricates schema required
or nullability from Go pointers. Sensitive names carry no material/value.
"""
import collections
import re
from annotations import PAYLOADS, child_types, gui_shape
from acquire import encode, digest

def project_omissions(schema,types,fields,omitted,objects,flatten_cache,commit):
    from generate import identifier,escape,field_tags
    indexed={f['source_id']:f for f in fields.values()}
    active={o['source_field']:o for o in omitted if o['U'] is True}
    rows=[];errors=[];seen=set();projected=set()
    primitives={'string':'string','bool':'boolean','int':'integer','int8':'integer','int16':'integer',
      'int32':'integer','int64':'integer','uint':'integer','uint8':'integer','uint16':'integer',
      'uint32':'integer','uint64':'integer','float32':'number','float64':'number'}
    def constraints(type_,tags):
        t=type_.lstrip('*');out={'go_type':type_,'semantic_required':'unknown','semantic_nullable':'unknown',
          'json_encoding_omitempty':',omitempty' in tags.get('json','')}
        if t in primitives:out['type']=primitives[t]
        elif t.startswith('[]'):out['type']='array';out['items_go_type']=t[2:]
        elif t.startswith('map['):out['type']='object';out['value_go_type']=t.split(']',1)[1]
        elif 'Listable[' in t:out['composition']='scalar-or-array';out['element_go_type']=t.split('[',1)[1].rsplit(']',1)[0]
        elif t in types:out['source_type_ref']=t
        elif t in ('badoption.Duration','time.Duration'):out['type']='string';out['format']='duration'
        else:out['type']='unknown_from_source';out['source_type_ref']=t
        if t in schema.get('$defs',{}):
            # Reuse the same fixed-version named codec template for omitted
            # fields (e.g. DomainStrategy), without pretending the field itself
            # was emitted in that binary's schema.
            node=schema['$defs'][t]
            out['schema_template_ref']='#/$defs/'+t
            for key in ('type','enum','minimum','maximum','pattern','format'):
                if key in node:out[key]=node[key]
        if t in types and types[t]['kind']=='struct':out.setdefault('type','object')
        if re.fullmatch(r'uint(?:8|16|32)',t):
            bits=int(t[4:]);out['representable_integer_range']={'minimum':0,'maximum':2**bits-1,'basis':'Go unsigned field type; semantic validator constraints remain separate'}
        if tags.get('enum'):out['declared_enum']=tags['enum'].split(',')
        if tags.get('reference'):out['tag_reference_kind']=tags['reference']
        return out
    def expand_type(type_,path,branches,refchain,schema_pointer,parent,root_disposition,stack):
        names=child_types({'type':type_},types)
        if not names:return
        name=names[0]
        if name in stack:
            errors.append({'kind':'source_projection_cycle_requires_template','type':name,'path':path});return
        t=types[name]
        if t['kind']=='alias' and name not in PAYLOADS:
            expand_type(t['expression'],path,branches,refchain,schema_pointer,parent,root_disposition,stack+(name,));return
        shape=flatten_cache.get(name,{})
        union=PAYLOADS.get(name)
        # Pointer/list/map navigation stays separate from JSON value syntax.
        if type_.lstrip('*').startswith('[]') or 'Listable[' in type_:
            path+='/*'
        elif type_.lstrip('*').startswith('map['):path+='/{key}'
        if union:
            key,variants=union
            for value,payload in sorted(variants.items()):
                if payload is None:continue
                branch={'at':path,'keyword':'source_discriminated_union','discriminators':{key:value},'source_type':name}
                for json_key,sids in shape.items():
                    for sid in sids:emit(sid,path+'/'+escape(json_key),branches+(branch,),refchain,schema_pointer,parent,root_disposition,stack+(name,))
                expand_type(payload,path,branches+(branch,),refchain,schema_pointer,parent,root_disposition,stack+(name,))
        else:
            for json_key,sids in sorted(shape.items()):
                for sid in sids:emit(sid,path+'/'+escape(json_key),branches,refchain,schema_pointer,parent,root_disposition,stack+(name,))
    def emit(sid,path,branches,refchain,schema_pointer,parent,disposition,stack):
        field=indexed[sid];symbol=field['symbol']
        token=(path,encode(branches),sid)
        if token in seen:return
        seen.add(token);nodeid=identifier(commit,path,branches,symbol,'source-only-field')
        c=constraints(field['type'],field['tags'])
        row={'id':nodeid,'kind':'source_omitted_field','json_pointer_pattern':path,
          'type_branches':branches,'ref_chain':refchain,'schema_anchor':schema_pointer,'schema_ref':None,
          'source_fields':[sid],'source_url':field['url'],'symbol':symbol,'source_comment':field['comment'],
          'parent':parent,'constraints':c,'disposition':disposition,
          'U':True,'M':None,'mac_candidate':True,'M_basis':'inference from source option use; semantic per-use platform applicability unverified',
          'sensitive':bool(re.search(r'key|secret|password|token|certificate',path,re.I)),
          'gui_contract':gui_shape(c,field),'evidence_layers':{k:'unverified' for k in ('retention','gui','core_check','runtime')},
          'dependencies':'fixed documentation/source validators; do not equate encoding omission with required semantics',
          'defaults':'unknown; preserve explicit zero/empty/null separately from omitted'}
        rows.append(row)
        expand_type(field['type'],path,branches,refchain,schema_pointer,nodeid,disposition,stack)
    for obj in objects:
        source_ids={sid for name in obj['source_types'] for sids in flatten_cache.get(name,{}).values() for sid in sids}
        for sid in sorted(source_ids & active.keys()):
            projected.add(sid);field=indexed[sid]
            emit(sid,obj['path']+'/'+escape(field['json_key']),obj['branches'],obj['ref_chain'],
                 obj['schema_pointer'],obj['parent'],active[sid],())
    for sid in sorted(active.keys()-projected):
        errors.append({'kind':'valid_omitted_field_has_no_use_projection','symbol':indexed[sid]['symbol']})
    # Symbol-level summary is never substituted for concrete occurrence rows.
    for omission in omitted:
        omission['occurrence_ids']=[r['id'] for r in rows if omission['source_field'] in r['source_fields']]
    return sorted(rows,key=lambda r:(r['json_pointer_pattern'],encode(r['type_branches']),r['symbol'])),errors
