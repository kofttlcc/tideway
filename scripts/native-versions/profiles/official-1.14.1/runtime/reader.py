"""Offline metadata reader and pure structured draft helpers; no asset access."""
import collections
import copy
import functools
import json
from pathlib import Path
from format_contract import VERSION,CATALOG_SHA,SENSITIVITY_SHA,A2_MANIFEST_SHA,S0_MANIFEST_SHA,SCHEMA_SHA,sha
from exact import ExactNumber,loads

class CatalogError(ValueError):pass

def wire_loads(data):
    def pairs(items):
        result={}
        for key,value in items:
            if key in result:raise CatalogError('duplicate wire key')
            result[key]=value
        return result
    def constant(value):raise CatalogError('non-JSON wire constant')
    return json.loads(data,object_pairs_hook=pairs,parse_constant=constant)

class Catalog:
    def __init__(self,directory,expected_contract_sha256=None):
        self.directory=Path(directory);raw=(self.directory/'contract.json').read_bytes()
        if expected_contract_sha256 and sha(raw)!=expected_contract_sha256:raise CatalogError('contract hash')
        self.contract=wire_loads(raw)
        if self.contract['format_version']!=VERSION:raise CatalogError('version')
        if set(self.contract['files'])!={'pool.json','index.json','schema.json'}:raise CatalogError('metadata file set')
        payload={}
        for name,spec in self.contract['files'].items():
            data=(self.directory/name).read_bytes()
            if len(data)!=spec['bytes'] or sha(data)!=spec['sha256']:raise CatalogError('artifact hash '+name)
            payload[name]=data
        pool=wire_loads(payload['pool.json']);self.index=wire_loads(payload['index.json']);self.nodes=pool['nodes']
        self.schema_bytes=payload['schema.json'];self.schema_value=loads(self.schema_bytes)
        if pool['format_version']!=VERSION or self.index['format_version']!=VERSION:raise CatalogError('wire version')
        if self.index['sources']!=self.contract['sources']:raise CatalogError('source contract identity')
        if self.index['sources']['base_catalog']['sha256']!=CATALOG_SHA or self.index['sources']['sensitivity-refinement']['sha256']!=SENSITIVITY_SHA:raise CatalogError('input identity')
        if self.index['sources']['A2_manifest']['sha256']!=A2_MANIFEST_SHA or self.index['sources']['S0_manifest']['sha256']!=S0_MANIFEST_SHA or sha(self.schema_bytes)!=SCHEMA_SHA:raise CatalogError('frozen manifest/schema identity')
        self._check_pool();self._check_indexes()
        self._search={id:[s.casefold() for s in terms] for id,terms in self.index['search_terms'].items()}

    def _check_pool(self):
        for id,node in enumerate(self.nodes):
            if not isinstance(node,list) or not node:raise CatalogError('pool node')
            tag=node[0]
            if tag=='z':
                if len(node)!=1:raise CatalogError('null node')
            elif tag=='b':
                if len(node)!=2 or type(node[1]) is not bool:raise CatalogError('boolean node')
            elif tag in {'s','n'}:
                if len(node)!=2 or not isinstance(node[1],str):raise CatalogError('scalar node')
                if tag=='n':ExactNumber(node[1])
            elif tag in {'a','o'}:
                if len(node)!=2 or not isinstance(node[1],list):raise CatalogError('container node')
                if tag=='o' and any(not isinstance(pair,list) or len(pair)!=2 for pair in node[1]):raise CatalogError('object pair')
                refs=node[1] if tag=='a' else [r for pair in node[1] for r in pair]
                if any(type(ref) is not int or not 0<=ref<id for ref in refs):raise CatalogError('forward/cyclic/out-of-range pool reference')
                if tag=='o':
                    keys=[pair[0] for pair in node[1]]
                    if any(self.nodes[k][0]!='s' for k in keys):raise CatalogError('object key')
                    if len(keys)!=len({self.nodes[k][1] for k in keys}):raise CatalogError('duplicate object key')
            else:raise CatalogError('node tag')

    @functools.lru_cache(maxsize=8192)
    def _decode(self,id):
        node=self.nodes[id];tag=node[0]
        if tag=='z':return None
        if tag in {'s','b'}:return node[1]
        if tag=='n':return ExactNumber(node[1])
        if tag=='a':return [self._decode(ref) for ref in node[1]]
        return {self._decode(k):self._decode(v) for k,v in node[1]}

    def _field_ref(self,node_id,key):
        node=self.nodes[node_id]
        if node[0]!='o':raise CatalogError('object expected')
        for k,v in node[1]:
            if self.nodes[k][1]==key:return v
        raise KeyError(key)

    def _field(self,node_id,key):return self._decode(self._field_ref(node_id,key))

    def _check_indexes(self):
        records=self.index['records'];ids=set(records)
        if len(ids)!=17957 or set(self.index['search_terms'])!=ids:raise CatalogError('ID/search coverage')
        kinds=collections.Counter();expected_children=collections.defaultdict(list)
        for id,refs in records.items():
            if len(refs)!=2 or any(type(r) is not int or not 0<=r<len(self.nodes) for r in refs):raise CatalogError('record node')
            base,effective=refs
            if self._field(base,'id')!=id or self._field(effective,'id')!=id:raise CatalogError('stable ID')
            if self._field(effective,'editable') is not True or self._field(effective,'U') is not True:raise CatalogError('hidden U editor item')
            kind=self._field(base,'kind');kinds[kind]+=1;parent=self._field(base,'parent')
            if parent:
                if parent not in ids:raise CatalogError('parent')
                expected_children[parent].append(id)
        if {k:sorted(v) for k,v in expected_children.items()}!={k:sorted(v) for k,v in self.index['children'].items()}:raise CatalogError('parent/child graph')
        if kinds['field']+kinds['source_omitted_field']!=9506 or kinds['branch']!=3924:raise CatalogError('kind counts')
        if len(self.index['schema_nodes'])!=4790 or len(self.index['recursive_edges'])!=3 or len(self.index['factories'])!=75:raise CatalogError('schema/cycle/registry coverage')
        if len(self.index['pending_source_M_IDs'])!=15921 or len(set(self.index['pending_source_M_IDs']))!=15921 or not set(self.index['pending_source_M_IDs'])<=ids:raise CatalogError('M unknown coverage')
        for id in self.index['pending_source_M_IDs']:
            if self._field(self._field_ref(records[id][1],'M'),'M_source') is not None:raise CatalogError('unknown M promoted')
        self._registry_by_type={}
        states=collections.Counter()
        for id,ref in self.index['factories'].items():
            if self._field(ref,'registry_id')!=id:raise CatalogError('factory ID')
            status=self._field(ref,'registry_status');states[status]+=1
            if self._field(ref,'create_type_available')!=(status=='effective_registered'):raise CatalogError('factory state')
            fields=self._field(ref,'field_occurrence_ids')
            if not set(fields)<=ids:raise CatalogError('factory field ID')
            self._registry_by_type[(self._field(ref,'category'),self._field(ref,'type'))]=id
        if states!={'effective_registered':72,'removed_stub':3}:raise CatalogError('registry state counts')

    def lookup(self,id):
        base,effective=self.index['records'][id]
        return {'base':copy.deepcopy(self._decode(base)),'effective':copy.deepcopy(self._decode(effective))}
    def children(self,id):return list(self.index['children'].get(id,[]))
    def at_path(self,pointer_pattern):return list(self.index['by_path'].get(pointer_pattern,[]))
    def of_kind(self,kind):return list(self.index['by_kind'].get(kind,[]))
    def source(self,name):return copy.deepcopy(self._decode(self.index['source_roots'][name]))
    def source_field(self,id):
        base=self.index['source_roots']['base_catalog']
        for key in ['source_fields','external_source_fields']:
            try:return copy.deepcopy(self._decode(self._field_ref(self._field_ref(base,key),id)))
            except KeyError:continue
        raise KeyError(id)
    def schema_node(self,pointer):return copy.deepcopy(self._decode(self.index['schema_nodes'][pointer]))
    def form(self,id):
        row=self.lookup(id);base=row['base'];frontier=collections.deque(self.children(id));descendants=[];seen=set()
        while frontier:
            child=frontier.popleft()
            if child in seen:continue
            seen.add(child);item=self._field(self.index['records'][child][0],'kind')
            descendants.append((child,item));frontier.extend(self.children(child))
        return {'occurrence':row,'child_occurrence_ids':self.children(id),'branch_choices':[cid for cid,kind in descendants if kind=='branch'],
           'array':{'element_template_IDs':[cid for cid,kind in descendants if kind=='array_item'],'operations':['insert','remove','move','set_element'],
              'order':'caller document order preserved; catalog gives templates, not an element-count cutoff'},
           'map':{'value_template_IDs':[cid for cid,kind in descendants if kind=='map_value'],'operations':['insert_member','remove_member','move_member','set_key','set_value'],
              'key_identity':'exact Unicode; ordered member sequence may retain duplicate names','legality':'additionalProperties/propertyNames constraints are authoritative; invalid/unknown members may remain drafts'},
           'schema_constraints':base['constraints'],'presence':row['effective']['presence'],
           'unknown_values':'structured_value tagged tree; never requires a JSON text editor','asset_reads':'not authorized by form or ordinary classification'}
    def search(self,query,aliases=()):
        query=query.casefold();result={id for id,terms in self._search.items() if any(query in term for term in terms)}
        for alias in aliases:
            if not alias.get('label_source') or not alias.get('language'):raise CatalogError('alias provenance')
            targets=alias['occurrence_IDs']
            if not set(targets)<=self.index['records'].keys():raise CatalogError('alias target')
            if query in alias['alias'].casefold():result.update(targets)
        return sorted(result)
    def factories(self,category=None):
        return [id for (cat,typ),id in self._registry_by_type.items() if category is None or cat==category]
    def factory_id(self,category,type):return self._registry_by_type[(category,type)]
    def factory(self,id):return copy.deepcopy(self._decode(self.index['factories'][id]))
    def factory_draft(self,id):
        spec=self.factory(id)
        if not spec['create_type_available']:raise CatalogError('removed type: migration inspection only')
        states={field:{'state':'omitted'} for field in spec['field_occurrence_ids']}
        for field in spec['discriminator_field_ids']:states[field]={'state':'explicit_value','value':spec['type']}
        required=self.evaluate_required(id,dict(spec['initial_native_members']),spec['root_pattern'].replace('*','0'))
        return {'registry_id':id,'native_members':copy.deepcopy(spec['initial_native_members']),
          'field_states':states,'schema_required_facts':spec['schema_required_facts'],
          'missing_schema_required_field_ids':required['missing_schema_required_field_ids'],'required_evaluation':required,
          'selected_branch_roots':spec['branch_roots'],'unselected_branch_occurrence_ids':spec['unselected_branch_occurrence_ids'],
          'completion':spec['completion'],'constructor':'unverified','runtime':'unverified'}
    def evaluate_required(self,id,value,instance_pointer,selected_branches=()):
        """Presence facts for concrete instances, not general schema validation.

        Untyped union alternatives require explicit selection by stable branch ID
        and concrete instance pointer. Optional parents and array items activate
        required children only when those concrete objects actually exist.
        """
        spec=self.factory(id);presence('explicit_value',value)
        if not isinstance(value,dict) or value.get('type')!=spec['type']:raise CatalogError('factory instance type')
        root=pointer_tokens(spec['root_pattern']);actual_root=pointer_tokens(instance_pointer)
        if len(root)!=len(actual_root) or any(p!='*' and p!=v for p,v in zip(root,actual_root)):raise CatalogError('factory instance pointer')
        choices=collections.defaultdict(set)
        for selected in selected_branches:
            branch=self.lookup(selected['branch_id'])['base']
            if branch['kind']!='branch':raise CatalogError('selected branch ID')
            pattern=pointer_tokens(branch['json_pointer_pattern']);concrete=pointer_tokens(selected['instance_pointer'])
            if len(pattern)!=len(concrete) or any(p!='*' and p!=v for p,v in zip(pattern,concrete)):raise CatalogError('selected branch pointer')
            if concrete[:len(actual_root)]!=actual_root:raise CatalogError('selected branch outside instance')
            if not any(b['at']==spec['root_pattern'] and b.get('discriminators',{}).get('type')==spec['type'] for b in branch['type_branches']):raise CatalogError('selected branch outside factory')
            choices[tuple(concrete)].add(branch['schema_pointer'])
        def instances(relative):
            found=[(actual_root,value)]
            for key in relative:
                next_found=[]
                for tokens,parent in found:
                    if key=='*':
                        if isinstance(parent,list):next_found.extend((tokens+[str(i)],item) for i,item in enumerate(parent))
                        elif isinstance(parent,dict):next_found.extend((tokens+[k],item) for k,item in parent.items())
                    elif isinstance(parent,dict) and key in parent:next_found.append((tokens+[key],parent[key]))
                found=next_found
            return found
        def at(tokens):
            current=value
            for key in tokens[len(actual_root):]:
                if isinstance(current,dict):current=current[key]
                elif isinstance(current,list):current=current[int(key)]
                else:return None
            return current
        evaluations=[];missing=[];pending=[]
        for fact in spec['schema_required_facts']:
            parents=instances(pointer_tokens(fact['parent_pattern'])[len(root):]);field=pointer_tokens(fact['field_pattern'])[-1]
            if not parents:
                evaluations.append({'occurrence_id':fact['occurrence_id'],'state':'inactive_parent_absent','instances':[]});continue
            for tokens,parent in parents:
                state='present' if isinstance(parent,dict) and field in parent else 'missing'
                unresolved=[]
                for condition in fact['branch_conditions']:
                    pattern=pointer_tokens(condition['at'])
                    if len(pattern)>len(tokens):raise CatalogError('branch beyond required parent')
                    branch_tokens=tokens[:len(pattern)];branch_value=at(branch_tokens);discriminators=condition.get('discriminators',{})
                    selected=choices.get(tuple(branch_tokens),set())
                    if discriminators:
                        if not isinstance(branch_value,dict) or any(k not in branch_value for k in discriminators):
                            unresolved.append(condition['schema_pointer'])
                        elif any(branch_value[k]!=v for k,v in discriminators.items()):state='inactive_branch';break
                    elif condition['schema_pointer'] not in selected:
                        if selected:state='inactive_branch';break
                        unresolved.append(condition['schema_pointer'])
                if state!='inactive_branch':
                    if not isinstance(parent,dict):state='parent_not_object'
                    elif unresolved:state='pending_branch_selection'
                record={'occurrence_id':fact['occurrence_id'],'parent_instance_pointer':make_pointer(tokens),
                    'instance_pointer':make_pointer(tokens+[field]),'state':state,'unresolved_branch_schema_pointers':unresolved}
                evaluations.append(record)
                if state=='missing':missing.append(record)
                if state in {'pending_branch_selection','parent_not_object'}:pending.append(fact['occurrence_id'])
        return {'schema_required_facts':spec['schema_required_facts'],'evaluations':evaluations,'currently_missing':missing,
            'missing_schema_required_field_ids':sorted({r['occurrence_id'] for r in missing}),
            'pending_instance_evaluation_field_ids':sorted(set(pending)),
            'claim':'presence/selected-branch evaluation only; value legality, custom decode and core-required/default/constructor remain unverified'}
    def branch_draft(self,id):
        row=self.lookup(id)['base']
        if row['kind']!='branch':raise CatalogError('branch ID required')
        local=[b for b in row['type_branches'] if b['at']==row['json_pointer_pattern'] and b['schema_pointer']==row['schema_pointer']]
        members=[pair for b in local for pair in b.get('discriminators',{}).items()]
        return {'branch_id':id,'native_discriminator_members':members,'context_conditions':row['type_branches'],
           'children':self.children(id),'schema_pointer':row['schema_pointer'],'completion':'unfinished_branch_form'}
    def recursive_instance(self,edge_id,instance_pointer):
        if not isinstance(instance_pointer,str) or not instance_pointer.startswith('/'):raise CatalogError('instance pointer')
        edge=copy.deepcopy(self._decode(self.index['recursive_edges'][edge_id]))
        return {'template_edge':edge,'instance_pointer':instance_pointer,'identity':'template occurrence ID + concrete instance pointer',
            'template_schema':self.schema_node(edge['ref']),'source_only_template_occurrences':edge['source_omitted_template_occurrences'],
            'expansion':'lazy on caller demand; no fixed recursive depth cutoff','runtime':'unverified'}

def presence(state,value=None):
    if state=='omitted':return {'state':'omitted'}
    if state=='null':return {'state':'null','value':None}
    constants={'false':False,'zero':ExactNumber('0'),'empty_string':'','empty_array':[],'empty_object':{}}
    if state in constants:return {'state':state,'value':copy.deepcopy(constants[state])}
    if state!='explicit_value':raise CatalogError('presence state')
    def check(v):
        if isinstance(v,float):raise CatalogError('binary float not allowed')
        if isinstance(v,dict):
            if any(not isinstance(k,str) for k in v):raise CatalogError('object keys must be strings')
            for child in v.values():check(child)
        elif isinstance(v,list):
            for child in v:check(child)
        elif v is not None and not isinstance(v,(str,bool,int,ExactNumber)):raise CatalogError('structured JSON value required')
    check(value)
    return {'state':state,'value':copy.deepcopy(value)}

def pointer_tokens(pointer):
    if not isinstance(pointer,str) or not pointer.startswith('/'):raise CatalogError('JSON pointer')
    return [part.replace('~1','/').replace('~0','~') for part in pointer[1:].split('/')]

def make_pointer(tokens):return '/'+ '/'.join(token.replace('~','~0').replace('/','~1') for token in tokens)

def structured_value(node):
    """Validate/copy a typed value tree without normalizing keys or numbers."""
    kind=node.get('kind')
    if kind=='number':ExactNumber(node['lexeme'])
    elif kind=='string':
        if not isinstance(node.get('value'),str):raise CatalogError('string value')
    elif kind=='boolean':
        if type(node.get('value')) is not bool:raise CatalogError('boolean value')
    elif kind=='null':pass
    elif kind=='array':
        for item in node['elements']:structured_value(item)
    elif kind=='object':
        for member in node['members']:
            if not isinstance(member['key'],str):raise CatalogError('object key')
            structured_value(member['value'])
    else:raise CatalogError('structured value kind')
    return copy.deepcopy(node)
