#!/usr/bin/env python3
import datetime,hashlib,json
from pathlib import Path
R=Path(__file__).resolve().parents[2];E=R/'docs/evidence/v3-s2-validation-1'
def row(p):
 b=(R/p).read_bytes();return {'path':p,'byte_count':len(b),'sha256':hashlib.sha256(b).hexdigest()}
def main():
 assert not (E/'baseline.json').exists(),'baseline is write-once'
 pins={'docs/evidence/v3-s1-doc-3/artifact-manifest.json':'750af88cf96f103b3a1572dbced7d2db17a4742f0226df72882f625a3f427506','docs/evidence/v3-s2-catalog-2/manifest.json':'f13a461c15972ed0043ec541439e9dfe81637589cb90748d768c8321fe23b23d','docs/evidence/v3-s1-legacy-1/manifest.json':'15d3da442e941f3f58b7423f98ed0644e31e8e8a1fdabeaf6e53cdadb66b018b','Vendor/candidates/sing-box-1.14.2/runtime/s2-catalog-2/schema.json':'15133dc518142b7082f120fa7ed08dabb5b28768850e4bebcde67272cbd58d47','Vendor/candidates/sing-box-1.14.2/runtime/s2-catalog-2/contract-v2.json':'63f5d0a2143a038005a4475e0eba337cad274d6d72eada6b622f7c3bf183a981'}
 fixed=[row(p)for p in pins]
 for x in fixed:assert x['sha256']==pins[x['path']],x
 protected=['AGENTS.md','docs/plans/2026-09-10-macos代理App開發計劃.md']
 for directory in ['Sources/TidewayNativeDocument','Sources/TidewayCore','Sources/TidewayLegacyCompatibility','Tests/TidewayLegacyCompatibilityChecks','scripts/legacy-compatibility','scripts/catalog/runtime_v2']:
  protected.extend(str(p.relative_to(R))for p in sorted((R/directory).rglob('*'))if p.is_file()and not p.is_symlink()and '__pycache__'not in p.parts)
 sources=[str(p.relative_to(R))for p in sorted((R/'Vendor/candidates/sing-box-1.14.2/upstream/option').glob('*.go'))]
 sources+=['Vendor/candidates/sing-box-1.14.2/upstream/route/router.go','Vendor/candidates/sing-box-1.14.2/upstream/common/httpclient/manager.go','Vendor/candidates/sing-box-1.14.2/refinements/s0-a3/source/sing-box/adapter/outbound/manager.go']
 observations=[row(p)for p in ['Package.swift','docs/implementation/README.md','docs/implementation/acceptance.md']]
 data={'format':1,'UTC':datetime.datetime.now(datetime.timezone.utc).isoformat(),'core_tag':'v1.14.2','core_commit':'af6e64c3b69e6132ebaee0e1a3d24e93903f6709','fixed':fixed,'protected':[row(p)for p in protected],'primary_sources':[row(p)for p in sources],'concurrent_observations':observations,'child_allowance':0,'write_scopes':['Sources/TidewayNativeValidation','Tests/TidewayNativeValidationChecks','scripts/native-validation','docs/evidence/v3-s2-validation-1','.build/v3-s2-validation-1'],'non_Git':not(R/'.git').exists()}
 (E/'baseline.json').write_text(json.dumps(data,ensure_ascii=False,indent=2)+'\n')
 contract={'version':'s2-validation-1-acceptance-v1','V01':'Pure reusable caller schema/CST API; fixed pins; full revision binding; immutable source; no ambient IO/material/core checks','V02':'4790 schema-context graph and all actual keywords; boolean/type/integer/enum/const/required/properties/additional/propertyNames/unevaluated/items/min/max/pattern/ref/allOf/anyOf/oneOf; ref siblings, evaluated annotations, recursion, ambiguity; no optional-parent child required','V03':'Exact tokens above2^53, fractions, equality1/1.0/1e0, signed zero, long mantissa/exponent; codepoint identity and all presence kinds; budget/cancel distinct','V04':'Source-grounded tag namespaces incl shared endpoint/outbound, duplicates and missing/wrong/unknown kind; escaped and numeric keys; proven semantic restrictions and source gaps; complete72 registry catalog states retained','V05':'Stable redacted diagnostics with evidence kind, exact pointer/occurrence/reference/span/schema/source and branch trace; complete revision late rejection; no secret values','V06':'Caller-positive byte/work budgets; per-segment cancellation; iterative deep schema/ref and instances; rapid repeated evaluation; no artificial numeric/graph correctness cutoff','V07':'Isolated Swift6 build/run; nonsecret fixtures/representative nestedRule/sharedTLS/maps/all registry drafts; reproducible runner, source/binary/results pins, failures retained, readback/sealed evidence; no product/core/GUI/system execution'}
 (E/'acceptance-contract.json').write_text(json.dumps(contract,ensure_ascii=False,indent=2)+'\n')
 print(json.dumps({'baseline':True,'protected':len(protected),'primary':len(sources),'fixed':len(fixed)},ensure_ascii=False))
if __name__=='__main__':main()
