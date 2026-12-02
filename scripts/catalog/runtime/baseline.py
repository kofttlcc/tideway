"""Fix the S2 package contract before projection or verification runs."""
import collections
from common import ROOT,BASE,EVIDENCE,BUILD,INPUTS,read,save,sha,now,verify_inputs

def main():
    assert not (EVIDENCE/'baseline.json').exists(),'baseline already fixed'
    inputs=verify_inputs();cat=read(INPUTS['base_catalog']);rows=cat['entries']+cat['source_omitted_occurrences']
    counts={'entries':len(cat['entries']),'source_only_entries':len(cat['source_omitted_occurrences']),
      'all_IDs':len(rows),'unique_IDs':len({r['id'] for r in rows}),'field_occurrences':sum(r['kind'] in {'field','source_omitted_field'} for r in rows),
      'branches':sum(r['kind']=='branch' for r in rows),'schema_nodes':len(cat['schema_nodes']),'recursive_edges':len(cat['cycles']),
      'registry_states':dict(collections.Counter(r['status'] for r in cat['registry'])),'schema_bytes':inputs['schema']['bytes']}
    expected={'entries':17399,'source_only_entries':558,'all_IDs':17957,'unique_IDs':17957,'field_occurrences':9506,
      'branches':3924,'schema_nodes':4790,'recursive_edges':3,'registry_states':{'effective_registered':72,'removed_stub':3},'schema_bytes':444895}
    assert counts==expected
    protected=['AGENTS.md','docs/plans/2026-09-10-macos代理App開發計劃.md','Vendor/product-core.json',
      'Vendor/patches/sing-box-v1.14.0-libproc-owner.patch','Vendor/patches/sing-v0.9.0-beta.4-udp-source.patch',
      'Vendor/tideway-core-1.14.0-process-owner.1/sing-box']
    for scope in ['scripts/catalog/runtime','Vendor/candidates/sing-box-1.14.2/runtime/s2-catalog-1','docs/evidence/v3-s2-catalog-1','.build/v3-s2-catalog-1']:
        (ROOT/scope).mkdir(parents=True,exist_ok=True)
    save(EVIDENCE/'baseline.json',{'as_of':now(),'package':'S2-CATALOG-1','inputs':inputs,'counts':counts,'own_scopes':
       ['scripts/catalog/runtime','Vendor/candidates/sing-box-1.14.2/runtime/s2-catalog-1','docs/evidence/v3-s2-catalog-1','.build/v3-s2-catalog-1'],
       'protected':{rel:sha((ROOT/rel).read_bytes()) for rel in protected},
       'Package.swift':{'sha256':sha((ROOT/'Package.swift').read_bytes()),'owner':'T1-B; observation, not a no-drift assertion'},
       'non_git':not (ROOT/'.git').exists(),'child_budget':0,'model':{'user_authorized_retained':'gpt-6.1-sol/ultra for T1-A only',
          'current_runtime_settings':'not independently inspected; no model/reasoning/Fast changes by this T1'},
       'core_invocations':0,'secret_target_reads':0})
    save(EVIDENCE/'acceptance-contract.json',{'version':'s2-catalog-1-contract-2026-10-02-1','counts':expected,
       'requirements':[
         'All 17957 IDs and parent graph exactly reversible; 9506 fields/3924 branches/4790 schema nodes/3 cycles, 72 active/3 removed registry states retained',
         'Every consumed fixed catalog/A2 source is hash locked and semantically reconstructable including exact numeric lexemes; raw schema bytes identical',
         'Explicit base -> direct source/reference -> M/build/branch -> sensitivity/read-policy -> G03 phase precedence; no U filtering by M/B/unknown',
         '708 source M unknown IDs preserved with full follow-up index; runtime/constructor/GUI status never promoted',
         'GUI query/search/branch/array/map/recursive/unknown structured value and all 72 minimal unfinished type factories available offline',
         'No general server/port/tag injection; schema-required/default/null facts separated from custom decode/constructor unknowns; omitted/null/false/0/empty states distinct',
         'Meaningful corruption and omission mutants reject missing IDs/edges, reference regression, hidden unknowns, secret-read policy loss and numeric token damage',
         'Deterministic offline byte reproduction, exact manifest/readback/source hashes, size and fresh-loader/query time observations without invented pass limits',
         'Only authorized scopes written; frozen S0/A2 and product protected files unchanged; no core/network/secret asset/vault/Keychain/DB/Swift operations'],
       'not_verified':['Swift GUI/renderer or Desktop interaction','S0/S1/S2 full acceptance','708 source M gaps','R01-R13','core constructor/runtime','platform/helper/system takeover'],
       'metrics':'observed data bytes, pool reuse, offline load and representative query costs; no arbitrary score or performance cutoff',
       'input_policy':'fixed public metadata/source declarations and Agent-created non-sensitive structured fixtures only; ordinary classification grants no asset read permission'})
    print(counts)

if __name__=='__main__':main()
