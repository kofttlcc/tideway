"""Seal final A3 source/data artifacts; readback only, no suite/core reruns."""
import ast
import collections
import re
from pathlib import Path
from common import ROOT,BASE,OUT,EVIDENCE,BUILD,COMMIT,SING,read,save,sha,blob,production,locked_inputs,now
from scope_check import main as scope_check

def main():
 scope_check()
 val=read(EVIDENCE/'validation.json');sem=read(EVIDENCE/'semantic-mutants.json');neg=read(EVIDENCE/'binding-negatives.json')
 backend=read(EVIDENCE/'backend-validation.json');rep=read(EVIDENCE/'reproduction.json');dis=read(EVIDENCE/'discovery-regressions.json');scope=read(EVIDENCE/'scope-validation.json')
 assert val['result']=='passed' and val['covered_ids']==708 and val['source_anchors_read_back']==470 and val['known_unchanged']==7801
 assert sem['count']==21 and sem['all_rejected'] and neg['count']==12 and neg['all_rejected']
 assert dis['count']==10 and all(x['result']=='passed' for x in dis['tests'])
 assert backend['result']=='passed' and backend['fixed_source_anchors']==42 and len(backend['critical_source_assertions'])==13 and all(backend['critical_source_assertions'].values())
 assert rep['result']=='passed' and len(rep['four_files'])==4
 for f in rep['four_files']:assert f['byte_equal'] and sha((OUT/f['name']).read_bytes())==f['original_sha256']==f['reproduced_sha256']
 reported=read(EVIDENCE/'delegation.json')['T0_final_review_report']
 assert sha((OUT/'overlay.json').read_bytes())==reported['overlay_sha256']
 assert sha((ROOT/'scripts/catalog/semantics_a3/verify.py').read_bytes())==reported['verifier_sha256']
 assert sha((EVIDENCE/'backend-review.json').read_bytes())==reported['backend_sha256']
 supplement=read(EVIDENCE/'source-effect-follow-up.json')
 assert supplement['overlay_sha256']==reported['overlay_sha256'] and supplement['additional_HTTP2_timer_source_gap_IDs']==9
 source=read(OUT/'overlay.json');patches={p['original_id']:p for p in source['patches']}
 for state,rows in supplement['groups'].items():
  for r in rows:
   p=patches[r['original_id']];assert r['effect_state']==p['after']['effect_state']==state and r['M_source_unchanged'] is p['after']['M_source'] and r['evidence_refs']==p['after']['evidence_refs']
 locks=read(OUT/'dependency-lock.json')['repositories']
 trees={'sing-box':read(BASE/'metadata/root-tree.json'),'sing':read(BASE/'dependency/sing-tree.json')}
 for repo in locks:
  if repo not in trees:trees[repo]=read(OUT/'metadata'/repo/'tree.json')
 tree_blobs={repo:{v['path']:v['sha'] for v in tree['tree'] if v['type']=='blob'} for repo,tree in trees.items()}
 downloaded=[]
 for directory in sorted((OUT/'source').iterdir()):
  assert directory.is_dir() and directory.name in tree_blobs
  for p in sorted(directory.rglob('*')):
   if p.is_file():
    rel=p.relative_to(directory).as_posix();assert production(rel) and not p.is_symlink(),str(p)
    data=p.read_bytes();assert blob(data)==tree_blobs[directory.name][rel],str(p)
    downloaded.append({'path':str(p.relative_to(ROOT)),'repository':directory.name,'production_path':rel,'sha256':sha(data),'git_blob_sha1':blob(data)})
 save(EVIDENCE/'downloaded-source-readback.json',{'result':'passed','count':len(downloaded),'sources':downloaded,'claim':'All newly acquired public production blobs match pinned official Git tree; no source execution'})
 docs=[]
 for name in ['README.md','backend-review.md']:
  p=EVIDENCE/name;data=p.read_bytes();txt=data.decode();assert txt==p.read_text() and txt.count('```')%2==0
  headings=re.findall(r'^#{1,6} .+$',txt,re.M);assert headings and '未驗證' in txt
  targets=re.findall(r'\]\((/Users/lijt/[^\n]+?)\)',txt)
  for target in targets:
   if target.endswith('/manifest.json'):continue
   assert Path(target).is_file(),'Document local link missing: '+target
  docs.append({'path':str(p.relative_to(ROOT)),'sha256':sha(data),'bytes':len(data),'lines':len(txt.splitlines()),'headings':headings,'table_rows':sum(l.startswith('|') for l in txt.splitlines()),'code_fences_balanced':True,'local_file_links_read_back':len(targets),'complete_UTF8_readback':True})
 save(EVIDENCE/'document-readback.json',{'result':'passed','documents':docs,'claim':'Full UTF8 contents/sections/tables/fences/local links preserved; no rendered App/runtime claim; manifest link checked after seal'})
 requirements=read(EVIDENCE/'acceptance-contract.json')['requirements']
 save(EVIDENCE/'acceptance.json',{'package':'S0-A3','scope':'Source/data investigation and necessary backend design only','result':'passed for eight package requirements','requirements':[{'number':i+1,'requirement':r,'status':'通過','boundary':'Source annotations/effect_state and investigated gaps; no complete functional M/runtime acceptance'} for i,r in enumerate(requirements)],'source_annotation_resolution':{'resolved':609,'new_true':596,'new_false':13,'M_source_unknown':99,'additional_HTTP2_source_timer_gaps':9,'conditional_metadata_review_IDs':12},'U_and_counts':{'A2_source_table_rows_retained':8509,'catalog_field_occurrences_unchanged':9506,'all_catalog_U_unchanged':True,'final_M_execution_denominator':'not computed'},'verification':{'source_anchors':470,'old_mutants_rejected':21,'new_binding_negatives_rejected':12,'discovery_regressions':10,'backend_anchors':42,'backend_critical_assertions':13,'byte_reproduction_files':4,'frozen_S2_artifacts_unchanged':62},'not_accepted':{'complete_functional_M':'未驗證','constructor_check_start_core':'未驗證','GUI_native_worker_callback_implementation':'未驗證','actual_fd_helper_network_persistence_permissions_signing':'未驗證','R01_S4_S6':'未驗證'},'unknowns_retained':True,'old_full_suites_rerun':False})
 roots=[ROOT/p for p in read(EVIDENCE/'baseline.json')['own_scopes']]
 exclusions={EVIDENCE/'manifest.json',EVIDENCE/'seal-readback.json'};artifacts=[];formats=collections.Counter()
 for root in roots:
  for p in sorted(root.rglob('*')):
   assert not p.is_symlink()
   if p.is_file() and p not in exclusions:
    d=p.read_bytes()
    if p.suffix=='.json':read(p);formats['JSON']+=1
    elif p.suffix=='.py':ast.parse(d.decode(),filename=str(p));formats['Python AST']+=1
    artifacts.append({'path':str(p.relative_to(ROOT)),'bytes':len(d),'sha256':sha(d),'kind':'file'})
 manifest={'package':'S0-A3','as_of':now(),'format':'s0-a3-source-data-manifest-v1','fixed_box_commit':COMMIT,'artifacts':artifacts,'artifact_count':len(artifacts),'total_bytes':sum(r['bytes'] for r in artifacts),'format_readback_counts':dict(formats),'inputs':locked_inputs(),'protected':read(EVIDENCE/'baseline.json')['protected'],'S2_frozen_manifest_sha256':'918ea1928b56c62124230d09f8f0e64a3d8aef499d94a384117e47d6a3181f6f','S2_runtime_contract_sha256':'529d3ecebbd56af037cca2d985d4b7b556c7aa72fd54c97f5f155bdbefb74ed9','scope':'Four new A3 scopes only; T0/T1-B/old packages untouched; source annotations not functional M/R01/GUI acceptance','self_reference_policy':'manifest.json and seal-readback.json excluded to avoid cycles; seal-readback holds manifest hash','new_downloaded_fixed_source_blobs':len(downloaded),'runtime':'unverified'}
 save(EVIDENCE/'manifest.json',manifest)
 for r in manifest['artifacts']:
  d=(ROOT/r['path']).read_bytes();assert len(d)==r['bytes'] and sha(d)==r['sha256'],r['path']
 assert read(EVIDENCE/'manifest.json')==manifest
 for d in docs:
  txt=(ROOT/d['path']).read_text()
  for target in re.findall(r'\]\((/Users/lijt/[^\n]+?)\)',txt):assert Path(target).is_file()
 digest=sha((EVIDENCE/'manifest.json').read_bytes())
 save(EVIDENCE/'seal-readback.json',{'result':'passed','manifest_sha256':digest,'artifacts_read_back':len(artifacts),'total_bytes':manifest['total_bytes'],'documents_all_local_links_exist':True,'all_eight_package_requirements':'passed for source/data scope','core_runtime_GUI_R01_S4_S6':'unverified','complete_M_denominator':'not computed'})
 print(len(artifacts),'artifacts read back; manifest SHA256',digest)

if __name__=='__main__':main()
