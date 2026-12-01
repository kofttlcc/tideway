#!/usr/bin/env python3
"""Non-network parser/format probes for fields intentionally omitted from build schema.

Uses only synthetic, non-key values through stdin. No write flag, check, or run.
Format acceptance proves parser/serializer behavior, never runtime support.
"""
import datetime
import json
import subprocess
from acquire import ROOT,CANDIDATE,EVIDENCE,save,encode

def main():
    cases=[]
    def add(symbol, key, value, container, expected='unknown'):
        if container=='dns': obj={'dns':{key:value}}
        elif container=='cache':obj={'experimental':{'cache_file':{key:value}}}
        elif container=='clash':obj={'experimental':{'clash_api':{key:value}}}
        elif container=='route':obj={'route':{key:value}}
        elif container=='route-rule':obj={'route':{'rules':[{key:value,'action':'reject'}]}}
        elif container=='dns-rule':obj={'dns':{'rules':[{key:value,'action':'route','server':'test-dns'}]}}
        elif container=='remote-rule-set':obj={'route':{'rule_set':[{'type':'remote','tag':'test-rules','url':'https://example.invalid/rules.json','format':'source',key:value}]}}
        elif container=='tls':obj={'inbounds':[{'type':'trojan','tls':{key:value}}]}
        elif container=='ech-in':obj={'inbounds':[{'type':'trojan','tls':{'ech':{key:value}}}]}
        elif container=='ech-out':obj={'outbounds':[{'type':'trojan','tls':{'ech':{key:value}}}]}
        elif container=='dial':obj={'outbounds':[{'type':'socks','server':'127.0.0.1','server_port':9,key:value}]}
        elif container=='direct':obj={'outbounds':[{'type':'direct',key:value}]}
        elif container=='hysteria-in':obj={'inbounds':[{'type':'hysteria',key:value}]}
        elif container=='hysteria-out':obj={'outbounds':[{'type':'hysteria',key:value}]}
        elif container=='mixed':obj={'inbounds':[{'type':'mixed',key:value}]}
        elif container=='tun':obj={'inbounds':[{'type':'tun',key:value}]}
        else:raise ValueError(container)
        cases.append({'symbol':symbol,'key':key,'value':value,'input':obj,'expected_parser':expected})
    add('DNSClientOptions.IndependentCache','independent_cache',True,'dns','accepted')
    add('CacheFileOptions.StoreRDRC','store_rdrc',True,'cache','accepted')
    add('RemoteRuleSet.DownloadDetour','download_detour','test-out','remote-rule-set','accepted')
    add('InboundTLSOptions.ACME','acme',{'domain':['example.invalid'],'email':'test@example.invalid'},'tls','accepted')
    add('AbstractDNSRouteActionOptions.Strategy','strategy','prefer_ipv4','dns-rule','accepted')
    add('RawDefaultDNSRule.RuleSetIPCIDRAcceptEmpty','rule_set_ip_cidr_accept_empty',True,'dns-rule','accepted')
    add('AbstractDialerOptions.DomainStrategy','domain_strategy','prefer_ipv4','dial','accepted')
    for owner,container in [('RawDefaultRule','route-rule'),('RawDefaultDNSRule','dns-rule')]:
        for name,key in [('Deprecated_RulesetIPCIDRMatchSource','rule_set_ipcidr_match_source'),('Geosite','geosite'),('GeoIP','geoip'),('SourceGeoIP','source_geoip')]:
            add(owner+'.'+name,key,True if name.startswith('Deprecated') else ['test-placeholder'],container)
    add('RawDefaultDNSRule.Outbound','outbound',['test-out'],'dns-rule')
    for name,key,value in [('CacheFile','cache_file','test-placeholder'),('CacheID','cache_id','test-id'),('StoreMode','store_mode',True),('StoreSelected','store_selected',True),('StoreFakeIP','store_fakeip',True)]:
        add('ClashAPIOptions.'+name,key,value,'clash')
    for owner,container,fields in [('HysteriaInboundOptions','hysteria-in',[('ReceiveWindowConn','recv_window_conn',1024),('ReceiveWindowClient','recv_window_client',1024),('MaxConnClient','max_conn_client',1),('DisableMTUDiscovery','disable_mtu_discovery',True)]),('HysteriaOutboundOptions','hysteria-out',[('ReceiveWindowConn','recv_window_conn',1024),('ReceiveWindow','recv_window',1024),('DisableMTUDiscovery','disable_mtu_discovery',True)])]:
        for n,k,v in fields:add(owner+'.'+n,k,v,container)
    for n,k,v in [('SniffEnabled','sniff',True),('SniffOverrideDestination','sniff_override_destination',True),('SniffTimeout','sniff_timeout','1s'),('DomainStrategy','domain_strategy','prefer_ipv4'),('UDPDisableDomainUnmapping','udp_disable_domain_unmapping',True)]:
        add('InboundOptions.'+n,k,v,'mixed','rejected')
    for n,k,v in [('OverrideAddress','override_address','127.0.0.1'),('OverridePort','override_port',9),('ProxyProtocol','proxy_protocol',1)]:add('_DirectOutboundOptions.'+n,k,v,'direct')
    for n,k in [('ProxyProtocol','proxy_protocol'),('ProxyProtocolAcceptNoHeader','proxy_protocol_accept_no_header')]:add('ListenOptions.'+n,k,True,'mixed')
    for n,k,v in [('GSO','gso',True),('Inet4Address','inet4_address',['172.19.0.1/30']),('Inet6Address','inet6_address',['fd00::1/126']),('Inet4RouteAddress','inet4_route_address',['127.0.0.0/8']),('Inet6RouteAddress','inet6_route_address',['::1/128']),('Inet4RouteExcludeAddress','inet4_route_exclude_address',['127.0.0.0/8']),('Inet6RouteExcludeAddress','inet6_route_exclude_address',['::1/128']),('EndpointIndependentNat','endpoint_independent_nat',True)]:add('TunInboundOptions.'+n,k,v,'tun')
    for owner,container in [('InboundECHOptions','ech-in'),('OutboundECHOptions','ech-out')]:
        for n,k in [('PQSignatureSchemesEnabled','pq_signature_schemes_enabled'),('DynamicRecordSizingDisabled','dynamic_record_sizing_disabled')]:add(owner+'.'+n,k,True,container)
    for name,key in [('GeoIP','geoip'),('Geosite','geosite')]:add('RouteOptions.'+name,key,{},'route')
    results=[]
    for case in cases:
        command=[str(CANDIDATE/'binary/sing-box'),'format','-c','stdin','--disable-color']
        p=subprocess.run(command,input=json.dumps(case['input']).encode(),capture_output=True,timeout=10)
        accepted=p.returncode==0
        result={**case,'argv':command,'returncode':p.returncode,'parser_accepted':accepted,
                'stdout':p.stdout.decode('utf-8','replace'),'stderr':p.stderr.decode('utf-8','replace'),
                'runtime':'unverified','core_check':'unverified'}
        if case['expected_parser']!='unknown':result['matches_expectation']=accepted==(case['expected_parser']=='accepted')
        results.append(result)
    now=datetime.datetime.now(datetime.timezone.utc).astimezone(datetime.timezone(datetime.timedelta(hours=8)))
    path=EVIDENCE/('compatibility-format-'+now.strftime('%Y%m%dT%H%M%S%f')+'.json')
    save(path,encode({'as_of':now.isoformat(),'cases':results,'fixture_values':'synthetic non-key values only','executed_run':False,'executed_check':False,'executed_generate':False}))
    print(json.dumps({'receipt':str(path.relative_to(ROOT)),'cases':len(results),'accepted':sum(r['parser_accepted'] for r in results),'rejected':sum(not r['parser_accepted'] for r in results),'unexpected':[r['symbol'] for r in results if r.get('matches_expectation') is False]},ensure_ascii=False))

if __name__=='__main__':main()
