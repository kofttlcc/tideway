"""Reproject fixed metadata into a separate self-owned output and compare bytes."""
from common import OUT,EVIDENCE,BUILD,save,sha,now,verify_inputs
from project import project

def main():
    destination=BUILD/'reproduction';before=verify_inputs();project(destination);checks=[]
    for name in ['contract.json','pool.json','index.json','schema.json']:
        a=(OUT/name).read_bytes();b=(destination/name).read_bytes();assert a==b,name
        checks.append({'file':name,'passed':True,'bytes':len(a),'sha256':sha(a)})
    assert before==verify_inputs(),'source drift'
    save(EVIDENCE/'reproduction.json',{'as_of':now(),'passed':len(checks),'failed':0,'checks':checks,
      'destination':str(destination),'inputs_before_equal_after':True,'inputs':before,'offline':True,'core_invocations':0,
      'claim':'Exact byte reproducibility of all four runtime data files; not GUI/core/runtime acceptance'})
    print('all four runtime data files byte-identical',flush=True)

if __name__=='__main__':main()
