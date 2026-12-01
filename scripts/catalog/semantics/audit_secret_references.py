"""Finite declaration-only audit; no reference resolution or resource reads."""
import collections
import re
from common import BASE,REFINEMENT,EVIDENCE,CATALOG_SHA,base_catalog,read,save,digest,now
from sensitivity_refs import REVIEWED_REFERENCES

def main():
    cat=base_catalog();current=read(REFINEMENT/'sensitivity-refinement.json')
    before=read(EVIDENCE/'backups/sensitivity-correction-1/Vendor/candidates/sing-box-1.14.2/refinements/s0-a2/sensitivity-refinement.json')
    old={r['id']:r for r in before['fields']};new={r['id']:r for r in current['fields']}
    assert set(old)==set(new) and len(new)==9506
    by_source=collections.defaultdict(list)
    for id,row in old.items():by_source[row['sensitivity']['source_field']].append(id)
    candidate=[]
    for sid,field in cat['source_fields'].items():
        key=field.get('json_key','')
        if not by_source[sid] or not (re.search(r'credential|auth|token|secret|password|key|cookie|seed|identity',key,re.I) or re.search(r'(^|_)(path|file|files)(_|$)',key)):
            continue
        ids=by_source[sid];policy=REVIEWED_REFERENCES.get((field['owner'],key))
        candidate.append({'source_field_id':sid,'symbol':field['symbol'],'owner':field['owner'],'json_key':key,'type':field['type'],
            'declaration':{'path':field['path'],'line':field['line'],'url':field['url']},'occurrence_ids':ids,
            'before_leaf_states':sorted({str(old[id]['sensitivity']['leaf_secret']) for id in ids}),
            'after_leaf_states':sorted({str(new[id]['sensitivity']['leaf_secret']) for id in ids}),
            'review':'exact public-source secret-bearing target confirmed' if policy else 'declaration review; existing classifications retained, no target content inferred',
            'reviewed_reference_evidence':policy,'file_read_authorization':'none from classification; target never resolved or opened'})
    changes=[]
    for id,row in new.items():
        assert row['base_sensitive']==old[id]['base_sensitive']
        if row['sensitivity']['leaf_secret']!=old[id]['sensitivity']['leaf_secret']:
            changes.append({'id':id,'source_field_id':row['sensitivity']['source_field'],'before':old[id]['sensitivity'],'after':row['sensitivity']})
    expected={'sb142-240392dc855c1e3e3be9d82b','sb142-d30a66b8df7421521cdcbcc4','sb142-bb339ced2fdf0806667d9c76','sb142-71069ad6162ad8725808c563'}
    assert {r['id'] for r in changes}==expected
    parents=[{'id':id,'before':old[id]['sensitivity']['contains_sensitive_children'],'after':row['sensitivity']['contains_sensitive_children']}
        for id,row in new.items() if old[id]['sensitivity']['contains_sensitive_children']!=row['sensitivity']['contains_sensitive_children']]
    previous=read(EVIDENCE/'backups/sensitivity-correction-1/docs/evidence/v3-s0-a2/delivery-receipt.json')
    stable_names=['M-refinement.json','consumer-evidence.json','source-resolution-reference-refinement.json','M-follow-up-refined.json','g03-semantics.json','g03-phase-refinement.json','g03-claim-boundaries.json']
    preserved={name:digest((REFINEMENT/name).read_bytes())==previous['overlay_sha256'][name] for name in stable_names}
    assert all(preserved.values())
    save(EVIDENCE/'secret-reference-declaration-audit.json',{'as_of':now(),'base_catalog_sha256':CATALOG_SHA,'scope':'finite source declarations whose exact JSON leaf names name secrets/authentication or a path/file reference',
        'candidate_source_fields':len(candidate),'candidates':candidate,'additional_source_confirmed_omissions':['DERPServiceOptions.ConfigPath','SSMAPIServiceOptions.CachePath'],
        'changed_leaf_IDs':changes,'sensitivity_IDs':9506,'base_flags_preserved':True,'parent_propagation_recomputed':True,'changed_parent_states':parents,
        'leaf_counts':dict(collections.Counter(str(r['sensitivity']['leaf_secret']) for r in new.values())),
        'unchanged_source_M_G03_and_reference_overlays':preserved,'target_string_contains_tokens_inferred':False,
        'actual_reference_targets_resolved_or_read':False,'actual_credentials_or_private_keys_or_Keychain_accessed':False,'core_invocations':0,
        'ordinary_leaf_authorizes_file_read':False,'remaining_arbitrary_payloads':'still leaf_review_required; not automatically ordinary readable assets'})
    print({'candidate_declarations':len(candidate),'changed_leaf_IDs':len(changes),'changed_parent_states':len(parents),'leaf_counts':dict(collections.Counter(str(r['sensitivity']['leaf_secret']) for r in new.values())),'base_regex_corrected':current['ordinary_parent_regex_false_positives_corrected']})

if __name__=='__main__':main()
