"""S2-CATALOG-1 scopes and immutable input identities (metadata only)."""
import datetime
import json
from pathlib import Path
from format_contract import VERSION,CATALOG_SHA,A2_MANIFEST_SHA,S0_MANIFEST_SHA,SCHEMA_SHA,SENSITIVITY_SHA,sha

ROOT=Path(__file__).resolve().parents[3]
BASE=ROOT/'Vendor/candidates/sing-box-1.14.2'
A2=BASE/'refinements/s0-a2'
OUT=BASE/'runtime/s2-catalog-1'
EVIDENCE=ROOT/'docs/evidence/v3-s2-catalog-1'
BUILD=ROOT/'.build/v3-s2-catalog-1'
INPUTS={'base_catalog':BASE/'catalog.json','schema':BASE/'schema.json','S0_manifest':ROOT/'docs/evidence/v3-s0-a/manifest.json',
 'A2_manifest':ROOT/'docs/evidence/v3-s0-a2/manifest.json',
 **{name.removesuffix('.json'):A2/name for name in ['source-resolution-reference-refinement.json','M-refinement.json','consumer-evidence.json',
 'sensitivity-refinement.json','M-follow-up-refined.json','g03-semantics.json','g03-phase-refinement.json','g03-claim-boundaries.json']}}

def read(path):return json.loads(path.read_text())
def save(path,value):
    path.parent.mkdir(parents=True,exist_ok=True)
    path.write_text(json.dumps(value,ensure_ascii=False,sort_keys=True,indent=2)+'\n')
def now():return datetime.datetime.now(datetime.timezone.utc).isoformat()
def source_hashes():return {name:{'path':str(path.relative_to(ROOT)),'bytes':path.stat().st_size,'sha256':sha(path.read_bytes())} for name,path in INPUTS.items()}

def verify_inputs():
    hashes=source_hashes()
    assert hashes['base_catalog']['sha256']==CATALOG_SHA
    assert hashes['A2_manifest']['sha256']==A2_MANIFEST_SHA
    assert hashes['S0_manifest']['sha256']==S0_MANIFEST_SHA
    assert hashes['schema']['sha256']==SCHEMA_SHA
    assert hashes['sensitivity-refinement']['sha256']==SENSITIVITY_SHA
    manifest=read(INPUTS['A2_manifest']);listed={r['path']:r for r in manifest['artifacts'] if r['kind']=='file'}
    for name,path in INPUTS.items():
        if path.parent==A2:
            assert listed[str(path.relative_to(ROOT))]['sha256']==hashes[name]['sha256'],name
    return hashes
