"""Run only pre-gated synthetic format and merge fixtures with isolated -D.

Case plans and safety receipts are written before any invocation; outputs are
new files. No check, run, generate, directories/config defaults or secret assets.
"""
import base64
import os
import subprocess
from common import BASE, BUILD, EVIDENCE, REFINEMENT, digest, encoded, immutable_bytes, save, source, now, base_catalog
from fixtures import cases
from gate import audit, audit_command

PUBLIC_ASSET=b'S0-A2 PUBLIC SYNTHETIC TEXT\n\nsecond public line\n'

def raw_info(path, raw):
    return {'path':str(path), 'bytes':len(raw), 'sha256':digest(raw),
            'base64':base64.b64encode(raw).decode()}

def run(declared_cases, stem='g03', scope='g03-cases'):
    cat=base_catalog()
    binary=BASE/'binary/sing-box'
    assert digest(binary.read_bytes())==cat['identities']['candidate']['binary_sha256']
    runroot=BUILD/scope
    assert not runroot.exists(), 'Preserve previous run; use a separately reviewed run scope'
    runroot.mkdir()
    prepared=[]
    for row in declared_cases:
        cwd=runroot/row['id'];cwd.mkdir()
        asset=cwd/'assets/public-fixture.txt'
        immutable_bytes(asset,PUBLIC_ASSET)
        assets={asset.resolve():digest(PUBLIC_ASSET)}
        inputs=[];gates=[]
        for name,raw in row['inputs']:
            path=cwd/name
            immutable_bytes(path,raw)
            inputs.append(raw_info(path,raw))
            gates.append(audit(raw,cwd,assets))
        if row['operation']=='format':
            argv=[str(binary),'format','-c','stdin','-D',str(cwd),'--disable-color']
            output=None
        else:
            output=cwd/'merged-output.json'
            argv=[str(binary),'merge',str(output),'-D',str(cwd),'--disable-color']
            for name in row.get('cli_order') or [name for name,_ in row['inputs']]:
                argv.extend(['-c',name])
        audit_command(argv,cwd,output)
        assert all(g['status']=='passed' for g in gates),(row['id'],gates)
        prepared.append({'spec':{k:v for k,v in row.items() if k!='inputs'},
            'raw_inputs':inputs,'safety_gate':gates,'argv':argv,'cwd':str(cwd),
            'output_path':str(output) if output else None,'output_absent_before':not output.exists() if output else None})
    immutable_bytes(EVIDENCE/(stem+'-case-plan.json'),encoded({'as_of':now(),'cases':prepared,'execution_started':False,
        'command_source_audit':[
            source('cmd/sing-box/cmd.go',44), source('cmd/sing-box/cmd.go',67),
            source('cmd/sing-box/cmd_run.go',48),source('cmd/sing-box/cmd_run.go',72),
            source('cmd/sing-box/cmd_format.go',34), source('cmd/sing-box/cmd_merge.go',65)],
        'source_findings':['Explicit -c disables implicit config.json fallback; no -C config directories',
            'Persistent preRun creates logger/registry context and chdir, does not create or start a Box',
            'format uses readConfig/typed unmarshal/Omitempty/encode, writes only stdout without --write',
            'merge path-resource pass restricted by gate to owned non-secret certificate text; SSH/key/ECH references forbidden',
            'readConfig sorts paths lexically before merge; no upstream code import or network action']}))
    safe_env={'PATH':'/usr/bin:/bin','LANG':'C.UTF-8','TZ':'Asia/Hong_Kong'}
    results=[]
    for row in prepared:
        cwd=__import__('pathlib').Path(row['cwd'])
        output=__import__('pathlib').Path(row['output_path']) if row['output_path'] else None
        audit_command(row['argv'],cwd,output)
        stdin=base64.b64decode(row['raw_inputs'][0]['base64']) if row['spec']['operation']=='format' else None
        proc=subprocess.run(row['argv'],cwd=cwd,env=safe_env,input=stdin,capture_output=True,timeout=10)
        stdout=cwd/'stdout.bin';stderr=cwd/'stderr.bin'
        immutable_bytes(stdout,proc.stdout);immutable_bytes(stderr,proc.stderr)
        accepted=proc.returncode==0
        expectation=row['spec']['expectation']
        result={**row,'exit':proc.returncode,'accepted':accepted,'stdout':raw_info(stdout,proc.stdout),
            'stderr':raw_info(stderr,proc.stderr),'stdout_utf8':proc.stdout.decode('utf-8','replace'),
            'stderr_utf8':proc.stderr.decode('utf-8','replace'),'expectation_status':'exploratory' if expectation=='explore' else
                 'passed' if accepted==(expectation=='accepted') else 'failed',
            'input_bytes_unchanged':all(digest(__import__('pathlib').Path(x['path']).read_bytes())==x['sha256'] for x in row['raw_inputs']),
            'output':raw_info(output,output.read_bytes()) if output and output.is_file() else None,
            'source_explanation_status':'pending review','core_check':'unverified','runtime':'unverified'}
        results.append(result)
    receipt={'as_of':now(),'base_catalog_sha256':cat and digest((BASE/'catalog.json').read_bytes()),
        'binary_sha256':digest(binary.read_bytes()),'cases':results,
        'counts':{'total':len(results),'accepted':sum(x['accepted'] for x in results),
            'rejected':sum(not x['accepted'] for x in results),'fixed_expectations':sum(x['expectation_status']!='exploratory' for x in results),
            'failed_expectations':sum(x['expectation_status']=='failed' for x in results)},
        'executed_check':False,'executed_run':False,'executed_generate':False,'key_operation':False,
        'asset_basis':'owned public synthetic text, not an X509 certificate or key; no secret fields/references',
        'source_explanations':'separate refinement; original expectations/results remain immutable'}
    immutable_bytes(EVIDENCE/(stem+'-raw-results.json'),encoded(receipt))
    save(REFINEMENT/(stem+'-result-index.json'),{'base_catalog_sha256':receipt['base_catalog_sha256'],'counts':receipt['counts'],
        'case_ids':[x['spec']['id'] for x in results],'plan_sha256':digest((EVIDENCE/(stem+'-case-plan.json')).read_bytes()),
        'results_sha256':digest((EVIDENCE/(stem+'-raw-results.json')).read_bytes())})
    print(receipt['counts'])
    print('Unexpected fixed expectations:',[(x['spec']['id'],x['exit']) for x in results if x['expectation_status']=='failed'])

if __name__=='__main__':
    run(cases())
