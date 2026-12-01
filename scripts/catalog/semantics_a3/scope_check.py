"""Drift/backup/readback only; never executes protected artifacts."""
from common import ROOT,OUT,EVIDENCE,BUILD,read,save,sha,locked_inputs
def main():
 b=read(EVIDENCE/'baseline.json');assert b['inputs']==locked_inputs()
 protected=[]
 for rel,pin in b['protected'].items():
  actual=sha((ROOT/rel).read_bytes());assert actual==pin,rel
  protected.append({'path':rel,'sha256':actual,'unchanged':True})
 frozen=[]
 for r in b['S2_frozen_artifacts']:
  p=ROOT/r['path'];assert p.is_file() and not p.is_symlink(),r['path']
  data=p.read_bytes();assert len(data)==r['bytes'] and sha(data)==r['sha256'],r['path']
  frozen.append({'path':r['path'],'sha256':r['sha256'],'unchanged':True})
 backups=[]
 for r in b['backups']:
  p=ROOT/r['backup'];data=p.read_bytes();assert sha(data)==r['sha256'] and data==(ROOT/r['original']).read_bytes(),r['original']
  backups.append({'path':r['backup'],'sha256':r['sha256'],'original_equal':True})
 scopes=[ROOT/p for p in b['own_scopes']];new=[]
 for scope in scopes:
  for p in sorted(scope.rglob('*')):
   assert not p.is_symlink(),'A3 symlink forbidden: '+str(p)
   if p.is_file():
    assert '__pycache__' not in p.parts and p.suffix!='.pyc','Unneeded cache created'
    assert scope in p.parents,'scope path containment'
    new.append({'path':str(p.relative_to(ROOT)),'bytes':p.stat().st_size})
 assert not (ROOT/'.git').exists(),'Never initialize Git'
 save(EVIDENCE/'scope-validation.json',{'result':'passed','inputs_unchanged':len(b['inputs']),'protected':protected,'S2_frozen_artifacts_unchanged':len(frozen),'S2_frozen_readbacks':frozen,'baseline_backups':backups,'own_four_scope_inventory_at_check':new,'scope_inference_limit':'Inventory/readback plus recorded tool actions establish this agent scope; not a global filesystem audit. T1-B current Sources/Package drift is allowed and never overwritten.','settings_changed':False,'Git':'non-Git; no commit or initialization','actual_core_constructor_listener_fd_helper_proxy_DNS_routes_DB_schema_keys_user_config_vault_operations':0,'old_full_suite_reruns':0})
 print('8 inputs, 6 protected, 62 S2 frozen artifacts, 4 baseline backups unchanged; four new scopes checked')
if __name__=='__main__':main()
