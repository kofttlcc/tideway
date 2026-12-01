"""JSON numeric tokens are strings in the wire pool, never binary floats."""
import json
import re
from dataclasses import dataclass

NUMBER=re.compile(r'-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?\Z')

@dataclass(frozen=True)
class ExactNumber:
    lexeme:str
    def __post_init__(self):
        if not isinstance(self.lexeme,str) or not NUMBER.fullmatch(self.lexeme):raise ValueError('invalid JSON number token')

def loads(data):
    def reject(value):raise ValueError('non-JSON numeric constant '+value)
    return json.loads(data,parse_int=ExactNumber,parse_float=ExactNumber,parse_constant=reject)

def dumps(value,indent=None,sort_keys=False):
    def encode(v,depth):
        if isinstance(v,ExactNumber):return v.lexeme
        if v is None:return 'null'
        if v is True:return 'true'
        if v is False:return 'false'
        if isinstance(v,str):return json.dumps(v,ensure_ascii=False)
        if type(v) is int:return str(v)
        if isinstance(v,float):raise TypeError('binary floats are not exact source/constraint data')
        if isinstance(v,(list,dict)):
            obj=isinstance(v,dict);op,cl=('{','}') if obj else ('[',']')
            keys=sorted(v) if obj and sort_keys else list(v) if obj else None
            items=[encode(k,depth+1)+(': ' if indent else ':')+encode(v[k],depth+1) for k in keys] if obj else [encode(x,depth+1) for x in v]
            if not items:return op+cl
            if indent is None:return op+','.join(items)+cl
            return op+'\n'+(' '*indent*(depth+1))+(',\n'+' '*indent*(depth+1)).join(items)+'\n'+' '*indent*depth+cl
        raise TypeError(type(v).__name__)
    return encode(value,0)

class Pool:
    def __init__(self):self.nodes=[];self.interned={};self.calls=0
    def intern(self,value):
        self.calls+=1
        if value is None:node=['z']
        elif type(value) is bool:node=['b',value]
        elif isinstance(value,ExactNumber):node=['n',value.lexeme]
        elif type(value) is int:node=['n',str(value)]
        elif isinstance(value,str):node=['s',value]
        elif isinstance(value,list):node=['a',[self.intern(v) for v in value]]
        elif isinstance(value,dict):node=['o',[[self.intern(k),self.intern(v)] for k,v in value.items()]]
        else:raise TypeError('unsupported pool value '+type(value).__name__)
        # Node signatures contain child IDs, not a repeated expanded subtree.
        key=json.dumps(node,ensure_ascii=False,separators=(',',':'))
        existing=self.interned.get(key)
        if existing is not None:return existing
        id=len(self.nodes);self.nodes.append(node);self.interned[key]=id;return id
