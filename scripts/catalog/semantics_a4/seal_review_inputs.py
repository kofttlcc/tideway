"""Single-write review input seal; final external T0 manifest pin is the trust root.

Hashes detect drift. This file does not claim a self-editable local seal provides
authentication independently of the externally retained final manifest SHA256.
"""
from common import *
PIN=EVIDENCE/'review-input-pins.json'
def review_paths():
 from reviewed import rules
 paths=set((ROOT/'scripts/catalog/semantics_a4').glob('*.py'))
 paths.update([EVIDENCE/'baseline.json',EVIDENCE/'acceptance-contract.json',EVIDENCE/'acquisition-files.json',OUT/'dependency-lock.json'])
 for sub in ['metadata','source']:
  paths.update(p for p in (OUT/sub).rglob('*') if p.is_file())
 repos={'sing-box','sing'}
 for r in rules():
  for ev in r['ordered_chain']:paths.add(ROOT/ev['local_path']);repos.add(ev['repository'])
 old=read(A3/'overlay.json')
 for t in target_rows():
  for ref in t['A3']['declaration_refs']:
   ev=old['source_evidence'][ref];paths.add(ROOT/ev['local_path']);repos.add(ev['repository'])
 paths.update(tree_path(repo) for repo in repos)
 # Legacy full dependency lock is a review input even if already A3-frozen.
 paths.add(A3/'dependency-lock.json')
 return sorted(paths)
def seal():
 assert not PIN.exists(),'Seal already exists: do not rebaseline drift or overwrite it'
 paths=review_paths();rows=[]
 for p in paths:
  assert p.is_file() and not p.is_symlink(),str(p)
  d=p.read_bytes();rows.append({'path':str(p.relative_to(ROOT)),'bytes':len(d),'sha256':sha(d)})
 data={'format':'s0-a4-review-input-seal-v1','purpose':'Freeze independent reviewed code/source/lock metadata once before final artifact validation',
  'external_trust_root':'Final A4 manifest SHA256 must be retained independently by T0; this editable local seal alone is not authentication',
  'frozen_A3_manifest_sha256':MANIFEST_PIN,'inputs':rows,'input_count':len(rows)}
 # Exclusive create avoids accidental replacement and retains original pins.
 with PIN.open('x') as f:f.write(__import__('json').dumps(data,sort_keys=True,ensure_ascii=False,indent=2)+'\n')
 print('Sealed',len(rows),'review inputs; SHA256',sha(PIN.read_bytes()))
def verify_pins():
 data=read(PIN);assert data['format']=='s0-a4-review-input-seal-v1' and data['frozen_A3_manifest_sha256']==MANIFEST_PIN
 assert data['input_count']==len(data['inputs'])
 expected=[str(p.relative_to(ROOT)) for p in review_paths()]
 assert [r['path'] for r in data['inputs']]==expected,'Complete ordered review-input pin coverage'
 for r in data['inputs']:
  p=ROOT/r['path'];assert p.is_file() and not p.is_symlink(),r['path']
  d=p.read_bytes();assert len(d)==r['bytes'] and sha(d)==r['sha256'],('Sealed review input drift',r['path'])
 return len(data['inputs'])
if __name__=='__main__':seal()
