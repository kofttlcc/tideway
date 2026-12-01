"""One independent deterministic full bundle rebuild, every byte compared."""
from common_v2 import *
from build_v2 import build
def main():
 dest=BUILD/'reproduction';assert not dest.exists(),'Retain prior reproduction rather than overwrite'
 build(dest);names=sorted(str(p.relative_to(OUT)) for p in OUT.rglob('*') if p.is_file())
 assert names==sorted(str(p.relative_to(dest)) for p in dest.rglob('*') if p.is_file())
 rows=[]
 for name in names:
  data=(dest/name).read_bytes();assert data==(OUT/name).read_bytes(),name
  rows.append({'name':name,'bytes':len(data),'sha256':sha(data),'byte_equal':True})
 save(EVIDENCE/'reproduction.json',{'result':'passed','independent_rebuilds':1,'all_bundle_files':len(rows),'total_bundle_bytes':sum(r['bytes'] for r in rows),'files':rows});print('Every byte equal across',len(rows),'independently rebuilt bundle files')
if __name__=='__main__':main()
