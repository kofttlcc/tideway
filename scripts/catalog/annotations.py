"""Fixed-version semantic annotations; declarations are evidence, runtime is separate.

These are explicit source-backed exceptions to schema generation, not a shortened
product model. New omission symbols fail closed until classified here.
"""
import re

DEFINITION_TYPES={'DNS':'DNSOptions','DNSServer':'DNSServerOptions','DomainResolver':'DomainResolveOptions',
 'CertificateProviderReference':'CertificateProviderOptions','HTTPClientReference':'HTTPClientOptions',
 'V2RayTransport':'V2RayTransportOptions','ACMEProviderDNS01Challenge':'ACMEProviderDNS01ChallengeOptions'}
PAYLOADS={
 'RuleAction':('action',{'route':'RouteActionOptions','route-options':'RouteOptionsActionOptions',
  'direct':'DirectActionOptions','bypass':'RouteActionOptions','reject':'RejectActionOptions',
  'sniff':'RouteActionSniff','resolve':'RouteActionResolve','hijack-dns':None}),
 'DNSRuleAction':('action',{'route':'DNSRouteActionOptions','evaluate':'DNSEvaluateActionOptions',
  'route-options':'DNSRouteOptionsActionOptions','reject':'RejectActionOptions',
  'predefined':'DNSRouteActionPredefined','respond':None}),
 'RuleSet':('type',{'inline':'PlainRuleSet','':'PlainRuleSet','local':'LocalRuleSet','remote':'RemoteRuleSet'}),
 'NetworkNamespace':('type',{'default':'DefaultNetworkNamespaceOptions','':'DefaultNetworkNamespaceOptions','unshare':'UnshareNetworkNamespaceOptions'}),
 'V2RayTransport':('type',{'http':'V2RayHTTPOptions','ws':'V2RayWebsocketOptions','quic':'V2RayQUICOptions',
  'grpc':'V2RayGRPCOptions','httpupgrade':'V2RayHTTPUpgradeOptions'}),
 'ACMEProviderDNS01Challenge':('provider',{'alidns':'ACMEDNS01AliDNSOptions','cloudflare':'ACMEDNS01CloudflareOptions','acmedns':'ACMEDNS01ACMEDNSOptions'}),
 'ACMEDNS01ChallengeOptions':('provider',{'alidns':'ACMEDNS01AliDNSOptions','cloudflare':'ACMEDNS01CloudflareOptions','acmedns':'ACMEDNS01ACMEDNSOptions'})}
PAYLOADS.update({
 'Hysteria2Obfs':('type',{'salamander':None,'gecko':'Hysteria2ObfsGecko'}),
 'Hysteria2Masquerade':('type',{'file':'Hysteria2MasqueradeFile','proxy':'Hysteria2MasqueradeProxy','string':'Hysteria2MasqueradeString'}),
 'SnellInboundOptions':('version',{5:'SnellObfsServerOptions',6:'SnellV6Options'}),
 'SnellOutboundOptions':('version',{4:'SnellObfsClientOptions',6:'SnellV6Options'}),
 'USBIPServerServiceOptions':('provider',{'default':'USBIPDefaultProviderOptions','':'USBIPDefaultProviderOptions','dynamic':'USBIPDynamicProviderOptions'})})

def context_types(node,pointer,path,definition,inherited,labels,reg_by_pair,types):
    """Match declaration types to the actual schema object, preserving union context."""
    names=set(inherited)
    if definition:
        mapped=DEFINITION_TYPES.get(definition,definition)
        if mapped in types:names.add(mapped)
    for cat,prefix,wrapper in [('inbounds','/inbounds/*','Inbound'),('outbounds','/outbounds/*','Outbound'),
      ('endpoints','/endpoints/*','Endpoint'),('services','/services/*','Service'),
      ('certificate_providers','/certificate_providers/*','CertificateProvider'),('dns.servers','/dns/servers/*','DNSServerOptions')]:
        if path==prefix:
            reg=reg_by_pair.get((cat,labels.get(prefix,{}).get('type')))
            if reg:names|=set(reg['option_types'])|{wrapper}
    props=node.get('properties',{}) if isinstance(node,dict) else {}
    local={k:v.get('const') for k,v in props.items() if isinstance(v,dict) and 'const' in v}
    for union,(key,values) in PAYLOADS.items():
        if definition==union or union in names:
            selected=local.get(key)
            if selected in values and values[selected]:names.add(values[selected])
            elif key in props and 'enum' in props[key]:
                names|={values[v] for v in props[key]['enum'] if values.get(v)}
    if definition in ('Rule','NestedRule','DNSRule','NestedDNSRule','HeadlessRule'):
        dns='DNS' in definition
        if definition=='HeadlessRule' and props:
            names.add('LogicalHeadlessRule' if 'rules' in props else 'DefaultHeadlessRule')
        elif 'mode' in props and 'rules' in props:names.add('RawLogicalDNSRule' if dns else 'RawLogicalRule')
        elif 'inbound' in props:names.add('RawDefaultDNSRule' if dns else 'RawDefaultRule')
    if definition=='CertificateProviderReference' and local.get('type'):
        provider=reg_by_pair.get(('certificate_providers',local['type']))
        if provider:names|=set(provider['option_types'])|{'_CertificateProviderInline'}
    if any(n in names for n in ('HTTPClientOptions','HTTPClient','DERPVerifyClientURLOptions')):
        # Custom flattening of json:"-" HTTP2/QUIC payloads is explicit upstream.
        if 'keep_alive_period' in props:names.add('QUICOptions')
    return sorted(n for n in names if n in types)

def child_types(field,types):
    # Nested local option identifiers are extracted from pointer/container syntax.
    return sorted({n for n in re.findall(r'(?<![\w.])[A-Za-z_]\w*',field['type']) if n in types})

def omission_disposition(symbol,field,commit):
    base='https://github.com/SagerNet/sing-box/blob/'+commit+'/'
    def result(status,valid,evidence,replacement=None,conflict=False,effect='source-declared; runtime unverified'):
        return {'disposition':status,'U':valid,'semantic_effect':effect,
          'evidence':[{'url':base+p+'#L'+str(line),'path':p,'line':line} for p,line in evidence],
          'replacement':replacement,'source_document_conflict':conflict,'runtime':'unverified'}
    owner=field['owner'];key=field['json_key']
    future={
      'RemoteRuleSet.DownloadDetour':('http_client',[('docs/deprecated.md',9),('route/rule/rule_set_remote.go',305)]),
      'InboundTLSOptions.ACME':('certificate_provider',[('docs/deprecated.md',23),('common/tls/std_server.go',333)]),
      'AbstractDNSRouteActionOptions.Strategy':('DNS response/action migration',[('docs/deprecated.md',31),('route/rule/rule_action_dns.go',1)]),
      'RawDefaultDNSRule.RuleSetIPCIDRAcceptEmpty':('match_response/address filter migration',[('docs/deprecated.md',37),('route/rule/rule_dns.go',380)]),
      'DNSClientOptions.IndependentCache':('cache always keyed by transport',[('docs/deprecated.md',45),('dns/router.go',67)]),
      'CacheFileOptions.StoreRDRC':('response matching / cache migration',[('docs/deprecated.md',53),('experimental/cachefile/cache.go',94)])}
    if symbol in future:
        replace,ev=future[symbol]
        return result('valid_deprecated_until_1.16',True,ev,replace,
                      conflict=symbol=='RawDefaultDNSRule.RuleSetIPCIDRAcceptEmpty',
                      effect='accepted no-op; always transport-keyed cache' if key=='independent_cache' else 'conditional source use; runtime unverified')
    if symbol=='AbstractDialerOptions.DomainStrategy':
        return result('valid_deprecated_doc_removal_conflict',True,
          [('option/outbound.go',111),('common/dialer/dialer.go',68),('common/dialer/dialer.go',87),('protocol/direct/outbound.go',72),('docs/configuration/shared/dial.md',264)],
          'domain_resolver.strategy',True)
    if symbol=='RawDefaultDNSRule.Outbound':
        return result('valid_deprecated',True,[('docs/deprecated.md',75),('route/rule/rule_dns.go',315),('route/rule/rule_item_outbound.go',20)],'domain_resolver')
    if 'Deprecated_RulesetIPCIDRMatchSource' in symbol:
        # Constructors explicitly reject the old spelling when a rule_set is used.
        path='route/rule/rule_dns.go' if 'DNSRule' in symbol else 'route/rule/rule_default.go'
        return result('removed_constructor_rejects_when_rule_set_used',False,[('docs/deprecated.md',145),(path,389 if 'DNSRule' in symbol else 288)],
                      'rule_set_ip_cidr_match_source')
    if owner in ('InboundOptions','_DirectOutboundOptions') and key in ('sniff','sniff_override_destination','sniff_timeout','domain_strategy','udp_disable_domain_unmapping','override_address','override_port'):
        return result('removed_parser_rejected',False,[('docs/deprecated.md',106 if owner=='InboundOptions' else 114)],'route rules/actions')
    if owner.startswith('ClashAPIOptions'):
        return result('removed_constructor_rejects_nonzero',False,[('docs/deprecated.md',153),('experimental/clashapi/server.go',98)],'experimental.cache_file')
    if 'ECHOptions' in owner:
        return result('removed_accepted_legacy_no_effect',False,[('docs/deprecated.md',81)],None,effect='no longer works according to fixed documentation')
    if owner.startswith('Hysteria'):
        return result('legacy_accepted_not_consumed_by_constructor',False,
          [(field['path'],field['line']),('protocol/hysteria/inbound.go' if 'Inbound' in owner else 'protocol/hysteria/outbound.go',1)],'QUIC fields',effect='legacy symbols only; constructor uses replacement QUIC fields')
    if key in ('geoip','source_geoip','geosite'):
        path='route/rule/rule_dns.go' if 'DNSRule' in owner else 'route/rule/rule_default.go'
        ev=[('docs/deprecated.md',158 if 'geoip' in key else 169)]
        if owner!='RouteOptions':ev.append((path,188 if 'DNSRule' in owner else 124))
        return result('removed_legacy',False,ev,'rule_set')
    if key.startswith(('inet4_','inet6_')) and owner=='TunInboundOptions':
        return result('removed_legacy',False,[('docs/deprecated.md',134)],key.replace('inet4_','').replace('inet6_',''))
    if owner=='TunInboundOptions' and key in ('gso','endpoint_independent_nat'):
        return result('removed_accepted_legacy_no_effect',False,
          [('docs/deprecated.md',126)] if key=='gso' else [(field['path'],field['line'])],None,effect='removed / no effect')
    if key in ('proxy_protocol','proxy_protocol_accept_no_header'):
        return result('removed_legacy',False,[('docs/deprecated.md',183)],None)
    return result('unknown_requires_classification',None,[(field['path'],field['line'])])

def gui_shape(constraints,field=None):
    return {'status':'unimplemented','entry':'native configuration / structured form',
       'search_keys':[field['json_key'],field['symbol']] if field else [],
       'control':'enum' if 'enum' in constraints or 'const' in constraints else constraints.get('type','composition'),
       'operations':['set','clear_to_omitted','reset_explicit_value'],
       'presence_states':['omitted','explicit_value','null_when_allowed'],
       'array_order':'preserve source order; semantic order is field-specific',
       'round_trip_fixture':'unverified','runtime_fixture':'unverified'}
