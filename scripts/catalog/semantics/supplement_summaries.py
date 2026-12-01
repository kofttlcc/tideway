"""Scoped, reproducible summary indexes without changing frozen raw evidence."""
import base64
import collections
import json
from common import BASE,EVIDENCE,REFINEMENT,CATALOG_SHA,read,save,digest,source

def main():
    m=read(REFINEMENT/'M-refinement.json');pending=[r for r in m['occurrences'] if r['decision']['M_source'] is None]
    groups=collections.defaultdict(list)
    for row in pending:groups[(row['source_owner'],row['decision']['policy_id'])].append(row)
    followup=[]
    for (owner,policy),rows in sorted(groups.items()):
        followup.append({'owner':owner,'policy_id':policy,'occurrence_ids':[r['id'] for r in rows],
            'source_field_ids':sorted({sid for r in rows for sid in r['effective_source_field_ids']}),
            'exact_gaps':[{'id':r['id'],'symbol':r['symbol'],'json_pointer_pattern':r['json_pointer_pattern'],
                'type_branches':r['type_branches'],'missing_evidence':r['decision']['specific_missing_evidence'],
                'declaration_and_policy_evidence':r['decision']['evidence'],'consumer_evidence_refs':r['consumer_evidence_refs']} for r in rows],
            'U_retained':True,'macOS_unsupported_inferred':False,'runtime':'unverified'})
    stages={}
    for classification in ['macos_adapter_required','macos_feature_build_required','macos_build_permission_conditional','macos_process_source_conditional']:
        rows=[r for r in m['occurrences'] if r['decision']['classification']==classification]
        stages[classification]={'occurrence_ids':[r['id'] for r in rows],'M_source':True,'runtime':'unverified',
            'conditions_by_ID':{r['id']:r['decision']['conditions'] for r in rows}}
    save(REFINEMENT/'M-follow-up-refined.json',{'base_catalog_sha256':CATALOG_SHA,'base_follow_up_sha256':digest((BASE/'M-follow-up.json').read_bytes()),
        'base_unknown_count':8509,'source_M_counts':m['M_source_values'],'pending_count':len(pending),'groups':followup,
        'known_source_integration_and_build_conditions':stages,'all_8509_runtime_IDs':'M-refinement.json occurrences; all unverified',
        'no_unknown_ID_removed':True,'source_layer_completion':'every original ID has conditional source evidence or a precise remaining gap',
        'runtime_layer_completion':False,'R01_R13':'unverified','GUI':'unimplemented',
        'consumption_order':['keep immutable base and original occurrence IDs','apply source-resolution-reference-refinement.json for the two authorized direct-field overrides',
           'apply per-ID M-refinement.json with all branch/build/adapter conditions','apply per-leaf/container sensitivity-refinement.json','retain pending source/runtime work; never turn absent App adapters into unsupported']})
    allcases=[]
    for rel in ['g03-raw-results.json','g03-followup-raw-results.json']:allcases+=read(EVIDENCE/rel)['cases']
    cases={r['spec']['id']:r for r in allcases}
    semantics=read(REFINEMENT/'g03-semantics.json');numeric=[]
    phase_refinements=[]
    for id in ['merge-identical-tag','merge-same-file-twice']:
        assert cases[id]['exit']==1 and 'unmarshal merged config: duplicate outbound/endpoint tag:' in cases[id]['stderr_utf8']
        phase_refinements.append({'case_id':id,'original_phase':'unclassified_error_requires_source_review',
            'effective_phase':'merged_typed_options_tag_check_rejected',
            'basis':'readConfigAndMerge appends arrays, then Options.UnmarshalJSONContext calls checkOptions/checkOutbounds; duplicate tag rejects before mergePathResources and output encoding',
            'source':[source('cmd/sing-box/cmd_run.go',125),source('option/options.go',47),source('option/options.go',143),source('cmd/sing-box/cmd_merge.go',37)],
            'original_exit_expectation_and_bytes_unchanged':True,'runtime':'unverified'})
    effective_phases={r['case_id']:r['observed_phase'] for r in semantics['cases']}
    for row in phase_refinements:effective_phases[row['case_id']]=row['effective_phase']
    save(REFINEMENT/'g03-phase-refinement.json',{'g03_semantics_sha256':digest((REFINEMENT/'g03-semantics.json').read_bytes()),
        'base_catalog_sha256':CATALOG_SHA,'refinements':phase_refinements,'effective_phase_counts':dict(collections.Counter(effective_phases.values())),
        'original_expectations_results_and_semantics_unchanged':True,'all_123_case_phases_classified':all(v!='unclassified_error_requires_source_review' for v in effective_phases.values()),
        'core_invocations':0,'runtime':'unverified'})
    for id in ['int64-9007199254740991','int64-9007199254740992','int64-9007199254740993','int64-9223372036854775807']:
        row=cases[id];raw=base64.b64decode(row['raw_inputs'][0]['base64']);input_=json.loads(raw)
        output=json.loads(row['stdout_utf8']) if row['accepted'] else None
        numeric.append({'case_id':id,'input_value_exact_decimal':str(input_['http_clients'][0]['max_concurrent_streams']),
            'output_value_exact_decimal':str(output['http_clients'][0]['max_concurrent_streams']) if output else None,
            'accepted':row['accepted'],'input_sha256':row['raw_inputs'][0]['sha256'],'stdout_sha256':row['stdout']['sha256'],
            'stderr_sha256':row['stderr']['sha256'],'argv':row['argv'],'cwd':row['cwd']})
    save(REFINEMENT/'g03-claim-boundaries.json',{'base_catalog_sha256':CATALOG_SHA,'g03_semantics_sha256':digest((REFINEMENT/'g03-semantics.json').read_bytes()),
       'original_receipts_unchanged':True,'original_failed_expectations':semantics['original_failed_expectations'],
       'numeric_fact':'G03-08','exact_observed_field':'/http_clients/0/max_concurrent_streams','selected_version':2,
       'exact_observed_path':'fixed 1.14.2 darwin/arm64 binary format of HTTP2Options through the HTTP custom codec',
       'witnesses':numeric,'source':[f['source'] for f in semantics['facts'] if f['id']=='G03-08'][0],
       'claim_limit':'The named format cases demonstrate a changed exact integer in this HTTP/2 field. Other fields, constructor/check/run paths, raw JSON parsers and the product core have no such demonstrated result here.',
       'typed_numeric_counterexample':'number-port-1dot0 rejects 1.0 at /ntp/server_port (uint16), whereas int64-1dot0 accepts and normalizes 1.0 in the named HTTP/2 field; field/codec-specific semantics.',
       'HTTP1_failure_phase':'G03-13: typed decode followed by nil-variant marshal failure; these cases do not prove header syntax rejection or loss of the source-valid version=1 branch.',
       'core_check':'unverified','runtime':'unverified','R01_R13':'unverified'})
    print('pending source IDs '+str(len(pending))+', groups '+str(len(followup))+', numeric witnesses '+str(len(numeric)))

if __name__=='__main__':main()
