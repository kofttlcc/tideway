"""Portable offline v2 adapter. Opens only fixed bundle-relative files.

The unchanged reader.py is the S2-CATALOG-1 snapshot implementation. Source
paths in metadata are inert strings; this adapter never follows them.
"""
import copy,collections
from pathlib import Path
from reader import Catalog,CatalogError,wire_loads
from format_contract import sha
from pins_v2 import PINS,MODULE_PINS
from contract_v2 import VERSION,WIRE,POLICY,COUNTS,BOX_COMMIT,SING_COMMIT
from wire_v2 import metadata_loads,tagged,typed_equal
from projection_v2 import assemble,index_value,source_inventory,check_occurrence_binding,occurrence_view
class CatalogV2:
 def __init__(self,directory,expected_contract_sha256=None):
  directory=Path(directory).resolve();outer=directory/'contract-v2.json'
  if outer.is_symlink() or not outer.resolve().is_relative_to(directory):raise CatalogError('outer contract bundle path escape')
  raw=outer.read_bytes()
  if expected_contract_sha256 and sha(raw)!=expected_contract_sha256:raise CatalogError('v2 contract hash')
  contract=wire_loads(raw)
  if set(contract)!={'format_version','wire_version','counts','policy','files','fixed_input_pins','legacy_module_pins','source_evidence_union'}:raise CatalogError('v2 contract keys')
  if contract['format_version']!=VERSION or contract['wire_version']!=WIRE or not typed_equal(contract['counts'],COUNTS) or not typed_equal(contract['policy'],POLICY):raise CatalogError('v2 format/counts/source-only evidence policy')
  if not typed_equal(contract['fixed_input_pins'],PINS):raise CatalogError('fixed input identity')
  if not typed_equal(contract['legacy_module_pins'],MODULE_PINS):raise CatalogError('fixed three legacy module identities')
  expected=set(PINS)|{'review-index.json'}
  if set(contract['files'])!=expected:raise CatalogError('v2 exact bundle file set')
  metadata={};payload={}
  for name in sorted(expected):
   path=directory/name
   if path.is_symlink() or not path.resolve().is_relative_to(directory):raise CatalogError('bundle path escape')
   data=path.read_bytes();spec={'sha256':sha(data),'bytes':len(data)}
   if not typed_equal(spec,contract['files'][name]):raise CatalogError('v2 artifact descriptor/hash: '+name)
   if name in PINS and not typed_equal(spec,PINS[name]):raise CatalogError('fixed source/legacy byte identity: '+name)
   payload[name]=data
   if name.startswith('snapshots/'):metadata[name.removeprefix('snapshots/')]=metadata_loads(data)
  self._legacy=Catalog(directory,PINS['contract.json']['sha256']);self._metadata=metadata;self._raw=payload
  self._assembled=assemble(metadata);self._validate_legacy_graph();check_occurrence_binding(self._legacy,self._assembled[0])
  self._source_pins=source_inventory(self._legacy,metadata);self._validate_provenance()
  index=wire_loads(payload['review-index.json']);want=index_value(self._legacy,metadata,self._assembled)
  if not typed_equal(index,want):raise CatalogError('exact versioned review index/IDs/order/partial policy')
  if contract['source_evidence_union']!=want['all_evidence_IDs']:raise CatalogError('full995 evidence definitions/order')
  self._contract=contract;self._index=index
 def _validate_legacy_graph(self):
  legacy=self._legacy;children=collections.defaultdict(list);paths=collections.defaultdict(list);kinds=collections.defaultdict(list)
  roots={'inbounds':'/inbounds/*','outbounds':'/outbounds/*','endpoints':'/endpoints/*','services':'/services/*','dns.servers':'/dns/servers/*','certificate_providers':'/certificate_providers/*'}
  factory_keys={};field_lists=collections.defaultdict(list)
  for id in legacy.index['factories']:
   f=legacy.factory(id);key=(roots[f['category']],f['type'])
   if key in factory_keys:raise CatalogError('duplicate registry category/type')
   factory_keys[key]=id
  for id,(base,effective) in legacy.index['records'].items():
   parent=legacy._field(base,'parent');path=legacy._field(base,'json_pointer_pattern');kind=legacy._field(base,'kind')
   if parent:children[parent].append(id)
   paths[path].append(id);kinds[kind].append(id)
   if kind in {'field','source_omitted_field'}:
    matches={factory_keys[(b['at'],b.get('discriminators',{}).get('type'))] for b in legacy._field(base,'type_branches') if (b['at'],b.get('discriminators',{}).get('type')) in factory_keys}
    for factory in matches:field_lists[factory].append(id)
  if dict(children)!=legacy.index['children'] or dict(paths)!=legacy.index['by_path'] or dict(kinds)!=legacy.index['by_kind']:raise CatalogError('exact legacy ordered graph/path/kind')
  for id in legacy.index['factories']:
   if legacy.factory(id)['field_occurrence_ids']!=field_lists.get(id,[]):raise CatalogError('exact factory field IDs/order: '+id)
 def _validate_provenance(self):
  locks=self._metadata['a3-dependency-lock.json']['repositories']|self._metadata['a4-dependency-lock.json']['repositories']
  locks|={'sing-box':{'commit':BOX_COMMIT,'github_repository':'SagerNet/sing-box'},'sing':{'commit':SING_COMMIT,'github_repository':'SagerNet/sing'}}
  for ref,ev in self._assembled[3].items():
   pin=self._source_pins.get(ev['local_path']);lock=locks[ev['repository']]
   if pin is None or pin['sha256']!=ev['sha256']:raise CatalogError('fixed source hash provenance: '+ref)
   if ev['commit']!=lock['commit']:raise CatalogError('fixed source commit provenance: '+ref)
   start=ev['line_start'].lexeme;want='https://github.com/'+lock['github_repository']+'/blob/'+lock['commit']+'/'+ev['path']+'#L'+start
   if ev['url']!=want:raise CatalogError('fixed source URL provenance: '+ref)
 def contract_view(self):return copy.deepcopy(self._contract)
 def index_view(self):return copy.deepcopy(self._index)
 def occurrence_view(self,id):return occurrence_view(self._legacy,id,self._assembled)
 def validate_occurrence_view(self,id,candidate):
  expected=self.occurrence_view(id)
  if not typed_equal(candidate,expected):
   for k in expected:
    if not isinstance(candidate,dict) or k not in candidate or not typed_equal(candidate[k],expected[k]):raise CatalogError('occurrence view mismatch '+k+': '+id)
   raise CatalogError('occurrence view extra/missing keys: '+id)
  return True
 def source_evidence(self,ref):return copy.deepcopy(self._assembled[3][ref])
 def validate_source_evidence(self,ref,candidate):
  if not typed_equal(candidate,self.source_evidence(ref)):raise CatalogError('source evidence definition mismatch: '+ref)
  return True
 def validate_review_index(self,candidate):
  if not typed_equal(candidate,index_value(self._legacy,self._metadata,self._assembled)):raise CatalogError('review index IDs/order/factories/partial identity mismatch')
  return True
 def occurrence_evidence(self,id):
  view=self.occurrence_view(id);return [{'evidence_ref':ref,'definition':self.source_evidence(ref)} for ref in view['source_effect']['ordered_evidence_refs']]
 def source_gap(self,id):return copy.deepcopy(self.occurrence_view(id)['source_effect']['gap'])
 def source_metadata(self,name):return copy.deepcopy(self._metadata[name])
 def source_metadata_bytes(self,name):return bytes(self._raw['snapshots/'+name])
 def legacy_occurrence_snapshot(self,id):return self._legacy.lookup(id)
 def legacy_source_snapshot(self,name):return self._legacy.source(name)
 def children(self,id):return self._legacy.children(id)
 def at_path(self,path):return self._legacy.at_path(path)
 def of_kind(self,kind):return self._legacy.of_kind(kind)
 def factories(self,category=None):return list(self._legacy.factories(category))
 def factory_id(self,category,type):return self._legacy.factory_id(category,type)
 def _effects(self,ids):
  views=[self.occurrence_view(id) for id in ids];counts=collections.Counter()
  for v in views:
   s=v['source_effect'];key=(s['review_layer'] or 'none')+':'+s['status'];counts[key]+=1
  return {'ordered_field_IDs':list(ids),'counts':dict(counts),'field_views':views,'functional_M_denominator':'not computed',
   'execution_evidence':copy.deepcopy(POLICY['execution']),'summary_is_source_annotation_only':True}
 def factory_view(self,id):
  factory=self._legacy.factory(id)
  return {'format_version':VERSION,'registry_id':id,'legacy_factory_snapshot':factory,'effects':self._effects(factory['field_occurrence_ids'])}
 def validate_factory_view(self,id,candidate):
  if not typed_equal(candidate,self.factory_view(id)):raise CatalogError('factory field/order/registry/draft/effect mismatch: '+id)
  return True
 def form_view(self,id):
  frontier=collections.deque([id]);seen=set();fields=[]
  while frontier:
   child=frontier.popleft()
   if child in seen:continue
   seen.add(child)
   if self._legacy.lookup(child)['base']['kind'] in {'field','source_omitted_field'}:fields.append(child)
   frontier.extend(self._legacy.children(child))
  return {'format_version':VERSION,'legacy_form_snapshot':self._legacy.form(id),'effects':self._effects(fields)}
 def factory_draft_view(self,id):return {'format_version':VERSION,'legacy_unfinished_draft':self._legacy.factory_draft(id),'execution_evidence':copy.deepcopy(POLICY['execution'])}
 def required_view(self,id,value,instance_pointer,selected_branches=()):
  return copy.deepcopy(self._legacy.evaluate_required(id,value,instance_pointer,selected_branches))
 def query_wire(self,operation,arguments):
  keys={'occurrence':'occurrence_id','evidence':'evidence_ref','gap':'occurrence_id','factory':'registry_id','form':'occurrence_id'}
  if type(operation) is not str or operation not in keys:raise CatalogError('wire request operation must be a supported string')
  if type(arguments) is not dict:raise CatalogError('wire request arguments must be an object')
  key=keys[operation]
  if set(arguments)!={key}:raise CatalogError('wire request exact argument keys: '+operation+' requires '+key)
  if type(arguments[key]) is not str:raise CatalogError('wire request identifier must be a string: '+key)
  if operation=='occurrence':result=self.occurrence_view(arguments['occurrence_id'])
  elif operation=='evidence':result=self.source_evidence(arguments['evidence_ref'])
  elif operation=='gap':result=self.source_gap(arguments['occurrence_id'])
  elif operation=='factory':result=self.factory_view(arguments['registry_id'])
  elif operation=='form':result=self.form_view(arguments['occurrence_id'])
  else:raise CatalogError('unsupported v2 query operation')
  return {'wire_version':WIRE,'operation':operation,'value':tagged(result)}
