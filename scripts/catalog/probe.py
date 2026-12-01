#!/usr/bin/env python3
"""Only identity, schema, and help probes. Deliberately no run/check/generate execution."""
import datetime
import hashlib
import json
import pathlib
import re
import subprocess
from acquire import ROOT, CANDIDATE, EVIDENCE, encode, save, digest

def main():
    results=[]
    def run(label, command, output=None):
        try:
            p=subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=35)
            row={'label':label,'argv':[str(a) for a in command], 'returncode':p.returncode,
                 'stdout':p.stdout.decode('utf-8','replace'),'stderr':p.stderr.decode('utf-8','replace')}
            if output is not None and p.returncode==0:
                json.loads(p.stdout)
                save(output,p.stdout)
                row.pop('stdout')
                row.update(output=str(output.relative_to(ROOT)), sha256=digest(p.stdout),bytes=len(p.stdout))
        except Exception as e:
            row={'label':label,'argv':[str(a) for a in command],'error_type':type(e).__name__,'error':str(e)}
        results.append(row)
        return row
    product=json.loads((ROOT/'Vendor/product-core.json').read_text())
    binaries={'candidate':CANDIDATE/'binary/sing-box','product':ROOT/product['corePath']}
    for label, binary in binaries.items():
        if not binary.exists():
            results.append({'label':label,'error':'binary unavailable'});continue
        run(label+'.version',[str(binary),'version'])
        run(label+'.help',[str(binary),'--help'])
        output=CANDIDATE/'schema.json' if label=='candidate' else EVIDENCE/'product-build.schema.json'
        run(label+'.schema',[str(binary),'schema'],output)
        run(label+'.go-build-info',[str(ROOT/'.build/toolchains/go1.26.7/go/bin/go'),'version','-m',str(binary)])
        if label!='candidate': continue
        for cmd in ('check','format','merge','schema','rule-set','generate'):
            row=run(label+'.'+cmd+'.help',[str(binary),cmd,'--help'])
            if cmd in ('rule-set','generate'):
                names=[]
                block=row.get('stdout','').split('Available Commands:')
                if len(block)>1:
                    for line in block[1].split('Flags:')[0].splitlines():
                        match=re.match(r'^  ([a-zA-Z0-9_-]+)\s+',line)
                        if match: names.append(match.group(1))
                for name in names:
                    run(label+'.'+cmd+'.'+name+'.help',[str(binary),cmd,name,'--help'])
    now=datetime.datetime.now(datetime.timezone.utc).astimezone(datetime.timezone(datetime.timedelta(hours=8)))
    path=EVIDENCE/('probes-'+now.strftime('%Y%m%dT%H%M%S%f')+'.json')
    save(path,encode({'as_of':now.isoformat(),'probes':results,'executed_run':False,'executed_generate':False,
                      'executed_check':False,'identity_hashes':{k:digest(p.read_bytes()) for k,p in binaries.items() if p.exists()}}))
    print(json.dumps({'receipt':str(path.relative_to(ROOT)), 'results':[{k:v for k,v in r.items() if k not in ('stdout','argv')} for r in results]},ensure_ascii=False))

if __name__=='__main__': main()
