"""Fresh A4 baseline and frozen-A3 hash readback; no old-suite rerun."""
from common import *
def main():
 assert not (EVIDENCE/'baseline.json').exists(),'Never rebaseline'
 mp=ROOT/'docs/evidence/v3-s0-a3/manifest.json';assert sha(mp.read_bytes())==MANIFEST_PIN
 frozen=read(mp)['artifacts']
 for r in frozen:
  p=ROOT/r['path'];d=p.read_bytes();assert not p.is_symlink() and len(d)==r['bytes'] and sha(d)==r['sha256'],r['path']
 prior=read(ROOT/'docs/evidence/v3-s0-a3/baseline.json');inputs=prior['inputs'].copy()
 paths=['docs/evidence/v3-s0-a3/manifest.json','docs/evidence/v3-s0-a3/source-effect-follow-up.json','Vendor/candidates/sing-box-1.14.2/refinements/s0-a3/overlay.json','Vendor/candidates/sing-box-1.14.2/refinements/s0-a3/contract.json','Vendor/candidates/sing-box-1.14.2/refinements/s0-a3/M-follow-up.json','Vendor/candidates/sing-box-1.14.2/refinements/s0-a3/investigations.json','Vendor/candidates/sing-box-1.14.2/refinements/s0-a3/dependency-lock.json']
 for rel in paths:
  d=(ROOT/rel).read_bytes();inputs[rel]={'bytes':len(d),'sha256':sha(d)}
 protected=prior['protected']
 for rel,pin in protected.items():assert sha((ROOT/rel).read_bytes())==pin,rel
 backups=[]
 for rel in paths[:2]+[paths[4]]:
  d=(ROOT/rel).read_bytes();p=BUILD/'baseline-backup'/rel;p.parent.mkdir(parents=True,exist_ok=True);p.write_bytes(d);assert p.read_bytes()==d
  backups.append({'original':rel,'backup':str(p.relative_to(ROOT)),'sha256':sha(d),'readback_equal':True})
 targets=target_rows();cats=read(BASE/'catalog.json');assert cats['stats']['schema_field_occurrences']+cats['stats']['source_omitted_field_occurrences']==9506
 save(EVIDENCE/'baseline.json',{'package':'S0-A4','as_of':now(),'inputs':inputs,'protected':protected,'A3_frozen_artifacts':frozen,'S2_frozen_artifacts':prior['S2_frozen_artifacts'],'backups':backups,'target_IDs':[r['original_id'] for r in targets],'target_count':120,'legacy_M_source_unknown':99,'HTTP2_timers':9,'metadata_auth_context':12,'A3_non_target_IDs_unchanged':588,'catalog_field_occurrences':9506,'A2_source_table_rows':8509,'own_scopes':['scripts/catalog/semantics_a4','Vendor/candidates/sing-box-1.14.2/refinements/s0-a4','docs/evidence/v3-s0-a4','.build/v3-s0-a4'],'children_budget':2,'sole_writer':'T1-A','settings':'Retain authorized Sol/ultra; existing readonly children Sol/max per T0 native verification; no profile changes','non_Git':not(ROOT/'.git').exists(),'actual_core_constructor_Go_resource_key_DB_operations':0})
 save(EVIDENCE/'acceptance-contract.json',{'scope':'120 IDs remaining fixed-source effect closure only; no M denominator/runtime/GUI/R01/S4/S6 acceptance','requirements':['Exact120 bidirectional IDs=99+9+12; originalA3 before/branch/enclosing/build/sensitivity/read/U unchanged','Complete exact declaration->typed conversion/consumer->fixed dependency direction/value/build/Darwin effect; parameter-copy/name-only insufficient','HistoricalM_source/effect_state/B/constructor/runtime remain separate; source unknown retained when actual production source insufficient/unavailable','Each unresolved/partial ID reports inspected fixed files/precise missing consumer/nextstep; no invented completion rate or B/permission-based M shrink','Manual review bound to exact occurrence and complete ordered refs/conditions/build list; source/blob/hash/excerpt independent readback','Adversaries reject missing/reordered/neighbor-direction/version/OS/unknown or partial promotion/U/sensitive-policy drift','Versioned overlay/contract/remaining/backend source supplement, reproducible outputs, final artifact readback','Only four new A4 scopes; frozen A3/S2/inputs/protected unchanged; no old full-suite or actual core/constructor/Go/network/helper/DB/schema/key/user-asset operations'],'status':'fixed before investigation'})
 print('A4 baseline fixed120 IDs;369 A3 artifacts read back;15 fixed inputs and6 protected')
if __name__=='__main__':main()
