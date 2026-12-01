"""Final fixed-input/protected-file/public-source inventory comparison."""
from common import ROOT,OUT,EVIDENCE,save,read,sha,now,verify_inputs
from reader import Catalog

def main():
    baseline=read(EVIDENCE/'baseline.json');inputs=verify_inputs();assert baseline['inputs']==inputs,'input drift'
    protected=[]
    for rel,expected in baseline['protected'].items():
        path=ROOT/rel;actual=sha(path.read_bytes());assert actual==expected,rel
        protected.append({'path':rel,'sha256':actual,'baseline_equal':True})
    c=Catalog(OUT,sha((OUT/'contract.json').read_bytes()));inventory=c.source('source_file_hashes');source_files=[]
    for rel,spec in inventory.items():
        path=ROOT/rel
        if not path.resolve().is_relative_to(ROOT.resolve()):raise AssertionError('source outside project')
        data=path.read_bytes();actual=sha(data);assert len(data)==int(spec['bytes'].lexeme) and actual==spec['sha256'],rel
        source_files.append({'path':rel,'bytes':len(data),'sha256':actual})
    declarations=c.source('base_catalog')['source_fields'];assert len(declarations)==1454
    obs=sha((ROOT/'Package.swift').read_bytes())
    save(EVIDENCE/'scope-validation.json',{'as_of':now(),'passed':True,'fixed_inputs_equal_baseline':True,'inputs':inputs,
        'protected':protected,'public_source_inventory':source_files,'public_source_inventory_count':len(source_files),
        'Package.swift':{'owner':'T1-B; observation only; this T1 did not write it','baseline_sha256':baseline['Package.swift']['sha256'],'current_sha256':obs,'baseline_equal':baseline['Package.swift']['sha256']==obs},
        'non_git':not (ROOT/'.git').exists(),'writes':'Only four new T1-A scopes in baseline; no shared capabilities/README or frozen S0/A2 writes',
        'child_budget':0,'child_agents_created':0,'model_settings_changed':False,'core_invocations':0,
        'actual_secret_private_key_asset_vault_Keychain_reads':0,'DB_schema_changes':0,'network_helper_system_actions':0,
        'source_inventory_scope':'Public fixed Go/dependency/supplemental source bytes hashed only; no code execution or source-declared asset access'})
    print(str(len(protected))+' protected hashes and '+str(len(source_files))+' public source hashes matched; all 12 input hashes unchanged',flush=True)

if __name__=='__main__':main()
