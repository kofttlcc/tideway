"""Versioned per-ID source M and leaf/container sensitivity refinements.

Accepted base bytes/IDs are never modified. Consumer links are typed AST syntax
evidence; source applicability, build availability and runtime stay separate.
"""
import collections
import functools
import re
import sys
from common import ROOT, BASE, REFINEMENT, EVIDENCE, CATALOG_SHA, COMMIT, base_catalog, read, save, source, digest
from policy import explicit, pure_family, result
from selectors import SelectorResolver
from sensitivity_refs import REVIEWED_REFERENCES

sys.path.insert(0,str(ROOT/'scripts/catalog'))
from generate import build_eval, build_features

SECRET_KEYS={'password','passwords','key','client_key','private_key','pre_shared_key','preshared_key','secret','token',
 'api_key','api_token','access_key','access_key_secret','account_key','authorization','auth_key','auth_token','access_token',
 'static_key','session_token','refresh_token','secret_key','secret_id','key_id','decryption_key','encryption_key','user_password',
 'secret_access_key','auth_password','passphrase','username_password','hmac_key','control_key','private_key_passphrase',
 'psk','userkey','mesh_psk','mac_key','origin_ca_key','mca_key','auth_str'}
SECRET_REFS={'key_path','client_key_path','private_key_path','static_key_path','control_key_path','password_path','secret_path','mesh_psk_file','mca_key_path'}
PUBLIC_KEYS={'certificate','certificates','client_certificate','certificate_path','client_certificate_path',
 'certificate_public_key_sha256','public_key','public_key_path','peer_public_key','peer_fingerprint','crl_path'}
AMBIGUOUS={'headers','auth','users','credentials','cookies','cookie','form','data','value','extra_headers'}

ROOT_CATEGORIES={'/inbounds/*':'inbounds','/outbounds/*':'outbounds','/endpoints/*':'endpoints',
    '/services/*':'services','/dns/servers/*':'dns.servers','/certificate_providers/*':'certificate_providers'}

def registry_category(branch):
    category=ROOT_CATEGORIES.get(branch['at'])
    if category:return category
    # Inline provider instances inherit their own registry conditions in addition
    # to the surrounding inbound/service. Do not match unrelated type strings.
    if branch['at'].endswith('/certificate_provider') and branch['schema_pointer'].startswith('#/$defs/CertificateProviderReference/'):
        return 'certificate_providers'
    return None

def resolve_chain(resolver,fields,typ,names):
    for name in names:
        resolution=resolver.resolve(typ,name)
        sid=resolution['source_id']
        if not sid:break
        yield sid,resolution
        next_names=re.findall(r'[A-Za-z_]\w*',fields[sid]['type'].lstrip('*'))
        typ=next_names[0] if next_names else ''

def sensitivity(field,row):
    key=field.get('json_key') or row['json_pointer_pattern'].rsplit('/',1)[-1]
    key=key.casefold()
    constraints=row.get('constraints',{})
    pointer=row['json_pointer_pattern']
    type_=field.get('type',field.get('go_type',''))
    is_object=constraints.get('type')=='object' or type_.lstrip('*').startswith('map[')
    owner=field.get('owner','')
    auth_uuid=key=='uuid' and owner in {'VMessOutboundOptions','VMessUser','VLESSOutboundOptions','VLESSUser','TUICOutboundOptions','TUICUser'}
    reviewed_reference=REVIEWED_REFERENCES.get((owner,key))
    extra_evidence=[]
    if reviewed_reference:
        value,classification=True,reviewed_reference['classification']
        extra_evidence=reviewed_reference['consumer_evidence']
    elif auth_uuid:
        value,classification=True,'authentication_credential'
        protocol='vmess' if owner.startswith('VMess') else 'vless' if owner.startswith('VLESS') else 'tuic'
        inbound=owner.endswith('User')
        line=(74 if protocol=='vmess' else 65 if protocol=='vless' else 98) if inbound else (102 if protocol=='vmess' else 91 if protocol=='vless' else 82)
        extra_evidence=[source('protocol/'+protocol+('/inbound.go' if inbound else '/outbound.go'),line)]
    elif key=='auth' and owner in {'HysteriaUser','HysteriaOutboundOptions'}:
        value,classification=True,'authentication_credential'
    elif key=='auth' and owner in {'OpenVPNClientEndpointOptions','OpenVPNServerEndpointOptions'}:
        value,classification=False,'ordinary_digest_algorithm_control'
    elif key=='cookie' and owner=='OpenConnectEndpointOptions':
        value,classification=True,'authentication_credential'
    elif key=='key_id' and owner=='ACMEExternalAccountOptions':
        value,classification=False,'external_account_identity; paired mac_key is secret'
    elif key in SECRET_KEYS:
        value,classification=True,'secret_material'
    elif key in SECRET_REFS:
        value,classification=True,'secret_material_reference'
    elif key in PUBLIC_KEYS:
        value,classification=False,'public_certificate_or_key_or_fingerprint'
    elif key in {'key_type','key_direction','server_name','domain_strategy','cipher_suites','curve_preferences','type','tag','provider','enabled','level'}:
        value,classification=False,'ordinary_control_or_enum'
    elif key in AMBIGUOUS:
        value,classification=None,'container_or_user_supplied_content_requires_leaf_review'
    elif is_object:
        value,classification=False,'structured_container'
    elif constraints.get('enum') or constraints.get('const') is not None or constraints.get('type') in {'boolean','integer','number'}:
        value,classification=False,'ordinary_typed_value'
    elif key in {'username','user','email','uuid','path','directory','output','ssid','wifi_ssid','wifi_bssid'}:
        value,classification=False,'identity_or_local_metadata; privacy separate from key secrecy'
    elif key.endswith(('_token','_secret','_password')):
        value,classification=True,'secret_named_leaf'
    else:
        value,classification=False,'ordinary_declared_leaf; arbitrary payload semantics remain separate'
    is_reference=reviewed_reference is not None or key in SECRET_REFS
    reference_metadata=reviewed_reference or ({'reference_target':'may_contain_secret_material',
        'resource_read_policy':'protected_secret_asset; no implicit read authorization'} if is_reference else {})
    return {'leaf_secret':value,'classification':classification,'basis':'exact declared leaf and type/enum plus reviewed reference target source; never ancestor path regex',
            'source_field':field.get('source_id',field.get('symbol')),'source':field.get('url'),'consumer_evidence':extra_evidence,
            'doc_evidence':reference_metadata.get('doc_evidence',[]),'reference_target':reference_metadata.get('reference_target'),
            'value_semantics':'path_reference_only; no token or private-key content inferred in the string' if is_reference else 'declared value; referenced content not inferred',
            'resource_read_policy':reference_metadata.get('resource_read_policy','classification_only; no implicit file or Keychain read authorization'),
            'reference_source_behavior':reference_metadata.get('source_behavior'),
            'display_policy':'mask_by_default' if value is True else 'leaf_review_required' if value is None else 'ordinary_value',
            'contains_sensitive_children':None,'arbitrary_payload_review':'required' if value is None else 'not inferred from parent name'}

def main(output_root=None):
    output_root=output_root or REFINEMENT
    cat=base_catalog();ast=read(EVIDENCE.parent/'v3-s0-a/go-ast.json');scan=read(EVIDENCE/'consumer-ast-scope-aware.json')
    fields=cat['source_fields'];types={t['name']:t for f in ast['files'] if f['path'].startswith('option/') for t in f['types']}
    resolver=SelectorResolver(types,fields)
    actual=build_features(cat['identities']['candidate'])|{'go1.'+str(i) for i in range(1,27)}
    possible=actual|{'with_v2ray_api','with_grpc','with_embedded_tor'}
    file_constraints={f['path']:f['build_constraints'] for f in ast['files']}
    for f in scan['files']:
        p=BASE/'upstream'/f['path']
        if not p.exists():p=REFINEMENT/'supplemental-source/sing-box'/f['path']
        assert digest(p.read_bytes())==f['sha256'],f['path']
        if f['path'] not in file_constraints:
            text=p.read_text();conditions=re.findall(r'^//go:build (.+)$',text,re.M)
            stem=p.stem
            for os_ in ['darwin','linux','windows','android','ios']:
                if stem.endswith('_'+os_) or ('_'+os_+'_') in stem:conditions.append(os_)
            file_constraints[f['path']]=conditions
    consumer=collections.defaultdict(list)
    for hit in scan['hits']:
        if hit['path'].startswith(('option/','schema/','cmd/','include/')):continue
        match=re.search(r'option\.([A-Za-z_]\w*)',hit['parameter_type'])
        if not match:continue
        typ=match.group(1)
        names=hit['selector'][len(hit['parameter'])+1:].split('.')
        for sid,resolution in resolve_chain(resolver,fields,typ,names):
            f=fields[sid];conditions=file_constraints[hit['path']]
            evidence={**hit,'source':source(hit['path'],hit['line']),'go_build_constraints':conditions,
                'actual_candidate_compiles':all(build_eval(c,actual) for c in conditions),
                'possible_Darwin_with_feature_build':all(build_eval(c,possible) for c in conditions),
                'resolution':'parameter option type + exact embedded/alias field; no global same-name matching'}
            evidence['selector_resolution']=resolution
            consumer[sid].append(evidence)
    for sid,hits in consumer.items():
        unique={(h['path'],h['line'],h['selector']):h for h in hits};consumer[sid]=[unique[k] for k in sorted(unique)]
    allrows=cat['entries']+cat['source_omitted_occurrences'];allfields=[r for r in allrows if r['kind'] in {'field','source_omitted_field'}]
    unknown_ids={i for g in read(BASE/'M-follow-up.json')['groups'] for i in g['occurrence_ids']}
    assert len(unknown_ids)==8509
    registry={(r['category'],r['type']):r for r in cat['registry']}
    refinements=[];sensitivity_rows=[];family_groups=collections.defaultdict(lambda:{'source_field_ids':set(),'occurrence_ids':[]});corrections=[]
    effective_overrides={'sb142-e1d59479fce886b01a3916c5':'sb142-1b1cc2959580cf7f56a498be','sb142-9444665d35442bef4f987fbc':'sb142-32c6878a4b91c6658eb7fe91'}
    for row in allfields:
        effective_ids=[effective_overrides[row['id']]] if row['id'] in effective_overrides else row['source_fields']
        source_fields=[fields[s] for s in effective_ids if s in fields]
        if row['id'] in effective_overrides:
            correction={'id':row['id'],'json_pointer_pattern':row['json_pointer_pattern'],'type_branches':row['type_branches'],
                'base_source_candidates':row['source_fields'],'effective_source_fields':effective_ids,
                'shadowed_source_fields':[i for i in row['source_fields'] if i not in effective_ids],
                'base_tag_reference_kinds':row['tag_reference_kinds'],'effective_tag_reference_kinds':['outbound'],
                'reason':'Go direct Detour shadows promoted ListenOptions.Detour; direct JSON/reference tag is outbound',
                'source':[source(fields[i]['path'],fields[i]['line']) for i in row['source_fields']],
                'selector_resolution':resolver.resolve(source_fields[0]['owner'],'Detour'),'base_unchanged':True,'T0_authorized_refinement':True}
            corrections.append(correction)
        external=[dict(cat['external_source_fields'][sid],source_id=sid,owner='auth.User') for sid in row.get('external_source_fields',[])]
        field=source_fields[0] if source_fields else external[0] if external else {'json_key':row['json_pointer_pattern'].rsplit('/',1)[-1],
            'owner':'external_reflected','symbol':row['json_pointer_pattern'],'type':row.get('constraints',{}).get('type','')}
        sensitivity_rows.append({'id':row['id'],'json_pointer_pattern':row['json_pointer_pattern'],
            'type_branches':row['type_branches'],'base_sensitive':row['sensitive'],'sensitivity':sensitivity(field,row)})
        if row['id'] not in unknown_ids:continue
        hits=[h for f in source_fields for h in consumer.get(f['source_id'],[])]
        available=[h for h in hits if h['possible_Darwin_with_feature_build']]
        decision=explicit(field,row)
        if decision is None and external:
            decision=result('P-auth-users','macos_auth_user_source',True,[{'layer':'authentication','condition':'auth.User credentials passed by the selected HTTP/SOCKS/mixed/OpenVPN source; spelling/case retained; actual credentials never read here'}],
                [dict(e,repository='sing') for e in external]+[source('protocol/mixed/inbound.go',55),source('protocol/openvpn/server.go',1)])
        if decision is None and field['owner'].startswith('_') and field['json_key'] in {'type','tag','provider','action'}:
            decision=result('P-discriminator','macos_source_discriminator',True,[{'layer':'branch','condition':'declared native discriminant/tag; selected implementation build/platform conditions remain separate'}],
                [source(field['path'],field['line']),source('option/options.go',89)],'configuration identity/branch selection; not a runtime service proof')
        if decision is None and pure_family(field['owner']) and available:
            decision=result('P-typed-consumer','macos_source_typed_consumer',True,[{'layer':'value','condition':'typed consumer and branch prerequisites/validators in exact source; required/default/null/exclusivity not inferred'},
                {'layer':'build','condition':'consumer Go build predicates and selected registry build must hold'}],
                [h['source'] for h in available[:4]])
            if field['owner'].startswith(('OpenVPN','OpenConnect','WireGuard')):
                decision['conditions'].append({'layer':'platform','condition':'userspace endpoint route/socket path vs system device path have separate Darwin permission/stack conditions; no system path executed'})
            if field['owner'].startswith('Tailscale'):
                decision['conditions'].append({'layer':'adapter','condition':'hostname/certificate workflows, optional SSH platform shell/user/host-key callbacks must be integrated; key operations outside this package'})
        if decision is None:
            reason=('No typed consumer for '+field.get('symbol',row['json_pointer_pattern'])+' was resolved in fixed acquired production source; declaration '+field.get('path','external auth.User')+':'+str(field.get('line','unknown'))+'; need exact option-to-runtime conversion/dependency effect' if not hits else
                'Typed consumer located for '+field.get('symbol',row['json_pointer_pattern'])+' at '+', '.join(h['path']+':'+str(h['line'])+' '+h['function'] for h in hits[:4])+
                '; declaration '+field.get('path','external')+':'+str(field.get('line','unknown'))+'; field-specific Darwin effect/constructor branch or delegated dependency requires reviewed evidence')
            decision=result('P-specific-pending','field_effect_source_review_pending',None,[{'layer':'missing-evidence','condition':reason}],
                [source(field['path'],field['line'])] if 'path' in field else [],'unverified; no exclusion from U')
            decision['specific_missing_evidence']=reason
        branch_evidence=[]
        for branch in row['type_branches']:
            category=registry_category(branch);kind=branch.get('discriminators',{}).get('type')
            reg=registry.get((category,kind))
            if reg:
                branch_evidence.append({'at':branch['at'],'category':category,'type':kind,'registry_id':reg['id'],
                    'registry_M_source':reg['M'],'candidate_active_registration':reg['builds']['candidate']['active_registration'],
                    'evidence':reg['evidence']})
                if reg['M'] is False:
                    decision=result('P-registry-os','other_os_only',False,[{'layer':'OS','condition':'selected registry source branch unavailable on Darwin'}],
                        [e for e in reg['evidence']])
        if decision['M_source'] is None and not decision.get('specific_missing_evidence'):
            reason=(field.get('symbol',row['json_pointer_pattern'])+'; declaration '+field.get('path','external')+':'+str(field.get('line','unknown'))+
                '; '+ '; '.join(c['condition'] for c in decision['conditions'])+
                '; reviewed consumer anchors '+(', '.join(h['path']+':'+str(h['line'])+' '+h['function'] for h in hits[:4]) if hits else 'not resolved'))
            decision['specific_missing_evidence']=reason
        source_only=row['kind']=='source_omitted_field'
        if source_only and decision['execution_effect'].startswith('conditional'):
            decision['execution_effect']=row['disposition']['semantic_effect']
        entry={'id':row['id'],'json_pointer_pattern':row['json_pointer_pattern'],'type_branches':row['type_branches'],
            'base_source_field_ids':row['source_fields'],'effective_source_field_ids':effective_ids,'source_owner':field['owner'],'symbol':field.get('symbol'),
            'external_source_field_ids':row.get('external_source_fields',[]),
            'base_M':None,'U_retained':True,'decision':decision,'branch_evidence':branch_evidence,
            'consumer_evidence_refs':sorted({f['source_id'] for f in source_fields if consumer.get(f['source_id'])}),
            'B_candidate_source':{'consumer_compiled':any(h['actual_candidate_compiles'] for h in hits) if hits else None,
                'registry_branches':[{'registry_id':b['registry_id'],'active':b['candidate_active_registration']} for b in branch_evidence],
                'basis':'fixed source Go conditions and actual binary tags; not runtime execution'},
            'semantic_states':{'required':'unverified unless exact cited validator; never Go pointer inference',
                'null':'typed/custom codec field-specific; G03 observations cover named cases only',
                'default':'unverified unless exact cited source; omitempty is not a default',
                'reference':'declaration tags + source consumers; existence/cycles/integration separately unverified'},
            'source_only_disposition':row.get('disposition'),'runtime':'unverified','core_check':'unverified','GUI':'unimplemented'}
        refinements.append(entry)
        family_groups[field['owner']]['source_field_ids'].update(effective_ids);family_groups[field['owner']]['occurrence_ids'].append(row['id'])
    assert {r['id'] for r in refinements}==unknown_ids and len(refinements)==8509
    sensitivity_byid={r['id']:r for r in sensitivity_rows};rowbyid={r['id']:r for r in allrows}
    descendant=collections.defaultdict(list)
    for r in allrows:
        if r.get('parent'):descendant[r['parent']].append(r['id'])
    @functools.lru_cache(None)
    def descendant_secret(id):
        states=[]
        for child in descendant.get(id,[]):
            if child in sensitivity_byid:states.append(sensitivity_byid[child]['sensitivity']['leaf_secret'])
            states.append(descendant_secret(child))
        return True if True in states else None if None in states else False
    for row in sensitivity_rows:
        child_state=descendant_secret(row['id'])
        if row['sensitivity']['leaf_secret'] is None and child_state is False:child_state=None
        row['sensitivity']['contains_sensitive_children']=child_state
        if child_state is True and row['sensitivity']['leaf_secret'] is False:
            row['sensitivity']['classification']='structured_container'
        row['sensitivity']['container_policy']='retain_structure_and_mask_sensitive_leaves' if child_state is True else 'review_arbitrary_children' if child_state is None else 'no_declared_sensitive_descendant'
    families=[{'owner':owner,'source_field_ids':sorted(g['source_field_ids']),'occurrence_ids':sorted(g['occurrence_ids'])} for owner,g in sorted(family_groups.items())]
    counts=collections.Counter(r['decision']['classification'] for r in refinements)
    save(output_root/'M-refinement.json',{'base_catalog_sha256':CATALOG_SHA,'original_unknown_count':8509,
        'counts':dict(counts),'M_source_values':{str(v):sum(r['decision']['M_source'] is v for r in refinements) for v in [True,False,None]},
        'occurrences':sorted(refinements,key=lambda r:r['id']),'families':families,'every_original_ID_retained':True,
        'runtime':'unverified','R01_R13':'unverified','claim_boundary':'conditional source membership; field validators/defaults/null/dependency effect and actual adapters stay at their stated evidence levels'})
    save(output_root/'consumer-evidence.json',{'base_catalog_sha256':CATALOG_SHA,'source_fields':dict(sorted(consumer.items())),
        'typed_AST_resolution':'exact parameter alias/embedded field; nested traversal resets type at each field; unsupported indexing/lambda flow not guessed',
        'file_constraints':file_constraints})
    save(output_root/'source-resolution-reference-refinement.json',{'base_catalog_sha256':CATALOG_SHA,'corrections':corrections,
        'original_IDs_and_U_preserved':True,'applies_before_consumer_M_and_GUI_reference_resolution':True,
        'actual_collision_audit':str(EVIDENCE/'selector-validation.json')})
    save(output_root/'sensitivity-refinement.json',{'base_catalog_sha256':CATALOG_SHA,'field_count':len(sensitivity_rows),
        'fields':sorted(sensitivity_rows,key=lambda r:r['id']),'material_values_read':False,'base_flags_unchanged':True,
        'ordinary_parent_regex_false_positives_corrected':sum(r['base_sensitive'] and r['sensitivity']['leaf_secret'] is False for r in sensitivity_rows)})
    print(dict(counts));print('M', {str(v):sum(r['decision']['M_source'] is v for r in refinements) for v in [True,False,None]})
    print('Sensitive rows',len(sensitivity_rows),'families',len(families),'typed source symbols',len(consumer))

if __name__=='__main__':main()
