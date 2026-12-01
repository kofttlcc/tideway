"""Final scoped file/source/readback verification; no core or upstream execution."""
import ast
import collections
import re
from pathlib import Path
from common import ROOT,BASE,REFINEMENT,EVIDENCE,CATALOG_SHA,COMMIT,SING_COMMIT,read,save,digest,blob_digest,now

def main():
    baseline=read(EVIDENCE/'baseline.json');checks=[]
    def check(id,ok,detail=None):
        assert ok,id
        checks.append({'id':id,'status':'passed','detail':detail})
    check('non-Git-preserved',not (ROOT/'.git').exists())
    check('base-catalog-fixed',digest((BASE/'catalog.json').read_bytes())==CATALOG_SHA)
    old=read(EVIDENCE.parent/'v3-s0-a/manifest.json');base_verified=[]
    backup=(EVIDENCE/'backups/capabilities.pre-s0-a2.md').read_bytes()
    for item in old['artifacts']:
        data=backup if item['path']=='docs/implementation/capabilities.md' else (ROOT/item['path']).read_bytes()
        assert len(data)==item['bytes'] and digest(data)==item['sha256'],item['path']
        base_verified.append(item['path'])
    check('all-766-original-artifacts-preserved-at-fixed-timepoint',len(base_verified)==766,
          'current capabilities original bytes verified by retained backup; authorized appendix verified separately')
    protected={}
    for rel,expected in baseline['sha256'].items():
        actual=digest((ROOT/rel).read_bytes());protected[rel]={'baseline':expected,'current':actual,'matches':actual==expected}
        if rel!='Package.swift':assert actual==expected,rel
    check('protected-product-patch-plan-AGENTS-and-old-receipts-fixed',True,protected)
    cap=(ROOT/'docs/implementation/capabilities.md').read_bytes();append=(EVIDENCE/'capabilities-append.md').read_bytes();receipt=read(EVIDENCE/'capabilities-final-append-receipt.json')
    check('capabilities-original-prefix-and-final-append-exact',cap==backup+append and digest(backup)==baseline['capabilities_sha256'] and
        digest(append)==receipt['append_sha256'] and digest(cap)==receipt['after_sha256'])
    source_count=0
    for repo,record,tree_path,commit in [('sing','supplemental-acquisition.json','metadata/sing-tree.json',SING_COMMIT),
      ('sing-box','supplemental-box-acquisition.json','metadata/box-root-tree.json',COMMIT)]:
        acquisition=read(EVIDENCE/record);tree=read(REFINEMENT/tree_path)
        tree_entries={v['path']:v for v in tree['tree']}
        assert acquisition['commit']==commit and not acquisition['failures'] and not acquisition['key_operation']
        for item in acquisition['files']:
            data=(REFINEMENT/'supplemental-source'/repo/item['path']).read_bytes()
            assert len(data)==item['bytes'] and digest(data)==item['sha256'] and blob_digest(data)==item['git_blob_sha1']==tree_entries[item['path']]['sha'],item['path']
            assert '_test' not in item['path'] and item['path'].endswith('.go')
            source_count+=1
    check('all-63-supplemental-production-Git-blobs-exact',source_count==63)
    scan=read(EVIDENCE/'consumer-ast-scope-aware.json');seen=set()
    for item in scan['files']:
        path=BASE/'upstream'/item['path']
        if not path.exists():path=REFINEMENT/'supplemental-source/sing-box'/item['path']
        assert item['path'] not in seen and digest(path.read_bytes())==item['sha256'],item['path']
        seen.add(item['path'])
    check('all-581-AST-source-files-fresh-and-unique',len(seen)==581)
    targeted={name:read(EVIDENCE/name) for name in ['gate-3-validation.json','selector-validation.json','consumer-scan-validation.json','annotation-validation.json']}
    check('71-targeted-checks-pass',sum(v['passed'] for v in targeted.values())==71 and all(v['failed']==0 for v in targeted.values()),
          {k:{'passed':v['passed'],'failed':v['failed']} for k,v in targeted.items()})
    gate=targeted['gate-3-validation.json']
    check('gate-3-receipt-retained',gate.get('gate_version',gate.get('version'))=='s0-a2-gate-3',
          'rejected gate counterexamples read no asset bytes and execute no core; previously validated receipt, no unchanged rerun')
    m=read(REFINEMENT/'M-refinement.json');follow=read(REFINEMENT/'M-follow-up-refined.json')
    pending={r['id'] for r in m['occurrences'] if r['decision']['M_source'] is None}
    ids=[id for g in follow['groups'] for id in g['occurrence_ids']]
    check('follow-up-708-IDs-in-61-groups-exact',len(ids)==708 and set(ids)==pending and len(follow['groups'])==61)
    raw=[read(EVIDENCE/name) for name in ['g03-raw-results.json','g03-followup-raw-results.json']];cases=[r for record in raw for r in record['cases']]
    check('G03-123-original-invocations-and-seven-failures-retained',len(cases)==123 and sum(r['accepted'] for r in cases)==82 and
        sum(r['counts']['failed_expectations'] for r in raw)==7 and all(not r['executed_check'] and not r['executed_run'] and not r['executed_generate'] and not r['key_operation'] for r in raw))
    semantics=read(REFINEMENT/'g03-semantics.json')
    check('T0-reviewed-G03-semantics-and-receipts-unchanged',digest((REFINEMENT/'g03-semantics.json').read_bytes())=='2ad22a263166c25b3c0c56805141bdcdf56beddf772830ba560a11397fa9a21d' and
       all(digest(Path(r['path']).read_bytes())==r['sha256'] for r in semantics['receipts']))
    phases=read(REFINEMENT/'g03-phase-refinement.json');boundary=read(REFINEMENT/'g03-claim-boundaries.json')
    witness={r['case_id']:r for r in boundary['witnesses']}
    check('phase-refinements-cover-two-merged-tag-errors',phases['all_123_case_phases_classified'] and sum(phases['effective_phase_counts'].values())==123 and
        {r['case_id'] for r in phases['refinements']}=={'merge-identical-tag','merge-same-file-twice'})
    check('numeric-claim-limited-to-exact-HTTP2-field',boundary['exact_observed_field']=='/http_clients/0/max_concurrent_streams' and boundary['selected_version']==2 and
        witness['int64-9007199254740993']['input_value_exact_decimal']=='9007199254740993' and witness['int64-9007199254740993']['output_value_exact_decimal']=='9007199254740992' and
        witness['int64-9007199254740992']['output_value_exact_decimal']=='9007199254740992' and not witness['int64-9223372036854775807']['accepted'])
    parsed=[]
    for folder in [EVIDENCE,REFINEMENT]:
        for path in sorted(folder.rglob('*.json')):
            if path.name in {'manifest.json','delivery-receipt.json','validation.json'}:continue
            read(path);parsed.append(str(path.relative_to(ROOT)))
    for path in sorted((ROOT/'scripts/catalog/semantics').glob('*.py')):ast.parse(path.read_text(),filename=str(path))
    check('all-scoped-JSON-and-Python-syntax-parse',True,{'json_files':len(parsed),'Python_syntax_only':True,'intentional_raw_configuration_fixtures_not_reparsed':True})
    citations=set()
    for row in m['occurrences']:
        for e in row['decision']['evidence']:
            url=e.get('url','')
            match=re.fullmatch(r'https://github.com/SagerNet/(sing-box|sing)/blob/([0-9a-f]{40})/(.+)#L(\d+)',url)
            if match:citations.add(match.groups())
    sensitivity=read(REFINEMENT/'sensitivity-refinement.json')
    for row in sensitivity['fields']:
        state=row['sensitivity']
        for e in state.get('consumer_evidence',[])+state.get('doc_evidence',[]):
            match=re.fullmatch(r'https://github.com/SagerNet/(sing-box|sing)/blob/([0-9a-f]{40})/(.+)#L(\d+)',e.get('url',''))
            if match:citations.add(match.groups())
    audit=read(EVIDENCE/'secret-reference-declaration-audit.json')
    correction_baseline=read(EVIDENCE/'sensitivity-correction-baseline.json')
    for item in correction_baseline['files']:
        data=(ROOT/item['backup']).read_bytes()
        assert len(data)==item['bytes'] and digest(data)==item['sha256'],item['backup']
    check('exact-secret-reference-correction-and-no-target-reads',len(audit['changed_leaf_IDs'])==4 and audit['candidate_source_fields']==160 and
        audit['base_flags_preserved'] and audit['parent_propagation_recomputed'] and all(audit['unchanged_source_M_G03_and_reference_overlays'].values()) and
        not audit['actual_reference_targets_resolved_or_read'] and not audit['actual_credentials_or_private_keys_or_Keychain_accessed'] and len(correction_baseline['files'])==9)
    line_count={}
    for repo,commit,rel,line in citations:
        assert commit==(COMMIT if repo=='sing-box' else SING_COMMIT)
        primary=BASE/('upstream' if repo=='sing-box' else 'dependency/sing')/rel
        if not primary.exists():primary=REFINEMENT/'supplemental-source'/repo/rel
        if primary not in line_count:line_count[primary]=len(primary.read_bytes().splitlines())
        assert 1<=int(line)<=line_count[primary],str(primary)+':'+line
    check('fixed-source-citation-files-and-line-anchors-exist',bool(citations),{'unique_anchors':len(citations)})
    readbacks=[];deferred_links=set()
    for path,body in [(EVIDENCE/'REPRODUCE.md',(EVIDENCE/'REPRODUCE.md').read_text()),(ROOT/'docs/implementation/capabilities.md',append.decode())]:
        assert body.count('```')%2==0
        links=re.findall(r'\]\(([^)]+)\)',body)
        for link in links:
            if link.startswith(('https:','http:')):continue
            target=Path(link) if link.startswith('/') else path.parent/link
            if target.name in {'validation.json','manifest.json','delivery-receipt.json'} and target.parent.resolve()==EVIDENCE:
                deferred_links.add(str(target.resolve().relative_to(ROOT)));continue
            assert target.exists(),str(target)
        readbacks.append({'path':str(path.relative_to(ROOT)),'lines':len(body.splitlines()),'headings':len(re.findall(r'^#+ ',body,re.M)),
          'table_rows':len(re.findall(r'^\|',body,re.M)),'code_fences':body.count('```'),'local_links':len(links),'bytes_read_back':True})
    check('documents-full-readback-structure-and-existing-links',True,readbacks)
    result={'as_of':now(),'package':'S0-A2','passed':len(checks),'failed':0,'checks':checks,'targeted_check_count':71,
       'sensitivity_revision':'correction-1','unaffected_checks':'G03, selector, consumer scan and gate receipts retained; no unchanged core/test rerun',
       'source_M_counts':m['M_source_values'],'pending_source_IDs':len(pending),'source_files_acquired':source_count,
       'original_S0_artifacts_verified':len(base_verified),'core_invocations_during_final_validation':0,
       'G03_original_fixed_expectations':110,'G03_original_expectations_passed':103,'G03_original_expectations_not_passed':7,'G03_exploratory':13,
       'unverified':['708 source M IDs','runtime of all original 8509 IDs','constructor/core check','GUI/lossless implementation','bindings/platform callbacks','helper/network/system takeover','R01-R13'],
       'not_passed':semantics['original_failed_expectations'],'protected_files':protected,'final_result_links_for_seal_verification':sorted(deferred_links),
       'Package.swift_authorized_drift':'other T1 owns S1; original baseline retained; no restore/rebaseline; observation only',
       'claim':'Source annotation and controlled tool evidence delivery checks passed; no product/runtime acceptance'}
    save(EVIDENCE/'validation.json',result)
    print(str(len(checks))+' final package checks passed; targeted checks 71; core invocations 0')

if __name__=='__main__':main()
