# -*- coding: utf-8 -*-
"""Seal new files only; no old package tests, rebaseline, or product operations."""
import ast,re
from common import *
from validate import check_scope_path,check_contract

manifest=EVIDENCE/'manifest.json'
assert not manifest.exists(),'sealed package is immutable; do not reseal'
v=read(EVIDENCE/'validation.json')
assert v['status']=='passed' and v['metadata_check_count']==7 and v['negative_case_count']==28
assert v['byte_valid_wrong_semantic_anchor_count']==7 and v['runtime_executed']==0
assert v['requirements']['T1']=='unverified' and v['requirements']['T2'].startswith('unverified:')
assert sha((EVIDENCE/'negative-cases.json').read_bytes())==v['negative_cases_sha256']
assert sha((EVIDENCE/'frozen-scope-audit.json').read_bytes())==v['frozen_audit_sha256']
check_contract(read(EVIDENCE/'type-addendum.json'))
assert sha((ROOT/'docs/evidence/v3-s0-backend-1/manifest.json').read_bytes())==OLD_MANIFEST
assert sha((EVIDENCE/'source-refs.json').read_bytes())=='baaedae4fcb3648c465157c0bbcecbf93ed4b1f4cea2523f6448f8d7fcd368f2'
for p in T0_UPDATES:assert pin(ROOT/p)=={'path':p,**T0_UPDATES[p]}
# Only README and this new sealing script changed after the passed validation.
# Check their affected surfaces directly; no reason to rerun an old package.
doc=(EVIDENCE/'README.md').read_text()
assert '本次取得的七份 gomobile 來源沒有兩個目標的 literal symbol' in doc
assert '7 組 metadata 檢查通過，28 個鏈特定負例' in doc
assert '**B1 完整直接型別閉合仍為「未驗證」**' in doc and '**47 行**' in doc
assert doc.count('```')%2==0
for link in re.findall(r'\]\(([^)]+)\)',doc):
 if not link.startswith('https://') and link!='manifest.json':assert (EVIDENCE/link).is_file()
ast.parse(Path(__file__).read_text(),filename=__file__)
save(EVIDENCE/'seal-preconditions.json',{'as_of_UTC':stamp(),'status':'passed',
 'validated_receipt':pin(EVIDENCE/'validation.json'),'source_refs':pin(EVIDENCE/'source-refs.json'),'type_addendum':pin(EVIDENCE/'type-addendum.json'),
 'affected_readback':'Final README wording/results and new seal.py AST checked; prior 7 metadata checks/28 negatives not repeated',
 'old_manifest':pin(ROOT/'docs/evidence/v3-s0-backend-1/manifest.json'),
 'T1_T2':'unverified; no target declaration/exact producer or nil-empty semantics','runtime_executed':0})
rows=[]
for s in SCOPES:
 for p in sorted((ROOT/s).rglob('*')):
  if p.is_file() or p.is_symlink():
   check_scope_path(str(p.relative_to(ROOT)))
   rows.append(pin(p))
assert len({r['path'] for r in rows})==len(rows)
save(manifest,{'format':'s0-backend-type-1-manifest-v1','package':'S0-BACKEND-TYPE-1','sealed_at_UTC':stamp(),
 'scopes':SCOPES,'artifact_count':len(rows),'regular_file_bytes':sum(r['bytes'] for r in rows),'artifacts':sorted(rows,key=lambda r:r['path']),
 'self_excluded':True,'baseline_sha256':sha((EVIDENCE/'baseline.json').read_bytes()),'validation_sha256':sha((EVIDENCE/'validation.json').read_bytes()),
 'previous_BACKEND1_manifest_sha256':OLD_MANIFEST,'type_closure':'unverified','requirements':v['requirements'],'runtime_executed':0,
 'verification':'All listed rows and manifest JSON are read back before successful return; no product compilation or execution'})
readback=read(manifest)
assert readback['artifacts']==sorted(rows,key=lambda r:r['path'])
for r in readback['artifacts']:assert pin(ROOT/r['path'])==r
actual={str(p.relative_to(ROOT)) for s in SCOPES for p in (ROOT/s).rglob('*') if p.is_file() or p.is_symlink()}
assert actual=={r['path'] for r in rows}|{str(manifest.relative_to(ROOT))}
print(json.dumps({'manifest':pin(manifest),'artifact_count_excluding_manifest':len(rows),'artifact_bytes_excluding_manifest':readback['regular_file_bytes'],'metadata_checks':7,'negative_cases':28,'byte_valid_wrong_semantic_anchors':7,'source_refs':25,'unique_referenced_production_files':13,'runtime_executed':0,'T1_T2_B1':'unverified','seal_readback':'passed'},ensure_ascii=False))
