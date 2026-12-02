#!/usr/bin/env python3
"""Copy reviewed source and fix an explicitly provided PUBLIC Team before build.

No account discovery, Keychain access, certificate generation or signing.
"""
from pathlib import Path
import argparse,json,shutil,sys
if str(Path(__file__).resolve().parent) not in sys.path:
    sys.path.insert(0, str(Path(__file__).resolve().parent))
from _apfs_cow import clone_tree
from signing_policy import context,require,require_output,inventory,write_new_json,digest

def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--expected-team',required=True)
    p.add_argument('--destination',required=True);p.add_argument('--receipt',required=True)
    a=p.parse_args();policy=context('development',a.expected_team)
    source=Path(__file__).resolve().parents[1];destination=require_output(a.destination)
    require(destination.is_relative_to(source.parent),'new source must remain in this package workspace')
    before=inventory(source);clone_tree(source,destination,symlinks=False)
    require(inventory(destination)==before,'source copy mismatch')
    target=destination/'Sources/TidewayNativeTransport/NativeDevelopmentTeam.swift'
    text=target.read_text();require('TidewayDevelopmentTeam=NONE' in text,'fresh unconfigured source required')
    target.write_text(text.replace('TidewayDevelopmentTeam=NONE','TidewayDevelopmentTeam='+a.expected_team))
    config=destination/'Packaging/AppleDevelopment/Team.xcconfig'
    config.write_text('DEVELOPMENT_TEAM = '+a.expected_team+'\n')
    write_new_json(a.receipt,{'format':1,'signing':policy,'source':str(source),'configuredSource':str(destination),
        'teamPolicySHA256':digest(target),'unsignedBuildRequired':True,'privateKeyOperations':False,'signed':False})
    print(str(destination))
if __name__=='__main__':main()
