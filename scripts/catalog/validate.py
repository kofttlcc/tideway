#!/usr/bin/env python3
"""Independent occurrence graph validation and bounded offline fault injection."""
import collections
import copy
import datetime
import json
import pathlib
import subprocess
import sys
from acquire import ROOT,CANDIDATE,EVIDENCE,digest,encode,save
import generate as G

def occurrence_failures(c,schema):
    failures=[];index={r['id']:r for r in c['entries']};children=collections.defaultdict(set)
    if len(index)!=len(c['entries']):failures.append({'kind':'duplicate_occurrence_id'})
    for row in c['entries']:
        if row['parent']:
            children[row['parent']].add((row['schema_pointer'],row['kind']))
            if row['parent'] not in index:failures.append({'kind':'missing_occurrence_parent','id':row['id']})
    cycle_from={r['from_entry'] for r in c['cycles']}
    for row in c['entries']:
        p=row['schema_pointer'];n=schema if p=='#' else G.resolve(schema,p)
        expected=set()
        if isinstance(n,dict):
            for k in n.get('properties',{}):expected.add((p+'/properties/'+G.escape(k),'field'))
            for kind in ('patternProperties','dependentSchemas'):
                for k in n.get(kind,{}):expected.add((p+'/'+kind+'/'+G.escape(k),'map_pattern'))
            for kind in G.CHILD_LIST:
                for i in range(len(n.get(kind,[]))):expected.add((p+'/'+kind+'/'+str(i),'branch'))
            for kind in G.CHILD_SINGLE:
                child=n.get(kind)
                if isinstance(child,(dict,bool)):
                    rk='array_item' if kind=='items' else 'map_value' if kind=='additionalProperties' else 'constraint'
                    expected.add((p+'/'+kind,rk))
            if '$ref' in n and row['id'] not in cycle_from:expected.add((n['$ref'],'ref_target'))
        if expected!=children[row['id']]:
            failures.append({'kind':'missing_or_extra_occurrence_child','id':row['id'],'pointer':row['json_pointer_pattern'],
                             'missing':sorted(expected-children[row['id']]),'extra':sorted(children[row['id']]-expected)})
    projections={r['id']:r for r in c['source_omitted_occurrences']}
    if len(projections)!=len(c['source_omitted_occurrences']):failures.append({'kind':'duplicate_source_projection_id'})
    for o in c['schema_omissions']:
        if o['U'] is True and (not o['occurrence_ids'] or any(i not in projections for i in o['occurrence_ids'])):
            failures.append({'kind':'missing_valid_source_omission_occurrence','symbol':o['symbol']})
    for row in projections.values():
        if row['symbol']=='InboundTLSOptions.ACME' and not row['json_pointer_pattern'].endswith('/tls/acme'):
            failures.append({'kind':'ancestor_type_leak','id':row['id']})
        if row['symbol']=='AbstractDialerOptions.DomainStrategy' and any(x in row['json_pointer_pattern'] for x in ('/tls/domain_strategy','/domain_resolver/domain_strategy')):
            failures.append({'kind':'ancestor_type_leak','id':row['id']})
    return failures

def main():
    contract=json.loads((EVIDENCE/'acceptance-contract.json').read_text())
    c=json.loads((CANDIDATE/'catalog.json').read_text());schema=json.loads((CANDIDATE/'schema.json').read_text())
    ast=json.loads((EVIDENCE/'go-ast.json').read_text());tree=json.loads((CANDIDATE/'metadata/tree.json').read_text())
    meta=json.loads((CANDIDATE/'metadata/commit.json').read_text())
    probes=json.loads(sorted(EVIDENCE.glob('probes-*.json'))[-1].read_text())
    compat=json.loads(sorted(EVIDENCE.glob('compatibility-format-*.json'))[-1].read_text());commit=c['commit']
    rows=[]
    def check(name,passed,detail=None):
        rows.append({'name':name,'status':'passed' if passed else 'failed','detail':detail});return passed
    check('strict_generation',not c['failures'],c['failures'])
    check('schema_digest',digest((CANDIDATE/'schema.json').read_bytes())==contract['schema_sha256'])
    check('release_digest',digest(next((CANDIDATE/'download').glob('*.tar.gz')).read_bytes())==contract['release_sha256'])
    check('commit_identity',commit==contract['fixed_commit'])
    inputs=G.verify_inputs(schema,ast,tree,meta,commit,probes,CANDIDATE/'upstream')
    check('inputs_integrity',not inputs,inputs)
    blobs=G.verify_blobs(CANDIDATE/'upstream',tree)
    check('all_upstream_git_blobs',all(b['matches'] for b in blobs),{'count':len(blobs)})
    dep_tree=json.loads((CANDIDATE/'dependency/sing-tree.json').read_text());dep=G.verify_blobs(CANDIDATE/'dependency/sing',dep_tree)
    check('all_dependency_git_blobs',all(b['matches'] for b in dep),{'count':len(dep),'commit':dep_tree['sha']})
    faults=occurrence_failures(c,schema);check('every_occurrence_child_and_recursion',not faults,faults[:20])
    check('schema_and_registry_cardinality',len(schema['properties'])==14 and c['stats']['U_registered_types']==72 and c['stats']['recursive_cycle_edges']==3)
    check('all_source_omissions_classified',len(c['schema_omissions'])==52 and all(o['U'] is not None for o in c['schema_omissions']))
    check('M_unknowns_remain_visible',c['stats']['schema_fields_M_inferred_candidate']>0 and all(r['M_basis'] for r in c['entries']))
    check('every_field_contextual_source',all(r['source_match'] in ('source_type_context','external_reflected_type') for r in c['entries'] if r['kind']=='field'))
    features=G.build_features(c['identities']['candidate'])
    check('actual_go_platform_constraints','darwin' in features and 'arm64' in features and 'cgo' in features and 'go1.26' in features and 'go1.27' not in features)
    strategies=[r for r in c['source_omitted_occurrences'] if r['symbol'] in ('AbstractDialerOptions.DomainStrategy','AbstractDNSRouteActionOptions.Strategy')]
    check('source_omitted_enum_codec',bool(strategies) and all(r['constraints'].get('type')=='string' and r['constraints'].get('enum') for r in strategies))
    acme_payloads=[r for r in c['source_omitted_occurrences'] if '/tls/acme/dns01_challenge/' in r['json_pointer_pattern']]
    variants={b.get('discriminators',{}).get('provider') for r in acme_payloads for b in r['type_branches'] if b.get('keyword')=='source_discriminated_union'}
    check('source_omitted_ACME_payload_branches',{'alidns','cloudflare','acmedns'}<=variants and
          any(r['symbol']=='ACMEDNS01AliDNSOptions.AccessKeySecret' for r in acme_payloads) and
          any(r['symbol']=='ACMEDNS01CloudflareOptions.APIToken' for r in acme_payloads) and
          any(r['symbol']=='ACMEDNS01ACMEDNSOptions.ServerURL' for r in acme_payloads))
    checks_expected={r['symbol'] for r in compat['cases']}
    check('all_omission_parser_cases',checks_expected=={o['symbol'] for o in c['schema_omissions']} and all(r.get('matches_expectation') is not False for r in compat['cases']),{'accepted':sum(x['parser_accepted'] for x in compat['cases']),'rejected':sum(not x['parser_accepted'] for x in compat['cases'])})
    labels={r['label'] for r in probes['probes']}
    generated={'ech-keypair','rand','reality-keypair','tls-keypair','uuid','vapid-keypair','wg-keypair'}
    rules={'compile','convert','decompile','format','match','merge','upgrade'}
    check('all_configuration_tool_help',all('candidate.generate.'+n+'.help' in labels for n in generated) and all('candidate.rule-set.'+n+'.help' in labels for n in rules) and all(r.get('returncode')==0 for r in probes['probes']),{'probe_count':len(probes['probes'])})
    baseline=json.loads((EVIDENCE/'baseline.json').read_text())
    drift={p for p,h in baseline['sha256'].items() if digest((ROOT/p).read_bytes())!=h}
    product=json.loads((ROOT/'Vendor/product-core.json').read_text())
    # T0 explicitly assigned Package.swift to the other independent T1. Retain
    # its original baseline and disclose the observation, without rebaselining.
    check('immutable_product_plan_rules_unchanged',not (drift-{'Package.swift'}) and digest((ROOT/product['corePath']).read_bytes())==product['coreSHA256'],
          {'drift':sorted(drift),'parallel_authorized_writer':{'path':'Package.swift','package':'S1-DOC-1','source_T0':'01a08a03-f256-7903-b167-b2fe4c1d0c4b'},
           'Package.swift_baseline_sha256':baseline['sha256']['Package.swift'],
           'Package.swift_observed_sha256':digest((ROOT/'Package.swift').read_bytes()),'rebaselined':False})
    backup=(EVIDENCE/'backups/capabilities.pre-s0-a.md').read_bytes()
    check('capabilities_original_prefix_retained',(ROOT/'docs/implementation/capabilities.md').read_bytes().startswith(backup))
    out=ROOT/'.build/v3-s0-a/catalog-reproduced.json'
    proc=subprocess.run([sys.executable,str(ROOT/'scripts/catalog/generate.py'),'--strict','--output',str(out)],capture_output=True,text=True,timeout=90)
    check('offline_byte_deterministic',proc.returncode==0 and out.read_bytes()==(CANDIDATE/'catalog.json').read_bytes(),{'returncode':proc.returncode,'output_sha256':digest(out.read_bytes()) if out.exists() else None})
    bad=copy.deepcopy(schema);bad['properties']['dns']={'$ref':'#/$defs/DoesNotExist'}
    _,f=G.schema_graph(bad);check('negative.unresolved_schema_ref',any(e['kind']=='unresolved_schema_ref' for e in f),f)
    altered=copy.deepcopy(ast)
    for file in altered['files']:
        for fn in file['functions']:
            if file['path']=='protocol/direct/outbound.go' and fn['name']=='RegisterOutbound':fn['calls']=[]
    nc=G.catalog(schema,altered,CANDIDATE/'upstream',commit,probes,compat)
    detected=[e for e in nc['failures'] if e['kind']=='schema_type_missing_registry']
    check('negative.uncovered_registry',any(e.get('type')=='direct' for e in detected),detected)
    bad=dict(c);removed=next(r for r in c['entries'] if r['kind']=='branch')
    bad['entries']=[r for r in c['entries'] if r['id']!=removed['id']]
    f=occurrence_failures(bad,schema);check('negative.dropped_schema_branch_occurrence',bool(f),f[:3])
    bad=dict(c);sid=next(o['source_field'] for o in c['schema_omissions'] if o['symbol']=='RemoteRuleSet.DownloadDetour')
    bad['source_omitted_occurrences']=[r for r in c['source_omitted_occurrences'] if sid not in r['source_fields']]
    f=occurrence_failures(bad,schema);check('negative.dropped_valid_source_omission',any(e['kind']=='missing_valid_source_omission_occurrence' for e in f),f[:3])
    bad=copy.deepcopy(schema);bad['properties']['log']['mysterySchemaOperator']=True
    _,f=G.schema_graph(bad);check('negative.unknown_schema_keyword',any(e['kind']=='unknown_schema_keyword' for e in f),f)
    bad=copy.deepcopy(ast);bad['files'][0]['sha256']='0'*64
    f=G.verify_inputs(schema,bad,tree,meta,commit,probes,CANDIDATE/'upstream');check('negative.stale_ast',any(e['kind']=='stale_or_wrong_ast_source' for e in f),f)
    bad=dict(tree);bad['truncated']=True
    f=G.verify_inputs(schema,ast,bad,meta,commit,probes,CANDIDATE/'upstream');check('negative.truncated_tree',any(e['kind']=='truncated_git_tree' for e in f),f[:3])
    bad=copy.deepcopy(meta);bad['tree']['sha']='0'*40
    f=G.verify_inputs(schema,ast,tree,bad,commit,probes,CANDIDATE/'upstream');check('negative.commit_tree_mismatch',any(e['kind']=='commit_tree_identity_mismatch' for e in f),f)
    bad=copy.deepcopy(tree);target=next(b for b in bad['tree'] if b['path']=='option/options.go');target['sha']='0'*40
    b=G.verify_blobs(CANDIDATE/'upstream',bad);check('negative.git_blob_mismatch',any(x['path']=='option/options.go' and not x['matches'] for x in b))
    bad=dict(c);bad['source_omitted_occurrences']=copy.deepcopy(c['source_omitted_occurrences']);root=next(r for r in bad['source_omitted_occurrences'] if r['symbol']=='InboundTLSOptions.ACME');root['json_pointer_pattern']='/inbounds/*/tls/ech/acme'
    f=occurrence_failures(bad,schema);check('negative.ancestor_type_leak',any(x['kind']=='ancestor_type_leak' for x in f),f[:3])
    now=datetime.datetime.now(datetime.timezone.utc).isoformat()
    receipt={'as_of':now,'contract_sha256':digest((EVIDENCE/'acceptance-contract.json').read_bytes()),
      'catalog_sha256':digest((CANDIDATE/'catalog.json').read_bytes()),'checks':rows,
      'passed':sum(r['status']=='passed' for r in rows),'failed':sum(r['status']=='failed' for r in rows),
      'scope':'source engineering only; GUI/check/runtime/R01-R13 unverified',
      'proxy_run':False,'key_operation':False,'protected_file_mutation':False,'database_mutation':False}
    path=EVIDENCE/('validation-'+datetime.datetime.now(datetime.timezone.utc).strftime('%Y%m%dT%H%M%S%f')+'.json');save(path,encode(receipt))
    print(json.dumps({'receipt':str(path.relative_to(ROOT)),'passed':receipt['passed'],'failed':receipt['failed'],
      'failed_checks':[r for r in rows if r['status']=='failed']},ensure_ascii=False))
    if receipt['failed']:raise SystemExit(1)

if __name__=='__main__':main()
