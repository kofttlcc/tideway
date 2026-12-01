"""Single-write four-scope seal and read-only final manifest verification."""
import sys
from common import *
MANIFEST=EVIDENCE/'manifest.json'
def current_paths():
 b=read(EVIDENCE/'baseline.json');paths=[]
 for rel in b['own_scopes']:
  for p in sorted((ROOT/rel).rglob('*')):
   assert not p.is_symlink(),str(p)
   if p.is_file() and p!=MANIFEST:paths.append(p)
 return sorted(paths)
def create():
 assert not MANIFEST.exists(),'Final manifest already exists; do not overwrite/rebaseline it'
 rows=[]
 for p in current_paths():
  d=p.read_bytes();rows.append({'path':str(p.relative_to(ROOT)),'sha256':sha(d),'bytes':len(d)})
 value={'format':'s0-a4-final-four-scope-manifest-v1','frozen_A3_manifest_sha256':MANIFEST_PIN,
  'review_input_seal_sha256':sha((EVIDENCE/'review-input-pins.json').read_bytes()),'artifacts':rows,'artifact_count':len(rows),
  'excludes_only':'This manifest itself; all other files in four authorized A4 scopes included',
  'external_trust_root':'T0 independently retain SHA256 of this final manifest',
  'runtime':'unverified; source/data verification only'}
 with MANIFEST.open('x') as f:f.write(__import__('json').dumps(value,sort_keys=True,ensure_ascii=False,indent=2)+'\n')
 return verify()
def verify():
 from seal_review_inputs import verify_pins
 pin_count=verify_pins();value=read(MANIFEST);assert value['format']=='s0-a4-final-four-scope-manifest-v1'
 assert value['frozen_A3_manifest_sha256']==MANIFEST_PIN and value['review_input_seal_sha256']==sha((EVIDENCE/'review-input-pins.json').read_bytes())
 assert value['artifact_count']==len(value['artifacts'])
 assert [str(p.relative_to(ROOT)) for p in current_paths()]==[r['path'] for r in value['artifacts']],'Actual complete four-scope artifact set'
 for r in value['artifacts']:
  d=(ROOT/r['path']).read_bytes();assert len(d)==r['bytes'] and sha(d)==r['sha256'],r['path']
 result={'result':'passed','artifact_count':value['artifact_count'],'review_input_count':pin_count,'manifest_sha256':sha(MANIFEST.read_bytes()),'runtime':'unverified'}
 print(result);return result
if __name__=='__main__':verify() if '--verify' in sys.argv else create()
