"""Pinned catalog IPC. No socket, resource lookup, user path, core or asset IO.

Only the eight accepted modules and the twenty fixed bundle metadata files are
consumed. Requests carry explicit nonsecret structured values, never resources.
The bridge adds a transport; it does not alter any accepted reader API.
"""
from pathlib import Path
import hashlib, json, sys, time

ROOT = Path(__file__).resolve().parents[2]
PINS = json.loads((Path(__file__).parent / 'catalog-pins.json').read_bytes())
MODULES = ROOT / 'scripts/catalog/runtime_v2'
for row in PINS['modules']:
    path = ROOT / row['path']
    if path.is_symlink() or path.parent != MODULES:
        raise RuntimeError('module path')
    raw = path.read_bytes()
    if len(raw) != row['bytes'] or hashlib.sha256(raw).hexdigest() != row['sha256']:
        raise RuntimeError('fixed module pin: ' + row['path'])
sys.path.insert(0, str(MODULES))
from reader_v2 import CatalogV2
from wire_v2 import tagged
from exact import loads

started = time.perf_counter()
bundle = ROOT / 'Vendor/candidates/sing-box-1.14.2/runtime/s2-catalog-2'
catalog = CatalogV2(bundle, expected_contract_sha256=PINS['contract'])
load_seconds = time.perf_counter() - started

def compact():
    legacy = catalog._legacy  # fixed snapshot indexed data; no public API changed
    rows = []
    for id, (base, effective) in legacy.index['records'].items():
        def field(key, fallback=None):
            try: return legacy._field(base, key)
            except KeyError: return fallback
        branches = [{'at':b['at'], 'type':b.get('discriminators',{}).get('type','')}
                    for b in field('type_branches',[])]
        control = field('gui_contract',{}).get('control','structured')
        constraints = field('constraints',{})
        sensitivity=legacy._field(effective,'sensitivity')
        rows.append({'id':id,'path':field('json_pointer_pattern',''), 'kind':field('kind',''),
                     'parent':field('parent','') or '', 'branches':branches,'control':control,
                     'schemaPointer':field('schema_pointer','') or '',
                     'schemaType':constraints.get('type','') if isinstance(constraints.get('type',''),str) else '',
                     'searchTerms':legacy.index['search_terms'][id],
                     'sensitivity':sensitivity.get('classification','unknown_review'),'displayPolicy':sensitivity.get('display_policy','unknown'),
                     'resourceReadPolicy':sensitivity.get('resource_read_policy','classification_only; no implicit resource IO'),
                     'referenceKinds':legacy._field(effective,'effective_tag_reference_kinds'),
                     'mask':bool(sensitivity.get('leaf_secret',False) or 'mask' in sensitivity.get('display_policy',''))})
    factories=[]
    for id in legacy.factories():
        f=legacy.factory(id)
        factories.append({'id':id,'category':f['category'],'type':f['type'],
                          'status':f['registry_status'],'root':f['root_pattern'],
                          'fields':f['field_occurrence_ids'],'branches':f['branch_roots']})
    return {'rows':rows,'factories':factories,'children':legacy.index['children'],
            'schemaNodeCount':len(legacy.index['schema_nodes']), 'recursiveEdgeCount':len(legacy.index['recursive_edges']),
            'loadSeconds':str(load_seconds),'contractSHA':PINS['contract'],
            'modulePins':PINS['modules'], 'reviewIndex':tagged(catalog.index_view()),
            'recursiveEdges':list(legacy.index['recursive_edges']), 'schemaPointers':list(legacy.index['schema_nodes'])}

def handle(request):
    op=request['operation']; args=request.get('arguments',{})
    if op=='bootstrap':return compact()
    if op in {'occurrence','evidence','gap','factory','form'}:
        return catalog.query_wire(op,args)
    if op=='draft':
        return {'value':tagged(catalog.factory_draft_view(args['registry_id']))}
    if op=='required':
        # Exact structured transport; duplicate members reject rather than coalesce.
        value=loads(args['native_value'])
        selections=json.loads(args.get('selected_branches','[]'))
        return {'value':tagged(catalog.required_view(args['registry_id'],value,args['instance_pointer'],selections))}
    if op=='branch':return {'value':tagged(catalog._legacy.branch_draft(args['occurrence_id']))}
    if op=='recursive':
        instance=catalog._legacy.recursive_instance(args['edge_id'],args['instance_pointer'])
        ref=instance['template_edge']['ref']
        roots=[id for id in catalog._legacy.index['by_schema_pointer'].get(ref,[]) if catalog._legacy.lookup(id)['base']['kind']=='ref_target']
        if not roots:raise ValueError('recursive template root absent')
        root=roots[0];frontier=[root];seen=set();ids=[]
        while frontier:
            id=frontier.pop(0)
            if id in seen:continue
            seen.add(id);ids.append(id);frontier.extend(catalog.children(id))
        instance['template_root_occurrence_id']=root
        instance['template_root_pattern']=catalog._legacy.lookup(root)['base']['json_pointer_pattern']
        instance['template_occurrence_ids']=ids
        return {'value':tagged(instance)}
    if op=='schema':return {'value':tagged(catalog._legacy.schema_node(args['schema_pointer']))}
    if op=='index':return {'value':tagged(catalog.index_view())}
    raise ValueError('unknown bridge operation')

for line in sys.stdin:
    try:
        if '--fault-crash' in sys.argv:sys.exit(29)
        if '--fault-no-response' in sys.argv:time.sleep(300)
        request=json.loads(line)
        value=handle(request)
        print(json.dumps({'ok':True,'response':value},ensure_ascii=True,separators=(',',':')),flush=True)
    except Exception as exc:
        print(json.dumps({'ok':False,'error':type(exc).__name__+': '+str(exc)},separators=(',',':')),flush=True)
