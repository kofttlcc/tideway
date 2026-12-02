"""Sealed fixed baseline or opt-in compatible pair. Never mutate a Vendor core."""
import hashlib
import json
import shutil
import subprocess
from pathlib import Path

ORIGINAL = 'd652879eed7e38b866fa980bc2e119dcdb13968fe5e6583670293a258686d0e7'
CANDIDATE = 'c027da3e8f431adeb7303dcba10caac5756205ac190868db255dc416d67f77f1'
RECEIPT = '7d4da6e27989706168fc0c77939563178dada7beb39540db23a8778a18dc8e40'
POLICY = 'fa3176b589ecd4ebdeb84653b6235330ea2a3864e3aca1a6146fe908fa18a4e9'
PACKAGED_ORIGINAL = '6631b8fa3bd68c859f785f90035389cd89ae7367441d16b211bd5e96120edff8'
BUILD_ORIGINAL = '9e146f1c2f449b0d5a26dfeafc6ca660753238a1f8992388bd425cfdc3f2649e'
SCHEMA = '15133dc518142b7082f120fa7ed08dabb5b28768850e4bebcde67272cbd58d47'
CATALOG = '6200204000d1f293314b59d1d7bbec4445f11ee15d700e0cefad589f08bc11b9'
UPSTREAM_COMMIT = 'af6e64c3b69e6132ebaee0e1a3d24e93903f6709'
SING_COMMIT = '87c33f17688fe3dd80eeabef7c3f7a69152ccd42'

def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def official_entry(root, contents, original_manifest, *, fixed_only=False):
    root, contents = Path(root), Path(contents)
    vendor = root/'Vendor/candidates/sing-box-1.14.2'
    if digest(vendor/'binary/sing-box') != ORIGINAL:
        raise ValueError('fixed official source binary changed')
    if digest(contents/'Resources/native-sing-box') != PACKAGED_ORIGINAL or original_manifest.get('coreSHA256') != PACKAGED_ORIGINAL:
        raise ValueError('fixed official packaged binary differs from reviewed profile')
    if hashlib.sha256(original_manifest.get('coreBuild', '').encode()).hexdigest() != BUILD_ORIGINAL:
        raise ValueError('fixed official build metadata changed')
    if (original_manifest.get('coreOriginalSHA256') != ORIGINAL or original_manifest.get('coreVersion') != '1.14.2'
            or original_manifest.get('adapterVersion') != 'native-executable-1'
            or not original_manifest.get('serviceName', '').startswith('local.tideway.native.runtime.')
            or original_manifest.get('fileDescriptorBudget') != 4096):
        raise ValueError('fixed official runtime manifest identity changed')
    if json.loads((contents/'Resources/NativeRuntime.json').read_bytes()) != original_manifest:
        raise ValueError('fixed official entry differs from actual runtime manifest')
    if (digest(vendor/'schema.json') != SCHEMA or original_manifest.get('schemaSHA256') != SCHEMA
            or digest(vendor/'catalog.json') != CATALOG or original_manifest.get('catalogSHA256') != CATALOG):
        raise ValueError('fixed official schema/catalog differs from reviewed GUI profile')
    if fixed_only and (original_manifest.get('fixtureMode') is not False or original_manifest.get('expectedClientFixture') is not None):
        raise ValueError('fixed official baseline requires ordinary App/agent identities')
    resources = contents/'Resources/native-catalog-manifest.json'
    policy = contents/'Resources/NativeCatalog/scripts/native-forms/resource-location-policy.json'
    if digest(policy) != POLICY:
        raise ValueError('resource policy changed')
    limits = (['固定官方基線；替代版本選用與完整切換尚未提供。'] if fixed_only else
              ['官方原始核心；本地修正差異見候選預覽。系統接管、全 M 與日常版仍未驗證。'])
    return dict(id='official-1.14.2', title='官方原始 1.14.2', origin='official-fixed-vendor',
                corePath='Resources/native-sing-box', manifest=dict(original_manifest), patches={},
                receiptPath=None, receiptSHA256=None, limits=limits, policySHA256=POLICY,
                resourcesSHA256=digest(resources), upstreamCommit=UPSTREAM_COMMIT, singCommit=SING_COMMIT,
                compatibilityProfile='sing-box-1.14.2-native-1')

def write_registry(contents, entries):
    registry = dict(formatVersion=1, adapterProfile='native-executable-1', defaultID='official-1.14.2', entries=entries)
    with (Path(contents)/'Resources/NativeCompositions.json').open('x') as output:
        json.dump(registry,output,ensure_ascii=False,indent=2)
        output.write('\n')
    return registry

def pack_fixed_baseline(root, contents, original_manifest):
    """Ordinary TUN core only: no candidate, receipt, download or selection."""
    original = official_entry(root, contents, original_manifest, fixed_only=True)
    registry = write_registry(contents, [original])
    if digest(Path(root)/'Vendor/candidates/sing-box-1.14.2/binary/sing-box') != ORIGINAL:
        raise ValueError('fixed official Vendor changed while packaging')
    return registry

def pack(root, contents, original_manifest, receipt_path):
    receipt_path = Path(receipt_path).resolve()
    fixed = root/'Vendor/candidates/sing-box-1.14.2-local-candidate-1/receipt.json'
    if receipt_path != fixed.resolve() or digest(receipt_path) != RECEIPT:
        raise ValueError('unsupported candidate origin or changed fixed receipt; nothing selected')
    proof = json.loads(receipt_path.read_bytes())
    if proof['formatVersion'] != 1 or proof['platform'] != 'darwin/arm64' or not proof['CGO']:
        raise ValueError('candidate platform/format unsupported')
    source = receipt_path.parent/proof['binary']['path']
    if proof['binary']['sha256'] != CANDIDATE or digest(source) != CANDIDATE:
        raise ValueError('candidate source binary changed')
    if digest(receipt_path.parent/'schema.json') != original_manifest['schemaSHA256']:
        raise ValueError('candidate schema differs from supported GUI profile')
    if digest(receipt_path.parent/'catalog-reference.json') != original_manifest['catalogSHA256']:
        raise ValueError('candidate catalog differs from supported GUI profile')
    original = official_entry(root, contents, original_manifest)
    if proof['upstreamCommit'] != UPSTREAM_COMMIT or proof['singCommit'] != SING_COMMIT:
        raise ValueError('candidate fixed source commits changed')
    directory = contents/'Resources/NativeCompositions/local-corrected-1'
    directory.mkdir(parents=True)
    core = directory/'sing-box'
    shutil.copy2(source, core)
    subprocess.run(['/usr/bin/codesign','--force','--sign','-','--identifier','local.tideway.native.core.candidate',
                    '--options','runtime','--timestamp=none',str(core)],check=True,capture_output=True)
    version = subprocess.run([str(core),'version'],check=True,capture_output=True,text=True).stdout
    if version != proof['actualVersion']:
        raise ValueError('packaged candidate build differs from inspected receipt')
    shutil.copy2(receipt_path, directory/'receipt.json')
    for name, item in proof['patches'].items():
        path = receipt_path.parent/'patches'/name
        if digest(path) != item['sha256']:
            raise ValueError('fixed patch changed: '+name)
        shutil.copy2(path, directory/name)
    shared = {key:original[key] for key in ('policySHA256','resourcesSHA256','upstreamCommit','singCommit','compatibilityProfile')}
    manifest = dict(original_manifest, coreOriginalSHA256=CANDIDATE, coreSHA256=digest(core), coreBuild=version)
    candidate = dict(shared, id='local-corrected-1', title='本地修正候選 1.14.2 · c027', origin='local-corrected-candidate',
                     corePath='Resources/NativeCompositions/local-corrected-1/sing-box', manifest=manifest,
                     receiptPath='Resources/NativeCompositions/local-corrected-1/receipt.json', receiptSHA256=RECEIPT,
                     patches={name:item['sha256'] for name,item in proof['patches'].items()}, limits=proof['runtimeLimits'])
    registry = write_registry(contents, [original,candidate])
    if digest(source) != CANDIDATE or digest(receipt_path) != RECEIPT:
        raise ValueError('Vendor changed while packaging')
    return registry
