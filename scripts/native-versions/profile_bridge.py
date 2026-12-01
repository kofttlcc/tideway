"""Closed metadata bootstrap for the fresh official 1.14.1 profile."""
from pathlib import Path
import hashlib,json,sys,time
ROOT=Path(__file__).resolve().parents[4]
PROFILE=Path(__file__).parent
profile=json.loads((PROFILE/'profile.json').read_bytes())
if profile['format']!=1 or profile['id']!='official-1.14.1' or profile['coreVersion']!='1.14.1' or profile['coreCommit']!='1ac1a339cb1223e9c70eae14c44411c75033c02d':raise RuntimeError('closed metadata profile')
for name,spec in profile['files'].items():
 path=ROOT/name
 if path.is_symlink() or '..' in Path(name).parts or Path(name).is_absolute() or not path.resolve().is_relative_to(ROOT):raise RuntimeError('profile resource path')
 raw=path.read_bytes()
 if len(raw)!=spec['bytes'] or hashlib.sha256(raw).hexdigest()!=spec['sha256']:raise RuntimeError('exact profile resource: '+name)
sys.path.insert(0,str(ROOT/profile['moduleRoot']))
from reader_v2 import CatalogV2
from wire_v2 import tagged
from exact import loads
PINS={'contract':profile['contractSHA'],'modules':[]}
started=time.perf_counter();catalog=CatalogV2(ROOT/profile['catalogRoot'],profile['contractSHA']);load_seconds=time.perf_counter()-started
# Share the pure compact/query functions of the immutable producer, without
# executing its 1.14.2 setup or reading another version's catalog.
def compact():
 legacy=catalog._legacy;rows=[]
 for id,(base,effective) in legacy.index['records'].items():
  def field(key,fallback=None):
   try:return legacy._field(base,key)
   except KeyError:return fallback
  constraints=field('constraints',{});sensitivity=legacy._field(effective,'sensitivity')
  rows.append({'id':id,'path':field('json_pointer_pattern',''),'kind':field('kind',''),'parent':field('parent','') or '',
   'branches':[{'at':b['at'],'type':b.get('discriminators',{}).get('type','')} for b in field('type_branches',[])],
   'control':field('gui_contract',{}).get('control','structured'),'schemaPointer':field('schema_pointer','') or '',
   'schemaType':constraints.get('type','') if isinstance(constraints.get('type',''),str) else '',
   'searchTerms':legacy.index['search_terms'][id],'sensitivity':sensitivity.get('classification','unknown_review'),
   'displayPolicy':sensitivity.get('display_policy','unknown'),'resourceReadPolicy':sensitivity.get('resource_read_policy','classification_only'),
   'referenceKinds':legacy._field(effective,'effective_tag_reference_kinds'),
   'mask':bool(sensitivity.get('leaf_secret',False) or 'mask' in sensitivity.get('display_policy',''))})
 factories=[]
 for id in legacy.factories():
  f=legacy.factory(id);factories.append({'id':id,'category':f['category'],'type':f['type'],'status':f['registry_status'],
      'root':f['root_pattern'],'fields':f['field_occurrence_ids'],'branches':f['branch_roots']})
 return {'rows':rows,'factories':factories,'children':legacy.index['children'],'schemaNodeCount':len(legacy.index['schema_nodes']),
   'recursiveEdgeCount':len(legacy.index['recursive_edges']),'loadSeconds':str(load_seconds),'contractSHA':PINS['contract'],
   'modulePins':PINS['modules'],'reviewIndex':tagged(catalog.index_view()),'recursiveEdges':list(legacy.index['recursive_edges']),
   'schemaPointers':list(legacy.index['schema_nodes'])}
def handle(request):
 op=request['operation'];args=request.get('arguments',{});legacy=catalog._legacy
 if op=='bootstrap':return compact()
 if op in {'occurrence','evidence','gap','factory','form'}:return catalog.query_wire(op,args)
 if op=='draft':return {'value':tagged(catalog.factory_draft_view(args['registry_id']))}
 if op=='required':return {'value':tagged(catalog.required_view(args['registry_id'],loads(args['native_value']),args['instance_pointer'],json.loads(args.get('selected_branches','[]'))))}
 if op=='branch':return {'value':tagged(legacy.branch_draft(args['occurrence_id']))}
 if op=='schema':return {'value':tagged(legacy.schema_node(args['schema_pointer']))}
 if op=='index':return {'value':tagged(catalog.index_view())}
 if op=='recursive':
  instance=legacy.recursive_instance(args['edge_id'],args['instance_pointer']);ref=instance['template_edge']['ref']
  roots=[id for id in legacy.index['by_schema_pointer'].get(ref,[]) if legacy.lookup(id)['base']['kind']=='ref_target']
  if not roots:raise ValueError('recursive template root absent')
  root=roots[0];queue=[root];seen=set();ids=[]
  while queue:
   id=queue.pop(0)
   if id in seen:continue
   seen.add(id);ids.append(id);queue.extend(legacy.children(id))
  instance.update(template_root_occurrence_id=root,template_root_pattern=legacy.lookup(root)['base']['json_pointer_pattern'],template_occurrence_ids=ids)
  return {'value':tagged(instance)}
 raise ValueError('unknown bridge operation')
for line in sys.stdin:
 try:
  request=json.loads(line);print(json.dumps({'ok':True,'response':handle(request)},ensure_ascii=True,separators=(',',':')),flush=True)
 except Exception as exc:print(json.dumps({'ok':False,'error':type(exc).__name__+': '+str(exc)},separators=(',',':')),flush=True)
