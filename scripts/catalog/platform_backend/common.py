"""Research-only scoped paths and fixed lineage. No core/runtime execution."""
import hashlib,json,datetime
from pathlib import Path
ROOT=Path(__file__).resolve().parents[3]
CODE=ROOT/'scripts/catalog/platform_backend';OUT=ROOT/'Vendor/candidates/sing-box-1.14.2/refinements/s0-backend-1'
EVIDENCE=ROOT/'docs/evidence/v3-s0-backend-1';BUILD=ROOT/'.build/v3-s0-backend-1'
SCOPES=[str(p.relative_to(ROOT)) for p in [CODE,OUT,EVIDENCE,BUILD]]
BOX='af6e64c3b69e6132ebaee0e1a3d24e93903f6709'
S2C2_MANIFEST='f13a461c15972ed0043ec541439e9dfe81637589cb90748d768c8321fe23b23d'
T0_POST_ACCEPTED={'docs/implementation/README.md':{'bytes':83442,'sha256':'9161bb79b2b35dfbfda2191abb0698c0523941512ef6bfcb9c2525cc87f46c52'},'docs/implementation/acceptance.md':{'bytes':29691,'sha256':'5ab12e53480ada418ba4a9ef08f497a3a77ddbbb1fd3c72232800e224f5ffd88'}}
def sha(data):return hashlib.sha256(data).hexdigest()
def blob(data):return hashlib.sha1(b'blob '+str(len(data)).encode()+b'\0'+data).hexdigest()
def read(path):return json.loads(path.read_bytes())
def save(path,value):
 path.parent.mkdir(parents=True,exist_ok=True);path.write_text(json.dumps(value,ensure_ascii=False,sort_keys=True,indent=2)+'\n')
def pin(path):
 assert path.is_file() and not path.is_symlink(),str(path)
 data=path.read_bytes();return {'path':str(path.relative_to(ROOT)),'bytes':len(data),'sha256':sha(data)}
def stamp():return datetime.datetime.now(datetime.timezone.utc).isoformat()
def baseline():
 value=read(EVIDENCE/'baseline.json')
 for row in value['direct_inputs']:
  assert pin(ROOT/row['path'])==row,('fixed research input drift',row['path'])
 return value
