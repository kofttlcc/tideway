"""A4 fixed public-source/data utilities; never executes core or resources."""
import hashlib,json,datetime,functools
from pathlib import Path
ROOT=Path(__file__).resolve().parents[3]
BASE=ROOT/'Vendor/candidates/sing-box-1.14.2'
A2=BASE/'refinements/s0-a2';A3=BASE/'refinements/s0-a3';OUT=BASE/'refinements/s0-a4'
EVIDENCE=ROOT/'docs/evidence/v3-s0-a4';BUILD=ROOT/'.build/v3-s0-a4'
COMMIT='af6e64c3b69e6132ebaee0e1a3d24e93903f6709';SING='87c33f17688fe3dd80eeabef7c3f7a69152ccd42'
MANIFEST_PIN='65006c42f2035e693bb18c65634e6687d8ccac5aac710a4b81e1a83fd878587d'
def sha(d):return hashlib.sha256(d).hexdigest()
def blob(d):return hashlib.sha1(b'blob '+str(len(d)).encode()+b'\0'+d).hexdigest()
def read(p):return json.loads(p.read_text())
def save(p,v):p.parent.mkdir(parents=True,exist_ok=True);p.write_text(json.dumps(v,sort_keys=True,ensure_ascii=False,indent=2)+'\n')
def now():return datetime.datetime.now(datetime.timezone.utc).isoformat()
def identity(v):return sha(json.dumps(v,sort_keys=True,ensure_ascii=False).encode())
def production(path):return path.endswith(('.go','.mod','.sum')) and not path.endswith(('_test.go','_fuzzer.go')) and Path(path).name!='fortest.go' and not any(x.casefold() in {'test','tests','testdata','fixtures','example','examples','stuntest','embeddedtest'} for x in Path(path).parts)
def locks():
 data=read(A3/'dependency-lock.json')['repositories'].copy()
 if (OUT/'dependency-lock.json').exists():data.update(read(OUT/'dependency-lock.json')['repositories'])
 data.update({'sing-box':{'commit':COMMIT,'github_repository':'SagerNet/sing-box'},'sing':{'commit':SING,'github_repository':'SagerNet/sing'}})
 return data
def tree_path(repo):
 if repo=='sing-box':return BASE/'metadata/root-tree.json'
 if repo=='sing':return BASE/'dependency/sing-tree.json'
 p=OUT/'metadata'/repo/'tree.json'
 return p if p.exists() else A3/'metadata'/repo/'tree.json'
def source_path(repo,path):
 options=([BASE/'upstream'/path,A2/'supplemental-source/sing-box'/path] if repo=='sing-box' else [BASE/'dependency/sing'/path,A2/'supplemental-source/sing'/path] if repo=='sing' else [])
 for p in options+[A3/'source'/repo/path,OUT/'source'/repo/path]:
  if p.exists():return p
 raise FileNotFoundError(repo+':'+path)
def evidence(repo,path,start,end,role,why):
 assert production(path);p=source_path(repo,path);data=p.read_bytes();ls=data.decode().splitlines()
 if end is None:end=len(ls)
 assert 1<=start<=end<=len(ls),(repo,path,start,end,len(ls))
 pin=locks()[repo]
 return {'repository':repo,'commit':pin['commit'],'path':path,'local_path':str(p.relative_to(ROOT)),'line_start':start,'line_end':end,'sha256':sha(data),'git_blob_sha1':blob(data),'excerpt':'\n'.join(ls[start-1:end]),'role':role,'explanation':why,'url':'https://github.com/'+pin['github_repository']+'/blob/'+pin['commit']+'/'+path+'#L'+str(start)}
def locked_inputs():return read(EVIDENCE/'baseline.json')['inputs']
@functools.lru_cache(maxsize=1)
def target_rows():
 # Derived identity table from frozen inputs only; verifier still hashes actual files each call.
 ledger=read(A3/'M-follow-up.json');supp=read(ROOT/'docs/evidence/v3-s0-a3/source-effect-follow-up.json')
 origin={p['original_id']:p for p in read(A3/'overlay.json')['patches']}
 groups={r['original_id']:'legacy_M_source_unknown' for r in ledger['remaining']}
 for state,rows in supp['groups'].items():
  for row in rows:assert row['original_id'] not in groups;groups[row['original_id']]=state
 assert len(groups)==120 and sum(v=='legacy_M_source_unknown' for v in groups.values())==99
 return [{'original_id':id,'target_kind':groups[id],'A3':origin[id]} for id in sorted(groups)]
