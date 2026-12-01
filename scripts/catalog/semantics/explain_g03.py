"""Bind observed results to source without changing any original expectation."""
import json
from common import BASE, EVIDENCE, REFINEMENT, CATALOG_SHA, digest, read, save, source

def main():
    results=[]; receipts=[]
    for name in ['g03-raw-results.json','g03-followup-raw-results.json']:
        p=EVIDENCE/name;r=read(p);receipts.append({'path':str(p),'sha256':digest(p.read_bytes())})
        for row in r['cases']:
            error=row['stderr_utf8'];operation=row['spec']['operation']
            if row['accepted']:
                phase='typed_decode_and_format_completed' if operation=='format' else 'typed_decode_merge_resource_pass_and_encode_completed'
            elif 'decode config at' in error:
                phase='syntax_rejected' if any(s in error for s in ['invalid character','unexpected end','unexpected EOF']) else 'typed_option_or_option_check_rejected'
            elif 'merge config at' in error:
                phase='merge_rejected_after_individual_typed_decode'
            elif 'marshal object' in error or 'encode config' in error:
                phase='serialization_rejected_after_typed_decode'
            else: phase='unclassified_error_requires_source_review'
            explanation=source('option/options.go',39)
            if phase.startswith('syntax'): explanation=source('common/json/internal/contextjson/scanner.go',296,'sing')
            if phase.startswith('merge'): explanation=source('common/json/badjson/merge.go',109,'sing')
            if phase.startswith('serialization'): explanation=source('common/json/badjson/merge_objects.go',20,'sing')
            results.append({'case_id':row['spec']['id'],'receipt':str(p),'original_expectation':row['spec']['expectation'],
                'original_expectation_status':row['expectation_status'],'observed_exit':row['exit'],'observed_phase':phase,
                'phase_basis':'observed command error/completion plus fixed control flow; not independent arbitrary JSON parser execution',
                'source':[explanation]+row['spec']['source'],'raw_bytes_changed_by_tool':row['accepted'] and
                  (row['stdout']['base64']!=row['raw_inputs'][0]['base64'] if operation=='format' else None),
                'output_sha256':row['stdout']['sha256'] if operation=='format' else row['output']['sha256'] if row['output'] else None,
                'core_check':'unverified','runtime':'unverified'})
    def fact(id,claim,cases,src,implication,basis='observed with fixed source explanation'):
        return {'id':id,'claim':claim,'cases':cases,'source':src,'basis':basis,'document_engine_implication':implication}
    facts=[
      fact('G03-01','//, /* */ and # comments accepted; format re-encodes comment sets and content',
        ['line-comment','block-comment','hash-comment'],[source('common/json/internal/contextjson/comment.go',118,'sing'),source('cmd/sing-box/cmd_format.go',38)],'Preserve original comments/bytes in App; formatter output is separate preview'),
      fact('G03-02','Object/array trailing commas accepted; bare/double commas rejected',
        ['trailing-object-comma','trailing-array-comma','trailing-comment-object','bare-object-comma','bare-array-comma','double-comma'],[source('common/json/internal/contextjson/scanner.go',373,'sing')],'App JSONC grammar is defined independently; display explicit core acceptance'),
      fact('G03-03','UTF-8/UTF-16 BOM prefixes rejected by fixed format command',
        ['utf8-bom','utf16-le-bom'],[source('common/json/internal/contextjson/scanner.go',296,'sing')],'Retain raw BOM and distinguish source bytes from any explicitly generated core bytes'),
      fact('G03-04','Invalid UTF-8 within strings and lone/wrong UTF-16 surrogates accepted and emitted as U+FFFD',
        ['utf8-invalid-string','utf8-overlong-string','unicode-lone-high','unicode-lone-low','unicode-wrong-pair'],[source('common/json/internal/contextjson/decode.go',97,'sing'),source('common/json/internal/contextjson/decode.go',1393,'sing')],'Do not silently replace original bytes; App Unicode acceptance and core behavior must remain separate'),
      fact('G03-05','Typed struct duplicate scalar uses later value; repeated objects merge pointer fields; null scalar leaves prior value and null pointer clears it',
        ['duplicate-scalar','duplicate-object','duplicate-scalar-null','duplicate-pointer-null','duplicate-array'],[source('common/json/internal/contextjson/decode.go',44,'sing'),source('common/json/internal/contextjson/decode.go',91,'sing')],'Represent duplicate occurrences and exact edits; never silently deduplicate document'),
      fact('G03-06','Escaped identical names alias; case-fold aliases apply to struct members; map keys preserve case and exact NFC/NFD differences',
        ['duplicate-escaped-alias','duplicate-case-fold','http2-escaped-map','http2-case-map','http2-unicode-map','duplicate-exact-unicode-map'],[source('common/json/internal/contextjson/decode.go',44,'sing')],'Pointer identity uses decoded exact Unicode; surface duplicate/typed-case collisions without Unicode normalization'),
      fact('G03-07','uint16 server_port rejects decimal/exponent tokens, overflow, negatives and invalid JSON number forms; HTTP custom codec may normalize tokens before typed decode',
        ['number-port-1dot0','number-port-1e0','number-port-65536','number-port-minus0','int64-1dot0','int64-1e0'],[source('option/ntp.go',5),source('option/http.go',103),source('common/json/badjson/json.go',21,'sing')],'Keep exact numeric tokens; validation is field/codec specific'),
      fact('G03-08','HTTP custom JSON object conversion changes 9007199254740993 to 9007199254740992; signed-int64 max case fails; no exact-number guarantee from format',
        ['int64-9007199254740991','int64-9007199254740992','int64-9007199254740993','int64-9223372036854775807'],[source('common/json/badjson/json.go',21,'sing'),source('common/json/internal/contextjson/decode.go',54,'sing'),source('option/http.go',110)],'Do not use core formatter as a lossless serializer or numeric canonicalizer'),
      fact('G03-09','Omitted/null/false/empty strings/collections frequently disappear from typed format; accepted enum strings can remain unchecked until constructor',
        ['omitted-log','null-log','empty-log','zero-bool','null-string','empty-outbounds','enum-not-validated-in-format'],[source('option/options.go',73),source('cmd/sing-box/cmd_format.go',39),source('common/json/badjson/merge.go',15,'sing')],'Preserve all presence states in App; format success is not check/runtime validation'),
      fact('G03-10','readConfig sorts lexical configuration paths before merge; first sorted scalar wins even when -c arguments are reversed',
        ['merge-scalar-first-path','merge-reversed-cli-order','merge-scalar-swapped-names'],[source('cmd/sing-box/cmd_run.go',97),source('common/json/badjson/merge.go',109,'sing')],'Do not implement native document/history merge by copying CLI priority assumptions'),
      fact('G03-11','Merge recursively combines object members and appends arrays in sorted source order; identical explicit tags produce duplicate-tag error, no tag overlay',
        ['merge-object-complement','merge-array-append','merge-identical-tag','merge-untagged-implicit-index','merge-same-file-twice'],[source('common/json/badjson/merge.go',109,'sing'),source('option/options.go',162)],'Preserve array order and report conflicts; do not invent tag-aware core merge'),
      fact('G03-12','Merge retains first raw false over later true, then Go omitempty removes false; merging later null into existing object rejects, reverse null then object succeeds',
        ['merge-explicit-false-preserved','merge-null-object','merge-object-null-later','merge-null-array','merge-empty-array'],[source('common/json/badjson/merge.go',96,'sing'),source('common/json/badjson/merge.go',124,'sing')],'Do not combine null, zero and absence or infer a symmetric merge'),
      fact('G03-13','HTTP/1 client version=1 typed input fails format/merge serialization because nil variant is passed to object composition, even without headers',
        ['map-unicode-distinct','map-case-distinct','map-escaped-alias','empty-headers','merge-listable-object-field','http1-minimal-nil-variant'],[source('option/http.go',91),source('option/http.go',116),source('common/json/badjson/merge_objects.go',20,'sing'),source('common/json/badjson/object.go',88,'sing')],'Track fixed-core tool defect; keep valid branch and original config; any repair requires T0-approved version decision'),
      fact('G03-14','Relative certificate_path is resolved against isolated -D cwd, including when input JSON is in a nested subdirectory; safe synthetic text is inlined, blank lines filtered, original path retained',
        ['stdin-relative-public-asset','merge-relative-public-asset','merge-config-subdir-public-asset'],[source('cmd/sing-box/cmd.go',68),source('cmd/sing-box/cmd_merge.go',88),source('cmd/sing-box/cmd_merge.go',158)],'Keep source-file asset base and core execution cwd explicit; real certificates/key references remain untested'),
      fact('G03-15','Single-source merge keeps comment set while multi-source MergeJSON loses original comment placements; trailing second document/garbage rejected',
        ['merge-single-comments','merge-comments','second-document','trailing-garbage'],[source('cmd/sing-box/cmd_run.go',111),source('common/json/badjson/merge.go',81,'sing')],'App source-preserving merge is a different contract; use original bytes and edit spans'),
      fact('G03-16','DNS independent_cache remains accepted deprecated configuration, but resolver cache always keyed by transport; parse/U membership does not imply execution effect',
        ['deprecated-no-op-true','deprecated-no-op-false'],[source('docs/deprecated.md',45),source('dns/router.go',67)],'Separate accepted deprecated field, M membership and no-op effect')]
    byid={x['case_id']:x for x in results}
    assert all(all(c in byid for c in f['cases']) for f in facts)
    failed=[x['case_id'] for x in results if x['original_expectation_status']=='failed']
    assert len(failed)==7
    save(REFINEMENT/'g03-semantics.json',{'base_catalog_sha256':CATALOG_SHA,'receipts':receipts,'cases':results,'facts':facts,
        'original_failed_expectations':failed,'failures_preserved':True,
        'interpretation':'2 initial grammar assumptions contradicted; 5 initial expected-success cases expose shared fixed-core HTTP/1 marshal failure; neither original results nor expectations rewritten',
        'App_JSONC_contract':'Not defined or changed here; source-preserving exact bytes/Unicode/number/duplicate contract belongs to S1',
        'core_check':'unverified','runtime':'unverified','R01_R13':'unverified'})
    print('123 observations and 16 source-linked G03 facts; original 7 failed expectations retained')

if __name__=='__main__': main()
