"""Go selector promotion by minimum embedding depth, preserving ambiguity."""
import functools
import importlib.util
import sysconfig
from pathlib import Path

# Preserve Python's standard selectors API when this helper directory is on
# sys.path (subprocess imports selectors). The Go resolver is an extra symbol.
_stdlib_spec=importlib.util.spec_from_file_location('_s0a2_stdlib_selectors',Path(sysconfig.get_path('stdlib'))/'selectors.py')
_stdlib_module=importlib.util.module_from_spec(_stdlib_spec)
_stdlib_spec.loader.exec_module(_stdlib_module)
globals().update({k:v for k,v in vars(_stdlib_module).items() if not k.startswith('_')})

class SelectorResolver:
    def __init__(self,types,fields):
        self.types=types
        self.direct={}
        for sid,f in fields.items():
            names=f['names'] or ([f['type'].lstrip('*').rsplit('.',1)[-1]] if f['embedded'] else [])
            for name in names:self.direct.setdefault(f['owner'],{}).setdefault(name,[]).append(sid)

    @functools.lru_cache(None)
    def candidates(self,name,stack=()):
        if name not in self.types or name in stack:return {}
        type_=self.types[name]
        if type_['kind']=='alias':return self.candidates(type_['expression'].lstrip('*'),stack+(name,))
        out={key:[{'source_id':sid,'depth':0,'path':[name,key]} for sid in sids]
             for key,sids in self.direct.get(name,{}).items()}
        for field in type_['fields']:
            if not field['embedded']:continue
            child=field['type'].lstrip('*')
            for member,rows in self.candidates(child,stack+(name,)).items():
                for row in rows:
                    out.setdefault(member,[]).append({'source_id':row['source_id'],
                        'depth':row['depth']+1,'path':[name,child]+row['path'][1:]})
        return out

    def resolve(self,type_,member):
        candidates=self.candidates(type_).get(member,[])
        if not candidates:return {'status':'unresolved','source_id':None,'candidates':[]}
        minimum=min(c['depth'] for c in candidates)
        preferred=[c for c in candidates if c['depth']==minimum]
        # Same end declaration through two paths is still ambiguous in Go.
        preferred=list({tuple(c['path']):c for c in preferred}.values())
        return {'status':'resolved' if len(preferred)==1 else 'ambiguous',
            'source_id':preferred[0]['source_id'] if len(preferred)==1 else None,
            'minimum_depth':minimum,'candidates':preferred,
            'shadowed_candidates':[c for c in candidates if c['depth']>minimum]}
