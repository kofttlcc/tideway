"""Authoritative manual-review binding to an exact accepted A2 occurrence."""
import json
import re
from common import ROOT, sha

KEYS=['type_branches','branch_evidence','effective_source_field_ids','base_source_field_ids','external_source_field_ids','B_candidate_source','source_owner','source_only_disposition']

def identity(value):
 return sha(json.dumps(value,sort_keys=True,ensure_ascii=False).encode())

def anchor_id(value):return 'a3e-'+identity(value)[:24]

def matches(context,row):
 if context is None:return True
 if context in {'inbound','outbound'}:return row['json_pointer_pattern'].startswith('/'+context+'s/')
 return context in [b.get('discriminators',{}).get('type') for b in row['type_branches']]

def binding(row,report,rule):
 declarations=report['declarations']
 chain=rule['chain'] if rule else [a for a in report['candidate_anchors']+report['manual_context'] if 'sha256' in a]
 original={'id':row['id'],'symbol':row['symbol'],'json_pointer_pattern':row['json_pointer_pattern'],**{k:row[k] for k in KEYS}}
 return {'version':'s0-a3-occurrence-source-binding-v1','original_identity_sha256':identity(original),
  'manual_review_id':'a3r-'+identity(rule if rule else report),
  'selection':'reviewed_field_and_direction' if rule else 'unresolved_exact_symbol_report',
  'context_selector':rule['context'] if rule else None,
  'required_ordered_evidence_refs':[anchor_id(a) for a in declarations+chain]}

def source_files(refs,bank):
 rows=[]
 for ref in refs:
  a=bank[ref];text=(ROOT/a['local_path']).read_text();path=a['path']
  rows.append({'evidence_ref':ref,'repository':a['repository'],'path':path,
   'go_build_expressions':re.findall(r'^//go:build (.+)$',text,re.M),
   'filename_OS':[o for o in ['darwin','linux','windows','android','ios','freebsd','openbsd','netbsd'] if re.search(r'_'+o+r'(?:_|\.go$)',path)],
   'role':a['role'],'runtime':'unverified'})
 return rows
