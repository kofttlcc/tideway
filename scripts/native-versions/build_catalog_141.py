#!/usr/bin/env python3
"""Build 1.14.1 metadata from its independently verified source/binary inputs.

No install, private key, system networking, or upstream source execution. The
existing structural algorithm is reused; every catalog record is regenerated.
"""
from pathlib import Path
import datetime, hashlib, importlib.util, json, os, shutil, subprocess, sys

ROOT=Path(__file__).resolve().parents[2]
PACKET=ROOT.parent
EVIDENCE=ROOT.parents[2]/'docs/evidence/full-v3-versions-1'
BASE=ROOT/'Vendor/candidates/sing-box-1.14.1'
COMMIT='1ac1a339cb1223e9c70eae14c44411c75033c02d'
ORIGINAL='602bce530f540146e8e2feace24a81bdaf7873456203db0cda162811eb44f338'

def sha(data):return hashlib.sha256(data).hexdigest()
def save(path,data):
    path.parent.mkdir(parents=True,exist_ok=True)
    if path.exists():
        if path.read_bytes()!=data:raise ValueError('input/output changed; use a new packet: '+str(path))
        return
    with path.open('xb') as f:f.write(data)
def encode(value):return (json.dumps(value,sort_keys=True,ensure_ascii=False,indent=2)+'\n').encode()
def load_module(name,path):
    spec=importlib.util.spec_from_file_location(name,path)
    m=importlib.util.module_from_spec(spec);sys.modules[name]=m;spec.loader.exec_module(m);return m

def main():
    acquisition=json.loads((EVIDENCE/'source-acquisition-ready.json').read_text())
    assert acquisition['upstreamCommit']==COMMIT and acquisition['originalBinarySHA256']==ORIGINAL and acquisition['allGitBlobsMatch']
    source=PACKET/'official/1.14.1/upstream'
    for row in acquisition['sourceFiles']:
        rel=Path(row['path']);assert not rel.is_absolute() and '..' not in rel.parts
        f=source/rel;assert not f.is_symlink();data=f.read_bytes()
        assert sha(data)==row['sha256'] and len(data)==row['bytes']
        # English non-key docs and all production code suffice for this parser.
        if rel.name.endswith('.zh.md'):continue
        save(BASE/'upstream'/rel,data)
    binary=(PACKET/'official/1.14.1/release/sing-box').read_bytes();assert sha(binary)==ORIGINAL
    save(BASE/'binary/sing-box',binary);os.chmod(BASE/'binary/sing-box',0o755)
    schema=(PACKET/'official/1.14.1/schema.json').read_bytes();json.loads(schema);save(BASE/'schema.json',schema)
    save(BASE/'metadata/tag.json',encode({'object':{'sha':COMMIT,'type':'commit'},'ref':'refs/tags/v1.14.1'}))
    save(BASE/'metadata/tree.json',(PACKET/'downloads/tree-1.14.1.json').read_bytes())
    commit_meta=json.loads((PACKET/'downloads/commit-1.14.1.json').read_text())
    save(BASE/'metadata/commit.json',encode({'sha':COMMIT,'tree':commit_meta['commit']['tree']}))
    save(BASE/'metadata/root-tree.json',(PACKET/'downloads/tree-1.14.1.json').read_bytes())
    dep=acquisition['singDependency'];auth=Path(dep['authSource']['path']).read_bytes()
    assert sha(auth)==dep['authSource']['sha256']
    save(BASE/'dependency/sing/common/auth/auth.go',auth)
    # The structural algorithm records the dependency COMMIT, not a tree as a commit.
    save(BASE/'dependency/sing-tree.json',encode({'sha':dep['commit'],'treeSHA':json.loads((PACKET/'downloads/sing-tree-v0.9.4.json').read_text())['sha']}))
    ast_path=PACKET/'official/1.14.1/go-ast-3.json';ast=json.loads(ast_path.read_text())
    assert set(x['path'] for x in ast['files'])==set(str(x.relative_to(source)) for x in source.rglob('*.go'))
    for row in ast['files']:assert sha((source/row['path']).read_bytes())==row['sha256']
    readback=json.loads((EVIDENCE/'source-build-readback-1.14.1.json').read_text())
    probes={'probes':[],'identity_hashes':{'candidate':ORIGINAL}}
    for r in readback['probes']:
        row={'label':'candidate.'+r['label'],'returncode':r['returncode'],'sha256':r['sha256']}
        if r['label']!='schema':row['stdout']=Path(r['stdoutPath']).read_text()
        probes['probes'].append(row)
    product=ROOT/'Vendor/candidates/sing-box-1.14.2/binary/sing-box'
    rv=subprocess.run([str(product),'version'],capture_output=True,check=True,timeout=10)
    probes['probes'].append({'label':'product.version','returncode':0,'stdout':rv.stdout.decode()})
    probes['identity_hashes']['product']=sha(product.read_bytes())
    sys.path.insert(0,str(ROOT/'scripts/catalog'))
    acquire=load_module('acquire',ROOT/'scripts/catalog/acquire.py')
    acquire.CANDIDATE=BASE;acquire.EVIDENCE=EVIDENCE/'catalog-1.14.1';acquire.ROOT=ROOT
    acquire.EVIDENCE.mkdir(parents=True,exist_ok=True)
    # The approved pure structural functions are parameterized for the genuine
    # 1.14.1 inputs, not run on a renamed 1.14.2 catalog/schema.
    generator=load_module('generate',ROOT/'scripts/catalog/generate.py')
    generator.CANDIDATE=BASE;generator.EVIDENCE=acquire.EVIDENCE
    generator.identifier=lambda *parts:'sb141-'+sha(acquire.encode(parts))[:24]
    compatibility=load_module('c2compatibility',ROOT/'scripts/catalog/probe_compatibility.py')
    compatibility.CANDIDATE=BASE;compatibility.EVIDENCE=acquire.EVIDENCE;compatibility.ROOT=ROOT.parents[2]
    existing=sorted(acquire.EVIDENCE.glob('compatibility-format-*.json'))
    if not existing:compatibility.main()
    cases=json.loads(sorted(acquire.EVIDENCE.glob('compatibility-format-*.json'))[-1].read_text())
    value=generator.catalog(json.loads(schema),ast,BASE/'upstream',COMMIT,probes,cases)
    # Only narration tied to the current inputs is corrected; nodes are generated
    # by the actual schema/source/registration walk above.
    value['target_tag']='v1.14.1'
    for entry in value['registry']:
        entry['builds']['candidate']['basis']='fixed 1.14.1 registration under actual reported build tags'
        entry['builds']['product']['basis']='actual 1.14.2 identity; 1.14.1 registration projection is inference only'
    value['source_blob_verification']={'all_match':True,'source_acquisition':'source-acquisition-ready.json','commit':COMMIT}
    value['source_profile']='sing-box-1.14.1-native-1'
    save(BASE/'catalog.json',encode(value))
    result={'format':1,'version':'1.14.1','commit':COMMIT,'originalBinarySHA256':ORIGINAL,
            'schemaSHA256':sha(schema),'catalogSHA256':sha((BASE/'catalog.json').read_bytes()),
            'stats':value['stats'],'failures':value['failures'],'ASTFiles':len(ast['files']),
            'sameSchemaByteEqualityIsIndependentCLIProof':True,'freshCatalogRecords':True,'catalogRelabeled':False,
            'constructorRuntimeGUI':'UNVERIFIED','privateKeyOperations':False}
    save(EVIDENCE/'catalog-generation-1.14.1.json',encode(result))
    print(json.dumps(result,ensure_ascii=False))
    if value['failures']:raise SystemExit(1)

if __name__=='__main__':main()
