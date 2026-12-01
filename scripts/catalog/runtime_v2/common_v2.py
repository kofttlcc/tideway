"""Build/audit-only paths. Portable reader never imports this module."""
import hashlib,json
from pathlib import Path
ROOT=Path(__file__).resolve().parents[3];BASE=ROOT/'Vendor/candidates/sing-box-1.14.2'
OLD=BASE/'runtime/s2-catalog-1';OUT=BASE/'runtime/s2-catalog-2'
EVIDENCE=ROOT/'docs/evidence/v3-s2-catalog-2';BUILD=ROOT/'.build/v3-s2-catalog-2';CODE=ROOT/'scripts/catalog/runtime_v2'
SCOPES=[str(p.relative_to(ROOT)) for p in [CODE,OUT,EVIDENCE,BUILD]]
MANIFESTS={'v3-s0-a':'4133178b5534c8941a5159b8035a606fab6b0f46a89aeaa2b3cb39d3c144528c',
 'v3-s0-a2':'ffaba5388b2856289c78cd9cff23ef436db89de64f61ee5cfcad279b57b67ab1',
 'v3-s0-a3':'65006c42f2035e693bb18c65634e6687d8ccac5aac710a4b81e1a83fd878587d',
 'v3-s0-a4':'540c9ae25a0f1d2954c31e91a507460eebbe61d202a6d8e841954921633dd8d5',
 'v3-s2-catalog-1':'918ea1928b56c62124230d09f8f0e64a3d8aef499d94a384117e47d6a3181f6f'}
LEGACY_NAMES=['contract.json','pool.json','index.json','schema.json']
SNAPSHOTS={
 **{'a3-'+n:BASE/'refinements/s0-a3'/n for n in ['overlay.json','contract.json','dependency-lock.json','M-follow-up.json','investigations.json']},
 **{'a4-'+n:BASE/'refinements/s0-a4'/n for n in ['overlay.json','contract.json','A3-effective-source-layer.json','remaining.json','manual-review-registry.json','dependency-lock.json']},
 **{n+'-manifest.json':ROOT/'docs/evidence'/n/'manifest.json' for n in ['v3-s0-a3','v3-s0-a4','v3-s2-catalog-1']}}
INPUTS={**{n:OLD/n for n in LEGACY_NAMES},**{'snapshots/'+n:p for n,p in SNAPSHOTS.items()}}
def sha(d):return hashlib.sha256(d).hexdigest()
def read(p):return json.loads(p.read_bytes())
def save(p,v):p.parent.mkdir(parents=True,exist_ok=True);p.write_text(json.dumps(v,sort_keys=True,ensure_ascii=False,indent=2)+'\n')
def pin(p):d=p.read_bytes();return {'path':str(p.relative_to(ROOT)),'bytes':len(d),'sha256':sha(d)}
def read_baseline():
 b=read(EVIDENCE/'baseline.json')
 for name,r in b['inputs'].items():
  assert pin(INPUTS[name])==r,('fixed input drift',name)
 return b
