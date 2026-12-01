#!/usr/bin/env python3
"""Create an ordinary isolated App with exact official 1.14.1/1.14.2 profiles.

Ad-hoc only. Never use Keychain, install/register a helper, mutate Vendor, or
modify system network settings. C1 development trust preparation remains human
signing work; this packet does not promote an installed-release gate.
"""
from pathlib import Path
import argparse,hashlib,importlib.util,json,shutil,subprocess,sys
ROOT=Path(__file__).resolve().parents[2]
PROFILE=ROOT/'scripts/native-versions/profiles/official-1.14.1'
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
def module(name,path):
 s=importlib.util.spec_from_file_location(name,path);m=importlib.util.module_from_spec(s);sys.modules[name]=m;s.loader.exec_module(m);return m
def run(*command):return subprocess.run(command,capture_output=True,check=True).stdout
def new_json(path,value):
 with path.open('x') as f:json.dump(value,f,ensure_ascii=False,indent=2);f.write('\n')
def main():
 p=argparse.ArgumentParser(description=__doc__);p.add_argument('--executable',required=True);p.add_argument('--agent',required=True);p.add_argument('--destination',required=True);p.add_argument('--receipt',required=True);a=p.parse_args()
 raise SystemExit(
  'Retired in M1.3 (F4): official 1.14.1/1.14.2 dual-composition packet and NativeCatalog '
  'have been replaced by single Resources/Catalog/sing-box.schema.json + scripts/package_release_candidate.py.'
 )
if __name__=='__main__':main()
