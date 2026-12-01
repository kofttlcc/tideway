"""Four independent deterministic byte rebuilds in new self-created A4 test directories."""
from common import *
from build import build
def main():
 names=['contract.json','overlay.json','remaining.json','summary.json','manual-review-registry.json','A3-effective-source-layer.json'];rows=[]
 for n in range(1,5):
  dest=BUILD/('reproduce-'+str(n));build(dest)
  checks=[]
  for name in names:
   d=(dest/name).read_bytes();want=(OUT/name).read_bytes();assert d==want,(n,name)
   checks.append({'path':str((dest/name).relative_to(ROOT)),'name':name,'sha256':sha(d),'bytes':len(d),'byte_equal':True})
  rows.append({'rebuild':n,'artifacts':checks})
 save(EVIDENCE/'reproducibility.json',{'result':'passed','byte_exact_rebuilds':4,'artifacts_each':6,'rebuilds':rows,'source_code_not_executed':True});print('4 byte-exact rebuilds of6 artifacts')
if __name__=='__main__':main()
