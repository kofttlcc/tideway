"""Exact, relative resources used by the unchanged native catalog reader."""
import hashlib
import json
from pathlib import Path
import shutil

CONTRACT_SHA = '63f5d0a2143a038005a4475e0eba337cad274d6d72eada6b622f7c3bf183a981'
BRIDGE_SHA = 'f21a32ffdb1da73d75746ecefab3e2e86ba48b59e6cbe66d8959c86c23899274'
SHAPE_SHA = 'a1440da9a623ff9826a156e4f17469c28959c866b3158b4fadfa74c2d8b49b23'
CATALOG = 'Vendor/candidates/sing-box-1.14.2/runtime/s2-catalog-2'

def fixed_resources(root):
    root = Path(root).resolve()
    files = {}
    def add(relative, expected=None, role='reader'):
        parts = Path(relative).parts
        if Path(relative).is_absolute() or '..' in parts:
            raise ValueError('nonrelative resource: ' + relative)
        path = root.joinpath(*parts)
        if any(root.joinpath(*parts[:i]).is_symlink() for i in range(1, len(parts)+1)) or not path.is_file():
            raise ValueError('resource not a regular contained file: ' + relative)
        raw = path.read_bytes()
        record = {'path': relative, 'bytes': len(raw), 'sha256': hashlib.sha256(raw).hexdigest(), 'role': role}
        if expected and any(record[key] != expected[key] for key in ('bytes','sha256')):
            raise ValueError('pinned resource drift: ' + relative)
        if relative in files and files[relative]['sha256'] != record['sha256']:
            raise ValueError('conflicting resource: ' + relative)
        files[relative] = record
    pins_path = 'scripts/native-ui/catalog-pins.json'
    pins = json.loads((root/pins_path).read_bytes())
    if pins['contract'] != CONTRACT_SHA or len(pins['modules']) != 8:
        raise ValueError('catalog runtime pins/version changed')
    for module in pins['modules']:
        if not module['path'].startswith('scripts/catalog/runtime_v2/') or module.get('kind') != 'file':
            raise ValueError('unexpected runtime module')
        add(module['path'], module, 'pinned-runtime-module')
    contract_raw = (root/CATALOG/'contract-v2.json').read_bytes()
    if hashlib.sha256(contract_raw).hexdigest() != CONTRACT_SHA:
        raise ValueError('fixed catalog contract changed')
    contract = json.loads(contract_raw)
    if len(contract['files']) + 1 != 20:
        raise ValueError('fixed catalog resource count changed')
    add(CATALOG+'/contract-v2.json', role='fixed-catalog')
    for relative, expected in contract['files'].items():
        add(CATALOG+'/'+relative, expected, 'fixed-catalog')
    add(pins_path)
    add('scripts/native-ui/catalog_bridge.py', {'bytes': (root/'scripts/native-ui/catalog_bridge.py').stat().st_size,'sha256':BRIDGE_SHA})
    add('scripts/native-forms/catalog_bridge.py')
    shape = 'docs/evidence/v3-s2-forms-1/source-shape-policy.json'
    add(shape, {'bytes':(root/shape).stat().st_size,'sha256':SHAPE_SHA}, 'fixed-source-shape-policy')
    for name, version in [('reference-location-policy.json','forms-reference-location-policy-1'),('resource-location-policy.json','forms-resource-location-policy-1')]:
        relative = 'scripts/native-forms/'+name
        policy = json.loads((root/relative).read_bytes())
        if policy['version'] != version or policy['sourceVersion'] != 'v1.14.2':
            raise ValueError('fixed forms policy version changed')
        add(relative, role='forms-policy')
        entries = policy['references'].values() if 'references' in policy else policy['rules']
        for entry in entries:
            for source in entry['sources']:
                prefixes=('Vendor/candidates/sing-box-1.14.2/upstream/',
                          'Vendor/candidates/sing-box-1.14.2/refinements/s0-a3/source/sing/',
                          'Vendor/candidates/sing-box-1.14.2/refinements/s0-a4/source/openvpn/',
                          'Vendor/candidates/sing-box-1.14.2/refinements/s0-a4/source/openconnect/')
                exact={'Vendor/candidates/sing-box-1.14.2/refinements/s0-a2/supplemental-source/sing-box/route/neighbor_resolver_darwin.go',
                       'Vendor/candidates/sing-box-1.14.2/refinements/s0-a4/source/sing-box/route/neighbor_resolver_lease.go',
                       'Vendor/candidates/sing-box-1.14.2/refinements/s0-a3/source/sing-box/log/log.go',
                       'Vendor/candidates/sing-box-1.14.2/refinements/s0-a3/source/sing-box/log/observable.go'}
                if not (source['path'].startswith(prefixes) or source['path'] in exact):
                    raise ValueError('unexpected nonpublic policy source')
                add(source['path'], source, 'explicit-public-policy-source')
    return [files[path] for path in sorted(files)]

def pack_native_resources(root, resources):
    resources = Path(resources)
    catalog_root = resources/'NativeCatalog'
    catalog_root.mkdir()
    records = fixed_resources(root)
    for record in records:
        destination = catalog_root/record['path']
        destination.parent.mkdir(parents=True,exist_ok=True)
        shutil.copyfile(Path(root)/record['path'], destination)
        if hashlib.sha256(destination.read_bytes()).hexdigest() != record['sha256']:
            raise ValueError('resource changed while copying: '+record['path'])
    actual = {str(path.relative_to(catalog_root)) for path in catalog_root.rglob('*') if path.is_file()}
    if actual != {record['path'] for record in records}:
        raise ValueError('bundle resource set differs from reader allowlist')
    manifest = {'version':'tideway-native-app-resources-1','contractSHA256':CONTRACT_SHA,
                'runtimeModuleCount':8,'catalogFileCount':20,'files':records,
                'pythonRequirement':'Python >=3.9 at /usr/bin/python3; not bundled; checked before opening a document',
                'runtimeRegistered':False,'networkSettingsChanged':False}
    (resources/'native-catalog-manifest.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+'\n')
    return manifest
