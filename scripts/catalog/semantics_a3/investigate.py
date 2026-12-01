"""Per-symbol investigation index, including precise unresolved source gaps."""
import collections
import re
from common import ROOT,BASE,A2,OUT,BUILD,EVIDENCE,read,save,evidence,source_path,sha,production
from reviewed import rules
from gap_review import gap

# Exact owner contexts. These supplement syntax-bound hits; never decide M.
PROFILES={
 'AbstractSnellInboundOptions':('protocol/snell/inbound.go','Version 5/6 copies PSK and range Users.UserKey into snellv5/v6 New(Multi)Service and UpdateUsers. Need fixed snellv5/v6 implementation/auth validation; acquired root snell files do not cover those packages.'),
 'AbstractSnellOutboundOptions':('protocol/snell/outbound.go','Version 4/6 converts PSK/UserKey bytes, Reuse into snellv4/v6 client; Network.Build goes to adapter network list. Need exact downstream client/reuse/credential effect, per supported version rather than root library names.'),
 'SnellUser':('protocol/snell/inbound.go','Range UserKey -> indexed keyList -> per-version MultiService.UpdateUsers; Name is retained in users and selected on authentication callbacks. Need downstream multi-user validation/selection for actual credential effect.'),
 '_SnellInboundOptions':('protocol/snell/inbound.go','Version discriminator: inbound supports 5 and 6, zero/missing and other versions reject. Need per-version dependency service effect; no outbound 4 claim for inbound.'),
 '_SnellOutboundOptions':('protocol/snell/outbound.go','Version discriminator: outbound supports 4 and 6, zero/missing and other versions reject. Need per-version client behavior; no inbound 5 claim for outbound.'),
 'AnyTLSUser':('protocol/anytls/inbound.go','Typed callback whole-struct cast anytls.User(it) preserves fields; fixed github.com/anytls/sing-anytls v0.0.11 User/ServiceConfig/NewService/auth consumer source still needed. Name and Password effects must remain distinct.'),
 'HysteriaUser':('protocol/hysteria/inbound.go','Range Name -> userNameList, AuthString or Auth bytes -> passwordList, service.UpdateUsers. Need fixed sing-quic hysteria UpdateUsers/auth handshake for password effect; metadata callback uses selected indexed name.'),
 'Hysteria2User':('protocol/hysteria2/inbound.go','Range Name and Password -> indexed lists -> service.UpdateUsers; need fixed sing-quic hysteria2 UpdateUsers/handshake auth. Credential acceptance does not follow solely from lists.'),
 'HysteriaRealmUser':('protocol/hysteria2/realm.go','Range Token requires nonempty; Name requires nonempty and is quota/session key, MaxRealms positive guard in realm_server.go. Inspect exact local validation/map/quota branches, not only metadata interpretation.'),
 'CCMUser':('service/ccm/service_user.go','Typed UpdateUsers([]option.CCMUser) maps Token to Name; Authenticate exact map lookup. Need constructor-to-user-manager/HTTP auth/usage attribution chain to separate token match from OAuth credential file handling.'),
 'OCMUser':('service/ocm/service_user.go','Typed UpdateUsers([]option.OCMUser) maps Token to Name; Authenticate exact map lookup. Need caller HTTP auth/usage attribution chain, separate from upstream OAuth assets.'),
 'ShadowTLSUser':('protocol/shadowtls/inbound.go','Typed callback converts Name/Password to shadowtls.User in ServiceConfig.Users -> shadowtls.NewService; need fixed sing-shadowtls v0.2.1 handshake/user context selection effect. Local metadata is not credential proof.'),
 'ShadowsocksUser':('protocol/shadowsocks/inbound_multi.go','NewMultiInbound branch must be followed to exact Name metadata / Password UpdateUsers and shadowaead/2022 auth. Need fixed sing-shadowsocks v0.2.8 consumer; ordinary single-user and relay branches cannot be borrowed.'),
 'ShadowsocksDestination':('protocol/shadowsocks/inbound_relay.go','Relay destination fields require newRelayInbound conversion and exact selected destination metadata/auth key. Need fixed relay dependency effect; no ordinary inbound user substitution.'),
 'TUICUser':('protocol/tuic/inbound.go','Typed callback Username list/UUID parsing/Password UpdateUsers; need fixed sing-quic tuic auth handshake and index/name correlation. Name does not imply UUID or Password accepted.'),
 'TrojanUser':('protocol/trojan/inbound.go','Typed callback name/password arrays -> this repository transport/trojan.Service.UpdateUsers. Follow hashing/auth-map and selected name callback; do not misattribute to sing-vmess.'),
 'VLESSUser':('protocol/vless/inbound.go','Typed callbacks pass UUIDs and Flow to sing-vmess/vless.UpdateUsers; Name is indexed metadata. Need fixed vless flow validation/selected flow behavior, including UUID branch; same-name VMess Flow is unrelated.'),
 'VMessUser':('protocol/vmess/inbound.go','Typed callbacks pass UUID and AlterId to sing-vmess.UpdateUsers; Name selected as metadata. Need fixed VMess AlterId/AEAD selection and auth behavior, not VLESS flow branch.'),
 'BridgeOutboundOptions':('protocol/bridge/backend_darwin.go','Darwin backend exists and chooses platform bridge or own TUN/PF; Interface reaches shared backend.init. Exact Interface bind/search/PF use in missing backend.go needs source. Permission/App absence is not unsupported.'),
 'DHCPDNSServerOptions':('dns/transport/dhcp/dhcp.go','Interface stored -> fetchInterface ByName or default monitor (cellular guard); DHCP socket/send/response source present. Need Darwin selected control/socket/dependency and interface permission effect; do not assume Linux-only from raw DHCP.'),
 'HTTPMixedInboundOptions':('protocol/http/inbound.go','HTTP/mixed constructors do not directly read DomainResolver; it may be codec/promoted-listen or constructor metadata rather than ordinary dialer resolver. Need exact same owner field propagation/absence proof across both branches.'),
 'SocksInboundOptions':('protocol/socks/inbound.go','SOCKS constructor does not directly read DomainResolver; generic field/dialer match is not this owner. Need exact listener/inbound metadata propagation or full-path accepted-no-op proof.'),
 'LocalDNSServerOptions':('dns/transport/local/local_preferred.go','NeighborDomain -> buildNeighborMatchers -> preferred resolver; needs exact suffix lookup source and Darwin neighbor selection. PreferGo has independently reviewed Darwin Linux-resolved no-op.'),
 'NTPOptions':('box.go','Enabled/Interval chain reviewed; WriteToSystem -> adapter.CheckSecurityFeature -> sing ntp.SetSystemTime. Need fixed time_unix.go Darwin syscall/permission source; no real clock action authorized.'),
 'NaiveInboundOptions':('protocol/naive/inbound.go','Whole options stored -> ConfigureHTTP3ListenerFunc when UDP selected, TCP HTTP2 independent. Need fixed protocol/naive/quic/inbound_init.go receiver of QUICCongestionControl, not outbound Cronet switch.'),
 'OpenConnectFormEntryOptions':('protocol/openconnect/client.go','Typed callback maps FormID/SubmissionKey/Name/Value/Promote to openconnect.FormEntry. Need sing-openconnect@53aa8058f8df form merge/submission/promote consumer, not just field assignment. No user form data read.'),
 'OpenConnectTNCCCertificateOptions':('protocol/openconnect/client.go','Range Certificate/CertificatePath -> materialSource -> TNCCOptions.Certificates. Need exact exclusive inline/path validator and fixed sing-openconnect TNCC use; do not read referenced certificates or credentials.'),
 'OpenVPNControlWrapOptions':('protocol/openvpn/client.go','Local controlWrap alias gates Type/Key/KeyPath/Direction; tls_auth direction, tls_crypt/v2 rejects direction. Need requiredMaterialSource plus fixed sing-openvpn@103eb5fe5eb6 wrap activation/auth effect; no key contents accessed.'),
 'OpenVPNInboundControlWrapOptions':('protocol/openvpn/server.go','Type switch maps required material to TLS Auth/Crypt/CryptV2; Direction only tls_auth; ForceCookie only tls_crypt_v2. Need downstream server effect in sing-openvpn, not outbound omission/default.'),
 'OpenVPNPullFilterOptions':('protocol/openvpn/client.go','Typed callback maps Action/Text -> ovpn.PullFilter; need fixed sing-openvpn validation and pull matching/action precedence. Declaration/copy alone cannot decide effective policy.'),
 'OpenVPNPushDNSServerOptions':('protocol/openvpn/server.go','Nested push DNS options converted per server fields; need fixed sing-openvpn push serialization/validations for Priority/Addresses/ResolveDomains/DNSSEC/Transport/SNI. Do not borrow local DNS behavior.'),
 'OpenVPNRemoteOptions':('protocol/openvpn/client.go','Remote list per-entry Network drives configured protocol/dial choices; need exact converter/supported values and fixed sing-openvpn remote dispatch. Per-root Network metadata is not this nested owner.'),
 'PlainRuleSet':('route/rule/rule_set_local.go','RuleSet.InlineOptions is PlainRuleSet; Rules passed to reloadRules and converted to headless rules, empty rejected. Need exact alias and reload/match chain rather than declaration-only promotion.'),
 'TorOutboundOptions':('protocol/tor/outbound.go','DataDirectory env/base expansion and guarded geoip/torrc refs, ExtraArgs StartConf, ExecutablePath overrides creator/control behavior, Options applied later. Need bine StartConf/Start/control-effect and embedded/executable branches; no executable or assets opened.'),
 'TunInboundOptions':('protocol/tun/inbound.go','UID/range parsed -> tun.Options; ExcludeInterface/MPTCP copied. Fixed tun Linux routing/nftables effects vs Darwin raw TUN path, and libbox service.go rejects nonempty UID lists. Need per-backend ignored/rejected filter effect, not M=false because App callback missing.'),
 'WireGuardPeer':('protocol/wireguard/endpoint.go','Typed PeerOptions maps fields; acquired transport/wireguard constructor validates encodings/AllowedIPs/reserved length and builds IPC/bind configuration. Need fixed device.IpcSet/conn.Bind/Darwin backend per-field effect; no actual key operations.'),
 '_DERPSTUNListenOptions':('service/derp/service.go','Enabled gates UDP listener (default unspecified IPv6/3478), later start/read handler needed for STUN effect. No listener created; fixed server dependency/Darwin conditions separate.'),
 '_DERPVerifyClientURLBase':('service/derp/service.go','URL is embedded in verify-client reference, either string/object with HTTP-client choices; need exact verification URL/HTTP consumer and endpoint alternative separation. No network requests performed.'),
 '_Hysteria2Obfs':('protocol/hysteria2/inbound.go','Nonempty password gated by salamander/gecko type then enters ServiceOptions/NewService or ClientOptions/NewClient. Need fixed sing-quic constructor-to-packet wrapping Read/Write chain per type/direction.'),
 '_TailscaleSSHServerOptions':('protocol/tailscale/tailssh/server.go','Enabled gates endpoint server creation/start; DisablePTY -> reject callback, DisableSFTP -> exit1, DisableForwarding -> per forwarding guards. Need macOS session/platform runtime separately, no user or host keys read.'),
 '_UDPOverTCPOptions':('protocol/socks/outbound.go','PtrValueOrDefault alias selects uot.Client when Enabled; Version copied and bool/object forms differ. Actual pending branches are Naive/Shadowsocks/SOCKS; Naive networks and Shadowsocks multiplex selection also depend on Enabled. Need exact uot.Client effect per branch.')}

def main():
 ledger=read(A2/'M-follow-up-refined.json');cat=read(BASE/'catalog.json');scan=read(BUILD/'scope-discovery.json');review=rules()
 by_sid=collections.defaultdict(list);whole=collections.defaultdict(list)
 for f in scan['files']:
  for hit in f['selectors']:by_sid[hit['source_field_id']].append({**hit,'path':f['path'],'sha256':f['sha256']})
  for hit in f['whole_conversions']:
   for sid in hit['source_field_ids']:whole[sid].append({**hit,'path':f['path'],'sha256':f['sha256']})
 symbols=collections.defaultdict(list)
 for g in ledger['groups']:
  for r in g['exact_gaps']:symbols[r['symbol']].append(r)
 reports=[]
 for symbol,rows in sorted(symbols.items()):
  owner,field=symbol.rsplit('.',1);source_ids=sorted({sid for sid,f in cat['source_fields'].items() if f['symbol']==symbol})
  assert source_ids,symbol
  declarations=[evidence('sing-box',cat['source_fields'][sid]['path'],cat['source_fields'][sid]['line'],cat['source_fields'][sid]['line'],'declaration','Exact owner/field source; declaration alone cannot decide M') for sid in source_ids]
  typed=[h for sid in source_ids for h in by_sid[sid]];casts=[h for sid in source_ids for h in whole[sid]]
  anchors=[]
  for h in typed+casts:
   a=evidence('sing-box',h['path'],max(1,h['line']-2),h['line']+2,'discovery_candidate','Scope/type-bound syntax candidate; manual downstream/platform effect still required')
   if not any(x['path']==a['path'] and x['line_start']==a['line_start'] for x in anchors):anchors.append(a)
  rs=[r for r in review if symbol in r['symbols']]
  profile=PROFILES.get(owner)
  context_files=[]
  if profile:
   try:context_files.append(evidence('sing-box',profile[0],1,None,'investigated_context',profile[1]))
   except FileNotFoundError:context_files.append({'path':profile[0],'missing_source':True,'next_step':'Acquire only exact fixed production file and rebind typed field; no same-name promotion'})
  assert rs or profile,symbol
  precise=gap(symbol)
  if owner=='WireGuardPeer':context_files.append(evidence('sing-box','transport/wireguard/endpoint.go',57,271,'investigated_context','Inspected local validation/bind/IPC construction; fixed device/bind effect remains unresolved. No key/config use.'))
  if owner=='_UDPOverTCPOptions':
   context_files.append(evidence('sing-box','protocol/naive/outbound.go',202,256,'investigated_context','Naive Enabled network declaration/disabled UDP and UoT client dispatch, not complete dependency framing proof'))
   context_files.append(evidence('sing-box','protocol/shadowsocks/outbound.go',66,117,'investigated_context','Shadowsocks Enabled chooses UoT versus multiplex and packet dispatch, not complete dependency framing proof'))
  if owner=='_Hysteria2Obfs':context_files.append(evidence('sing-box','protocol/hysteria2/outbound.go',64,143,'investigated_context','Outbound type/password gate and NewClient options; missing packet transform dependency separate from inbound NewService'))
  if symbol=='AbstractSnellOutboundOptions.Network':context_files.append(evidence('sing-box','option/types.go',20,46,'investigated_context','NetworkList accepted values/default; downstream adapter capability filter remains unresolved'))
  reports.append({'symbol':symbol,'source_field_ids':source_ids,'occurrence_ids':sorted(r['id'] for r in rows),'declarations':declarations,
   'typed_syntax_candidates':typed,'whole_conversion_candidates':casts,'candidate_anchors':anchors,'manual_context':context_files,
   'investigation_note':(precise['observed_source_chain']+'; missing: '+precise['remaining_effect_evidence']) if precise else profile[1] if profile else 'Manual field/direction-specific chain in reviewed rules; exact declaration and occurrence inherited branches retained.',
   'source_gap':precise,
   'reviewed_rules':rs,'automatic_promotion':False,'runtime':'unverified','constructor':'unverified','GUI':'unimplemented'})
 save(OUT/'investigations.json',{'format':'s0-a3-symbol-investigation-v1','symbols':len(reports),'reports':reports,'source_only':True,'automatic_promotions':0})
 print(len(reports),'unique symbols investigated; all pending ID contexts retained')

if __name__=='__main__':main()
