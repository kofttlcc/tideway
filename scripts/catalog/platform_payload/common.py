# -*- coding: utf-8 -*-
"""Only source metadata for the one direct-type gap; never execute Go/tooling."""
import hashlib,json,datetime,urllib.request,urllib.parse
from pathlib import Path
ROOT=Path(__file__).resolve().parents[3]
CODE=ROOT/'scripts/catalog/platform_payload'
OUT=ROOT/'Vendor/candidates/sing-box-1.14.2/refinements/s0-backend-type-1'
EVIDENCE=ROOT/'docs/evidence/v3-s0-backend-type-1'
BUILD=ROOT/'.build/v3-s0-backend-type-1'
SCOPES=[str(p.relative_to(ROOT)) for p in [CODE,OUT,EVIDENCE,BUILD]]
BOX='af6e64c3b69e6132ebaee0e1a3d24e93903f6709'
OLD_MANIFEST='95c1e8222e2a8ceee8fedbe2bec36a2700e61d27c5be24d8a61f0ea38298cfa9'
T0_UPDATES={'docs/implementation/README.md':{'bytes':87792,'sha256':'cfff4c17a7ccea5dcfdd65f0ee248f5d153a98133dfbf662e405d59cc76e8de1'},'docs/implementation/acceptance.md':{'bytes':31006,'sha256':'86622efabb48774f509535134f21f24ca653c9033bf64219fe79379c166fd98d'}}
def sha(b):return hashlib.sha256(b).hexdigest()
def blob(b):return hashlib.sha1(b'blob '+str(len(b)).encode()+b'\0'+b).hexdigest()
def read(p):return json.loads(p.read_text())
def stamp():return datetime.datetime.now(datetime.timezone.utc).isoformat()
def save(p,v):
 assert any(p.resolve().is_relative_to((ROOT/s).resolve()) for s in SCOPES)
 p.parent.mkdir(parents=True,exist_ok=True);p.write_text(json.dumps(v,ensure_ascii=False,sort_keys=True,indent=2)+'\n')
def pin(p):
 assert p.is_file() and not p.is_symlink()
 b=p.read_bytes();return {'path':str(p.relative_to(ROOT)),'bytes':len(b),'sha256':sha(b)}
def frozen():
 old=ROOT/'docs/evidence/v3-s0-backend-1/manifest.json';assert sha(old.read_bytes())==OLD_MANIFEST
 m=read(old);base=read(ROOT/'docs/evidence/v3-s0-backend-1/baseline.json')
 rows={r['path']:r for r in base['inherited_frozen_regular_files']}
 rows.update({r['path']:{k:r[k] for k in ['path','bytes','sha256']} for r in m['artifacts']})
 # Keep the old package's own manifest pin separately: its inventory excludes
 # itself. 2769 is the accepted inherited-plus-artifact union, not 2770.
 assert len(rows)==2769
 for p,r in rows.items():
  now=pin(ROOT/p)
  expected={'path':p,**T0_UPDATES[p]} if p in T0_UPDATES else r
  assert now==expected,('frozen scope drift',p)
 return {'regular_union_count':len(rows),'current_regular_union_bytes':sum(pin(ROOT/p)['bytes'] for p in rows),'BACKEND1_manifest_separate':pin(old),'BACKEND1_baseline_separate':pin(ROOT/'docs/evidence/v3-s0-backend-1/baseline.json'),'protected_files':len(base['protected_files']),'T0_current_main_records':[pin(ROOT/p) for p in T0_UPDATES],'historical_baseline':'unchanged; two explicit T0 post-acceptance updates applied only to this new audit'}
def fetch(url,relative,reason,expected_blob=None):
 u=urllib.parse.urlparse(url);assert u.scheme=='https' and u.hostname in {'api.github.com','raw.githubusercontent.com'}
 assert not any(x in u.path.lower() for x in ['/archive/','.zip','.tar','/assets/','/testdata/','/fixtures/','/cert/','/certificates/','/privatekey/','/test/','_test.go'])
 p=OUT/relative;assert '..' not in Path(relative).parts and not Path(relative).is_absolute() and not p.is_symlink()
 registry=EVIDENCE/'acquisition.json';rows=read(registry) if registry.exists() else []
 old=next((r for r in rows if r['url']==url and r['local_path']==str(p.relative_to(ROOT))),None)
 if old:
  assert pin(p)['sha256']==old['sha256'];return p,old
 started=stamp()
 try:
  req=urllib.request.Request(url,headers={'User-Agent':'fixed-direct-type-source-review','Accept':'application/vnd.github+json' if u.hostname=='api.github.com' else 'text/plain'})
  with urllib.request.urlopen(req,timeout=30) as res:
   assert urllib.parse.urlparse(res.url).hostname in {'api.github.com','raw.githubusercontent.com'}
   b=res.read(2_000_001);assert len(b)<=2_000_000;b.decode('utf-8')
   status=res.status;headers={k:res.headers.get(k) for k in ['Content-Type','ETag','Last-Modified']}
 except Exception as e:
  failures=EVIDENCE/'acquisition-failures.json';v=read(failures) if failures.exists() else []
  v.append({'url':url,'UTC':started,'error':str(e),'bytes_acquired':False});save(failures,v);raise
 if expected_blob:assert blob(b)==expected_blob,('exact blob mismatch',url)
 p.parent.mkdir(parents=True,exist_ok=True)
 if p.exists():assert p.read_bytes()==b
 else:p.write_bytes(b)
 row={'url':url,'local_path':str(p.relative_to(ROOT)),'reason':reason,'as_of_UTC':started,'status':status,'headers':headers,'bytes':len(b),'sha256':sha(b),'git_blob_sha1':blob(b) if u.hostname=='raw.githubusercontent.com' else None,'expected_blob':expected_blob,'execution':'none; source is data'}
 rows.append(row);save(registry,rows);return p,row
