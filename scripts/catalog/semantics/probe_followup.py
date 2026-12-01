"""Additional witnesses; preserve first run's seven failed expectations."""
from fixtures import j, CODEC, MERGE
from common import source
from probe_g03 import run

def cases():
    rows=[]
    def fmt(name,raw,expect='accepted',why='Additional source-driven witness'):
        if isinstance(raw,dict): raw=j(raw)
        elif isinstance(raw,str): raw=raw.encode()
        rows.append({'id':name,'operation':'format','inputs':[('input.json',raw)],'expectation':expect,
            'family':'followup','source':CODEC+[source('option/http.go',116),source('common/json/badjson/merge_objects.go',20,'sing')],'why':why})
    fmt('http1-minimal-nil-variant',{'http_clients':[{'tag':'h','version':1}]},'rejected','Fixed source returns nil HTTP/1 variant to MarshallObjects; format marshal failure, not syntax/header rejection')
    fmt('http2-unicode-map','{"http_clients":[{"tag":"h","version":2,"headers":{"é":"nfc","e\\u0301":"nfd"}}]}')
    fmt('http2-case-map','{"http_clients":[{"tag":"h","version":2,"headers":{"name":"lower","Name":"upper"}}]}')
    fmt('http2-escaped-map','{"http_clients":[{"tag":"h","version":2,"headers":{"name":"first","\\u006eame":"last"}}]}')
    fmt('http2-empty-map',{'http_clients':[{'tag':'h','version':2,'headers':{}}]})
    fmt('http2-scalar-header',{'http_clients':[{'tag':'h','version':2,'headers':{'x-test':'one'}}]})
    fmt('http2-list-header',{'http_clients':[{'tag':'h','version':2,'headers':{'x-test':['one','two']}}]})
    for token in ['9007199254740991','9007199254740992','9007199254740993','9223372036854775807','1.0','1e0','-0']:
        fmt('int64-'+token.replace('-','minus').replace('.','dot'),'{"http_clients":[{"tag":"h","version":2,"max_concurrent_streams":'+token+'}]}','explore','Typed int64 on darwin/arm64 then badjson token/Omitempty normalization; check exact output separately')
    fmt('trailing-comment-object',b'{"log":{"level":"info", /* before close */},}','accepted','Scanner post-comma transitions permit empty closer; comments orthogonal')
    fmt('trailing-comment-array',b'{"outbounds":[{"type":"direct"}, /* close */]}','accepted')
    fmt('bare-object-comma',b'{,}','rejected')
    fmt('bare-array-comma',b'{"outbounds":[,]}','rejected')
    fmt('double-comma',b'{"log":{"level":"info",,}}','rejected')
    fmt('map-null-value',{'http_clients':[{'tag':'h','version':2,'headers':{'x-test':None}}]},'explore')
    fmt('typed-whole-header-null',{'http_clients':[{'tag':'h','version':2,'headers':None}]})
    fmt('duplicate-map-object','{"http_clients":[{"tag":"h","version":2,"headers":{"x-test":"one"},"headers":{"x-other":"two"}}]}')
    fmt('unicode-valued-key','{"http_clients":[{"tag":"h","version":2,"headers":{"値":"one","😀":"two"}}]}')
    fmt('duplicate-exact-unicode-map','{"http_clients":[{"tag":"h","version":2,"headers":{"é":"one","\\u00e9":"two"}}]}')
    def merge(name,inputs,expect='accepted'):
        rows.append({'id':name,'operation':'merge','inputs':[(p,j(o)) for p,o in inputs],'expectation':expect,
            'family':'followup-merge','source':MERGE,'cli_order':None,'why':'New witness with safe HTTP/2 branch or explicit cwd-relative public text'})
    merge('merge-http2-headers',[('10-a.json',{'http_clients':[{'tag':'a','version':2,'headers':{'x-test':'a'}}]}),('20-b.json',{'http_clients':[{'tag':'b','version':2,'headers':{'x-test':['b']}}]})])
    merge('merge-config-subdir-public-asset',[('nested/10-a.json',{'inbounds':[{'type':'trojan','tag':'i','tls':{'certificate_path':'assets/public-fixture.txt'}}]})])
    return rows

if __name__=='__main__':
    run(cases(),stem='g03-followup',scope='g03-followup-cases')
