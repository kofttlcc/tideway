"""Private 1.14.1 source profile over the pure structural reader algorithms.

It consumes fresh per-version source declarations and explicit unknown effects.
It does not copy another version's A3/A4 consumer closure or access user assets.
"""
from pathlib import Path
import copy,json
from reader import Catalog,CatalogError,wire_loads
from format_contract import sha
from wire_v2 import tagged,typed_equal

class CatalogV2:
 def __init__(self,directory,expected_contract_sha256=None):
  self._legacy=Catalog(directory,expected_contract_sha256)
  self._assembled=({}, {}, {}, {})
  self._bank=self._legacy.source('base_catalog')['source_fields']
  fields=self._legacy.of_kind('field')+self._legacy.of_kind('source_omitted_field')
  unknown=[id for id in fields if self._legacy.lookup(id)['effective']['M']['M_source'] is None]
  self._index={'format_version':'s2-catalog-2.0.0','all_occurrence_IDs':list(self._legacy.index['records']),
   'factory_IDs':list(self._legacy.index['factories']),'all_evidence_IDs':sorted(self._bank),
   'current_source_unknown_IDs':unknown,'sourceVersion':'v1.14.1',
   'unreviewed_state':'no_additional_review','consumerClosureInherited':False}
 def contract_view(self):return copy.deepcopy(self._legacy.contract)
 def index_view(self):return copy.deepcopy(self._index)
 def occurrence_view(self,id):
  row=self._legacy.lookup(id);base=row['base'];effective=row['effective']
  refs=[s for s in effective['effective_source_fields'] if s in self._bank]
  return copy.deepcopy({'format_version':'s2-catalog-2.0.0','occurrence_id':id,'kind':base['kind'],
   'json_pointer_pattern':base['json_pointer_pattern'],
   'U_editability':{'U':effective['U'],'editable':effective['editable'],'presence':effective['presence'],
       'constraints':base['constraints'],'type_branches':base['type_branches']},
   'B_source_candidate':effective['build'],
   'legacy_M_source':{'value':effective['M']['M_source'],'layer':'actual_1.14.1_source',
       'meaning':'source annotation only; execution acceptance separate'},
   'source_effect':{'review_layer':'actual_1.14.1_source','status':'no_additional_review',
       'state':'consumer_effect_unverified','interpretation':'Actual version declarations; dependency consumer closure not inherited.',
       'conditions':[],'ordered_evidence_refs':refs,'gap':'1.14.1 per-field consumer/runtime proof remains unverified',
       'full_original_A3_patch':None,'full_effective_source_patch':None,'A4_patch':None},
   'sensitivity_and_read_policy':effective['sensitivity'],
   'execution_evidence':{k:{'status':'unverified','evidence':[]} for k in ['constructor','check','start','runtime','integration','GUI']},
   'final_functional_M_denominator':'not computed','legacy_occurrence_snapshot':row})
 def validate_occurrence_view(self,id,candidate):
  if not typed_equal(candidate,self.occurrence_view(id)):raise CatalogError('per-version occurrence identity')
  return True
 def source_evidence(self,ref):return copy.deepcopy(self._bank[ref])
 def validate_source_evidence(self,ref,candidate):
  if not typed_equal(candidate,self.source_evidence(ref)):raise CatalogError('per-version evidence identity')
  return True
 def validate_review_index(self,candidate):
  if not typed_equal(candidate,self.index_view()):raise CatalogError('per-version index identity')
  return True
 def occurrence_evidence(self,id):return [{'evidence_ref':ref,'definition':self.source_evidence(ref)} for ref in self.occurrence_view(id)['source_effect']['ordered_evidence_refs']]
 def source_gap(self,id):return self.occurrence_view(id)['source_effect']['gap']
 def source_metadata(self,name):return self._legacy.source(name)
 def legacy_occurrence_snapshot(self,id):return self._legacy.lookup(id)
 def legacy_source_snapshot(self,name):return self._legacy.source(name)
 def children(self,id):return self._legacy.children(id)
 def at_path(self,path):return self._legacy.at_path(path)
 def of_kind(self,kind):return self._legacy.of_kind(kind)
 def factories(self,category=None):return self._legacy.factories(category)
 def factory_id(self,category,type):return self._legacy.factory_id(category,type)
 def factory_view(self,id):return {'format_version':'s2-catalog-2.0.0','registry_id':id,'legacy_factory_snapshot':self._legacy.factory(id),
  'effects':{'field_views':[self.occurrence_view(x) for x in self._legacy.factory(id)['field_occurrence_ids']],
       'functional_M_denominator':'not computed','summary_is_source_annotation_only':True}}
 def form_view(self,id):return {'format_version':'s2-catalog-2.0.0','legacy_form_snapshot':self._legacy.form(id)}
 def factory_draft_view(self,id):return {'format_version':'s2-catalog-2.0.0','legacy_unfinished_draft':self._legacy.factory_draft(id)}
 def required_view(self,id,value,instance_pointer,selected_branches=()):return self._legacy.evaluate_required(id,value,instance_pointer,selected_branches)
 def query_wire(self,operation,arguments):
  keys={'occurrence':'occurrence_id','evidence':'evidence_ref','gap':'occurrence_id','factory':'registry_id','form':'occurrence_id'}
  if operation not in keys or set(arguments)!={keys[operation]} or not isinstance(arguments[keys[operation]],str):raise CatalogError('exact versioned wire request')
  id=arguments[keys[operation]]
  value={'occurrence':self.occurrence_view,'evidence':self.source_evidence,'gap':self.source_gap,
      'factory':self.factory_view,'form':self.form_view}[operation](id)
  return {'wire_version':'s2-catalog-2-query-wire-1','operation':operation,'value':tagged(value)}
