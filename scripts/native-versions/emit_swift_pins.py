#!/usr/bin/env python3
"""Emit reviewed closed profile constants, never discover trust at runtime."""
from pathlib import Path
import hashlib,json
ROOT=Path(__file__).resolve().parents[2]
p=ROOT/'scripts/native-versions/profiles/official-1.14.1'
profile=json.loads((p/'profile.json').read_bytes());core=json.loads((ROOT.parent/'core141-pins.json').read_bytes())
sha=lambda path:hashlib.sha256(path.read_bytes()).hexdigest()
values={'id':profile['id'],'coreVersion':profile['coreVersion'],'upstreamCommit':profile['coreCommit'],
 'singCommit':profile['singCommit'],'originalCoreSHA':core['originalSHA256'],'adHocCoreSHA':core['packagedSHA256'],
 'coreBuildSHA':core['coreBuildSHA256'],'schemaSHA':profile['schemaSHA'],'catalogSHA':profile['catalogSHA'],
 'contractSHA':profile['contractSHA'],'resourcesSHA':sha(p/'manifest.json'),'policySHA':profile['policySHA'],
 'catalogManifestSHA':profile['catalogManifestSHA'],'profileSHA':sha(p/'profile.json'),
 'idMapSHA':sha(p/'id-map.json'),'recursiveMapSHA':sha(p/'recursive-id-map.json'),'registryMapSHA':sha(p/'registry-id-map.json')}
lines=['import Foundation','','/// Independently acquired fixed official 1.14.1 profile. Exact metadata/body','/// pins complement, and never replace, Team/identifier/SHA/CDHash validation.','package enum NativeVersionMetadataPins {']
for name,value in values.items():lines.append('    package static let '+name+' = "'+value+'"')
for name,value in [('policyBytes',profile['policyBytes']),('sourceUnknownCount',profile['counts']['sourceUnknown']),
                   ('runtimeModuleCount',profile['runtimeModuleCount']),('catalogFileCount',profile['catalogFileCount'])]:lines.append('    package static let '+name+' = '+str(value))
lines+=['    package static let legacyContractSHA = "63f5d0a2143a038005a4475e0eba337cad274d6d72eada6b622f7c3bf183a981"',
 '    package static func acceptsContract(_ sha: String) -> Bool { sha == contractSHA || sha == legacyContractSHA }','}','']
out=ROOT/'Sources/TidewayNativeDocument/NativeVersionMetadataPins.swift'
raw='\n'.join(lines)
if out.exists() and out.read_text()!=raw:
    prior=ROOT.parent/'generated-prior'/sha(out)/out.name
    prior.parent.mkdir(parents=True,exist_ok=True)
    if not prior.exists():prior.write_bytes(out.read_bytes())
    assert prior.read_bytes()==out.read_bytes()
out.write_text(raw)
print(out)
