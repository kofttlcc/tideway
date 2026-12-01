"""Save an A2 manifest/receipt and verify their bytes and final document links."""
import os
import re
import stat
from pathlib import Path
from common import ROOT,BASE,REFINEMENT,EVIDENCE,BUILD,CATALOG_SHA,COMMIT,SING_COMMIT,read,save,digest,now

def main():
    validation=read(EVIDENCE/'validation.json');assert validation['failed']==0 and validation['targeted_check_count']==71
    baseline=read(EVIDENCE/'baseline.json');entries=[];seen=set();json_count=0
    exclusions={'docs/evidence/v3-s0-a2/manifest.json','docs/evidence/v3-s0-a2/delivery-receipt.json'}
    gate_links={BUILD/'gate-only/assets/link.txt':'public-a.txt',BUILD/'gate-only/linked-assets':'assets'}
    def record(path):
        nonlocal json_count
        rel=str(path.relative_to(ROOT))
        if rel in seen or rel in exclusions:return
        seen.add(rel);info=path.lstat()
        if stat.S_ISLNK(info.st_mode):
            assert path in gate_links,'unexpected symlink '+rel
            assert os.readlink(path)==gate_links[path],'changed owned symlink target '+rel
            entries.append({'path':rel,'kind':'symlink','link_target':os.readlink(path),'followed':False,
              'origin':'Agent-created gate-only fixture pointing to Agent-created public asset; no core invocation'})
        else:
            assert stat.S_ISREG(info.st_mode),rel
            data=path.read_bytes();entries.append({'path':rel,'kind':'file','bytes':len(data),'sha256':digest(data)})
            if path.suffix=='.json' and not rel.startswith('.build/'):
                read(path);json_count+=1
    def walk(root):
        assert not root.is_symlink()
        for current,dirs,files in os.walk(root,followlinks=False):
            for name in list(dirs):
                path=Path(current)/name
                if path.is_symlink():record(path);dirs.remove(name)
            for name in files:record(Path(current)/name)
    for folder in [ROOT/'scripts/catalog/semantics',REFINEMENT,EVIDENCE,
      BUILD/'g03-cases',BUILD/'g03-followup-cases',BUILD/'gate-only',BUILD/'consumer-only',BUILD/'annotation-reproduction']:walk(folder)
    record(BUILD/'scan-consumers');record(ROOT/'docs/implementation/capabilities.md')
    entries.sort(key=lambda v:v['path']);m=read(REFINEMENT/'M-refinement.json')
    manifest={'format_version':1,'as_of':now(),'package':'S0-A2','thread_id':baseline['thread_id'],'T0_thread_id':baseline['T0'],
       'fixed_commit':COMMIT,'dependency_sing_commit':SING_COMMIT,'base_catalog_sha256':CATALOG_SHA,'base_manifest_sha256':baseline['base_manifest_sha256'],
       'scope':'versioned source/semantic overlays and owned G03 raw evidence; original S0-A unchanged except authorized capabilities appendix',
       'artifact_count':len(entries),'artifacts':entries,'JSON_artifacts_parsed':json_count,
       'exclusions':['manifest self','delivery receipt to avoid circular hash','Go cache: not delivery evidence','pre-existing S0-A artifacts: separately fixed original manifest'],
       'symlink_policy':'lstat/readlink only for two known Agent-owned gate counterexamples; never follow links to read target bytes',
       'source_M_counts':m['M_source_values'],'runtime':'unverified','R01_R13':'unverified',
       'non_git':True,'commit_created':False,'model_settings':{'actual':'not exposed; inherited chat settings','changed':False,'child_budget':0},
       'shared_workspace_observations':validation['protected_files'],'validation_sha256':digest((EVIDENCE/'validation.json').read_bytes()),
       'capabilities_final_append_receipt_sha256':digest((EVIDENCE/'capabilities-final-append-receipt.json').read_bytes())}
    save(EVIDENCE/'manifest.json',manifest)
    source_hashes={name:digest((REFINEMENT/name).read_bytes()) for name in ['M-refinement.json','consumer-evidence.json','source-resolution-reference-refinement.json',
      'sensitivity-refinement.json','M-follow-up-refined.json','g03-semantics.json','g03-phase-refinement.json','g03-claim-boundaries.json']}
    sensitivity=read(REFINEMENT/'sensitivity-refinement.json');audit=read(EVIDENCE/'secret-reference-declaration-audit.json')
    delivery={'as_of':now(),'package':'S0-A2','ready_for_T0_review':True,'T0_acceptance':'pending','thread_id':baseline['thread_id'],'T0_thread_id':baseline['T0'],
       'sensitivity_revision':{'version':'correction-1','changed_leaf_IDs':[r['id'] for r in audit['changed_leaf_IDs']],
          'leaf_counts':audit['leaf_counts'],'finite_declaration_audit':160,'resource_target_accessed':False,
          'previous_seal':'backups/sensitivity-correction-1/docs/evidence/v3-s0-a2/delivery-receipt.json',
          'ordinary_leaf_read_authority':False,'path_strings_claimed_to_contain_tokens':False},
       'manifest_sha256':digest((EVIDENCE/'manifest.json').read_bytes()),'validation_sha256':digest((EVIDENCE/'validation.json').read_bytes()),
       'base_catalog_sha256':CATALOG_SHA,'base_manifest_sha256':baseline['base_manifest_sha256'],'original_766_artifacts_preserved':True,
       'original_current_capabilities_difference':'authorized A2 appendix only; original bytes retained as prefix and exact backup; old manifest timepoint not rewritten',
       'overlay_sha256':source_hashes,'source_M_counts':m['M_source_values'],'original_unknown_IDs':8509,'original_unknown_IDs_retained':8509,
       'source_pending_groups':61,'source_pending_IDs':708,'sensitivity_IDs':9506,'authentication_UUID_owners':6,'reference_corrections':2,
       'targeted_checks':{'passed':71,'failed':0,'gate_only':14,'selector':8,'consumer_scan':8,'annotation':41,'annotation_mutants_rejected':16,
          'rerun_this_revision':'annotation and affected final package verification only; no G03, selector or gate rerun'},
       'final_package_checks':{'passed':validation['passed'],'failed':validation['failed']},
       'G03':{'invocations':123,'format':102,'merge':21,'accepted':82,'rejected':41,'fixed_expectations':110,'fixed_expectations_passed':103,
          'fixed_expectations_not_passed':7,'exploratory':13,'raw_inputs':141,'stdout_stderr_and_merge_outputs':263,'all_123_effective_phases_classified':True,
          'not_passed':validation['not_passed'],'HTTP1_serialization_defect':'unfixed; original five expected-success failures and follow-up minimal witness retained',
          'numeric_claim':'only /http_clients/0/max_concurrent_streams version=2 through the fixed HTTP codec/format; no other parser/runtime/product claim'},
       'supplemental_Git_blob_files':63,'core_invocations_after_G03':0,'unverified':validation['unverified'],
       'file_preservation':'no deletions or cleanup; gate-only public symlinks retained with no-follow manifest records',
       'workflow_skill':'/Users/lijt/.agents/skills/project-orchestrator-6-1-sol/SKILL.md','child_budget':0,'additional_delegation_or_messages':False,
       'runtime_acceptance':False,'GUI_implemented':False,'S2_or_S4_started':False,'non_git':True,'commit_created':False,
       'Package.swift_observation':validation['protected_files']['Package.swift'],'Package.swift_writer':'another authorized T1; no restore/rebaseline',
       'protected_scope_checks':'product manifest/binary/patch, main plan, AGENTS, original S0-A receipts/manifests fixed; no whole-workspace unchanged claim',
       'final_readback':{'status':'pending manifest artifacts and final document link verification'}}
    save(EVIDENCE/'delivery-receipt.json',delivery)
    actual_manifest=read(EVIDENCE/'manifest.json');assert actual_manifest==manifest
    assert read(EVIDENCE/'delivery-receipt.json')==delivery
    for item in actual_manifest['artifacts']:
        path=ROOT/item['path']
        if item['kind']=='symlink':assert path.is_symlink() and os.readlink(path)==item['link_target']
        else:
            assert not path.is_symlink();data=path.read_bytes()
            assert len(data)==item['bytes'] and digest(data)==item['sha256'],item['path']
    for rel in validation['final_result_links_for_seal_verification']:read(ROOT/rel)
    for path,body in [(EVIDENCE/'REPRODUCE.md',(EVIDENCE/'REPRODUCE.md').read_text()),(ROOT/'docs/implementation/capabilities.md',(EVIDENCE/'capabilities-append.md').read_text())]:
        for link in re.findall(r'\]\(([^)]+)\)',body):
            if link.startswith(('http:','https:')):continue
            target=Path(link) if link.startswith('/') else path.parent/link
            assert target.exists(),str(target)
    assert digest((BASE/'catalog.json').read_bytes())==CATALOG_SHA
    assert digest((EVIDENCE.parent/'v3-s0-a/manifest.json').read_bytes())==baseline['base_manifest_sha256']
    delivery['final_readback']={'all_manifest_artifacts_verified':True,'manifest_JSON_readback':True,'delivery_receipt_JSON_readback':True,'final_result_links_verified':True}
    save(EVIDENCE/'delivery-receipt.json',delivery)
    assert read(EVIDENCE/'delivery-receipt.json')==delivery
    print({'artifacts':len(entries),'symlinks':sum(e['kind']=='symlink' for e in entries),'manifest_sha256':delivery['manifest_sha256'],
       'delivery_receipt_sha256':digest((EVIDENCE/'delivery-receipt.json').read_bytes()),'all_artifacts_and_final_links_verified':True})

if __name__=='__main__':main()
