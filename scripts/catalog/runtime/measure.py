"""Observed fresh-process load/query costs; no arbitrary performance pass gate."""
import json
import platform
import resource
import statistics
import subprocess
import sys
import time
from common import OUT,EVIDENCE,save,now,sha
from reader import Catalog

def worker():
    start=time.perf_counter();c=Catalog(OUT,sha((OUT/'contract.json').read_bytes()));load=time.perf_counter()-start
    operations={};id='sb142-e1d59479fce886b01a3916c5'
    def run(name,count,fn):
        samples=[]
        for _ in range(count):
            start=time.perf_counter();fn();samples.append(time.perf_counter()-start)
        operations[name]={'trials':count,'seconds':samples,'min':min(samples),'median':statistics.median(samples),'max':max(samples)}
    run('lookup-occurrence',50,lambda:c.lookup(id))
    sid=c.lookup(id)['effective']['effective_source_fields'][0]
    run('source-declaration',50,lambda:c.source_field(sid))
    run('search-native-symbol',10,lambda:c.search('domain_strategy'))
    run('HTTP-minimal-factory-and-required-evaluation',10,lambda:c.factory_draft(c.factory_id('outbounds','http')))
    run('all-72-active-factories',3,lambda:[c.factory_draft(id) for id in c.factories() if c.factory(id)['create_type_available']])
    run('full-outbound-form-template-traversal',3,lambda:c.form(c.at_path('/outbounds')[0]))
    run('all-three-recursion-template-instances',5,lambda:[c.recursive_instance(id,'/route/rules/0/rules/0/rules/0') for id in c.index['recursive_edges']])
    peak=resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
    print(json.dumps({'load_seconds':load,'operations':operations,'process_max_rss_bytes':peak if sys.platform=='darwin' else peak*1024}))

def main():
    workers=[]
    for trial in range(5):
        result=subprocess.run([sys.executable,__file__,'--worker'],capture_output=True,text=True,check=True)
        workers.append(json.loads(result.stdout));print('fresh process '+str(trial+1)+' measured',flush=True)
    loads=[r['load_seconds'] for r in workers];files={path.name:{'bytes':path.stat().st_size,'sha256':sha(path.read_bytes())} for path in OUT.iterdir() if path.is_file()}
    save(EVIDENCE/'performance-observations.json',{'as_of':now(),'python':sys.version,'platform':platform.platform(),
        'runtime':'Python stdlib offline reader; not Swift/Desktop performance','contract_sha256':sha((OUT/'contract.json').read_bytes()),
        'reader_source_sha256':sha((__import__('pathlib').Path(__file__).parent/'reader.py').read_bytes()),
        'data_files':files,'total_data_bytes':sum(v['bytes'] for v in files.values()),'fresh_processes':workers,
        'load_summary_seconds':{'trials':5,'min':min(loads),'median':statistics.median(loads),'max':max(loads)},
        'max_rss_scope':'Whole fresh Python process maximum resident set; includes interpreter, loaded metadata, caches and queries',
        'criteria':'Observation only; no arbitrary threshold or invented performance guarantee'})
    print('observed load median '+str(statistics.median(loads))+' seconds',flush=True)

if __name__=='__main__':worker() if '--worker' in sys.argv else main()
