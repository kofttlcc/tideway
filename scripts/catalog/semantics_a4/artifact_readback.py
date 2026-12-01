"""Actual source/hash/blob/receipt and structured-file syntax readback only."""
import ast,re
from common import *
from verify import validate_package,load_package
def main():
 package_result=validate_package(load_package());lock=locks();trees={};acquired=read(EVIDENCE/'acquisition-files.json')['files'];source_rows=[]
 for r in acquired:
  repo=r['repository'];path=r['path'];assert production(path) and r['commit']==lock[repo]['commit']
  if repo not in trees:trees[repo]={x['path']:x['sha'] for x in read(tree_path(repo))['tree'] if x['type']=='blob'}
  p=ROOT/r['local_path'];assert p==source_path(repo,path) and p.is_file() and not p.is_symlink()
  d=p.read_bytes();d.decode('utf-8');assert len(d)==r['bytes'] and sha(d)==r['sha256'] and blob(d)==r['git_blob_sha1']==trees[repo][path]
  assert r['url']=='https://raw.githubusercontent.com/'+lock[repo]['github_repository']+'/'+r['commit']+'/'+path
  source_rows.append({'path':r['local_path'],'sha256':sha(d),'git_blob_sha1':blob(d),'bytes':len(d),'passed':True})
 actual_a4_sources={str(p.relative_to(ROOT)) for p in (OUT/'source').rglob('*') if p.is_file()}
 assert actual_a4_sources <= {r['local_path'] for r in acquired},'Every new production source has acquisition receipt'
 mod=source_path('sing-box','go.mod').read_text();assert re.search(r'^go 1\.25\.5$',mod,re.M)
 parsed=[]
 for rel in read(EVIDENCE/'baseline.json')['own_scopes']:
  for p in sorted((ROOT/rel).rglob('*')):
   assert not p.is_symlink(),str(p)
   if not p.is_file():continue
   assert '__pycache__' not in p.parts and p.suffix!='.pyc'
   d=p.read_bytes();kind=None
   if p.suffix=='.json':__import__('json').loads(d.decode('utf-8'));kind='JSON parsed'
   elif p.suffix=='.py':ast.parse(d.decode('utf-8'),filename=str(p));kind='Python AST parsed; not imported or executed source'
   elif p.suffix in {'.go','.mod','.sum','.md','.log'}:d.decode('utf-8');kind='UTF8 readback'
   if kind:parsed.append({'path':str(p.relative_to(ROOT)),'sha256':sha(d),'bytes':len(d),'check':kind})
 save(EVIDENCE/'artifact-readback.json',{'result':'passed','source_receipts_verified':len(acquired),'new_A4_production_files_receipted':len(actual_a4_sources),
  'source_readbacks':source_rows,'syntax_and_text_readbacks':parsed,'package_validation':package_result,
  'module_minimum':'Go1.25.5','candidate_Go':'Go1.26.8; source selection only; no toolchain execution','Go_core_constructor_resource_operations':0})
 print(len(acquired),'source receipts/hash/blob/full URLs and',len(parsed),'syntax/text files read back')
if __name__=='__main__':main()
