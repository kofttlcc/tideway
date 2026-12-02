"""Create immutable package baseline and scoped input backups before research."""
import collections
from common import ROOT,BASE,A2,OUT,EVIDENCE,BUILD,read,save,sha,now,locked_inputs

def main():
    if (EVIDENCE/'baseline.json').exists():raise ValueError('Baseline already exists; never rebaseline drift')
    inputs=locked_inputs();pending=read(A2/'M-follow-up-refined.json');mr=read(A2/'M-refinement.json')
    ids=[id for g in pending['groups'] for id in g['occurrence_ids']]
    unknown={r['id'] for r in mr['occurrences'] if r['decision']['M_source'] is None}
    assert len(ids)==len(set(ids))==708 and set(ids)==unknown and len(pending['groups'])==61
    dependency=sum(len(g['occurrence_ids']) for g in pending['groups'] if g['policy_id'] in {'P-socket-dependency','P-brutal-dependency'})
    assert dependency==315
    for path in [OUT,EVIDENCE,BUILD]:path.mkdir(parents=True,exist_ok=True)
    protected=['AGENTS.md','docs/plans/2026-09-10-macos代理App開發計劃.md','Vendor/product-core.json',
      'Vendor/patches/sing-box-v1.14.0-libproc-owner.patch','Vendor/patches/sing-v0.9.0-beta.4-udp-source.patch',
      'Vendor/tideway-core-1.14.0-process-owner.1/sing-box']
    backups=[]
    for path in [A2/'M-follow-up-refined.json',ROOT/'docs/evidence/v3-s0-a2/manifest.json',ROOT/'docs/evidence/v3-s2-catalog-1/manifest.json',ROOT/'docs/plans/2026-09-10-macos代理App開發計劃.md']:
        destination=BUILD/'baseline-backup'/path.relative_to(ROOT);destination.parent.mkdir(parents=True,exist_ok=True)
        data=path.read_bytes();destination.write_bytes(data);assert destination.read_bytes()==data
        backups.append({'original':str(path.relative_to(ROOT)),'backup':str(destination.relative_to(ROOT)),'bytes':len(data),'sha256':sha(data),'readback_equal':True})
    frozen=read(ROOT/'docs/evidence/v3-s2-catalog-1/manifest.json')['artifacts']
    for row in frozen:
        data=(ROOT/row['path']).read_bytes();assert len(data)==row['bytes'] and sha(data)==row['sha256'],row['path']
    save(EVIDENCE/'baseline.json',{'package':'S0-A3','as_of':now(),'fixed_box_commit': 'af6e64c3b69e6132ebaee0e1a3d24e93903f6709',
      'inputs':inputs,'pending_ids':sorted(ids),'groups':61,'dependency_platform':315,'specific_field':393,
      'known_counts':{'true_conditional_source':7799,'Android_limited_false':2},'all_original_runtime_ids':8509,
      'protected':{rel:sha((ROOT/rel).read_bytes()) for rel in protected},'S2_frozen_artifacts':frozen,
      'backups':backups,'Package.swift':{'owner':'T1-B; observation only','sha256':sha((ROOT/'Package.swift').read_bytes())},
      'own_scopes':['scripts/catalog/semantics_a3','Vendor/candidates/sing-box-1.14.2/refinements/s0-a3','docs/evidence/v3-s0-a3','.build/v3-s0-a3'],
      'core_invocations':0,'actual_secret_or_resource_reads':0,'child_budget':0,'non_git':not (ROOT/'.git').exists(),
      'settings':'User authorized retained gpt-6.1-sol/ultra; this T1 changes no model/reasoning/Fast settings'})
    save(EVIDENCE/'acceptance-contract.json',{'version':'s0-a3-contract-2026-10-02-1','requirements':[
      'Exact bidirectional coverage of all 708 IDs/61 groups, each occurrence retains original branch/enclosing/build evidence; existing 7799 true and 2 Android-limited remain unchanged',
      'Decision requires declaration -> exact typed conversion/consumer -> fixed dependency/Darwin/build/conditional effect; declaration or name alone cannot promote unknown',
      'U and M remain distinct from delivered B/App/permissions; exact other-OS-only or accepted-no-op proof required for restriction, no shrinking for missing B',
      'Each unresolved ID retains a specific missing-evidence explanation and actionable next step; report resolved/remaining honestly; runtime/constructor/GUI unverified',
      'Independent hashed overlay contract with before/after, source lines/blob/SHA, build/platform/condition facts and evidence levels; preserve A2 shadowing/sensitivity/read-policy boundaries',
      'Executable/thin adapter/libbox comparison covers fixed platform API/dependencies, existing App vs missing callbacks, one core/session/resource owner, native options, permissions/signing premises and both local patches',
      'Effective branch negatives reject missing consumer, false OS inference, neighbor branch/build contamination, B-based M shrink and silently removed unknowns; source excerpts independently hash/line read back',
      'Only new four scopes, backed up/read back; old S0/A2/S2/product/plan/protected unchanged; no core/network listener/helper/DB/key/config/vault operations; no old full-suite rerun'],
      'claim':'Source/data package and necessary backend design; not R01/full M execution/GUI/S4/S6 acceptance',
      'completion':'All 708 receive investigated evidence or an explicit remaining gap; no invented completion-rate target'})
    print('baseline: 708 IDs / 61 groups (315 dependency + 393 specific); four backups and 62 frozen S2 artifact hashes matched')

if __name__=='__main__':main()
