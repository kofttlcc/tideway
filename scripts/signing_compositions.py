"""Closed layout adapter for versioned, previously validated compositions.

This is a SIGNING layout proof, not a source/schema/platform compatibility
validator. NativeCompatibleRegistry/B's reviewed profile validates those before
any core execution. New worker roles are never inferred from registry input.
"""
import re
from signing_policy import require,COREWORKER_ID
VERSIONS={'1.14.1','1.14.2'}

def layouts(registry):
    require(registry.get('formatVersion')==1,'versioned registry required')
    entries=registry.get('entries');require(isinstance(entries,list) and 1<=len(entries)<=2,'bounded reviewed registry entries required')
    mapped={};seen=set();paths=set();primary=None
    for entry in entries:
        identifier=entry.get('id');manifest=entry.get('manifest',{});version=manifest.get('coreVersion');origin=entry.get('origin')
        require(isinstance(identifier,str) and identifier not in seen,'duplicate/missing composition ID');seen.add(identifier)
        require(version in VERSIONS and entry.get('compatibilityProfile')=='sing-box-'+version+'-native-1','unsupported reviewed version/profile')
        if origin=='official-fixed-vendor':
            require(identifier=='official-'+version,'official composition ID/version mismatch');code_id=COREWORKER_ID
        else:
            require(origin=='local-corrected-candidate' and identifier=='local-corrected-1' and version=='1.14.2','unsupported origin/role')
            code_id='local.tideway.native.core.candidate'
        path=entry.get('corePath')
        if path=='Helpers/NativeCoreWorker':
            require(origin=='official-fixed-vendor' and primary is None and identifier==registry.get('defaultID'),'single official default primary required')
            primary=identifier;role='coreworker'
        else:
            require(path=='Resources/NativeCompositions/'+identifier+'/sing-box','noncanonical or arbitrary core path')
            role='composition:'+identifier
        require(path not in paths,'duplicate executable path');paths.add(path)
        require(manifest.get('fixtureMode') is False and manifest.get('expectedClientFixture') is None,'ordinary source profile required')
        for key in ['coreOriginalSHA256','coreSHA256','schemaSHA256','catalogSHA256']:
            require(isinstance(manifest.get(key),str) and re.fullmatch('[0-9a-f]{64}',manifest[key]),'missing precise manifest pin')
        mapped[role]={'id':identifier,'path':'Contents/'+path,'identifier':code_id,'sha256':manifest['coreSHA256']}
    require(primary is not None,'missing official primary')
    return mapped

def code_identifier(role):
    require(role.startswith('composition:'),'composition role required')
    identifier=role[len('composition:'):]
    if identifier=='local-corrected-1':return 'local.tideway.native.core.candidate'
    require(identifier in {'official-'+version for version in VERSIONS},'unreviewed executable role')
    return COREWORKER_ID
