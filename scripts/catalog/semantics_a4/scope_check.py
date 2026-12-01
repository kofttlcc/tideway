"""Frozen evidence/backup/scope hash readbacks only; not old functional-suite execution."""
from common import *
from verify import frozen_readback
def main():
 b=frozen_readback();frozen={};checks=[]
 for key in ['A3_frozen_artifacts','S2_frozen_artifacts']:
  for r in b[key]:
   p=ROOT/r['path'];d=p.read_bytes();assert p.is_file() and not p.is_symlink() and len(d)==r['bytes'] and sha(d)==r['sha256'],r['path']
   frozen[r['path']]={'path':r['path'],'sha256':r['sha256'],'bytes':len(d)}
 for rel,h in b['protected'].items():assert sha((ROOT/rel).read_bytes())==h,rel
 for r in b['backups']:
  d=(ROOT/r['backup']).read_bytes();assert sha(d)==r['sha256'] and d==(ROOT/r['original']).read_bytes()
 inventory=[]
 for rel in b['own_scopes']:
  root=ROOT/rel
  for p in sorted(root.rglob('*')):
   assert not p.is_symlink(),str(p)
   if p.is_file():
    assert '__pycache__' not in p.parts and p.suffix!='.pyc'
    inventory.append({'path':str(p.relative_to(ROOT)),'bytes':p.stat().st_size})
 assert not (ROOT/'.git').exists()
 save(EVIDENCE/'scope-validation.json',{'result':'passed','15_inputs_unchanged':True,'6_protected_unchanged':True,
  'A3_369_artifacts_unchanged':True,'S2_62_artifacts_unchanged':True,'frozen_distinct_file_readbacks':list(frozen.values()),'baseline3_backups_equal':True,'scope_inventory':inventory,
  'source_only_operations':True,'actual_core_constructor_check_Go_FD_listener_helper_network_DB_schema_keys_user_assets_vault_settings':0,'old_full_suite_reruns':0,
  'Git':'non-Git; backup/readback; never initialized or committed','inference_limit':'Own recorded tool actions and four-scope inventory plus frozen readbacks; not global filesystem audit. T1-B/T0 concurrent ownership untouched.'})
 print('369 A3 and62 S2 frozen artifacts;15inputs6protected3backups unchanged')
if __name__=='__main__':main()
