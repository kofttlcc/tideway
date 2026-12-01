#!/usr/bin/env python3
"""Repin a NEW pending copy after human inner signing; never signs any code."""
import argparse, json
from signing_workflow import refresh

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--app',required=True);p.add_argument('--output-app',required=True)
    p.add_argument('--workflow',required=True);p.add_argument('--expected-team',required=True)
    p.add_argument('--evidence',required=True)
    args=p.parse_args()
    result=refresh(args.app,args.output_app,args.workflow,args.expected_team,args.evidence)
    print(json.dumps({'pendingApp':result['pendingApp'],'phase':result['phase'],'humanOuterSignRequired':True,'signedByScript':False,'notarized':False}))
if __name__=='__main__':main()
