#!/usr/bin/env python3
"""Offline rebuild for later Desktop T1s; no application/core run or network call."""
import os
import pathlib
import subprocess
import sys
from acquire import ROOT,CANDIDATE,EVIDENCE

def main():
    build=ROOT/'.build/v3-s0-a';build.mkdir(parents=True,exist_ok=True)
    env=dict(os.environ,GOWORK='off',GO111MODULE='off',GOTOOLCHAIN='local',GOCACHE=str(build/'go-cache'),PYTHONDONTWRITEBYTECODE='1')
    go=ROOT/'.build/toolchains/go1.26.7/go/bin/go'
    if not go.is_file():raise SystemExit('Existing local Go 1.26.7 toolchain unavailable; no installation/download attempted. Verified AST inputs remain available.')
    subprocess.run([str(go),'build','-o',str(build/'scan-go'),str(ROOT/'scripts/catalog/scan_go.go')],cwd=ROOT,env=env,check=True,timeout=60)
    result=subprocess.run([str(build/'scan-go'),str(CANDIDATE/'upstream')],capture_output=True,check=True,timeout=60)
    (EVIDENCE/'go-ast.json').write_bytes(result.stdout)
    for script,args in [('generate.py',['--strict']),('assemble.py',[]),('validate.py',[])]:
        subprocess.run([sys.executable,str(ROOT/'scripts/catalog'/script)]+args,cwd=ROOT,env=env,check=True,timeout=90)

if __name__=='__main__':main()
