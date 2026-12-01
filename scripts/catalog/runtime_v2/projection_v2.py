"""Pure source composition. No file/source/asset access or external execution."""
import copy,collections
from reader import CatalogError
from wire_v2 import typed_equal
from contract_v2 import POLICY,COUNTS,BOX_COMMIT,SING_COMMIT
def merge_evidence(a,b):
 bank=copy.deepcopy(a)
 for ref,value in b.items():
  if ref in bank and not typed_equal(bank[ref],value):raise CatalogError('evidence definition collision: '+ref)
  bank[ref]=copy.deepcopy(value)
 return bank
def assemble(metadata):
 a3=metadata['a3-overlay.json'];a4=metadata['a4-overlay.json'];effective=metadata['a4-A3-effective-source-layer.json'];remaining=metadata['a4-remaining.json']
 def byid(rows,label):
  result={p['original_id']:p for p in rows}
  if len(result)!=len(rows):raise CatalogError(label+' duplicate ID')
  return result
 origin=byid(a3['patches'],'A3');latest=byid(a4['patches'],'A4');current=byid(effective['A3_rows'],'effective')
 if len(origin)!=708 or len(latest)!=120 or not set(latest)<=set(origin):raise CatalogError('exact708/120 source set')
 if not typed_equal(effective,{'A3_rows':[latest.get(p['original_id'],p) for p in a3['patches']],'source_only':True,'not_functional_M_table':True}):raise CatalogError('708 ordered effective rows/non-target/proof flags')
 for id,p in latest.items():
  if not typed_equal(p['before'],origin[id]['after']):raise CatalogError('A4 before/A3 after: '+id)
  for key in ['binding','symbol','json_pointer_pattern','sensitivity_and_read_policy','U_retained','constructor','runtime','GUI']:
   if not typed_equal(p[key],origin[id][key]):raise CatalogError('A4 inherited '+key+': '+id)
  if p['after'].get('source_effect_status') not in {'closed','partial'}:raise CatalogError('A4 source status')
  if p['after']['runtime']!='unverified' or p['constructor']!='unverified' or p['GUI']!='unimplemented':raise CatalogError('source review execution promotion')
 gaps=[p for p in a4['patches'] if p['remaining_gap']]
 if len(gaps)!=7 or [p['original_id'] for p in gaps]!=[r['original_id'] for r in remaining['remaining']]:raise CatalogError('exact ordered seven partial gaps')
 for p,r in zip(gaps,remaining['remaining']):
  if p['after']['source_effect_status']!='partial' or not typed_equal(r['gap'],p['remaining_gap']) or not typed_equal(r['evidence_refs'],p['after']['evidence_refs']):raise CatalogError('partial gap/ref definition: '+p['original_id'])
 bank=merge_evidence(a3['source_evidence'],a4['source_evidence'])
 if len(bank)!=995:raise CatalogError('complete995 evidence union')
 # Include historical declaration/investigation/before refs, not just current824.
 def refs(value):
  if isinstance(value,str):
   if value.startswith(('a3e-','a4e-')) and value not in bank:raise CatalogError('missing evidence definition: '+value)
  elif isinstance(value,dict):
   for v in value.values():refs(v)
  elif isinstance(value,list):
   for v in value:refs(v)
 refs(a3['patches']);refs(a4['patches']);refs(effective['A3_rows'])
 return origin,latest,current,bank
def source_inventory(legacy,metadata):
 pins=legacy.source('source_file_hashes')
 for name in ['v3-s0-a3-manifest.json','v3-s0-a4-manifest.json']:
  for r in metadata[name]['artifacts']:
   if '/source/' not in r['path']:continue
   spec={k:r[k] for k in ['bytes','sha256']}
   if r['path'] in pins and pins[r['path']]!=spec:raise CatalogError('source file identity collision: '+r['path'])
   pins[r['path']]=spec
 return pins
def index_value(legacy,metadata,assembled=None):
 origin,latest,current,bank=assembled or assemble(metadata)
 return {'format_version':'s2-catalog-2.0.0','all_occurrence_IDs':list(legacy.index['records']),
  'factory_IDs':list(legacy.index['factories']),'A3_ordered_IDs':[p['original_id'] for p in metadata['a3-overlay.json']['patches']],
  'A4_ordered_IDs':[p['original_id'] for p in metadata['a4-overlay.json']['patches']],
  'effective_ordered_IDs':[p['original_id'] for p in metadata['a4-A3-effective-source-layer.json']['A3_rows']],
  'remaining_ordered_IDs':[r['original_id'] for r in metadata['a4-remaining.json']['remaining']],
  'all_evidence_IDs':sorted(bank),'historical_pending708_IDs':legacy.index['pending_source_M_IDs'],
  'current_source_unknown7_IDs':sorted(id for id,p in current.items() if p['after']['M_source'] is None),
  'unreviewed_state':'no_additional_review','counts':COUNTS,'policy':POLICY}
def check_occurrence_binding(legacy,origin):
 for id,p in origin.items():
  row=legacy.lookup(id);base=row['base'];e=row['effective']
  if p['json_pointer_pattern']!=base['json_pointer_pattern'] or p['binding']['type_branches']!=base['type_branches']:raise CatalogError('occurrence branch/direction identity: '+id)
  if p['binding']['effective_source_field_ids']!=e['effective_source_fields']:raise CatalogError('occurrence typed source binding: '+id)
  if p['sensitivity_and_read_policy']!=e['sensitivity']:raise CatalogError('sensitivity/read policy: '+id)
  if p['before']!=e['M']:raise CatalogError('A3 before/base-A2 snapshot: '+id)
  if p['U_retained'] is not True:raise CatalogError('source row U exclusion: '+id)
def occurrence_view(legacy,id,assembled):
 origin,latest,current,bank=assembled;row=legacy.lookup(id);base=row['base'];old=row['effective'];p=current.get(id)
 layer='A4' if id in latest else 'A3' if p else 'base_A2_snapshot'
 if p:
  after=p['after'];source={'review_layer':layer,'status':after.get('source_effect_status','reviewed_source_annotation'),
   'state':after['effect_state'],'interpretation':after.get('source_effect',after.get('effect_reason')),
   'conditions':after['conditions'],'ordered_evidence_refs':after['evidence_refs'],'gap':p['remaining_gap'],
   'full_original_A3_patch':origin[id],'full_effective_source_patch':p,'A4_patch':latest.get(id)}
 else:source={'review_layer':None,'status':'no_additional_review','state':'no_additional_review','interpretation':None,
  'conditions':[],'ordered_evidence_refs':[],'gap':None,'full_original_A3_patch':None,'full_effective_source_patch':None,'A4_patch':None}
 return copy.deepcopy({'format_version':'s2-catalog-2.0.0','occurrence_id':id,'kind':base['kind'],'json_pointer_pattern':base['json_pointer_pattern'],
  'U_editability':{'U':old['U'],'editable':old['editable'],'presence':old['presence'],'constraints':base['constraints'],'type_branches':base['type_branches']},
  'B_source_candidate':p['binding']['B_candidate_source'] if p else old['build'],
  'legacy_M_source':{'value':p['after']['M_source'] if p else old['M']['M_source'],'layer':layer,'meaning':POLICY['legacy_M_source']},
  'source_effect':source,'sensitivity_and_read_policy':old['sensitivity'],
  'execution_evidence':{k:{'status':v,'evidence':[]} for k,v in POLICY['execution'].items()},
  'final_functional_M_denominator':'not computed','legacy_occurrence_snapshot':row})
