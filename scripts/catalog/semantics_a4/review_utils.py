"""Explicit human-readable source review, bound to exact frozen A3 identities."""
from common import *
import copy,re

IDENTITY_KEYS=['symbol','json_pointer_pattern','binding','group_owner','sensitivity_and_read_policy']
def original_identity(a):return {k:copy.deepcopy(a[k]) for k in IDENTITY_KEYS}|{'original_id':a['original_id']}
def anchor_id(a):return 'a4e-'+identity(a)[:24]
def E(repo,path,start,end,why,role='source_consumer'):
 return evidence(repo,path,start,end,role,why)
def group(name,effects,chain,conditions,context=None,status='closed',gap=None,ids=None,M_source=True):
 """No syntax detection or boolean promotion: every effect and chain is curated."""
 rows=[]
 for t in target_rows():
  a=t['A3']
  if a['symbol'] not in effects:continue
  if ids is not None and a['original_id'] not in ids:continue
  if context in {'inbound','outbound'} and not a['json_pointer_pattern'].startswith('/'+context+'s/'):continue
  if context not in {None,'inbound','outbound'} and context not in [b.get('discriminators',{}).get('type') for b in a['binding']['type_branches']]:continue
  rows.append({'name':name,'original_identity':original_identity(a),'original_identity_sha256':identity(original_identity(a)),
   'context_selector':context,'symbol':a['symbol'],'source_effect_status':status,'legacy_M_source':M_source,
   'interpretation':effects[a['symbol']],'conditions':conditions,'ordered_chain':chain,'gap':copy.deepcopy(gap),
   'scope':'exact source effect only; B/constructor/runtime/GUI and final functional M not inferred'})
 assert rows,(name,context,list(effects))
 return rows
def source_files(refs,bank):
 rows=[]
 for ref in refs:
  a=bank[ref];txt=source_path(a['repository'],a['path']).read_text();path=a['path']
  rows.append({'evidence_ref':ref,'repository':a['repository'],'path':path,'commit':a['commit'],
   'go_build_expressions':re.findall(r'^//go:build (.+)$',txt,re.M),
   'filename_OS':[o for o in ['darwin','linux','windows','android','ios','freebsd','openbsd','netbsd'] if re.search(r'_'+o+r'(?:_|\.go$)',path)],
   'role':a['role'],'candidate_GOOS':'darwin','candidate_GOVERSION':'go1.26.8','runtime':'unverified'})
 return rows
