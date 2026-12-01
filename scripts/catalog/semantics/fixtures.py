"""Declared G03 cases. Expectations are fixed before candidate invocation."""
import json
from common import source

CODEC = [source('common/json/internal/contextjson/decode.go',44,'sing'),
         source('common/json/internal/contextjson/comment.go',118,'sing'),
         source('option/options.go',39),source('cmd/sing-box/cmd_format.go',34)]
MERGE = [source('cmd/sing-box/cmd_run.go',72),source('cmd/sing-box/cmd_run.go',111),
         source('common/json/badjson/merge.go',81,'sing'),source('cmd/sing-box/cmd_merge.go',65)]

def j(obj):
    return json.dumps(obj,ensure_ascii=False,separators=(',',':')).encode()

def cases():
    rows=[]
    def fmt(name,raw,expect='explore',family='typed',why=None):
        if isinstance(raw,dict): raw=j(raw)
        elif isinstance(raw,str): raw=raw.encode()
        rows.append({'id':name,'operation':'format','inputs':[('input.json',raw)],
                     'expectation':expect,'family':family,'source':CODEC,
                     'why':why or 'Observed typed format result; not constructor or lossless behavior'})
    fmt('baseline',{},'accepted','presence')
    for name,raw,expect in [
        ('line-comment',b'// leading\n{"log":{"level":"info"}} // trailing\n','accepted'),
        ('block-comment',b'{/* leading */"log":{"level":/* value */"info"}}','accepted'),
        ('hash-comment',b'# leading\n{"log":{"level":"info"}}\n','accepted'),
        ('comment-only',b'// no document\n','rejected'),
        ('unterminated-block',b'{"log":{} /* no end','rejected'),
        ('comment-looking-string',b'{"log":{"output":"https://example.invalid/#/*plain*/"}}','accepted'),
        ('trailing-object-comma',b'{"log":{"level":"info",},}','rejected'),
        ('trailing-array-comma',b'{"outbounds":[{"type":"direct"},]}','rejected'),
        ('utf8-bom',b'\xef\xbb\xbf{"log":{"level":"info"}}','rejected'),
        ('utf16-le-bom',b'\xff\xfe'+ '{"log":{}}'.encode('utf-16-le'),'rejected'),
        ('crlf-tab',b'\t{\r\n"log": {"level":"info"}\r\n}\r\n','accepted'),
        ('second-document',b'{} {"log":{"level":"warn"}}','explore'),
        ('trailing-garbage',b'{} broken','explore'),
        ('root-null',b'null','explore'),
        ('root-array',b'[]','rejected')]:
        fmt(name,raw,expect,'syntax')
    for name,value in [
        ('unicode-ascii-escape',b'"\\u0041"'),('unicode-bmp',b'"\\u503c"'),
        ('unicode-pair',b'"\\ud83d\\ude00"'),('unicode-lone-high',b'"\\ud800"'),
        ('unicode-lone-low',b'"\\udc00"'),('unicode-wrong-pair',b'"\\ud800\\u0041"'),
        ('utf8-invalid-string',b'"a\xffb"'),('utf8-overlong-string',b'"\xc0\xaf"'),
        ('unicode-nfc', '"é"'.encode()),('unicode-nfd','"e\u0301"'.encode()),
        ('escape-slash',b'"a\\/b"'),('escape-invalid',b'"\\q"'),
        ('unescaped-control',b'"a\x01b"')]:
        fmt(name,b'{"log":{"output":'+value+b'}}','rejected' if name in {'escape-invalid','unescaped-control'} else 'accepted','unicode')
    for name,raw in [
        ('duplicate-scalar','{"log":{"level":"info","level":"warn"}}'),
        ('duplicate-escaped-alias',r'{"log":{"level":"info","\u006cevel":"warn"}}'),
        ('duplicate-case-fold','{"log":{"level":"info","LEVEL":"warn"}}'),
        ('duplicate-object','{"log":{"timestamp":true},"log":{"disabled":true}}'),
        ('duplicate-array','{"outbounds":[{"type":"direct","tag":"a"}],"outbounds":[{"type":"direct","tag":"b"}]}'),
        ('duplicate-scalar-null','{"log":{"level":"info","level":null}}'),
        ('duplicate-pointer-null','{"log":{"level":"info"},"log":null}'),
        ('map-unicode-distinct','{"http_clients":[{"tag":"h","version":1,"headers":{"é":"nfc","e\\u0301":"nfd"}}]}'),
        ('map-case-distinct','{"http_clients":[{"tag":"h","version":1,"headers":{"name":"lower","Name":"upper"}}]}'),
        ('map-escaped-alias','{"http_clients":[{"tag":"h","version":1,"headers":{"name":"first","\\u006eame":"last"}}]}')]:
        fmt(name,raw,'accepted','duplicates')
    for token in ['0','-0','1','1.0','1e0','1E+0','65535','65536','-1','9007199254740993','1e309','01','+1','NaN','1.','0x10']:
        name='number-port-'+token.replace('+','plus').replace('-','minus').replace('.','dot')
        expect='accepted' if token in {'0','1','65535'} else 'rejected'
        fmt(name,'{"ntp":{"server_port":'+token+'}}',expect,'number', 'JSON token and uint16 typed field are separate restrictions; source option/outbound.go ServerOptions')
    for name,raw in [
        ('omitted-log',{}),('null-log',{'log':None}),('empty-log',{'log':{}}),
        ('zero-bool',{'log':{'timestamp':False}}),('null-bool',{'log':{'timestamp':None}}),
        ('empty-string',{'log':{'output':''}}),('null-string',{'log':{'output':None}}),
        ('empty-outbounds',{'outbounds':[]}),('null-outbounds',{'outbounds':None}),
        ('empty-headers',{'http_clients':[{'tag':'h','version':1,'headers':{}}]}),
        ('listable-scalar',{'route':{'rules':[{'domain':'example.invalid','action':'reject'}]}}),
        ('listable-array',{'route':{'rules':[{'domain':['example.invalid'],'action':'reject'}]}}),
        ('enum-not-validated-in-format',{'log':{'level':'invalid-nonsecret-enum'}}),
        ('deprecated-no-op-true',{'dns':{'independent_cache':True}}),
        ('deprecated-no-op-false',{'dns':{'independent_cache':False}}),
        ('duration-string',{'ntp':{'interval':'1s'}})]:
        fmt(name,raw,'accepted','presence')
    fmt('wrong-bool',{'log':{'timestamp':'false'}},'rejected','typed')
    fmt('wrong-duration',{'ntp':{'interval':1}},'explore','typed')
    fmt('unknown-field',{'log':{'mystery':True}},'rejected','typed')
    fmt('same-outbound-tag',{'outbounds':[{'type':'direct','tag':'same'},{'type':'direct','tag':'same'}]},'rejected','tags')
    fmt('http-client-missing-tag',{'http_clients':[{'version':1}]},'rejected','tags')
    fmt('http-invalid-version',{'http_clients':[{'tag':'h','version':4}]},'rejected','typed')
    fmt('stdin-relative-public-asset',{'inbounds':[{'type':'trojan','tls':{'certificate_path':'assets/public-fixture.txt'}}]},'accepted','assets')

    def merge(name,inputs,expect='accepted',why=None,cli_order=None):
        rows.append({'id':name,'operation':'merge','inputs':[(p,j(o) if isinstance(o,dict) else o) for p,o in inputs],
                     'expectation':expect,'family':'merge','source':MERGE,'cli_order':cli_order,
                     'why':why or 'Path sort, destination-first scalar and object/array branch from fixed source; no tag-aware overlay'})
    merge('merge-scalar-first-path',[('10-first.json',{'log':{'level':'info'}}),('20-last.json',{'log':{'level':'warn'}})])
    merge('merge-reversed-cli-order',[('10-first.json',{'log':{'level':'info'}}),('20-last.json',{'log':{'level':'warn'}})],cli_order=['20-last.json','10-first.json'])
    merge('merge-scalar-swapped-names',[('20-first.json',{'log':{'level':'info'}}),('10-last.json',{'log':{'level':'warn'}})])
    merge('merge-object-complement',[('10-a.json',{'log':{'level':'info'}}),('20-b.json',{'log':{'timestamp':True}})])
    merge('merge-explicit-false-preserved',[('10-a.json',{'log':{'timestamp':False}}),('20-b.json',{'log':{'timestamp':True}})])
    merge('merge-array-append',[('10-a.json',{'outbounds':[{'type':'direct','tag':'a'}]}),('20-b.json',{'outbounds':[{'type':'direct','tag':'b'}]})])
    merge('merge-identical-tag',[('10-a.json',{'outbounds':[{'type':'direct','tag':'same'}]}),('20-b.json',{'outbounds':[{'type':'direct','tag':'same'}]})],'rejected')
    merge('merge-untagged-implicit-index',[('10-a.json',{'outbounds':[{'type':'direct'}]}),('20-b.json',{'outbounds':[{'type':'direct'}]})])
    merge('merge-empty-array',[('10-a.json',{'outbounds':[]}),('20-b.json',{'outbounds':[{'type':'direct','tag':'b'}]})])
    merge('merge-null-array',[('10-a.json',{'outbounds':None}),('20-b.json',{'outbounds':[{'type':'direct','tag':'b'}]})])
    merge('merge-null-object',[('10-a.json',{'log':None}),('20-b.json',{'log':{'level':'info'}})])
    merge('merge-object-null-later',[('10-a.json',{'log':{'level':'info'}}),('20-b.json',{'log':None})],'explore')
    merge('merge-domain-scalar-array',[('10-a.json',{'route':{'rules':[{'domain':'first.invalid','action':'reject'}]}}),('20-b.json',{'route':{'rules':[{'domain':['last.invalid'],'action':'reject'}]}})])
    merge('merge-listable-object-field',[('10-a.json',{'http_clients':[{'tag':'a','version':1,'headers':{'x-test':'a'}}]}),('20-b.json',{'http_clients':[{'tag':'b','version':1,'headers':{'x-test':['b']}}]})])
    merge('merge-comments',[('10-a.json',b'// first\n{"log":{"level":"info"}}'),('20-b.json',b'{"log":{"timestamp":true /* second */}}')])
    merge('merge-single-comments',[('10-a.json',b'// single\n{"log":{"level":"info"}}')])
    merge('merge-number-token',[('10-a.json',b'{"ntp":{"server_port":1}}'),('20-b.json',b'{"ntp":{"server_port":2}}')])
    merge('merge-same-file-twice',[('10-a.json',{'outbounds':[{'type':'direct','tag':'a'}]})],'rejected',cli_order=['10-a.json','10-a.json'])
    merge('merge-relative-public-asset',[('10-a.json',{'inbounds':[{'type':'trojan','tag':'i','tls':{'certificate_path':'assets/public-fixture.txt'}}]}),('20-b.json',{})])
    return rows
