#!/usr/bin/env python3
"""Generate an independent, closed 1.14.1 UI profile from verified inputs.

Structural algorithms are shared. Source annotations are rebound only when the
actual declaration or cited public source span agrees. A3/A4 consumer closure
for the different sing dependency is deliberately not inherited.
"""
from pathlib import Path
import collections, copy, hashlib, importlib.util, json, sys

ROOT=Path(__file__).resolve().parents[2]
BASE=ROOT/'Vendor/candidates/sing-box-1.14.1'
OLD=ROOT/'Vendor/candidates/sing-box-1.14.2'
PROFILE=ROOT/'scripts/native-versions/profiles/official-1.14.1'
EVIDENCE=ROOT.parents[2]/'docs/evidence/full-v3-versions-1'
COMMIT='1ac1a339cb1223e9c70eae14c44411c75033c02d'
DEP='ef37987fa0bee9702bd086f6ca728c3d61d26eac'
VERSION='s2-catalog-1.0.0'

def sha(raw):return hashlib.sha256(raw).hexdigest()
def encode(v):
    from exact import dumps
    return (dumps(v,sort_keys=True,indent=2)+'\n').encode()
def write(path,raw):
    path.parent.mkdir(parents=True,exist_ok=True)
    if path.exists():
        before=path.read_bytes()
        if before!=raw:
            if '--revise-generated' not in sys.argv:raise ValueError('generated profile changed; preserve first output: '+str(path))
            # Explicit rebuild of this packet's own derived files. Preserve the
            # prior bytes under their digest before replacing the derived file.
            if not (path.is_relative_to(PROFILE) or path.is_relative_to(BASE/'profile-inputs') or path.is_relative_to(EVIDENCE)):
                raise ValueError('rebuild cannot replace an acquired/frozen input: '+str(path))
            backup=ROOT.parent/'generated-prior'/sha(before)/path.name
            backup.parent.mkdir(parents=True,exist_ok=True)
            if not backup.exists():
                with backup.open('xb') as f:f.write(before)
            assert backup.read_bytes()==before
            path.write_bytes(raw)
    else:
        with path.open('xb') as f:f.write(raw)
def save(path,value):write(path,encode(value))
def module(name,path):
    spec=importlib.util.spec_from_file_location(name,path);m=importlib.util.module_from_spec(spec)
    sys.modules[name]=m;spec.loader.exec_module(m);return m
def binding(row):
    return (row['kind'],row['json_pointer_pattern'],row.get('schema_pointer'),
            json.dumps(row.get('type_branches',[]),sort_keys=True),json.dumps(row.get('source_type_context',[]),sort_keys=True))
def field_binding(f):return (f['path'],f['symbol'],f['type'],f['raw_tag'])

def main():
    cat=json.loads((BASE/'catalog.json').read_text());old=json.loads((OLD/'catalog.json').read_text())
    assert cat['commit']==COMMIT and cat['target_tag']=='v1.14.1' and not cat['failures']
    rows=cat['entries']+cat['source_omitted_occurrences'];oldrows=old['entries']+old['source_omitted_occurrences']
    bybinding=collections.defaultdict(list)
    for r in rows:bybinding[binding(r)].append(r)
    mapping={}
    for r in oldrows:
        matches=bybinding[binding(r)]
        if len(matches)!=1:raise ValueError('unambiguous full structure binding required: '+r['id'])
        mapping[r['id']]=matches[0]['id']
    newfields={field_binding(f):(id,f) for id,f in cat['source_fields'].items()}
    fieldmap={}
    for id,f in old['source_fields'].items():
        match=newfields.get(field_binding(f))
        if match:fieldmap[id]=match[0]
    # Every source field pin originates from the verified 1.14.1 tree.
    for f in cat['source_fields'].values():
        path=BASE/'upstream'/f['path'];assert path.is_file() and not path.is_symlink()
        assert f['url'].startswith('https://github.com/SagerNet/sing-box/blob/'+COMMIT+'/')
    refinement=BASE/'profile-inputs';refinement.mkdir(parents=True,exist_ok=True)
    sys.path.insert(0,str(ROOT/'scripts/catalog/runtime_v2'))
    from reader import Catalog
    oldreader=Catalog(OLD/'runtime/s2-catalog-2','529d3ecebbd56af037cca2d985d4b7b556c7aa72fd54c97f5f155bdbefb74ed9')
    oldsens=oldreader.source('sensitivity-refinement')
    sensitivity=[];retained=0;unknown=0
    bynew={r['id']:r for r in rows};byold={r['id']:r for r in oldrows}
    for prior in oldsens['fields']:
        new=bynew[mapping[prior['id']]]
        # Bind the classification to equal Go declaration type/tag/name, not ID
        # substitution or a version-label rewrite. No consumer closure copied.
        before=byold.get(prior['id'])
        equal=bool(before and before['source_fields'] and
                   all(s in fieldmap for s in before['source_fields']) and
                   {fieldmap[s] for s in before['source_fields']}==set(new['source_fields']))
        if equal:
            value=copy.deepcopy(prior['sensitivity']);retained+=1
            value['classification_basis']='equal Go declaration type/tag/name in verified 1.14.1 source; classification only'
        else:
            unknown+=1;value={'leaf_secret':bool(new.get('sensitive')),
                'classification':'unknown_review','display_policy':'masked_pending_review',
                'resource_read_policy':'classification_only; no implicit file or Keychain read authorization'}
        sensitivity.append({'id':new['id'],'sensitivity':value})
    save(refinement/'sensitivity-refinement.json',{'fields':sensitivity,'sourceVersion':'v1.14.1','classificationOnly':True})
    pending=[r for r in rows if r['M'] is None]
    save(refinement/'M-refinement.json',{'occurrences':[{'id':r['id'],'decision':{'M_source':None,'basis':r['M_basis'],'runtime':'unverified'},
        'B_candidate_source':{'basis':'1.14.1 actual build tags and structural registration; per-field effects unverified','runtime':'unverified'},
        'branch_evidence':[],'consumer_evidence_refs':r['source_fields']} for r in pending]})
    save(refinement/'source-resolution-reference-refinement.json',{'corrections':[],'sourceVersion':'v1.14.1','priorConsumerClosureInherited':False})
    for name in ['consumer-evidence','M-follow-up-refined','g03-semantics','g03-phase-refinement','g03-claim-boundaries']:
        save(refinement/(name+'.json'),{'sourceVersion':'v1.14.1','status':'unverified','records':[],
            'claim':'Different dependency consumer investigation is not inherited from 1.14.2.'})
    source_files=[]
    for p in sorted((BASE/'upstream').rglob('*')):
        if p.is_file():source_files.append({'kind':'file','path':str(p.relative_to(ROOT)),'bytes':p.stat().st_size,'sha256':sha(p.read_bytes())})
    for p in sorted((BASE/'dependency/sing').rglob('*')):
        if p.is_file():source_files.append({'kind':'file','path':str(p.relative_to(ROOT)),'bytes':p.stat().st_size,'sha256':sha(p.read_bytes())})
    save(refinement/'source-manifest.json',{'sourceVersion':'v1.14.1','commit':COMMIT,'dependencyCommit':DEP,'artifacts':source_files})
    save(refinement/'annotation-manifest.json',{'sourceVersion':'v1.14.1','artifacts':[],'A2ClosureInherited':False})
    # Pure pool/index builder. Its historical immutable 1.14.2 implementation
    # remains unchanged; the new profile uses independent explicit inputs.
    sys.path.insert(0,str(ROOT/'scripts/catalog/runtime'))
    common=module('common',ROOT/'scripts/catalog/runtime/common.py')
    project=module('c2profileproject',ROOT/'scripts/catalog/runtime/project.py')
    inputs={'base_catalog':BASE/'catalog.json','schema':BASE/'schema.json',
            'S0_manifest':refinement/'source-manifest.json','A2_manifest':refinement/'annotation-manifest.json',
            **{name:(refinement/(name+'.json')) for name in ['source-resolution-reference-refinement','M-refinement','sensitivity-refinement',
                'consumer-evidence','M-follow-up-refined','g03-semantics','g03-phase-refinement','g03-claim-boundaries']}}
    descriptors={name:{'path':str(path.relative_to(ROOT)),'bytes':path.stat().st_size,'sha256':sha(path.read_bytes())} for name,path in inputs.items()}
    counts={'occurrences':len(rows),'fields':sum(r['kind'] in ['field','source_omitted_field'] for r in rows),
            'branches':cat['stats']['branch_occurrences'],'schema_nodes':len(cat['schema_nodes']),'recursive_edges':len(cat['cycles']),
            'active_registry':sum(r['status']=='effective_registered' for r in cat['registry']),
            'removed_registry':sum(r['status']=='removed_stub' for r in cat['registry']),
            'sourceUnknown':sum(r['M'] is None and r['kind'] in ['field','source_omitted_field'] for r in rows)}
    profile_evidence=refinement/'evidence';save(profile_evidence/'acceptance-contract.json',{'counts':counts})
    project.INPUTS=inputs;project.EVIDENCE=profile_evidence;project.verify_inputs=lambda:copy.deepcopy(descriptors)
    output=BASE/'runtime/s2-catalog-2'
    if not (output/'contract.json').exists():project.project(output)
    # Version-specific private reader copy: algorithms/API unchanged, closed
    # constants independently generated and pinned by this profile.
    runtime=PROFILE/'runtime';runtime.mkdir(parents=True,exist_ok=True)
    for name in ['exact.py','wire_v2.py']:
        source=ROOT/('scripts/catalog/runtime/'+name if name=='exact.py' else 'scripts/catalog/runtime_v2/'+name)
        write(runtime/name,source.read_bytes())
    f=(ROOT/'scripts/catalog/runtime/format_contract.py').read_text()
    for name,value in [('CATALOG_SHA',descriptors['base_catalog']['sha256']),('A2_MANIFEST_SHA',descriptors['A2_manifest']['sha256']),
                       ('S0_MANIFEST_SHA',descriptors['S0_manifest']['sha256']),('SENSITIVITY_SHA',descriptors['sensitivity-refinement']['sha256'])]:
        import re
        f=re.sub(name+"='[a-f0-9]{64}'",name+"='"+value+"'",f)
    write(runtime/'format_contract.py',f.encode())
    reader=(ROOT/'scripts/catalog/runtime/reader.py').read_text().replace('len(self.index[\'pending_source_M_IDs\'])!=708',"len(self.index['pending_source_M_IDs'])!="+str(len(pending)))
    reader=reader.replace("len(set(self.index['pending_source_M_IDs']))!=708","len(set(self.index['pending_source_M_IDs']))!="+str(len(pending)))
    write(runtime/'reader.py',reader.encode())
    # New reader has no 1.14.2 A3/A4 overlay. It presents source declarations
    # and explicit unknown consumer effects through the same private wire.
    from_text=(ROOT/'scripts/native-versions/profile_reader.py').read_bytes()
    write(runtime/'reader_v2.py',from_text)
    save(PROFILE/'id-map.json',{'format':1,'from':'official-1.14.2','to':'official-1.14.1',
        'mapping':mapping,'bijection':len(set(mapping.values()))==len(mapping),
        'source':'equal kind/path/schema/complete branch context; all IDs bind fresh actual 1.14.1 catalog'})
    cycles={}
    for prior in old['cycles']:
        candidates=[r for r in cat['cycles'] if r['at']==prior['at'] and r['ref']==prior['ref'] and r['stack']==prior['stack']]
        if len(candidates)!=1 or mapping[prior['from_entry']]!=candidates[0]['from_entry']:
            raise ValueError('recursive edge context changed: '+prior['id'])
        if [mapping[id] for id in prior['source_omitted_template_occurrences']]!=candidates[0]['source_omitted_template_occurrences']:
            raise ValueError('recursive source-only fields changed: '+prior['id'])
        cycles[prior['id']]=candidates[0]['id']
    save(PROFILE/'recursive-id-map.json',{'format':1,'from':'official-1.14.2','to':'official-1.14.1',
        'mapping':cycles,'bijection':len(set(cycles.values()))==3,'source':'equal recursive ref/path/stack/from-entry/source-only template bindings'})
    registries={}
    for prior in old['registry']:
        candidates=[r for r in cat['registry'] if r['category']==prior['category'] and r['type']==prior['type'] and r['status']==prior['status']]
        if len(candidates)!=1:raise ValueError('registry type/status binding changed: '+prior['id'])
        registries[prior['id']]=candidates[0]['id']
    save(PROFILE/'registry-id-map.json',{'format':1,'from':'official-1.14.2','to':'official-1.14.1',
        'mapping':registries,'bijection':len(set(registries.values()))==75,'source':'equal actual category/type/status registry bindings'})
    # Rebind each policy evidence span against real 1.14.1 bytes. Missing or
    # changed dependency spans stay unresolved, never promote source closure.
    omitted=[];rebound=[]
    def source_ref(oldref):
        path=oldref['path'];relative=None
        if '/upstream/' in path:relative=path.split('/upstream/',1)[1]
        elif '/source/sing-box/' in path:relative=path.split('/source/sing-box/',1)[1]
        elif '/supplemental-source/sing-box/' in path:relative=path.split('/supplemental-source/sing-box/',1)[1]
        if relative is None or not (BASE/'upstream'/relative).is_file():
            omitted.append(path);return None
        before=ROOT/path;after=BASE/'upstream'/relative
        b=before.read_bytes();a=after.read_bytes();start=oldref.get('startLine',1);end=oldref.get('endLine',start)
        span=b.splitlines(keepends=True)[start-1:end];lines=a.splitlines(keepends=True)
        candidates=[i for i in range(len(lines)-len(span)+1) if lines[i:i+len(span)]==span]
        if len(candidates)!=1:omitted.append(path);return None
        first=candidates[0]+1;result={'path':str(after.relative_to(ROOT)),'bytes':len(a),'sha256':sha(a),
            'startLine':first,'endLine':first+len(span)-1,'commit':COMMIT,
            'sourceID':'sing-box:'+relative+':'+str(first)+'-'+str(first+len(span)-1),
            'url':'https://github.com/SagerNet/sing-box/blob/'+COMMIT+'/'+relative+'#L'+str(first)}
        rebound.append(result);return result
    resources=json.loads((ROOT/'scripts/native-forms/resource-location-policy.json').read_text())
    fresh_rules=[]
    for oldrule in resources['rules']:
        rule=copy.deepcopy(oldrule);sources=[source_ref(r) for r in rule['sources']];kept=[s for s in sources if s]
        if not kept:
            # Preserve role classification for text editing, but do not permit
            # a resource read/chooser based on absent per-version authority.
            rule['role']='unknown';rule['sourceStatus']='unknown_review'
        elif any(s is None for s in sources):rule['sourceStatus']='sourceSupportedInferenceOrUnknown'
        rule['sources']=kept
        rule['sourceUnknownOccurrenceIDs']=[mapping[id] for id in rule.get('sourceUnknownOccurrenceIDs',[]) if id in mapping]
        if any(s is None for s in sources):
            rule['sourceUnknownExplanation']='1.14.1 的部分消費端來源尚未核對；保留分類與結構，執行效果未驗證。'
        fresh_rules.append(rule)
    resource_policy={'version':resources['version'],'sourceVersion':'v1.14.1','rules':fresh_rules,
        'fallback':resources['fallback'],'acceptedSourceReview':{'actualCommit':COMMIT,'equalSpanBindings':True,'dependencyClosureInherited':False}}
    save(PROFILE/'resource-location-policy.json',resource_policy)
    refold=json.loads((ROOT/'scripts/native-forms/reference-location-policy.json').read_text());refs={}
    for id,v in refold['references'].items():
        fresh=[source_ref(s) for s in v['sources']]
        if all(fresh):refs[mapping[id]]={**v,'sources':fresh}
        else:omitted.append('reference:'+id)
    save(PROFILE/'reference-location-policy.json',{'version':refold['version'],'sourceVersion':'v1.14.1','references':refs,
        'actualCommit':COMMIT,'evidence':'equal public source spans at actual 1.14.1 commit'})
    shapes=json.loads((ROOT/'docs/evidence/v3-s2-forms-1/source-shape-policy.json').read_text())['shapes'];newshapes={}
    for id,hint in shapes.items():
        if not all(s in fieldmap for s in hint['sourceFieldIDs']):raise ValueError('source shape declaration differs: '+id)
        fields=[fieldmap[s] for s in hint['sourceFieldIDs']]
        newshapes[mapping[id]]={**hint,'sourceFieldIDs':fields,'sourceRefs':[cat['source_fields'][f]['url'] for f in fields],
            'sourceVersion':'v1.14.1','reviewSHA':sha(encode([cat['source_fields'][f] for f in fields]))}
    save(PROFILE/'source-shape-policy.json',{'version':'forms-source-shape-policy-1','sourceVersion':'v1.14.1','shapes':newshapes,
        'actualCommit':COMMIT,'evidence':'equal actual Go field type/tag/name; no inferred required/default/null'})
    # Runtime resource recipe, with exact file set/hash, no stale metadata.
    for name in ['catalog_bridge.py','forms_bridge.py']:
        write(PROFILE/name,(ROOT/'scripts/native-versions'/('profile_bridge.py' if name=='catalog_bridge.py' else 'profile_forms_bridge.py')).read_bytes())
    algorithms=(ROOT/'scripts/native-forms/catalog_bridge.py').read_text().split('def resource_location(',1)[1].split('for line in sys.stdin:\n',1)[0]
    algorithms='def resource_location('+algorithms
    algorithms=algorithms.replace("'catalogManifestSHA256': 'f13a461c15972ed0043ec541439e9dfe81637589cb90748d768c8321fe23b23d'","'catalogManifestSHA256': profile['catalogManifestSHA']")
    algorithms=algorithms.replace("'schemaSHA256': '15133dc518142b7082f120fa7ed08dabb5b28768850e4bebcde67272cbd58d47'","'schemaSHA256': profile['schemaSHA']")
    algorithms=algorithms.replace("catalog.index_view()['current_source_unknown7_IDs']","catalog.index_view()['current_source_unknown_IDs']")
    algorithms=algorithms.replace("ROOT / 'Vendor/candidates/sing-box-1.14.2/runtime/s2-catalog-2/schema.json'","ROOT / profile['catalogRoot'] / 'schema.json'")
    algorithms=algorithms.replace("'accepted CatalogV2 occurrence_view / legacy_occurrence_snapshot / factory workflow'","'actual official 1.14.1 structural catalog and source declarations; consumer effects unverified'")
    write(PROFILE/'forms-algorithms.py',algorithms.encode())
    files={}
    def add(path,role):
        p=ROOT/path;raw=p.read_bytes();files[path]={'path':path,'bytes':len(raw),'sha256':sha(raw),'role':role}
    for p in sorted(output.iterdir()):
        if p.is_file():add(str(p.relative_to(ROOT)),'fixed-catalog')
    for p in sorted(PROFILE.rglob('*')):
        if p.is_file() and p.name not in ['profile.json','manifest.json'] and '__pycache__' not in p.parts:add(str(p.relative_to(ROOT)),'version-profile')
    for source in rebound:add(source['path'],'explicit-public-policy-source')
    contractSHA=sha((output/'contract.json').read_bytes())
    catalog_manifest=sha(encode({'actualCommit':COMMIT,'sourceFiles':source_files,'catalog':descriptors['base_catalog']}))
    profile={'format':1,'id':'official-1.14.1','coreVersion':'1.14.1','coreCommit':COMMIT,'singCommit':DEP,
        'catalogRoot':str(output.relative_to(ROOT)),'moduleRoot':str(runtime.relative_to(ROOT)),
        'contractSHA':contractSHA,'catalogSHA':descriptors['base_catalog']['sha256'],
        'schemaSHA':descriptors['schema']['sha256'],'schemaBytes':descriptors['schema']['bytes'],
        'catalogManifestSHA':catalog_manifest,'counts':counts,
        'files':files,'runtimeModuleCount':len(list(runtime.glob('*.py'))),'catalogFileCount':len(list(output.iterdir())),
        'shapePolicySHA':sha((PROFILE/'source-shape-policy.json').read_bytes()),
        'policySHA':sha((PROFILE/'resource-location-policy.json').read_bytes()),
        'policyBytes':(PROFILE/'resource-location-policy.json').stat().st_size,
        'sourceEvidence':'fresh 1.14.1 source/schema; equal declarations/spans only; no A3/A4 dependency consumer closure inherited'}
    save(PROFILE/'profile.json',profile)
    add(str((PROFILE/'profile.json').relative_to(ROOT)),'closed-profile')
    manifest={'version':'tideway-native-app-resources-2','profileID':profile['id'],'contractSHA256':contractSHA,
        'runtimeModuleCount':profile['runtimeModuleCount'],'catalogFileCount':profile['catalogFileCount'],
        'files':[files[x] for x in sorted(files)],'pythonRequirement':'Python >=3.9 at /usr/bin/python3',
        'runtimeRegistered':False,'networkSettingsChanged':False}
    save(PROFILE/'manifest.json',manifest)
    receipt={'format':1,'freshCatalogSHA256':profile['catalogSHA'],'contractSHA256':contractSHA,
        'resourcesManifestSHA256':sha((PROFILE/'manifest.json').read_bytes()),'policySHA256':profile['policySHA'],
        'catalogManifestSHA256':catalog_manifest,'mappingCount':len(mapping),'counts':counts,
        'sourceClassificationsRebound':retained,'sourceClassificationsUnknown':unknown,
        'sourceSpanReferencesRebound':len(rebound),'sourceReferencesUnresolved':sorted(set(omitted)),
        'structuralEditorComplete':True,'consumerRuntimeGUI':'UNVERIFIED','profile':str((PROFILE/'profile.json').relative_to(ROOT))}
    save(EVIDENCE/'profile-generation-1.14.1.json',receipt);print(json.dumps(receipt,ensure_ascii=False))

if __name__=='__main__':main()
