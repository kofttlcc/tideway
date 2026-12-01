#!/usr/bin/env python3
"""Offline, source-backed capability catalog for fixed sing-box v1.14.2.

All schema nodes are retained, fields are expanded at each use site, and recursive
references become explicit cycle edges. The source registry graph and ALL option
declarations are audited independently of the actual binary schema. An unresolved
reference, registry call, or unaccounted option field is a visible failure.
"""
import argparse
import collections
import hashlib
import itertools
import json
import pathlib
import re
import sys
import urllib.parse
from acquire import ROOT, CANDIDATE, EVIDENCE, encode, digest, blob_digest
from annotations import context_types, child_types, omission_disposition, gui_shape

MODULE='github.com/sagernet/sing-box'
REGISTRIES={'InboundRegistry':('inbounds','Inbound'), 'OutboundRegistry':('outbounds','Outbound'),
            'EndpointRegistry':('endpoints','Endpoint'),'DNSTransportRegistry':('dns.servers','DNSServer'),
            'ServiceRegistry':('services','Service'),'CertificateProviderRegistry':('certificate_providers','CertificateProvider')}
CHILD_MAP={'properties','patternProperties','dependentSchemas','$defs','definitions'}
CHILD_LIST={'oneOf','anyOf','allOf','prefixItems'}
CHILD_SINGLE={'items','additionalProperties','unevaluatedProperties','if','then','else','not','contains','propertyNames','additionalItems','unevaluatedItems','contentSchema'}
KNOWN_KEYWORDS=CHILD_MAP|CHILD_LIST|CHILD_SINGLE|{'$schema','$id','$ref','$anchor','$dynamicRef','$dynamicAnchor',
 'type','enum','const','required','dependentRequired','dependencies','minimum','maximum','exclusiveMinimum',
 'exclusiveMaximum','multipleOf','minLength','maxLength','pattern','format','minItems','maxItems','uniqueItems',
 'minContains','maxContains','minProperties','maxProperties','title','description','default','examples','deprecated',
 'readOnly','writeOnly','contentEncoding','contentMediaType','$comment','x-tag-reference'}

def unescape(s):return s.replace('~1','/').replace('~0','~')
def escape(s):return str(s).replace('~','~0').replace('/','~1')
def identifier(*parts):return 'sb142-'+digest(encode(parts))[:24]
def literal(v):
    try:return json.loads(v)
    except Exception:return v.strip('`') if v.startswith('`') else None

def resolve(schema,ref):
    if not isinstance(ref,str) or not ref.startswith('#/'):
        raise ValueError('unsupported or external schema reference: '+str(ref))
    value=schema
    for p in urllib.parse.unquote(ref[2:]).split('/'):
        value=value[int(p)] if isinstance(value,list) else value[unescape(p)]
    if not isinstance(value,(dict,bool)):raise ValueError('reference is not a schema: '+ref)
    return value

def build_eval(expression,features):
    tokens=re.findall(r'\|\||&&|!|\(|\)|[A-Za-z_][A-Za-z0-9_.]*',expression)
    i=0
    def atom():
        nonlocal i
        if i>=len(tokens):raise ValueError('incomplete build constraint')
        t=tokens[i];i+=1
        if t=='!':return not atom()
        if t=='(':
            value=disjunction()
            if i>=len(tokens) or tokens[i]!=')':raise ValueError('unclosed build expression')
            i+=1;return value
        if t in (')','&&','||'):raise ValueError('bad build token')
        return t in features
    def conjunction():
        nonlocal i
        value=atom()
        while i<len(tokens) and tokens[i]=='&&':
            i+=1;rhs=atom();value=value and rhs
        return value
    def disjunction():
        nonlocal i
        value=conjunction()
        while i<len(tokens) and tokens[i]=='||':
            i+=1;rhs=conjunction();value=value or rhs
        return value
    if not tokens:return True
    result=disjunction()
    if i!=len(tokens):raise ValueError('trailing build constraint')
    return result

def field_tags(field):return dict(re.findall(r'([A-Za-z][\w-]*):"([^"\n]*)"',field['raw_tag']))

def go_inputs(ast,commit):
    files=ast['files']; constants={};types={};source_fields={};functions=collections.defaultdict(list)
    for f in files:
        package=MODULE+'/'+str(pathlib.PurePosixPath(f['path']).parent)
        f['_package_path']=package
        for c in f['constants']:
            if c['values']:
                v=literal(c['values'][0])
                if v is not None:constants[(package,c['name'])]=v
        for t in f['types']:
            if f['package']!='option':continue
            types[t['name']]={**t,'path':f['path']}
            for field in t.get('fields',[]):
                tags=field_tags(field);key=tags.get('json','').split(',')[0]
                names=field['names'] or ['@embed:'+field['type']]
                for name in names:
                    symbol=t['name']+'.'+name
                    source_fields[symbol]={**field,'symbol':symbol,'owner':t['name'],'tags':tags,
                        'json_key':key,'path':f['path'],'source_id':identifier(commit,f['path'],symbol),
                        'url':'https://github.com/SagerNet/sing-box/blob/'+commit+'/'+f['path']+'#L'+str(field['line'])}
        for fn in f['functions']:
            if not fn['receiver']:functions[(package,fn['name'])].append((f,fn))
    return constants,types,source_fields,functions

def registry_graph(ast,commit):
    constants,types,fields,functions=go_inputs(ast,commit)
    leaves=[];unresolved=[];calls=[]
    def trace(package,name,category,stack,conditions,removed,chain):
        key=(package,name)
        if key in stack:
            unresolved.append({'kind':'registry_cycle','package':package,'function':name,'chain':chain});return
        variants=functions.get(key,[])
        if not variants:
            unresolved.append({'kind':'unresolved_registry_call','package':package,'function':name,'category':category,'chain':chain});return
        for f,fn in variants:
            cond=conditions+f['build_constraints']
            removal=removed or 'Removed' in name
            here=chain+[{'path':f['path'],'function':name,'line':fn['line'],'conditions':f['build_constraints']}]
            for c in fn['calls']:
                fun=c['function'];args=c['arguments']
                generic=re.match(r'^(\w+)\.(Register(?:Transport)?)\[(?:\w+\.)?(\w+)\]$',fun)
                if generic:
                    alias,_,option=generic.groups()
                    if len(args)<2:
                        unresolved.append({'kind':'malformed_registration','call':c,'chain':here});continue
                    value=args[1];match=re.fullmatch(r'(\w+)\.(\w+)',value)
                    if match:
                        value=constants.get((f['imports'].get(match[1],''),match[2]))
                    else:value=literal(value)
                    if value is None:
                        unresolved.append({'kind':'unresolved_registry_type','call':c,'chain':here});continue
                    leaves.append({'category':category,'type':value,'option_type':option,'removed':removal,
                      'stub':'stub' in pathlib.PurePosixPath(f['path']).name or any(a.startswith('func@') for a in args[2:]),
                      'build_constraints':cond,'source_path':f['path'],'source_line':c['line'],'chain':here,
                      'url':'https://github.com/SagerNet/sing-box/blob/'+commit+'/'+f['path']+'#L'+str(c['line'])})
                    continue
                if not re.search(r'Register|register|Registry',fun):continue
                if fun.rsplit('.',1)[-1] in ('NewRegistry','NewTransportRegistry'):continue
                if '[' in fun:continue
                match=re.fullmatch(r'(\w+)\.(\w+)',fun)
                if match:
                    nextpackage=f['imports'].get(match[1]);nextname=match[2]
                else:nextpackage=package;nextname=fun
                if nextpackage and nextpackage.startswith(MODULE):
                    calls.append({'category':category,'path':f['path'],'line':c['line'],'function':fun})
                    trace(nextpackage,nextname,category,stack+(key,),cond,removal,here)
    for root,(cat,_) in REGISTRIES.items():trace(MODULE+'/include',root,cat,(),[],False,[])
    return {'leaves':leaves,'calls':calls,'unresolved':unresolved},types,fields

def schema_graph(schema):
    nodes={};errors=[]
    def walk(n,p):
        if not isinstance(n,(dict,bool)):
            errors.append({'kind':'invalid_schema_node','pointer':p});return
        nodes[p]=n
        if isinstance(n,bool):return
        for key in n:
            if key not in KNOWN_KEYWORDS and not key.startswith('x-'):
                errors.append({'kind':'unknown_schema_keyword','pointer':p,'keyword':key})
        for key in ('$ref','$dynamicRef'):
            if key in n:
                try:resolve(schema,n[key])
                except Exception as e:errors.append({'kind':'unresolved_schema_ref','pointer':p,'ref':n[key],'error':str(e)})
        for key in CHILD_MAP:
            for name,child in n.get(key,{}).items():walk(child,p+'/'+key+'/'+escape(name))
        for key in CHILD_LIST:
            for i,child in enumerate(n.get(key,[])):walk(child,p+'/'+key+'/'+str(i))
        for key in CHILD_SINGLE:
            if isinstance(n.get(key),(dict,bool)):walk(n[key],p+'/'+key)
    walk(schema,'#')
    return nodes,errors

def discriminators(n):
    return {k:v['const'] for k,v in n.get('properties',{}).items() if isinstance(v,dict) and 'const' in v}

def union_types(n):
    found=set()
    if not isinstance(n,dict):return found
    t=n.get('properties',{}).get('type',{})
    if 'const' in t:found.add(t['const'])
    if 'enum' in t:found.update(v for v in t['enum'] if v!='')
    for key in ('oneOf','anyOf','allOf'):
        for child in n.get(key,[]):found|=union_types(child)
    return found

def documentation(upstream,commit):
    sections=[]
    for path in sorted((upstream/'docs').rglob('*.md')):
        lines=path.read_text().splitlines();headings=[];fence=False
        for i,line in enumerate(lines):
            if line.lstrip().startswith('```'):fence=not fence
            match=re.match(r'^(#{1,6})\s+(.+)$',line) if not fence else None
            if match:headings.append((i,len(match[1]),match[2]))
        for h,(i,level,title) in enumerate(headings):
            end=next((a for a,l,t in headings[h+1:] if l<=level),len(lines))
            # Field names can be several comma-separated keys. Preserve all headings too.
            names=re.findall(r'[A-Za-z_$][A-Za-z0-9_$.]*',title.replace('`',''))
            rel=path.relative_to(upstream).as_posix();text='\n'.join(lines[i:end])
            conditions=[line.strip() for line in lines[i:end] if re.search(r'requir|only supported|not effective|not available|only available|conflict|mutual|when |default|deprecated|removed|CGO',line,re.I)]
            sections.append({'id':identifier(commit,rel,i+1,title),'path':rel,'title':title,'level':level,
              'line':i+1,'end_line':end,'names':names,'conditions':conditions,
              'url':'https://github.com/SagerNet/sing-box/blob/'+commit+'/'+rel+'#L'+str(i+1),
              'platform_sentences':[line.strip() for line in text.splitlines() if re.search(r'Linux|Windows|macOS|Apple|Android|iOS|Darwin',line)]})
    return sections

def flatten(types,fields,name,stack=()):
    if name in stack:return {}
    t=types.get(name)
    if t is None:return {}
    if t['kind']=='alias':return flatten(types,fields,t['expression'].lstrip('*'),stack+(name,))
    out=collections.defaultdict(list)
    for field in t.get('fields',[]):
        tags=field_tags(field);key=tags.get('json','').split(',')[0]
        if field['embedded'] and not key:
            for k,vs in flatten(types,fields,field['type'].lstrip('*'),stack+(name,)).items():out[k]+=vs
        elif key and key!='-':
            for n in field['names']:out[key].append(fields[name+'.'+n]['source_id'])
    return dict(out)

def build_identity(probes):
    result={}
    for label in ('candidate','product'):
        version=next((r for r in probes['probes'] if r['label']==label+'.version'),{})
        text=version.get('stdout','');tags=re.search(r'^Tags: (.*)$',text,re.M)
        ver=re.search(r'sing-box version ([^\n]+)',text)
        revision=re.search(r'^Revision: (.*)$',text,re.M)
        go_info=next((r for r in probes['probes'] if r['label']==label+'.go-build-info'),{})
        environment=re.search(r'^Environment: (\S+) (\S+)$',text,re.M)
        result[label]={'version':ver.group(1) if ver else None,'tags':tags.group(1).split(',') if tags else [],
           'cgo':'CGO: enabled' in text,'revision':revision.group(1) if revision else None,
           'binary_sha256':probes['identity_hashes'].get(label),
           'go_version':environment.group(1) if environment else None,
           'platform':environment.group(2) if environment else None,
           'identity_probe':version['label'],'go_build_info_probe':go_info.get('label'),'runtime':'unverified'}
    return result

def build_features(identity):
    platform=(identity['platform'] or 'unknown/unknown').split('/')
    features=set(platform)|set(identity['tags'])|({'cgo'} if identity['cgo'] else set())
    if platform[0] in ('darwin','linux','freebsd','netbsd','openbsd','solaris','aix'):features.add('unix')
    match=re.match(r'go1\.(\d+)',identity['go_version'] or '')
    if match:features|={'go1.'+str(i) for i in range(1,int(match[1])+1)}
    return features

def catalog(schema,ast,upstream,commit,probes,compatibility):
    graph,types,fields=registry_graph(ast,commit)
    schema_nodes,failures=schema_graph(schema)
    failures+=graph['unresolved']
    docs=documentation(upstream,commit)
    doc_by_name=collections.defaultdict(list)
    for doc in docs:
        if doc['level']>=4:
            for name in doc['names']:doc_by_name[name].append(doc)
    identities=build_identity(probes)
    basefeatures=build_features(identities['candidate'])
    possiblefeatures=basefeatures|{tok for leaf in graph['leaves'] for expr in leaf['build_constraints'] for tok in re.findall(r'with_\w+',expr)}
    registry=[];schema_types={}
    for _,(cat,definition) in REGISTRIES.items():schema_types[cat]=sorted(union_types(schema['$defs'][definition]))
    for cat in schema_types:
        grouped=collections.defaultdict(list)
        for leaf in graph['leaves']:
            if leaf['category']==cat:grouped[leaf['type']].append(leaf)
        for value,leaves in sorted(grouped.items()):
            valid=any(not l['removed'] for l in leaves)
            active=[l for l in leaves if not l['removed'] and not l['stub']]
            mac=any(all(build_eval(c,possiblefeatures) for c in l['build_constraints']) for l in active)
            # TProxy has a cross-platform constructor but Linux-only socket behavior.
            if (cat,value)==('inbounds','tproxy'):mac=False
            builds={}
            for k,identity in identities.items():
                features=build_features(identity)
                builds[k]={'active_registration':any(all(build_eval(c,features) for c in l['build_constraints']) for l in active),
                           'schema_contains':value in schema_types[cat],'core_check':'unverified','runtime':'unverified'}
                if k=='product':
                    builds[k]['candidate_source_tag_projection']=builds[k]['active_registration']
                    builds[k]['active_registration']=None
                    builds[k]['basis']='actual 1.14.0 identity/tags/schema; 1.14.2 registration projected onto tags is inference only'
                else:builds[k]['basis']='fixed 1.14.2 implementation registration under actual reported candidate build tags'
            row={'id':identifier(commit,cat,value),'category':cat,'type':value,'option_types':sorted({l['option_type'] for l in leaves}),
                'status':'effective_registered' if valid else 'removed_stub','U':valid,'M':valid and mac,
                'mac_classification':'macos_available_conditional' if valid and mac else ('removed' if not valid else 'other_os_only'),
                'evidence':leaves,'builds':builds,'gui':'unverified'}
            if valid and value not in schema_types[cat]:failures.append({'kind':'registry_missing_schema_type','category':cat,'type':value})
            registry.append(row)
        regtypes={r['type'] for r in registry if r['category']==cat and r['U']}
        for value in sorted(set(schema_types[cat])-regtypes):failures.append({'kind':'schema_type_missing_registry','category':cat,'type':value})
    root_fields=flatten(types,fields,'Options')
    if set(root_fields)!=set(schema['properties']):failures.append({'kind':'root_domain_mismatch','option':sorted(root_fields),'schema':sorted(schema['properties'])})
    source_index={v['source_id']:v for v in fields.values()}
    flatten_cache={name:flatten(types,fields,name) for name in types}
    global_fields=collections.defaultdict(list)
    for v in fields.values():
        if v['json_key'] and v['json_key']!='-':global_fields[v['json_key']].append(v['source_id'])
    reg_by_pair={(r['category'],r['type']):r for r in registry}
    entries=[];used_nodes=set();cycles=[];object_contexts=[];external_fields={}
    dep_tree=json.loads((CANDIDATE/'dependency/sing-tree.json').read_text())
    user_source=(CANDIDATE/'dependency/sing/common/auth/auth.go').read_text().splitlines()
    def visit(n,p,path,branches,refchain,stack,required=None,kind='node',origins=(),parent=None,context=()):
        used_nodes.add(p)
        if isinstance(n,bool):constraints={'boolean_schema':n}
        else:constraints={k:v for k,v in n.items() if k not in CHILD_MAP|CHILD_LIST|CHILD_SINGLE}
        labels={}
        for branch in branches:
            if branch['discriminators']:labels[branch['at']]=dict(branch['discriminators'])
        definition=next((r.split('/')[-1] for r in reversed(refchain) if r.startswith('#/$defs/')),None)
        key=unescape(path.rsplit('/',1)[-1]) if path else ''
        candidates=list(origins)
        source_match='inherited_field_type' if candidates else 'schema_generated'
        if kind=='field' and not candidates:
            candidates=sorted({sid for name in context for sid in flatten_cache.get(name,{}).get(key,[])})
            if candidates:source_match='source_type_context'
            if not candidates:
                candidates=flatten_cache.get(definition or '',{}).get(key,[])
                if candidates:source_match='named_schema_definition'
            if not candidates and path.count('/')==1:candidates=root_fields.get(key,[])
            if not candidates:
                for cat,prefix in [('inbounds','/inbounds/*'),('outbounds','/outbounds/*'),('endpoints','/endpoints/*'),('services','/services/*'),('certificate_providers','/certificate_providers/*'),('dns.servers','/dns/servers/*')]:
                    labels_at=labels.get(prefix,{})
                    reg=reg_by_pair.get((cat,labels_at.get('type')))
                    if reg and path==prefix+'/'+escape(key):
                        candidates=sorted({sid for name in reg['option_types'] for sid in flatten_cache.get(name,{}).get(key,[])})
                        if candidates:source_match='registry_option_type'
                        break
            if not candidates:
                candidates=global_fields.get(key,[])
                if candidates:source_match='name_candidates_unverified'
        if kind=='field':
            context=sorted({name for sid in candidates for name in child_types(source_index[sid],types)})
        # A referenced definition describes its own object/composition. It must
        # never leak into a nested property's different Go option type.
        local_definition=definition
        if definition and '/properties/' in p.removeprefix('#/$defs/'+definition):local_definition=None
        context=context_types(n,p,path,local_definition,context,labels,reg_by_pair,types)
        if isinstance(n,dict) and n.get('properties'):
            object_contexts.append({'path':path,'branches':branches,'ref_chain':refchain,'schema_pointer':p,
                                    'source_types':context,'parent':parent})
        note_candidates=doc_by_name.get(key,[])
        matched=[]
        for note in note_candidates:
            rel=note['path']
            applicable=(rel.startswith('docs/configuration/shared/') or
               (path.startswith('/route/') and rel.startswith('docs/configuration/route/')) or
               (path.startswith('/dns/') and rel.startswith('docs/configuration/dns/')) or
               (path.startswith('/network_namespaces/') and '/network-namespace/' in rel) or
               (path.startswith('/http_clients/') and rel.endswith('/http-client.md')))
            for cat,prefix,folder in [('inbounds','/inbounds/*','inbound'),('outbounds','/outbounds/*','outbound'),('endpoints','/endpoints/*','endpoint'),('services','/services/*','service'),('certificate_providers','/certificate_providers/*','certificate-provider')]:
                typename=labels.get(prefix,{}).get('type')
                if typename and rel=='docs/configuration/'+folder+'/'+typename+'.md':applicable=True
            if applicable:matched.append(note)
        mac='inferred_mac_candidate';platform_requirements=[];mac_evidence=[]
        mac_basis='inference from declaration/build schema; per-field semantic platform support unverified'
        if path.startswith('/network_namespaces'):
            mac='other_os_only';mac_evidence=['docs/configuration/network-namespace/index.md#L9'];mac_basis='fixed official platform documentation'
        for cat,prefix in [('inbounds','/inbounds/*'),('outbounds','/outbounds/*'),('endpoints','/endpoints/*'),('services','/services/*'),('certificate_providers','/certificate_providers/*'),('dns.servers','/dns/servers/*')]:
            reg=reg_by_pair.get((cat,labels.get(prefix,{}).get('type')))
            if reg and not reg['M']:
                mac=reg['mac_classification'];mac_evidence += [l['url'] for l in reg['evidence']];mac_basis='fixed registry build constraints and platform documentation'
            elif reg:
                mac_basis='inference from macOS implementation registration; per-field semantic conditions retained'
                mac_evidence += [l['url'] for l in reg['evidence'] if not l['stub']]
        for note in matched:
            # Mixed OS paragraphs (e.g. route_address_set's two backend modes) are
            # deliberately retained as conditional, rather than excluded by one quote.
            platform_text=' '.join(note['platform_sentences'])
            supported=re.findall(r'(?:Only supported|only supported)(?: on| in)? ([^.\n]+)',platform_text)
            for statement in supported:
                if ('Apple' in statement or 'macOS' in statement) and 'graphical client' in platform_text:
                    platform_requirements.append('official_platform_adapter');mac_evidence.append(note['url'])
                    mac='macos_available_conditional';mac_basis='fixed official documentation; requires platform adapter'
                elif any(os in statement for os in ('Linux','Android','Windows')) and not any(os in platform_text for os in ('macOS','Apple')):
                    mac='other_os_only';mac_evidence.append(note['url']);mac_basis='fixed official platform documentation'
            if 'Not effective on Apple' in platform_text:
                mac='other_os_only';mac_evidence.append(note['url']);mac_basis='fixed official platform documentation'
        # Requirements whose parent is Linux-only apply to descendant settings.
        if path.startswith('/inbounds/*/') and labels.get('/inbounds/*',{}).get('type')=='tun':
            if key.startswith('auto_redirect_') or key in ('iproute2_table_index','iproute2_rule_index'):
                mac='other_os_only';mac_evidence.append('docs/configuration/inbound/tun.md#L326');mac_basis='fixed official TUN platform documentation'
        if key in ('kernel_tx','kernel_rx'):
            mac='other_os_only';mac_basis='fixed source constructor rejects non-Linux kTLS'
            mac_evidence+=['common/tls/std_client.go#L255','common/tls/std_server.go#L517']
        nodeid=identifier(commit,path,branches,p,kind,refchain)
        row={'id':nodeid,'kind':kind,'json_pointer_pattern':path or '', 'schema_pointer':p,
          'schema_ref':definition,'ref_chain':list(refchain),'type_branches':list(branches),'constraints':constraints,
          'parent':parent,'schema_required':required,'schema_nullable':('null' in n.get('type',[]) if isinstance(n,dict) and isinstance(n.get('type'),list) else isinstance(n,dict) and n.get('type')=='null'),
          'source_fields':candidates,'source_match':source_match,'source_type_context':context,
          'documentation':[d['id'] for d in matched],'defaults':'unknown-unless-stated-in-constraints-or-documentation',
          'U':True,'mac_classification':mac,'M':True if mac=='macos_available_conditional' else None if mac=='inferred_mac_candidate' else False,
          'mac_candidate':mac in ('macos_available_conditional','inferred_mac_candidate'),'M_basis':mac_basis,
          'platform_requirements':sorted(set(platform_requirements)),
          'platform_evidence':sorted(set(mac_evidence)),
          'sensitive':bool(re.search(r'key|secret|password|token|psk|cookie|certificate',path,re.I)),
          'impact_candidates':sorted({x for x,pattern in [('filesystem',r'path|file|directory|certificate'),('network',r'listen|server|route|address|port|url|interface'),('privilege',r'tun|bridge|usbip|netns|routing_mark')] if re.search(pattern,path)}),
          'evidence_layers':{'retention':'unverified','gui':'unverified','core_check':'unverified','runtime':'unverified'}}
        row['gui_contract']=gui_shape(constraints)
        row['gui_contract']['search_keys']=[key,path]+[source_index[sid]['symbol'] for sid in candidates]
        row['dependency_and_default_evidence']=row['documentation']
        row['tag_reference_kinds']=sorted({source_index[sid]['tags']['reference'] for sid in candidates if source_index[sid]['tags'].get('reference')}|({constraints['x-tag-reference']} if 'x-tag-reference' in constraints else set()))
        if kind=='field' and definition=='User' and key in ('Username','Password'):
            line=next(i+1 for i,l in enumerate(user_source) if re.fullmatch(r'\s*'+key+r'\s+string\s*',l))
            sid=identifier(dep_tree['sha'],'common/auth/auth.go',key)
            external_fields[sid]={'symbol':'auth.User.'+key,'go_type':'string','json_key':key,'line':line,
                'commit':dep_tree['sha'],'path':'dependency/sing/common/auth/auth.go',
                'url':'https://github.com/SagerNet/sing/blob/'+dep_tree['sha']+'/common/auth/auth.go#L'+str(line),
                'note':'exported Go field has no JSON tag; reflected capitalized name is retained'}
            row['external_source_fields']=[sid];row['source_match']='external_reflected_type'
        entries.append(row)
        if not isinstance(n,dict):return
        if '$ref' in n:
            ref=n['$ref']
            if ref in stack:
                cycle={'id':identifier(commit,path,p,ref,'cycle'),'from_entry':nodeid,'at':path,'ref':ref,'stack':list(stack),
                       'rule':'instantiate referenced template at each recursive depth; local overrides/branches retained'}
                cycles.append(cycle)
            else:
                try:target=resolve(schema,ref)
                except Exception:return
                visit(target,ref,path,branches,refchain+(ref,),stack+(ref,),required,'ref_target',candidates,nodeid,context)
        for key,child in n.get('properties',{}).items():
            visit(child,p+'/properties/'+escape(key),path+'/'+escape(key),branches,refchain,stack,
                  key in n.get('required',[]),'field',(),nodeid,context)
        for keyword in ('patternProperties','dependentSchemas'):
            for key,child in n.get(keyword,{}).items():
                visit(child,p+'/'+keyword+'/'+escape(key),path+'/{'+keyword+':'+key+'}',branches,refchain,stack,
                      None,'map_pattern',(),nodeid,context)
        for keyword in sorted(CHILD_LIST):
            for i,child in enumerate(n.get(keyword,[])):
                branch={'at':path,'keyword':keyword,'index':i,'schema_pointer':p+'/'+keyword+'/'+str(i),'discriminators':discriminators(child)}
                visit(child,p+'/'+keyword+'/'+str(i),path,branches+(branch,),refchain,stack,required,'branch',candidates,nodeid,context)
        for keyword in sorted(CHILD_SINGLE):
            child=n.get(keyword)
            if isinstance(child,(dict,bool)):
                childpath=path+'/*' if keyword=='items' else path+'/{key}' if keyword=='additionalProperties' and isinstance(child,dict) else path
                visit(child,p+'/'+keyword,childpath,branches,refchain,stack,None,
                      'array_item' if keyword=='items' else 'map_value' if keyword=='additionalProperties' else 'constraint',(),nodeid,context)
    visit(schema,'#','',(),(),(),context=('Options',))
    # Unreachable definitions are not silently discarded. They remain templates.
    unreachable=sorted(set(schema_nodes)-used_nodes)
    schema_keys={key for node in schema_nodes.values() if isinstance(node,dict) for key in node.get('properties',{})}
    parser_results={c['symbol']:c for c in compatibility.get('cases',[])}
    omitted=[];source_only=[];field_dispositions=[]
    for symbol,field in sorted(fields.items()):
        key=field['json_key'];tags=field['tags']
        if key=='-':status='internal_dynamic_or_non_json'
        elif not key and field['embedded']:status='embedded_struct'
        elif not key:status='non_json_field'
        elif tags.get('schema')=='omit':status='schema_omitted_compatibility_or_removed'
        elif key in schema_keys:status='schema_key_present_with_source_occurrence_links'
        else:status='source_only_pending'
        occurrence_ids=[e['id'] for e in entries if field['source_id'] in e['source_fields'] and e['source_match']!='name_candidates_unverified']
        field_dispositions.append({'source_field':field['source_id'],'symbol':symbol,'classification':status,
                                   'schema_occurrence_ids':occurrence_ids})
        if tags.get('schema')=='omit' and key and key!='-':
            parser=parser_results.get(symbol)
            item={'id':identifier(commit,symbol,key,'schema_omitted'),'source_field':field['source_id'],'symbol':symbol,'json_key':key,
                  'parser_acceptance':parser['parser_accepted'] if parser else 'unverified','parser_case':symbol if parser else None,
                  'source_comment':field['comment'],'schema_omitted':True,'documentation_conflicts_visible':True,
                  'runtime':'unverified','core_check':'unverified','migration_source':'docs/deprecated.md'}
            disposition=omission_disposition(symbol,field,commit);item.update(disposition)
            item['U_stratum']='source_valid_deprecated' if item['U'] is True else 'removed_or_no_effect_legacy' if item['U'] is False else 'unknown_validity'
            omitted.append(item)
            if item['U'] is True:source_only.append(item)
            elif item['U_stratum']=='unknown_validity':failures.append({'kind':'unprobed_schema_omission','symbol':symbol})
        elif status=='source_only_pending':
            # Old shadow types are retained for migration. A live option type may not
            # lose a field just because schema generation was selective.
            if any(k in field['owner'] for k in ('Legacy','removed','ShadowsocksR')) or field['owner'] in ('GeoIPOptions','GeositeOptions'):
                source_only.append({'id':identifier(commit,symbol,'migration'),'source_field':field['source_id'],'symbol':symbol,'U_stratum':'migration_shadow_type'})
            else:
                failures.append({'kind':'unaccounted_option_field','symbol':symbol,'key':key})
    from source_projection import project_omissions
    projections,projection_failures=project_omissions(schema,types,fields,omitted,object_contexts,flatten_cache,commit)
    failures+=projection_failures
    for cycle in cycles:
        cycle['source_omitted_template_occurrences']=[r['id'] for r in projections if cycle['ref'] in r['ref_chain']]
        cycle['instantiation']='replace template object JSON Pointer prefix at each logical-rule depth; preserve discriminator/ref/required context and source-only fields'
    for disposition in field_dispositions:
        field=source_index[disposition['source_field']]
        sid=field['source_id']
        projected_ids=[e['id'] for e in projections if sid in e['source_fields']]
        disposition['source_projection_occurrence_ids']=projected_ids
        if field['owner'] in ('GeoIPOptions','GeositeOptions') or any(k in field['owner'] for k in ('Legacy','removed','ShadowsocksR')):
            disposition['classification']='migration_shadow_type';disposition['U']=False
        elif field['owner']=='_PlainRuleSetCompat' and field['json_key']=='version':
            disposition['classification']='external_rule_set_document_version';disposition['U']='external_asset_format'
        elif field['json_key'] and field['json_key']!='-' and field['tags'].get('schema')!='omit':
            if disposition['schema_occurrence_ids']:disposition['classification']='source_context_schema_occurrences'
            elif projected_ids:disposition['classification']='valid_omitted_subtree_occurrences'
            else:failures.append({'kind':'no_contextual_option_field_occurrence','symbol':field['symbol']})
    # Every composition child and every referenced template is visible, never
    # reduced to one representative branch or shared-field symbol.
    branch_nodes={p for p in schema_nodes if re.search(r'/(oneOf|anyOf|allOf|prefixItems)/\d+$',p)}
    covered_branches={e['schema_pointer'] for e in entries if e['kind']=='branch'}
    for p in sorted(branch_nodes-covered_branches):failures.append({'kind':'uncovered_schema_branch','schema_pointer':p})
    stats_dispositions=dict(collections.Counter(d['classification'] for d in field_dispositions))
    stats={'schema_nodes':len(schema_nodes),'expanded_entries':len(entries),'schema_field_occurrences':sum(e['kind']=='field' for e in entries),
           'branch_occurrences':sum(e['kind']=='branch' for e in entries),'recursive_cycle_edges':len(cycles),
           'option_types':len(types),'option_source_fields':len(fields),'schema_omitted_fields':len(omitted),
           'valid_schema_omitted_source_fields':sum(o['U'] is True for o in omitted),
           'removed_or_no_effect_legacy_source_fields':sum(o['U'] is False for o in omitted),
           'source_omitted_field_occurrences':len(projections),
           'U_registered_types':sum(r['U'] for r in registry),'M_registered_types':sum(r['M'] for r in registry),
           'schema_fields_M_with_fixed_positive_documentation':sum(e['kind']=='field' and e['M'] is True for e in entries),
           'schema_fields_M_inferred_candidate':sum(e['kind']=='field' and e['M'] is None for e in entries),
           'cross_platform_schema_fields':sum(e['kind']=='field' and e['M'] is False for e in entries),
           'unreachable_schema_nodes':len(unreachable),'failures':len(failures)}
    return {'format_version':1,'target_tag':'v1.14.2','commit':commit,'schema_sha256':digest(encode(schema)),
      'schema_input_sha256':digest((CANDIDATE/'schema.json').read_bytes()),
      'counting_contract':{'schema_fields':'one property occurrence per JSON Pointer pattern AND complete type/composition/ref context; repeated uses count separately',
                          'compatibility_fields':'source symbols omitted by schema; accepted parse is separate from runtime effect',
                          'recursive':'finite templates plus explicit cycle edges; no depth cutoff',
                          'U':'union of schema occurrences, source/registry evidence and schema-omitted compatibility stratum; migration separated',
                          'M':'conditional macOS source capability, retains needed build/platform/permission; runtime unverified',
                          'B':'actual build tags, active vs stub registration, and schema presence separately; schema presence is not runtime proof'},
      'identities':identities,'registry':registry,'registry_graph':graph,'schema_types':schema_types,
      'schema_nodes':schema_nodes,'entries':entries,'cycles':cycles,'unreachable_schema_nodes':unreachable,
      'source_fields':source_index,'source_field_dispositions':field_dispositions,'schema_omissions':omitted,
      'source_only':source_only,'source_omitted_occurrences':projections,'documentation':docs,'stats':stats,'failures':failures,
      'source_field_coverage':stats_dispositions,'object_source_contexts':object_contexts,
      'external_source_fields':external_fields,
      'complete_structural_catalog':not failures,'R01':'unverified; T0 project acceptance remains separate'}

def verify_blobs(upstream,tree):
    expected={x['path']:x['sha'] for x in tree['tree'] if x['type']=='blob'}
    results=[]
    for f in sorted(upstream.rglob('*')):
        if not f.is_file():continue
        rel=f.relative_to(upstream).as_posix();data=f.read_bytes()
        results.append({'path':rel,'git_blob_sha1':blob_digest(data),'expected_git_blob_sha1':expected.get(rel),
                        'matches':blob_digest(data)==expected.get(rel),'sha256':digest(data),'bytes':len(data)})
    return results

def verify_inputs(schema,ast,tree,commit_meta,commit,probes,upstream):
    failures=[]
    root_tree=json.loads((CANDIDATE/'metadata/root-tree.json').read_text())
    if commit_meta.get('sha')!=commit or commit_meta.get('tree',{}).get('sha')!=root_tree.get('sha') or tree['tree']!=root_tree['tree']:
        failures.append({'kind':'commit_tree_identity_mismatch'})
    if tree.get('truncated'):failures.append({'kind':'truncated_git_tree'})
    schema_probe=next(r for r in probes['probes'] if r['label']=='candidate.schema')
    if digest((CANDIDATE/'schema.json').read_bytes())!=schema_probe['sha256']:
        failures.append({'kind':'schema_input_probe_hash_mismatch'})
    if schema!=json.loads((CANDIDATE/'schema.json').read_text()):
        failures.append({'kind':'schema_object_input_mismatch'})
    identity=build_identity(probes)['candidate']
    if identity['revision']!=commit:failures.append({'kind':'binary_revision_commit_mismatch'})
    if identity['binary_sha256']!=digest((CANDIDATE/'binary/sing-box').read_bytes()):
        failures.append({'kind':'binary_probe_hash_mismatch'})
    ast_paths={f['path'] for f in ast['files']}
    production={p.relative_to(upstream).as_posix() for p in upstream.rglob('*.go') if '_test' not in p.name}
    if ast_paths!=production:failures.append({'kind':'ast_production_scope_mismatch','missing':sorted(production-ast_paths),'extra':sorted(ast_paths-production)})
    for f in ast['files']:
        if digest((upstream/f['path']).read_bytes())!=f.get('sha256'):
            failures.append({'kind':'stale_or_wrong_ast_source','path':f['path']})
    # ALL option declarations in the fixed tree are required, independently of
    # whatever a selected binary chooses to emit in its schema.
    expected_options={x['path'] for x in tree['tree'] if x['type']=='blob' and x['path'].startswith(('option/','include/','schema/','constant/')) and x['path'].endswith('.go') and '_test' not in x['path']}
    for path in sorted(expected_options-production):failures.append({'kind':'required_source_file_not_acquired','path':path})
    return failures

def main():
    p=argparse.ArgumentParser()
    p.add_argument('--output',type=pathlib.Path,default=CANDIDATE/'catalog.json')
    p.add_argument('--strict',action='store_true')
    args=p.parse_args()
    tag=json.loads((CANDIDATE/'metadata/tag.json').read_text())
    commit=tag['object']['sha']
    schema=json.loads((CANDIDATE/'schema.json').read_text())
    ast=json.loads((EVIDENCE/'go-ast.json').read_text())
    probes=json.loads(sorted(EVIDENCE.glob('probes-*.json'))[-1].read_text())
    compatibility=json.loads(sorted(EVIDENCE.glob('compatibility-format-*.json'))[-1].read_text())
    result=catalog(schema,ast,CANDIDATE/'upstream',commit,probes,compatibility)
    tree=json.loads((CANDIDATE/'metadata/tree.json').read_text())
    commit_meta=json.loads((CANDIDATE/'metadata/commit.json').read_text())
    result['failures']+=verify_inputs(schema,ast,tree,commit_meta,commit,probes,CANDIDATE/'upstream')
    blobs=verify_blobs(CANDIDATE/'upstream',tree)
    result['source_blob_verification']={'tree_truncated':tree.get('truncated'),'blobs':blobs,'all_match':all(b['matches'] for b in blobs)}
    if tree.get('truncated'):result['failures'].append({'kind':'truncated_git_tree'})
    for b in blobs:
        if not b['matches']:result['failures'].append({'kind':'git_blob_mismatch','path':b['path']})
    result['stats']['failures']=len(result['failures'])
    result['complete_structural_catalog']=not result['failures']
    args.output.parent.mkdir(parents=True,exist_ok=True)
    args.output.write_bytes(encode(result))
    print(json.dumps({'output':str(args.output),'sha256':digest(args.output.read_bytes()),'stats':result['stats'],'failures':result['failures']},ensure_ascii=False))
    if args.strict and result['failures']:sys.exit(1)

if __name__=='__main__':main()
