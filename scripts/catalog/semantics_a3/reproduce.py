"""Offline four-file byte reproduction inside the new A3 build scope."""
from common import OUT,BUILD,EVIDENCE,read,save,sha
from build import build
from verify import verify
def main():
 dest=BUILD/'reproduction';build(dest);rows=[]
 for name in ['contract.json','overlay.json','M-follow-up.json','summary.json']:
  original=(OUT/name).read_bytes();replica=(dest/name).read_bytes()
  assert original==replica,name
  rows.append({'name':name,'original_sha256':sha(original),'reproduced_sha256':sha(replica),'bytes':len(replica),'byte_equal':True})
 validation=verify(read(dest/'overlay.json'))
 save(EVIDENCE/'reproduction.json',{'result':'passed','four_files':rows,'reproduced_overlay_validation':validation,'scope':'new .build/v3-s0-a3/reproduction only; old S2 never regenerated','core_invocations':0,'runtime':'unverified'})
 print('Four A3 catalog files byte-identical; reproduced overlay independently validated')
if __name__=='__main__':main()
