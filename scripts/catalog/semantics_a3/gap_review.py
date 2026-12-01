"""Field-specific reviewed gaps. These preserve unknown, never promote M."""
GAPS={}
def family(owner,pin,consumer,fields):
 for field,(observed,missing) in fields.items():
  symbol=owner+'.'+field
  GAPS[symbol]={'symbol':symbol,'observed_source_chain':observed,'remaining_effect_evidence':missing,
   'next_step':'At '+pin+', inspect '+consumer+' for '+symbol+' and the exact occurrence direction/type/build/value guards; demonstrate '+missing+' before changing this ID from unknown. Production source only; no referenced asset or credential access.',
   'dependency_or_source_pin':pin,'next_production_consumer':consumer}

family('WireGuardPeer','sing-box af6e64c3b69e6132ebaee0e1a3d24e93903f6709 plus its go.mod-pinned github.com/sagernet/wireguard-go','transport/wireguard/{endpoint,peer,client_bind}.go -> device.IpcSet / conn.Bind and Darwin device backend',{
 'Address':('protocol endpoint callback builds Endpoint with address and port; transport resolves domain peers and bind.ParseEndpoint','domain/IP endpoint resolution -> selected bind/device outbound peer behavior on Darwin'),
 'Port':('same exact peer callback builds Endpoint; domain resolution retains destination.Port','port validation/default semantics and selected resolved bind endpoint use on Darwin'),
 'AllowedIPs':('typed peer prefix list must be nonempty, builds aggregate IPSet and peer IPC lines','IpcSet prefix validation and device AllowedIPs lookup/routing effect; aggregate device ranges alone are insufficient'),
 'PersistentKeepaliveInterval':('typed value copied into peer.keepalive and GenerateIpcLines','device IpcSet interval validation/default and keepalive scheduling; no timer execution tested'),
 'PublicKey':('typed public key base64 decoded and hex formatted; domain peer uses NoisePublicKey.FromHex','device peer-key validation/selection for all IP/domain branches; no key material read'),
 'PreSharedKey':('nonempty typed pre-shared string base64 decoded and hex formatted','IpcSet acceptance/size validation and selected peer cryptographic use; no key material read'),
 'Reserved':('nonempty list requires three bytes; selected single/multiple/domain branches call bind.SetReservedForEndpoint','selected bind packet read/write reserved-byte effect and endpoint association on Darwin')})
family('OpenConnectFormEntryOptions','sing-openconnect@53aa8058f8df','FormEntry parser/merge/form selection/submission consumer',{
 'FormID':('typed callback copies FormID into openconnect.FormEntry','form-ID selection/matching and absent/default precedence'),
 'SubmissionKey':('typed callback copies SubmissionKey','submission field naming/selection and duplicate/default precedence'),
 'Name':('typed callback copies Name','form entry name matching/display vs submission semantics'),
 'Value':('typed callback copies Value','selected field value substitution/validation and submission use'),
 'Promote':('typed callback copies Promote','promotion/ordering/submission behavior and its value guard')})
family('OpenConnectTNCCCertificateOptions','sing-openconnect@53aa8058f8df plus fixed sing-box materialSource','TNCCOptions.Certificates and materialSource inline/path validator',{
 'Certificate':('range entry passed to materialSource then TNCC certificate references','inline/path mutual-exclusion validation and selected inline TNCC use; no certificate content accessed'),
 'CertificatePath':('range entry passed to materialSource then TNCC certificate references','inline/path mutual-exclusion validation and selected path TNCC use; no referenced file opened')})
for owner,direction in [('OpenVPNControlWrapOptions','outbound'),('OpenVPNInboundControlWrapOptions','inbound')]:
 fields={
  'Type':(direction+' switch selects TLS Auth/Crypt/CryptV2 material','selected wrap-mode downstream activation/validation for this direction'),
  'Key':(direction+' requiredMaterialSource converts inline reference','inline/path exclusivity and selected wrap authentication effect, without key access'),
  'KeyPath':(direction+' requiredMaterialSource converts path reference','inline/path exclusivity and selected wrap path effect, without referenced file access'),
  'Direction':(direction+' allows Direction only in tls_auth and rejects it in crypt modes','TLS-auth direction allowed values/default and cryptographic send/receive behavior')}
 if direction=='inbound':fields['ForceCookie']=('inbound tls_crypt_v2 branch passes ForceCookie','cookie enable/validation/challenge behavior in inbound CryptV2 only')
 family(owner,'sing-openvpn@103eb5fe5eb6','control-wrap constructors and Auth/Crypt/CryptV2 handshake consumer',fields)
family('OpenVPNPullFilterOptions','sing-openvpn@103eb5fe5eb6','PullFilter validation and received push/pull matching',{
 'Action':('typed callback copies Action to ovpn.PullFilter','allowed actions/default and matching action/precedence effect'),
 'Text':('typed callback copies Text to ovpn.PullFilter','text/prefix matching semantics and first-match precedence')})
family('OpenVPNPushDNSServerOptions','sing-openvpn@103eb5fe5eb6','server push-DNS option validation/serialization',{
 'Priority':('nested server push DNS converter retains priority','priority range/order and emitted push field'),
 'Addresses':('nested server push DNS converter retains address list','address validation/ordering and emitted push field'),
 'ResolveDomains':('nested server push DNS converter retains domain list','domain matching/normalization and emitted push field'),
 'DNSSEC':('nested server push DNS converter retains DNSSEC','allowed values/default and emitted push field'),
 'Transport':('nested server push DNS converter retains transport','supported transport/default and emitted push field'),
 'SNI':('nested server push DNS converter retains SNI','SNI applicability/validation and emitted push field; not local DNS behavior')})
family('OpenVPNRemoteOptions','sing-openvpn@103eb5fe5eb6','remote converter and client remote protocol/dial dispatch',{
 'Network':('per-entry remote Network participates in configured protocol choice','per-remote accepted/default protocol and failover/dial selection; no root Network borrowing')})
family('TorOutboundOptions','github.com/cretz/bine v0.2.0','tor.StartConf / creator / control.SetConf production consumer',{
 'DataDirectory':('guarded path expansion and geoip/torrc references feed StartConf','embedded vs executable directory use, default/path validation and process behavior'),
 'ExecutablePath':('overrides creator/executable selection','selected executable creation/control connection behavior and fallback'),
 'ExtraArgs':('copied into StartConf argument list','selected embedded/executable argument precedence and actual consumer'),
 'Options':('configured later via Tor control options','control option validation/application timing and per-option rejected values')})
family('TunInboundOptions','sing-tun@ddaa4ca25e3b and fixed libbox service wrapper','Darwin raw TUN vs gomobile supplied-fd branches; Linux contrast only',{
 'IncludeUIDRange':('parsed ranges enter full tun.Options; libbox rejects nonempty UID filters','raw Darwin consumption/absence and supplied-fd rejection separated by backend/value'),
 'ExcludeUID':('UID list enters tun.Options; libbox rejects nonempty UID filters','raw Darwin consumption/absence and supplied-fd rejection separated by backend/value'),
 'ExcludeUIDRange':('parsed ranges enter tun.Options; libbox rejects nonempty UID filters','raw Darwin consumption/absence and supplied-fd rejection separated by backend/value'),
 'ExcludeInterface':('typed interface exclusions copied into tun.Options','Darwin route/interface exclusion consumer or complete ignored-path proof; Linux nftables use is insufficient'),
 'ExcludeMPTCP':('typed MPTCP exclusion copied into tun.Options','Darwin MPTCP exclusion consumer or complete ignored-path proof; backend missing is not OS unsupported')})
family('LocalDNSServerOptions','fixed sing-box plus pinned sing neighbor dependency','buildNeighborMatchers -> local_preferred neighbor lookup and Darwin neighbor selection',{
 'NeighborDomain':('typed domains build neighbor matcher in preferred local transport','domain matcher semantics and selected Darwin neighbor resolver effect for each occurrence')})
family('NTPOptions','sing@87c33f17688fe3dd80eeabef7c3f7a69152ccd42','common/ntp Service update -> SetSystemTime selected OS production implementation',{
 'WriteToSystem':('typed flag -> CheckSecurityFeature and NTP service options','Darwin SetSystemTime syscall/privilege and failure propagation; no clock operation authorized')})
family('NaiveInboundOptions','fixed sing-box protocol/naive/quic source and pinned QUIC dependency','ConfigureHTTP3ListenerFunc receiver and QUICCongestionControl selector',{
 'QUICCongestionControl':('inbound options stored and HTTP3 listener hook selected for UDP','inbound HTTP3 value validation/controller selection; outbound Cronet switch is unrelated')})
family('BridgeOutboundOptions','fixed sing-box','protocol/bridge/backend.go init -> backend_darwin.go platform/own-TUN/PF path',{
 'Interface':('Darwin backend exists; Interface reaches shared backend init','exact interface search/bind/PF use and backend-specific rejection; missing App adapter is not unsupported')})
family('DHCPDNSServerOptions','fixed sing-box and go.mod-pinned DHCP/socket dependencies','dns/transport/dhcp fetchInterface/socket control/send/response on Darwin',{
 'Interface':('stored interface -> ByName or default monitor/cellular guard','selected Darwin socket/control interface binding and DHCP response effect; raw DHCP is not automatically Linux-only')})
family('HTTPMixedInboundOptions','fixed sing-box','option promoted-listen codec -> protocol/http and protocol/mixed constructors/listener metadata',{
 'DomainResolver':('exact HTTP/mixed owner has no direct constructor read','exact field propagation through metadata/listener or complete accepted-no-op path proof, in both enclosing types')})
family('SocksInboundOptions','fixed sing-box','option promoted-listen codec -> protocol/socks constructor/listener metadata',{
 'DomainResolver':('exact SOCKS owner has no direct constructor read','exact field propagation through metadata/listener or complete accepted-no-op path proof; dialer fields cannot substitute')})
family('PlainRuleSet','fixed sing-box','route/rule/rule_set_local.go PlainRuleSet alias -> reloadRules -> headless rule matcher',{
 'Rules':('inline RuleSet maps PlainRuleSet and reloadRules rejects empty rules','exact alias conversion plus headless matcher execution/unsupported nested value conditions')})
family('_DERPSTUNListenOptions','fixed sing-box and pinned DERP dependency','service/derp/service.go -> STUN start/read handler',{
 'Enabled':('flag gates UDP listener configuration, default unspecified IPv6/3478','selected STUN listener start/packet handler and Darwin dependency conditions; no listener invoked')})
family('_DERPVerifyClientURLBase','fixed sing-box and pinned DERP dependency','verify-client URL string/object reference -> HTTP verification callback',{
 'URL':('URL retained inside alternate string/object verify-client reference','exact URL dispatch/response acceptance and HTTP-client branch; endpoint alternative cannot substitute')})
family('_TailscaleSSHServerOptions','fixed sing-box and pinned tailscale SSH dependency','protocol/tailscale/tailssh/server.go -> Darwin session/SSH handlers',{
 'Enabled':('flag gates server creation/start','selected macOS session/backend availability and start/close lifecycle'),
 'DisablePTY':('flag reaches PTY reject callback','exact PTY request error path and alternate terminal handlers on Darwin'),
 'DisableSFTP':('flag reaches SFTP exit1 branch','exact subsystem dispatch and disabled reply/cleanup on Darwin'),
 'DisableForwarding':('flag reaches forwarding guards','all local/remote forwarding request branches and disabled response on Darwin')})

family('AnyTLSUser','github.com/anytls/sing-anytls v0.0.11','User -> NewService(ServiceConfig.Users) -> handshake/auth context',{
 'Name':('whole-struct cast supplies Name; local callback reads nonempty string auth context as metadata','selected User.Name -> auth context correlation; a password comparator cannot prove this'),
 'Password':('whole-struct cast supplies Password with Users','Password validation/key derivation/handshake authentication and selected user correlation')})
family('ShadowTLSUser','sing-shadowtls v0.2.1','User -> NewService(ServiceConfig.Users) per supported Version',{
 'Name':('whole-struct cast supplies Name; local callback reads string context; adapter does not call UpdateUsers','version-specific selected User.Name -> auth context writing'),
 'Password':('whole-struct cast supplies Password with Users; adapter does not call UpdateUsers','version-specific Password validation/handshake authentication, separate from Name metadata')})
family('HysteriaUser','sing-quic@6a3a24d65b99','hysteria.Service.UpdateUsers -> auth request/handshake lookup -> selected index context',{
 'Auth':('Auth is converted to string only when AuthString is empty, then sent in password list','credential lookup/handshake effect in the Auth fallback branch only'),
 'AuthString':('nonempty AuthString takes precedence over Auth and enters password list','credential lookup/handshake effect in the nonempty AuthString branch')})
family('Hysteria2User','sing-quic@6a3a24d65b99','hysteria2.Service.UpdateUsers -> auth request/handshake -> selected index context',{
 'Password':('indexed Password list enters Service.UpdateUsers','credential table validation/auth comparison and selected index correlation')})
family('TUICUser','sing-quic@6a3a24d65b99','tuic.Service.UpdateUsers -> TUIC auth command/TLS validation',{
 'Password':('after UUID nonempty/parse gate, Password and parsed UUID enter indexed UpdateUsers','UUID/password combination authentication and selected index context; UUID parse alone is insufficient')})
family('ShadowsocksUser','sing-shadowsocks v0.2.8','shadowaead and shadowaead_2022 concrete MultiService.UpdateUsersWithPasswords -> NewConnection/NewPacket',{
 'Password':('multi inbound callback extracts user.Password into indexed UpdateUsersWithPasswords in two concrete service branches','both user-password validation/derivation and auth selection; server options.Password is a distinct field')})
family('ShadowsocksDestination','sing-shadowsocks v0.2.8','shadowaead_2022.RelayService.UpdateUsersWithPasswords -> auth/forwarding',{
 'Password':('relay callback aligns destination passwords with indexes and destinations.Build','relay key/destination alignment and authenticated forwarding; ordinary MultiService cannot substitute')})
family('VLESSUser','sing-vmess v0.2.8','vless.Service.UpdateUsers -> selected flow handshake/connection',{
 'Flow':('Flow list enters UpdateUsers; nonempty Flow also disables local KTLSCompatible condition','UUID/Flow validation and chosen protocol flow behavior; KTLSCompatible gate alone is insufficient')})
family('VMessUser','sing-vmess v0.2.8','root Service.UpdateUsers -> legacy/AEAD header auth branch',{
 'AlterId':('int AlterId list enters indexed UpdateUsers and error propagates','AlterId range/derived IDs and legacy-vs-AEAD auth selection; inbound alterId differs from outbound alter_id')})
family('_Hysteria2Obfs','sing-quic@6a3a24d65b99','hysteria2 NewService/NewClient -> salamander/gecko packet wrapper Read/Write',{
 'Password':('nonempty Type-guarded password enters ServiceOptions or ClientOptions SalamanderPassword/GeckoPassword; no direct local WrapPacketConn call','all four server/client x salamander/gecko constructor-to-packet-transform/decode-error branches')})
snellpin='sing-snell@20f2eaec77c328b7eb7e937fa9c894ee9c8a0057'
family('SnellUser',snellpin,'snellv5 and snellv6 MultiService.UpdateUsers -> multi-user handshake',{
 'UserKey':('raw UserKey bytes enter per-version indexed MultiService.UpdateUsers','both versions key validation/derivation and selected index context')})
family('AbstractSnellInboundOptions',snellpin,'snellv5 and snellv6 NewService/NewMultiService and UpdateUsers',{
 'PSK':('PSK enters v5 ServiceOptions or v6 ServerOptions; Users count selects single/multi service','both versions single/multi PSK validation/derivation and handshake effect'),
 'Users':('typed collection retained; ranged keys/count select MultiService; local metadata uses authenticated index','both versions collection validation/auth selection and index correspondence')})
family('AbstractSnellOutboundOptions',snellpin,'snellv4 and snellv6 NewClient -> DialContext/DialPacketConn -> Reset/Close',{
 'PSK':('raw PSK bytes enter per-version ClientOptions','both supported versions PSK validation/derivation and TCP/UDP credential use'),
 'UserKey':('raw UserKey bytes enter per-version ClientOptions','both supported versions user-key validation and TCP/UDP handshake branch, separate from PSK'),
 'Reuse':('Reuse copied into per-version ClientOptions; caller has dial/reset/close paths','both versions connection reuse/pool decisions and Reset/Close lifecycle')})
family('AbstractSnellOutboundOptions','fixed sing-box','adapter/outbound.NewAdapterWithDialerOptions -> saved networks -> route capability selection',{
 'Network':('option NetworkList validates tcp/udp; empty Build allows both; networks enter adapter while direct dial follows requested network','adapter network storage and actual route capability filtering; credential library is unrelated')})
family('_SnellInboundOptions',snellpin,'snellv5 and snellv6 selected server constructors',{
 'Version':('codec/constructor permit inbound 5 or 6, reject zero/other','selected v5/v6 server auth/packet behavior; outbound v4 cannot substitute')})
family('_SnellOutboundOptions',snellpin,'snellv4 and snellv6 selected client constructors',{
 'Version':('codec/constructor permit outbound 4 or 6, reject zero/other','selected v4/v6 client TCP/UDP behavior; inbound v5 cannot substitute')})
family('_UDPOverTCPOptions','sing@87c33f17688fe3dd80eeabef7c3f7a69152ccd42','common/uot Client.DialContext/ListenPacket and version-specific framing',{
 'Enabled':('Naive/SOCKS select UoT client; Naive also gates UDP capabilities; Shadowsocks disabled selects multiplex and enabled selects UoT','TCP encapsulation/destination mapping/packet consumer with each caller dialer retained; HTTP is not a pending branch'),
 'Version':('copied into Client.Version only when Enabled; bool/object codec normalizes zero/current version','zero/default/v1/v2/invalid selection and packet framing/handshake; Enabled=false has no version effect')})

def gap(symbol):return GAPS.get(symbol)
