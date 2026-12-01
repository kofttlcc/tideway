"""Once-only current accepted lineage; preserve prior historical receipts."""
from common import *
def main():
 assert not (EVIDENCE/'baseline.json').exists(),'do not rebaseline'
 oldbase=read(ROOT/'docs/evidence/v3-s2-catalog-2/baseline.json');m=ROOT/'docs/evidence/v3-s2-catalog-2/manifest.json'
 assert sha(m.read_bytes())==S2C2_MANIFEST,'accepted sealed S2C2 pin'
 original={r['path']:r for group in ['frozen_files','protected'] for r in oldbase[group]}
 for group in ['inputs','modules']:
  original.update({r['path']:r for r in oldbase[group].values()})
 for r in read(m)['artifacts']:
  if r['kind']=='file':original[r['path']]={k:r[k] for k in ['path','bytes','sha256']}
 original[str(m.relative_to(ROOT))]=pin(m)
 superseded=[];frozen=[]
 for path,old in sorted(original.items()):
  now=pin(ROOT/path)
  if path in T0_POST_ACCEPTED:
   assert {k:now[k] for k in ['bytes','sha256']}==T0_POST_ACCEPTED[path]
   superseded.append({'path':path,'S2C2_historical_receipt':old,'T0_explicit_post_acceptance_receipt':now,'basis':'trusted T0 acceptance/update message; do not alter S2C2 baseline or artifacts'})
  else:assert now==old,('unrecognized inherited drift',path)
  frozen.append(now)
 assert len(frozen)==2615,('fixed inherited regular file union',len(frozen))
 protected=[pin(p) for p in [ROOT/'AGENTS.md',ROOT/'Package.swift',ROOT/'docs/plans/2026-09-10-macos代理App開發計劃.md',*[p for d in ['Sources','Tests','docs/implementation'] for p in (ROOT/d).rglob('*') if p.is_file()]] if p.is_file()]
 direct=[ROOT/p for p in ['docs/evidence/v3-s0-a3/backend-review.json','docs/evidence/v3-s0-a3/backend-review.md','docs/evidence/v3-s0-a4/backend-source-addendum.json','Vendor/candidates/sing-box-1.14.2/refinements/s0-a3/dependency-lock.json','Vendor/candidates/sing-box-1.14.2/refinements/s0-a4/remaining.json','Vendor/candidates/sing-box-1.14.2/upstream/adapter/platform.go','Vendor/candidates/sing-box-1.14.2/upstream/experimental/libbox/platform.go','Vendor/candidates/sing-box-1.14.2/upstream/experimental/libbox/tun.go','Vendor/candidates/sing-box-1.14.2/upstream/experimental/libbox/service.go','Vendor/candidates/sing-box-1.14.2/upstream/option/tun.go']]
 value={'format':'s0-backend-1-baseline-v1','as_of_UTC':stamp(),'task':'S0-BACKEND-1 source comparison and design only','own_scopes':SCOPES,
  'inherited_frozen_regular_files':frozen,'protected_files':protected,'direct_inputs':[pin(p) for p in direct],
  'explicit_T0_post_acceptance_updates':superseded,'S2C2_manifest_sha256':S2C2_MANIFEST,'fixed_sing_box':{'version':'1.14.2','commit':BOX},
  'preexisting_newscope_content':'all four paths absent in initial rg; starter common.py and baseline.py created by this task',
  'permissions':'read necessary public primary metadata/production source; write only four new scopes; no core/Go/Swift/bridge/GUI/system/config/credentials/assets/DB operations or deletions',
  'session_settings':'gpt-6.1-sol/ultra; two reused readonly Sol/max handles; no changes','Git':'non-Git; no initialization','prior_R_states':'unchanged'}
 save(EVIDENCE/'baseline.json',value)
 requirements=[
  {'id':'B1','requirement':'complete fixed native/libbox callbacks and switches, original inputs/outputs/options, PID/fd/context/generation/Close and platform/build, exact sources; four approaches compared','acceptance':'every declared interface method mapped, no getter/binary subset used to shrink native U/M'},
  {'id':'B2','requirement':'official public Apple production concrete consumer traced with full commit/dependency/framework/core version evidence','acceptance':'search evidence and exact acquired source refs retained; nonmatching or unavailable consumer explicitly unverified; no declaration/HEAD/release-number inference treated as target implementation'},
  {'id':'B3','requirement':'OpenInterface→NE/raw, proxy match domains/other fields, DNS/routes/auto_route/interface/Wi-Fi/process paths and Apple primary constraints','acceptance':'source-realized, callback-to-implement, API/permission condition and unknown separated; raw proxy/PAC not equated to NE matchDomains'},
  {'id':'B4','requirement':'actionable architecture recommendation/alternatives with one core per session, mode selection/config compatibility and switch ownership/version/revision/digest/error/restore contract','acceptance':'evidence-backed recommendation and explicit proposed internal contract; old public APIs/PID/CoreAPI/two patches unchanged; final decision T0'},
  {'id':'B5','requirement':'S4/S6 work split and precise future verification entries tied to callback/resource scope/failure','acceptance':'check/start graph, snapshot/cache side effects, fd/Close errors retained; tests specified only, none executed'},
  {'id':'B6','requirement':'exact source refs/version/direction/platform bindings, hash/blob/line readback, counterexamples, scoped/protected audit and sealed manifest','acceptance':'every key claim/ref valid; only required public metadata/production files; exact all scoped artifacts and inherited/protected hashes; pass/fail/unverified honest'}]
 save(EVIDENCE/'acceptance-contract.json',{'format':'s0-backend-1-acceptance-v1','as_of_UTC':stamp(),'requirements':requirements,
  'delivery_acceptance':'comparison can be delivered with explicit missing/nonmatching source; missing necessary selection evidence remains unverified, not scored away',
  'selection_prerequisite':'matching concrete target platform implementation and actual S4/S6 runtime are separately unverified until directly established',
  'R01_S4_S6_full_App':'not changed by this research/design package','forbidden':'no core/constructor/check/start/network resource/FD/service/DB/schema/config/credential/key/asset execution or access; public metadata retrieval only'})
 OUT.mkdir(parents=True,exist_ok=True);BUILD.mkdir(parents=True,exist_ok=True)
 print({'baseline_frozen':len(frozen),'protected':len(protected),'direct_inputs':len(direct),'explicit_postaccepted_T0_updates':len(superseded),'requirements':6})
if __name__=='__main__':main()
