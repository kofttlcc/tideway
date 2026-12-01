"""Generate and validate fixed wire documentation/examples from the real adapter."""
import json,copy,re
from common_v2 import OUT,EVIDENCE,save,sha
from reader_v2 import CatalogV2
from wire_v2 import tagged,typed_equal
from exact import ExactNumber
from contract_v2 import WIRE,VERSION
KINDS={'null':(), 'boolean':('value',), 'number':('lexeme',), 'string':('value',), 'array':('elements',), 'object':('members',)}
NUMBER=r'-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?'
def validate(value):
 kind=value['kind'];assert kind in KINDS and set(value)=={'kind',*KINDS[kind]},('wire tag keys',kind)
 if kind=='boolean':assert type(value['value']) is bool
 elif kind=='string':assert type(value['value']) is str
 elif kind=='number':assert type(value['lexeme']) is str and re.fullmatch(NUMBER,value['lexeme'])
 elif kind=='array':
  assert type(value['elements']) is list
  for element in value['elements']:validate(element)
 elif kind=='object':
  assert type(value['members']) is list
  for member in value['members']:
   assert set(member)=={'key','value'} and type(member['key']) is str;validate(member['value'])
def schema():
 ref={'$ref':'#/$defs/value'};variants=[]
 for kind,keys in KINDS.items():
  properties={'kind':{'const':kind}}
  if kind=='boolean':properties['value']={'type':'boolean'}
  elif kind=='string':properties['value']={'type':'string'}
  elif kind=='number':properties['lexeme']={'type':'string','pattern':'^'+NUMBER+'$'}
  elif kind=='array':properties['elements']={'type':'array','items':ref}
  elif kind=='object':properties['members']={'type':'array','items':{'type':'object','required':['key','value'],'additionalProperties':False,'properties':{'key':{'type':'string'},'value':ref}}}
  variants.append({'type':'object','required':['kind',*keys],'additionalProperties':False,'properties':properties})
 requests=[]
 for op,key in [('occurrence','occurrence_id'),('evidence','evidence_ref'),('gap','occurrence_id'),('factory','registry_id'),('form','occurrence_id')]:
  requests.append({'type':'object','required':['operation','arguments'],'additionalProperties':False,'properties':{'operation':{'const':op},'arguments':{'type':'object','required':[key],'additionalProperties':False,'properties':{key:{'type':'string'}}}}})
 return {'$schema':'https://json-schema.org/draft/2020-12/schema','title':WIRE,'type':'object','additionalProperties':False,
  'required':['wire_version','operation','value'],'properties':{'wire_version':{'const':WIRE},'operation':{'enum':['occurrence','evidence','gap','factory','form']},'value':ref},
  '$defs':{'value':{'oneOf':variants},'request':{'oneOf':requests}}}
def main():
 c=CatalogV2(OUT);partial='sb142-e10ee46a11d2e91f2cb5cc83';plain='sb142-d78de114943f286bc6874064'
 first_ref=c.occurrence_view(partial)['source_effect']['ordered_evidence_refs'][0]
 operations=[('occurrence',{'occurrence_id':partial}),('occurrence',{'occurrence_id':plain}),('evidence',{'evidence_ref':first_ref}),('gap',{'occurrence_id':partial}),('factory',{'registry_id':c.factory_id('inbounds','anytls')}),('form',{'occurrence_id':partial})]
 rows=[]
 for operation,arguments in operations:
  wire=c.query_wire(operation,arguments);validate(wire['value']);encoded=json.dumps(wire,ensure_ascii=False,separators=(',',':'))
  assert typed_equal(json.loads(encoded),wire),'full tagged JSON round trip'
  rows.append({'request':{'operation':operation,'arguments':arguments},'response':wire,'response_bytes_UTF8':len(encoded.encode())})
 fixture={'state':'explicit_value','value':{'kind':'object','members':[{'key':'未知欄位','value':{'kind':'number','lexeme':'-0'}},{'key':'未知欄位','value':{'kind':'number','lexeme':'9007199254740993'}},{'key':'指數','value':{'kind':'number','lexeme':'1e+99'}}]},'exact_source_numbers':[ExactNumber('-0'),ExactNumber('9007199254740993'),ExactNumber('1e+99')]}
 wire=tagged(fixture);validate(wire);encoded=json.dumps(wire,ensure_ascii=False);assert typed_equal(json.loads(encoded),wire)
 previous=sha((EVIDENCE/'query-examples.json').read_bytes()) if (EVIDENCE/'query-examples.json').exists() else None
 save(EVIDENCE/'wire-contract.json',schema());save(EVIDENCE/'query-examples.json',{'format_version':VERSION,'wire_version':WIRE,'examples':rows,'unknown_ordered_duplicate_and_exact_number_fixture':wire})
 if previous:assert sha((EVIDENCE/'query-examples.json').read_bytes())==previous,'normal fixed query response bytes changed'
 checks={'result':'passed','real_query_examples':len(rows),'operations':['occurrence','evidence','gap','factory','form'],'all_tag_keys_and_types_validated':True,'all_full_JSON_wire_roundtrips_exact':True,
  'unknown_duplicate_members_order_preserved':True,'number_lexemes':['-0','9007199254740993','1e+99'],'binary_float_conversion':False,
  'wire_contract_sha256':sha((EVIDENCE/'wire-contract.json').read_bytes()),'examples_sha256':sha((EVIDENCE/'query-examples.json').read_bytes()),
  'normal_query_response_bytes_unchanged':bool(previous),'request_exact_operation_object_keys_identifier_types':'verified by final verifier negative cases',
  'Swift_Codable_example':'documentation only; not compiled','SwiftUI_runtime_GUI':'unverified'}
 save(EVIDENCE/'wire-validation.json',checks);print('6 real query examples, tagged types, exact number/ordered unknown fixture and full JSON round trips passed')
if __name__=='__main__':main()
