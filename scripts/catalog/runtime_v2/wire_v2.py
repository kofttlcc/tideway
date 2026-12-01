"""Tagged query values for Swift Codable; source numbers never binary floats."""
import json
from exact import ExactNumber
from reader import CatalogError
def typed_equal(left,right):
 """Exact data equality: JSON booleans never compare equal to numbers."""
 if type(left) is not type(right):return False
 if isinstance(left,dict):return left.keys()==right.keys() and all(typed_equal(left[k],right[k]) for k in left)
 if isinstance(left,list):return len(left)==len(right) and all(typed_equal(a,b) for a,b in zip(left,right))
 return left==right
def metadata_loads(raw):
 def pairs(items):
  value={}
  for k,v in items:
   if k in value:raise CatalogError('duplicate metadata key: '+k)
   value[k]=v
  return value
 def reject(v):raise CatalogError('non-JSON metadata constant: '+v)
 return json.loads(raw,object_pairs_hook=pairs,parse_int=ExactNumber,parse_float=ExactNumber,parse_constant=reject)
def tagged(value):
 if value is None:return {'kind':'null'}
 if type(value) is bool:return {'kind':'boolean','value':value}
 if isinstance(value,ExactNumber):return {'kind':'number','lexeme':value.lexeme}
 if type(value) is int:return {'kind':'number','lexeme':str(value)}
 if isinstance(value,str):return {'kind':'string','value':value}
 if isinstance(value,list):return {'kind':'array','elements':[tagged(v) for v in value]}
 if isinstance(value,dict):return {'kind':'object','members':[{'key':k,'value':tagged(v)} for k,v in value.items()]}
 raise CatalogError('query value is not exact structured data: '+type(value).__name__)
