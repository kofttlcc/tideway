"""S0-A3: fixed public source/data only; no executable or resource operations."""
import datetime
import hashlib
import json
from pathlib import Path

ROOT=Path(__file__).resolve().parents[3]
BASE=ROOT/'Vendor/candidates/sing-box-1.14.2'
A2=BASE/'refinements/s0-a2'
OUT=BASE/'refinements/s0-a3'
EVIDENCE=ROOT/'docs/evidence/v3-s0-a3'
BUILD=ROOT/'.build/v3-s0-a3'
COMMIT='af6e64c3b69e6132ebaee0e1a3d24e93903f6709'
SING='87c33f17688fe3dd80eeabef7c3f7a69152ccd42'
PINS={'catalog.json':'6200204000d1f293314b59d1d7bbec4445f11ee15d700e0cefad589f08bc11b9',
 'refinements/s0-a2/M-follow-up-refined.json':'58a5242e3d3fa05a01ed9f670d79506e9bd806046088d4e4baecf6fac020210e',
 'refinements/s0-a2/M-refinement.json':'021316bd049f2a961f608127817c700ecc0f51c0e2c7355c09267c8e2b22c603',
 'refinements/s0-a2/sensitivity-refinement.json':'6ad3f47e80c205327e9dc2e621a98b5e97098e407523ed3798541e1b07084989',
 'refinements/s0-a2/source-resolution-reference-refinement.json':'467efb8773221d97cb7da87e5a194886d59732def83c283502c79d36d12bc48f',
 'runtime/s2-catalog-1/contract.json':'529d3ecebbd56af037cca2d985d4b7b556c7aa72fd54c97f5f155bdbefb74ed9'}

def sha(data):return hashlib.sha256(data).hexdigest()
def blob(data):return hashlib.sha1(b'blob '+str(len(data)).encode()+b'\0'+data).hexdigest()
def read(path):return json.loads(path.read_text())
def save(path,value):
    path.parent.mkdir(parents=True,exist_ok=True);path.write_text(json.dumps(value,ensure_ascii=False,sort_keys=True,indent=2)+'\n')
def now():return datetime.datetime.now(datetime.timezone.utc).isoformat()
def locked_inputs():
    result={}
    for rel,pin in PINS.items():
        path=BASE/rel;data=path.read_bytes();assert sha(data)==pin,rel
        result[str(path.relative_to(ROOT))]={'bytes':len(data),'sha256':pin}
    for rel,pin in [('docs/evidence/v3-s0-a2/manifest.json','ffaba5388b2856289c78cd9cff23ef436db89de64f61ee5cfcad279b57b67ab1'),
      ('docs/evidence/v3-s2-catalog-1/manifest.json','918ea1928b56c62124230d09f8f0e64a3d8aef499d94a384117e47d6a3181f6f')]:
        data=(ROOT/rel).read_bytes();assert sha(data)==pin,rel;result[rel]={'bytes':len(data),'sha256':pin}
    return result

def source_path(repository,path):
    options=([BASE/'upstream'/path,A2/'supplemental-source/sing-box'/path] if repository=='sing-box' else
      [BASE/'dependency/sing'/path,A2/'supplemental-source/sing'/path] if repository=='sing' else [])
    options.append(OUT/'source'/repository/path)
    for candidate in options:
        if candidate.exists():return candidate
    raise FileNotFoundError(repository+':'+path)

def production(path):
    parts=Path(path).parts
    return path.endswith(('.go','.mod','.sum')) and not any(p.casefold() in {'testdata','fixtures','example','examples','tests','test'} for p in parts) and not path.endswith('_test.go')

def evidence(repository,path,start,end,role,explanation):
    assert production(path),path
    file=source_path(repository,path);data=file.read_bytes();lines=data.decode().splitlines()
    if end is None:end=len(lines)
    assert 1<=start<=end<=len(lines),(repository,path,start,end,len(lines))
    if repository=='sing-box':commit=COMMIT;remote='SagerNet/sing-box'
    elif repository=='sing':commit=SING;remote='SagerNet/sing'
    else:
        info=read(OUT/'dependency-lock.json')['repositories'][repository];commit=info['commit'];remote=info['github_repository']
    return {'repository':repository,'commit':commit,'path':path,'local_path':str(file.relative_to(ROOT)),
      'line_start':start,'line_end':end,'sha256':sha(data),'git_blob_sha1':blob(data),
      'url':'https://github.com/'+remote+'/blob/'+commit+'/'+path+'#L'+str(start),
      'excerpt':'\n'.join(lines[start-1:end]),'role':role,'explanation':explanation}
