"""Conservative Go syntax discovery aid. Never decides M or runs Go.

Tracks lexical scopes, explicit option parameters, local aliases, typed callback
parameters, ranges and whole-struct casts. Unsupported expressions stay unknown.
SelectorResolver preserves A2 minimum-depth/direct-field shadowing. This is not a
Go type checker; all hits still require manual consumer/effect/platform review.
"""
import re
import sys
from common import ROOT,BASE,A2,OUT,BUILD,read,save,sha,production
sys.path.insert(0,str(ROOT/'scripts/catalog/semantics'))
from selectors import SelectorResolver

TOKEN=re.compile(r'[A-Za-z_]\w*|:=|==|!=|&&|\|\||[^\s]')

def clean(text):
 # Preserve offsets/newlines, remove comments and string payloads.
 pattern=re.compile(r'//[^\n]*|/\*[\s\S]*?\*/|`[^`]*`|"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'')
 return pattern.sub(lambda m:''.join('\n' if c=='\n' else ' ' for c in m[0]),text)

def scan(text,resolver,fields):
 code=clean(text);tokens=[(m[0],m.start()) for m in TOKEN.finditer(code)];v=[t[0] for t in tokens]
 pairs={};stack=[]
 for i,t in enumerate(v):
  if t in '({[':stack.append((t,i))
  elif t in ')}]':
   if stack and stack[-1][0]=='({['[')}]'.index(t)]:
    _,j=stack.pop();pairs[j]=i
 scopes=[{}];pending={};hits=[];whole=[];unsupported=[]
 wrappers={}
 for m in re.finditer(r'type\s+(\w+)\s+struct\s*\{([^{}]*)\}',code):
  named={n:t for n,t in re.findall(r'(\w+)\s+\*?option\.(\w+)',m[2]) if t in resolver.types}
  embedded=re.findall(r'^\s*\*?option\.(\w+)\s*$',m[2],re.M)
  if named or embedded:wrappers['@'+m[1]]={'named':named,'embedded':embedded}
 def lookup(name):
  for s in reversed(scopes):
   if name in s:return s[name]
  return None
 def resolve(expr):
  typ=lookup(expr[0]);ids=[]
  if not typ:return None,ids
  for name in expr[1:]:
   if typ in wrappers:
    w=wrappers[typ]
    if name in w['named']:typ=w['named'][name];continue
    if len(w['embedded'])==1:typ=w['embedded'][0]
    else:return None,ids
   r=resolver.resolve(typ,name);sid=r['source_id']
   if not sid:return None,ids
   ids.append((sid,r));ft=fields[sid]['type'];names=re.findall(r'[A-Za-z_]\w*',ft)
   typ=names[0] if names and names[0] in resolver.types else None
  return typ,ids
 def expr_at(i):
  expr=[v[i]];j=i+1
  while j+1<len(v) and v[j]=='.' and re.fullmatch(r'[A-Za-z_]\w*',v[j+1]):expr.append(v[j+1]);j+=2
  return expr,j
 for i,t in enumerate(v):
  if t=='func':
   # Locate parameter list (after optional receiver/name), then body.
   j=i+1
   if j<len(v) and re.fullmatch(r'[A-Za-z_]\w*',v[j]):j+=1
   if j>=len(v) or v[j]!='(' or j not in pairs:continue
   end=pairs[j];params={}
   for k in range(j+1,end-3):
    if v[k+1:k+3]==['option','.'] and v[k+3] in resolver.types:params[v[k]]=v[k+3]
    if v[k+1:k+4]==['*','option','.'] and k+4<end and v[k+4] in resolver.types:params[v[k]]=v[k+4]
   for k in range(j+1,end-1):
    if '@'+v[k+1] in wrappers:params[v[k]]='@'+v[k+1]
   body=end+1
   while body<len(v) and v[body]!='{' and v[body]!=';':body+=1
   if params and body<len(v) and v[body]=='{':pending.setdefault(body,{}).update(params)
  if t=='for':
   # for index,user := range typed.Options.Users { ... }
   j=i+1
   while j<min(i+16,len(v)) and v[j] not in {'range','{'}:j+=1
   if j<len(v) and v[j]=='range' and j+1<len(v):
    expr,end=expr_at(j+1);typ,ids=resolve(expr)
    names=v[i+1:j]
    if ids and ':=' in names:
     ft=fields[ids[-1][0]]['type'];is_slice=ft.startswith('[]') or ft.startswith('badoption.Listable[')
     elem=re.findall(r'[A-Za-z_]\w*',ft);elem=elem[-1] if elem else ''
     var=names[names.index(':=')-1]
     if is_slice and elem in resolver.types and end<len(v) and v[end]=='{':pending.setdefault(end,{})[var]=elem
  if t=='{':scopes.append(pending.get(i,{}).copy())
  elif t=='}':
   if len(scopes)>1:scopes.pop()
  if t==':=' and i>0 and i+1<len(v):
   name=v[i-1]
   if not re.fullmatch(r'[A-Za-z_]\w*',name):continue
   start=i+1
   # Whitelist pure source helper wrappers; does not prove execution semantics.
   if v[start:start+4]==['common','.','PtrValueOrDefault','(']:start+=4
   expr,end=expr_at(start);typ,ids=resolve(expr)
   if len(expr)==1:typ=lookup(expr[0])
   scopes[-1][name]=typ
  if re.fullmatch(r'[A-Za-z_]\w*',t) and i+1<len(v) and v[i+1]=='.':
   if i>0 and v[i-1]=='.':continue
   expr,end=expr_at(i);typ,ids=resolve(expr)
   for sid,res in ids:hits.append({'offset':tokens[i][1],'line':code.count('\n',0,tokens[i][1])+1,'selector':'.'.join(expr),'source_field_id':sid,'symbol':fields[sid]['symbol'],'selector_resolution':res,'scope_depth':len(scopes),'evidence_level':'syntax-bound discovery only; manual effect required'})
  # pkg.Type(typedVariable) includes every exact declared field in whole cast.
  if i+5<len(v) and v[i+1]=='.' and v[i+3]=='(' and v[i+5]==')':
   typ=lookup(v[i+4])
   if typ:
    sids=sorted(sid for sid,f in fields.items() if f['owner']==typ)
    whole.append({'line':code.count('\n',0,tokens[i][1])+1,'from_option_type':typ,'to_syntax':v[i]+'.'+v[i+2],'variable':v[i+4],'source_field_ids':sids,'evidence_level':'whole-struct conversion candidate; downstream effect not implied'})
 return {'selectors':hits,'whole_conversions':whole,'unsupported_type_checking':'No package imports, Go compiler, runtime, alias across assignment/call or interface method inference','automatic_promotions':0}

def context():
 cat=read(BASE/'catalog.json');ast=read(ROOT/'docs/evidence/v3-s0-a/go-ast.json')
 types={t['name']:t for f in ast['files'] if f['path'].startswith('option/') for t in f['types']}
 return SelectorResolver(types,cat['source_fields']),cat['source_fields']

def main():
 resolver,fields=context();files={}
 for root in [BASE/'upstream',A2/'supplemental-source/sing-box',OUT/'source/sing-box']:
  for p in sorted(root.rglob('*.go')):
   rel=str(p.relative_to(root))
   if not production(rel) or rel.startswith(('option/','schema/','cmd/','include/')):continue
   if rel in files:assert sha(p.read_bytes())==files[rel]['sha256'];continue
   data=p.read_bytes();result=scan(data.decode(),resolver,fields)
   files[rel]={'path':rel,'local_path':str(p.relative_to(ROOT)),'sha256':sha(data),**result}
 save(BUILD/'scope-discovery.json',{'files':[files[k] for k in sorted(files)],'automatic_promotions':0,'claim':'Source discovery candidates only; no semantic or platform promotion'})
 print(len(files),'production files;',sum(len(f['selectors']) for f in files.values()),'scope-bound candidates')

if __name__=='__main__':main()
