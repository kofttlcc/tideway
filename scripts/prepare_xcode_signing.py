#!/usr/bin/env python3
"""Prepare human-only Xcode external CodeSign targets, never execute signing.

Enforces the C23 boundary:
- Only formal candidate copies already prepared with normalized Mach-O bodies
  and ad-hoc runtime signatures can be structured into Xcode projects.
- Raw SwiftPM build products are rejected at the workflow loading boundary.
- External CodeSign targets (PBXLegacyTarget) invoke /usr/bin/codesign with
  --options runtime,expires and $(TIDEWAY_HUMAN_IDENTITY).
- Targets sign explicit new Candidate copies without Xcode's automatic Info.plist
  or resource processing. Inner and outer projects/schemes are separate phases.
- Zero Keychain access, zero private key operations, no signing performed by scripts.
- Agent may inspect with xcodebuild -list; BUILD is exclusively a human action in Xcode.
"""
from pathlib import Path
import argparse,hashlib,json,plistlib,shutil
import xml.etree.ElementTree as ET
from signing_policy import require,context,read_regular,require_output,safe_path,write_new_json,inventory
from signing_workflow import load_workflow,copy_app,identifier,target

def pbx(value):
    if isinstance(value,dict):return '{ '+ ' '.join(pbx(str(k))+' = '+pbx(v)+';' for k,v in value.items())+' }'
    if isinstance(value,list):return '( '+', '.join(pbx(v) for v in value)+', )' if value else '()'
    if isinstance(value,int):return str(value)
    return json.dumps(value,ensure_ascii=False)

def create_project(app,workflow,team,destination,phase):
    expected='human-inner-sign-required' if phase=='inner' else 'human-outer-sign-required'
    value=load_workflow(workflow,team,expected);app=safe_path(app);dest=require_output(destination)
    context('development',team);dest.mkdir(parents=True)
    copied=copy_app(app,dest/'Candidate/Tideway.app')
    project=dest/'HumanSigning.xcodeproj';project.mkdir()
    minimal=plistlib.dumps({});(dest/'Minimal.entitlements').write_bytes(minimal)
    (dest/'ScriptWorker.entitlements').write_bytes(plistlib.dumps({'com.apple.security.app-sandbox':True}))
    (dest/'Team.xcconfig').write_text('DEVELOPMENT_TEAM = '+team+'\nTIDEWAY_HUMAN_IDENTITY =\n')
    (dest/'Human.xcconfig').write_text('''#include "Team.xcconfig"
CODE_SIGN_IDENTITY = Apple Development
CODE_SIGN_STYLE = Manual
CODE_SIGN_INJECT_BASE_ENTITLEMENTS = NO
ENABLE_HARDENED_RUNTIME = YES
ENABLE_APP_SANDBOX = NO
''')
    objects={}
    def uid(name):return hashlib.sha256(name.encode()).hexdigest()[:24].upper()
    def add(name,value):i=uid(name);objects[i]=value;return i
    configfile=add('config-file',{'isa':'PBXFileReference','lastKnownFileType':'text.xcconfig','path':'Human.xcconfig','sourceTree':'<group>'})
    group=add('group',{'isa':'PBXGroup','children':[configfile],'sourceTree':'<group>'})
    config=add('project-config',{'isa':'XCBuildConfiguration','name':'HumanDevelopment','baseConfigurationReference':configfile,'buildSettings':{'SDKROOT':'macosx'}})
    configs=add('project-configs',{'isa':'XCConfigurationList','buildConfigurations':[config],'defaultConfigurationIsVisible':0,'defaultConfigurationName':'HumanDevelopment'})
    targets=[];target_names={}
    names=[n for n in value['paths'] if n!='app'] if phase=='inner' else ['app']
    for name in names:
        relative=value['paths'][name]
        code=target(copied,name,relative)
        code_relative=str(code.relative_to(dest))
        title=('Inner-'+name.replace(':','-')) if phase=='inner' else 'Outer-App'
        ent='ScriptWorker.entitlements' if name=='worker' else 'Minimal.entitlements'
        flags='--force --sign "$(TIDEWAY_HUMAN_IDENTITY)" --identifier '+identifier(name)+' --options runtime,expires --timestamp=none --entitlements "$(PROJECT_DIR)/'+ent+'" "$(PROJECT_DIR)/'+code_relative+'"'
        configuration=add(title+'-config',{'isa':'XCBuildConfiguration','name':'HumanDevelopment','baseConfigurationReference':configfile,
          'buildSettings':{'PRODUCT_BUNDLE_IDENTIFIER':identifier(name),'CODE_SIGN_ENTITLEMENTS':ent,'DEVELOPMENT_TEAM':team}})
        configlist=add(title+'-configs',{'isa':'XCConfigurationList','buildConfigurations':[configuration],'defaultConfigurationIsVisible':0,'defaultConfigurationName':'HumanDevelopment'})
        tid=add(title,{'isa':'PBXLegacyTarget','name':title,'productName':title,'buildToolPath':'/usr/bin/codesign',
          'buildArgumentsString':flags,'buildWorkingDirectory':'$(PROJECT_DIR)','passBuildSettingsInEnvironment':1,
          'buildConfigurationList':configlist,'buildPhases':[],'dependencies':[]})
        targets.append(tid);target_names[tid]=title
    projectid=add('project',{'isa':'PBXProject','buildConfigurationList':configs,'compatibilityVersion':'Xcode 14.0',
      'developmentRegion':'zh-Hant','hasScannedForEncodings':0,'knownRegions':['zh-Hant','en','Base'],
      'mainGroup':group,'projectDirPath':'','projectRoot':'','targets':targets})
    document={'archiveVersion':1,'classes':{},'objectVersion':56,'objects':objects,'rootObject':projectid}
    (project/'project.pbxproj').write_text('// !$*UTF8*$!\n'+pbx(document)+'\n')
    shared=project/'xcshareddata/xcschemes';shared.mkdir(parents=True)
    scheme=ET.Element('Scheme',{'LastUpgradeVersion':'2700','version':'1.3'})
    build=ET.SubElement(scheme,'BuildAction',{'parallelizeBuildables':'NO','buildImplicitDependencies':'NO'})
    entries=ET.SubElement(build,'BuildActionEntries')
    for tid in targets:
        entry=ET.SubElement(entries,'BuildActionEntry',{'buildForTesting':'NO','buildForRunning':'YES','buildForProfiling':'NO','buildForArchiving':'NO','buildForAnalyzing':'YES'})
        ET.SubElement(entry,'BuildableReference',{'BuildableIdentifier':'primary','BlueprintIdentifier':tid,'BuildableName':target_names[tid],
          'BlueprintName':target_names[tid],'ReferencedContainer':'container:HumanSigning.xcodeproj'})
    ET.ElementTree(scheme).write(shared/(('Human-Inner' if phase=='inner' else 'Human-Outer')+'.xcscheme'),encoding='utf-8',xml_declaration=True)
    write_new_json(dest/'preparation.json',{'format':1,'phase':expected,'team':team,'candidate':str(copied),
      'workflow':str(Path(workflow).absolute()),'humanOnlyBuild':True,'AgentMayExecute':'xcodebuild -list only; never build/CodeSign these targets',
      'targets':target_names,'entitlements':'minimal; ScriptWorker sandbox only','signaturePreservation':'outer project has only Outer-App target and no --deep/resource processing',
      'privateKeyOperations':False,'developmentSigningPerformed':False})
    return dest

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for name in ['app','workflow','expected-team','destination']:p.add_argument('--'+name,required=True)
    p.add_argument('--phase',choices=['inner','outer'],required=True)
    a=p.parse_args();print(create_project(a.app,a.workflow,a.expected_team,a.destination,a.phase))
if __name__=='__main__':main()
