"""Reviewed field-family conditions. Values express source applicability only.

No runtime claims and no promotion solely from schema or a parent path name.
Every generic promotion additionally requires a typed non-codec consumer.
"""
from common import source

PURE_PREFIXES=('AnyTLS','Trojan','VLESS','VMess','Shadowsocks','ShadowTLS','Snell',
 'Hysteria','TUIC','SOCKS','Socks','HTTPMixed','HTTPOutbound','DirectInbound','Selector',
 'URLTest','V2RayHTTP','V2RayWebsocket','V2RayGRPC','OutboundMultiplex','InboundMultiplex',
 'ACME','InboundACME','AbstractACMEProviderDNS01Challenge','CloudflareOriginCA','Cloudflared','DERP','CacheFile','CCM','OCM','SSH','Naive',
 'OpenVPN','OpenConnect','WireGuard','Tailscale')
PURE_OWNERS={'ServerOptions','DNSClientOptions','RawDNSOptions','_DomainResolveOptions',
 'DNSRouteActionOptions','AbstractDNSRouteActionOptions','DNSRouteActionPredefined','DNSEvaluateActionOptions',
 'RouteActionResolve','RouteActionSniff','RawDefaultRule','RawDefaultDNSRule','RawLogicalRule','RawLogicalDNSRule','LogicalHeadlessRule','DefaultHeadlessRule',
 'LocalRuleSet','RemoteRuleSet','_RuleSet','_Rule','_DNSRule','_RuleAction','_DNSRuleAction','_RejectActionOptions',
 'LogOptions','NTPOptions','APIServiceOptions','_APIDashboardOptions','ClashAPIOptions',
 'SSMAPIServiceOptions','HostsDNSServerOptions','FakeIPDNSServerOptions','MDNSDNSServerOptions',
 'DNSServerAddressOptions','_OptimisticDNSOptions','_CertificateOptions'}

def result(id,classification,M,conditions,evidence,effect='conditional source use; runtime unverified'):
    return {'policy_id':id,'classification':classification,'M_source':M,'conditions':conditions,
            'evidence':evidence,'execution_effect':effect,'runtime':'unverified'}

def explicit(field,row):
    owner=field.get('owner','');key=field.get('json_key','');path=row['json_pointer_pattern']
    if key=='uuid' and owner in {'VMessUser','VLESSUser','TUICUser'}:
        protocol='vmess' if owner=='VMessUser' else 'vless' if owner=='VLESSUser' else 'tuic'
        return result('P-auth-uuid','macos_authentication_source',True,[{'layer':'authentication','condition':'selected protocol user UUID is passed to the authentication service; syntax/required/password/flow checks remain field-specific'},
            {'layer':'build','condition':'selected protocol registration and its feature predicates must hold'}],
            [source('protocol/'+protocol+'/inbound.go',74 if protocol=='vmess' else 65 if protocol=='vless' else 98)])
    if owner=='_Options' and key=='$schema':
        return result('P-metadata','document_metadata',True,[],[source('option/options.go',17)],'document schema hint; no network fetch by format')
    if owner=='_Options' and key in {'log','dns','ntp','certificate','certificate_providers','http_clients','endpoints','inbounds','outbounds','route','services','experimental'}:
        return result('P-config-container','macos_configuration_container',True,[{'layer':'container','condition':'native root container with at least one Darwin source path; child registry/build/OS/effect classifications are not inherited from this container'},
            {'layer':'validation','condition':'references/tags/constructor conditions and resources are checked separately; null/empty states remain document states'}],
            [source('option/options.go',14),source('box.go',114)],'configuration container; element execution constraints remain separate')
    if owner=='DNSClientOptions' and key=='independent_cache':
        return result('P-independent-cache','accepted_deprecated_noop',True,[{'layer':'lifecycle','condition':'deprecated until 1.16; accepted option, no independent toggle effect'}],
            [source('docs/deprecated.md',45),source('dns/router.go',67)],'source-declared no-op; cache always keyed by transport; not runtime-tested')
    if owner in {'AbstractDialerOptions','ListenOptions','TunInboundOptions'} and key in {'netns','routing_mark','bind_address_no_port'}:
        return result('P-linux-socket','other_os_only',False,[{'layer':'OS','condition':'linux'}],
            [source('common/dialer/default.go',85),source('common/dialer/default.go',149),source('common/netns/manager_stub.go',15)])
    if owner=='AbstractDialerOptions':
        if key in {'network_strategy','network_type','fallback_network_type'}:
            return result('P-network-adapter','macos_adapter_required',True,[{'layer':'adapter','condition':'UsePlatformNetworkInterfaces + auto_detect_interface; graph client implementation required'},
                {'layer':'interaction','condition':'conflicts with bind addresses/interface and TCP fast open as validated by NewDefault'}],
                [source('common/dialer/default.go',93),source('common/dialer/default.go',105),source('docs/configuration/shared/dial.md',201),source('experimental/libbox/platform.go',5)])
        if key in {'protect_path','tcp_multi_path','tcp_fast_open'}:
            return result('P-socket-dependency','dependency_platform_effect_unverified',None,[{'layer':'dependency','condition':'Darwin effect of sing control/TFO or Go SetMultipath requires dependency/kernel evidence'}],
                [source('common/dialer/default.go',145),source('common/dialer/default.go',223)])
        if key in {'bind_interface','inet4_bind_address','inet6_bind_address','connect_timeout','reuse_addr','disable_tcp_keep_alive','tcp_keep_alive','tcp_keep_alive_interval','udp_fragment','domain_strategy','domain_resolver','fallback_delay'}:
            return result('P-dial-core','macos_source_conditional',True,[{'layer':'reference','condition':'selected resolver/outbound/interface exists; fallback_delay has effect only for selected domain/network strategy'},
                {'layer':'interaction','condition':'bind address/interface, network strategy and TCP fast open constraints remain distinct'}],
                [source('common/dialer/default.go',77),source('common/dialer/default.go',155),source('common/dialer/dialer.go',65),source('docs/configuration/shared/dial.md',260)])
    if owner=='DialerOptions' and key=='detour':
        return result('P-outbound-detour','macos_source_conditional',True,[{'layer':'reference','condition':'outbound reference exists and supports selected network; a cycle/disabled target is separate validation'}],
            [source('common/dialer/dialer.go',48)])
    if owner=='ListenOptions' and key in {'listen','listen_port','detour','bind_interface','reuse_addr','disable_tcp_keep_alive','tcp_keep_alive','tcp_keep_alive_interval','udp_fragment','udp_timeout'}:
        return result('P-listen-native','macos_source_conditional',True,[{'layer':'socket','condition':'native socket/listener privileges and availability; selected protocol network matters'},
            {'layer':'reference','condition':'inbound detour resolves as inbound, not outbound'}],
            [source('common/listener/listener.go',44),source('common/listener/listener_tcp.go',1),source('common/listener/listener_udp.go',1)])
    if owner in {'InboundTLSOptions','OutboundTLSOptions','InboundTLSOptionsContainer','OutboundTLSOptionsContainer','InboundECHOptions','OutboundECHOptions','OutboundUTLSOptions','InboundRealityOptions','OutboundRealityOptions'}:
        if key in {'kernel_tx','kernel_rx'}:
            return result('P-ktls-linux','other_os_only',False,[{'layer':'OS','condition':'linux kTLS'}],[source('common/tls/std_client.go',255)])
        conditions=[{'layer':'value','condition':'TLS enabled and selected engine/feature supports the field; certificate/key resources and references valid'},
            {'layer':'OS-build','condition':'go TLS default; apple client Darwin+CGO; windows client enum remains U but unavailable on Darwin'},
            {'layer':'build','condition':'utls requires with_utls; ECH requires supported Go version; ACME requires with_acme'}]
        if '/http_client/' in path or path.startswith('/http_clients/'):
            conditions.append({'layer':'engine','condition':'Apple HTTP rejects explicit tls.engine/alpn and unsupported system TLS options; use supported Go-engine path when needed'})
        return result('P-tls-engine','macos_engine_conditional',True,conditions,[source('common/tls/client.go',96),source('common/tls/server.go',42),
            source('common/httpclient/apple_transport_darwin.go',169),source('common/tls/system_client_engine.go',1)])
    if owner in {'_HTTPClientOptions','HTTP2Options','QUICOptions'}:
        return result('P-http-engine','macos_engine_conditional',True,[{'layer':'engine','condition':'go engine supports version 1/2; version 3 requires with_quic; Apple engine Darwin+CGO accepts version 2 only and rejects HTTP2/QUIC tuning and disable_version_fallback'},
            {'layer':'tool','condition':'HTTPClient version=1 has observed nil-variant format/merge serialization defect; keep source branch and source bytes'}],
            [source('common/httpclient/client.go',36),source('common/httpclient/client.go',86),source('common/httpclient/apple_transport_darwin.go',147),source('option/http.go',116)])
    if owner in {'RawDefaultRule','RawDefaultDNSRule','RouteOptions'}:
        if key.startswith('process_') or key=='find_process':
            return result('P-process-metadata','macos_process_source_conditional',True,[{'layer':'adapter','condition':'owner metadata from Darwin finder or platform FindConnectionOwner; physical attribution/permissions pending'},
                {'layer':'runtime','condition':'metadata absent means matcher false; candidate regression required'}],
                [source('route/rule/rule_item_process_name.go',33),source('common/process/searcher_darwin.go',1),source('experimental/libbox/platform.go',11)])
        if key in {'wifi_ssid','wifi_bssid','network_is_expensive','network_is_constrained','network_type'}:
            return result('P-environment','macos_adapter_required',True,[{'layer':'adapter','condition':'WiFi/interface metadata callback implementation; absence of current App binding is integration gap'}],
                [source('route/rule/rule_item_wifi_ssid.go',31),source('route/network.go',481),source('experimental/libbox/platform.go',18)])
        if key.startswith('neighbor_'):
            return result('P-neighbor','macos_adapter_required',True,[{'layer':'adapter','condition':'native Darwin or platform neighbor monitor and table; metadata dependencies retained'}],
                [source('route/neighbor_resolver_darwin.go',1),source('route/neighbor_resolver_platform.go',1),source('experimental/libbox/platform.go',22)])
        if owner=='RouteOptions' and key in {'auto_detect_interface','default_interface','default_network_strategy','default_network_type','default_fallback_network_type','default_fallback_delay'}:
            return result('P-default-network','macos_network_source_conditional',True,[{'layer':'adapter','condition':'interface control can use native Darwin control or platform callback; network strategy/type metadata needs official platform implementation'},
                {'layer':'reference','condition':'interface/default resolver/outbound lookup and conditional conflicts remain required'}],
                [source('route/network.go',298),source('route/network.go',379),source('common/dialer/default.go',105)])
    if owner=='TunInboundOptions':
        if key in {'include_android_user','include_package','exclude_package'}:
            return result('P-tun-android','other_os_only',False,[{'layer':'OS','condition':'android and auto_route'}],
                [source('docs/configuration/inbound/tun.md',615),source('protocol/tun/inbound.go',227)])
        if key in {'route_address_set','route_exclude_address_set'}:
            return result('P-tun-rule-set','macos_route_fallback',True,[{'layer':'reference','condition':'rule-set exists and supplies CIDRs'},
                {'layer':'execution','condition':'without Linux autoRedirect, source appends CIDRs into TunOptions including Darwin; actual interface permission/takeover pending'}],
                [source('protocol/tun/inbound.go',244),source('protocol/tun/inbound.go',407)])
        if key in {'interface_name','mtu','address','dns_mode','dns_address','auto_route','route_address','route_exclude_address','strict_route','stack','udp_timeout','udp_mapping','udp_filtering','udp_nat_max','platform','loopback_address'}:
            return result('P-tun-native','macos_tun_source_conditional',True,[{'layer':'platform','condition':'Darwin tun.New or official OpenInterface/OpenTun backend; platform options need ProcessPlatformOptions'},
                {'layer':'permission','condition':'interface/routes/DNS permission and App adapter unresolved; no takeover executed'},
                {'layer':'build','condition':'gvisor stack depends on with_gvisor; system/mixed branches retain their own constraints'}],
                [source('protocol/tun/inbound.go',191),source('protocol/tun/inbound.go',428),source('experimental/libbox/tun_darwin.go',1)])
    if owner in {'TunPlatformOptions','HTTPProxyOptions'}:
        return result('P-platform-proxy','macos_adapter_required',True,[{'layer':'adapter','condition':'official ProcessPlatformOptions handles HTTP proxy fields; suffix matching on Apple; App binding/persistence/rollback pending'}],
            [source('protocol/tun/inbound.go',441),source('experimental/libbox/tun.go',1),source('docs/configuration/inbound/tun.md',683)])
    if owner.startswith(('USBIP','_USBIP')):
        conditions=[{'layer':'build','condition':'with_usbip and darwin+cgo'}]
        if path.startswith('/services/') and any(b.get('discriminators',{}).get('type')=='usbip-server' for b in row['type_branches']):
            conditions += [{'layer':'permission','condition':'default provider export on Darwin requires SIP/elevated access conditions; not granted or changed here'},
                {'layer':'adapter','condition':'dynamic provider lifecycle/device controls require later integration; does not inherit default-provider SIP restriction'}]
        return result('P-usbip','macos_build_permission_conditional',True,conditions,
            [source('service/usbip/service.go',1),source('service/usbip/server.go',57),source('docs/configuration/service/usbip-server.md',13),source('docs/configuration/service/usbip-client.md',12)])
    if owner in {'V2RayAPIOptions','V2RayStatsServiceOptions'}:
        return result('P-v2ray-build','macos_feature_build_required',True,[{'layer':'build','condition':'with_v2ray_api is absent from fixed candidate; not macOS unsupported'}],
            [source('include/v2rayapi.go',1),source('include/v2rayapi_stub.go',1)])
    if owner=='BrutalOptions':
        return result('P-brutal-dependency','dependency_platform_effect_unverified',None,[{'layer':'dependency','condition':'sing-mux/kernel Brutal support must be proven for Darwin separately from generic multiplex'}],
            [source('common/mux/client.go',1),source('common/mux/router.go',1)])
    return None

def pure_family(owner):
    return owner in PURE_OWNERS or owner.startswith(PURE_PREFIXES)
