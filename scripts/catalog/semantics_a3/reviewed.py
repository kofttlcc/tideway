"""Manually reviewed fixed-source chains. No global same-name promotion.

Each rule is bound to exact option owner/field and, where needed, occurrence
context. Refinement retains every enclosing branch/build separately.
"""
from common import evidence

RULES=[]

def chain(repo,path,start,end,role,reason):return evidence(repo,path,start,end,role,reason)

def add(symbols,anchors,meaning,M=True,classification='Darwin_conditional_source',conditions=(),context=None):
    RULES.append({'symbols':symbols,'chain':[chain(*a) for a in anchors],'interpretation':meaning,'M_source':M,
      'classification':classification,'conditions':list(conditions),'context':context,'evidence_level':'manual typed conversion/effect and platform review; no runtime proof'})

def rules():
    RULES.clear()
    add(['AbstractDialerOptions.ProtectPath'],[
      ('sing-box','common/dialer/default.go',142,147,'typed_consumer','Exact AbstractDialerOptions promoted ProtectPath appended to TCP dialer and UDP listener socket control'),
      ('sing','common/control/protect_unix.go',11,43,'dependency_effect','unix implementation sends actual socket FD via SCM_RIGHTS to selected AF_UNIX path and requires one-byte reply'),
      ('sing','common/control/protect_other.go',1,None,'OS_contrast','!unix alternative; do not apply it to Darwin')],
      'Darwin is a unix build path. Non-empty protect_path is an IPC broker reference with FD/reply protocol; source support is conditional on a suitable broker, path/permission and socket. It is not proof that Android VPN protect semantics or a broker exists in this App.',
      conditions=['non-empty path; real Unix FD broker with one-byte acknowledgement','current App broker/permissions not implemented or exercised','no actual path opened by this package'])
    add(['AbstractDialerOptions.TCPFastOpen'],[
          ('sing-box','common/dialer/default.go',223,230,'typed_consumer','Exact dialer TCPFastOpen flag selects TFO path'),
          ('sing-box','common/dialer/default.go',267,340,'conditional_path','No network strategy selects DialSlowContext; strategy path copies ordinary net.Dialer'),
          ('sing-box','common/dialer/tfo.go',34,52,'conditional_path','dialer only: disabled/non-TCP uses net; enabled TCP creates slow-open connection'),
          ('sing-box','common/dialer/tfo.go',71,103,'runtime_effect','dialer first Write passes actual payload into the TFO dialer'),
          ('tfo','tfo.go',174,187,'dependency_effect','Non-empty data and TFO-enabled TCP enter platform dialTFO; empty data bypasses it'),
          ('tfo','tfo_bsd+windows.go',10,16,'dependency_effect','Darwin dialTFO delegates to socket implementation'),
          ('tfo','tfo_darwin.go',73,101,'Darwin_effect','Darwin dialer creates TFO-capable socket')],
          'Fixed tfo-go v2.3.2 has explicit Darwin dialer implementation, lazy on first non-empty write when TFO enabled; network_strategy uses ordinary net.Dialer. Kernel/remote/permissions unverified.',
          conditions=['TCP and supported Darwin socket/kernel','no network_strategy: DialSlowContext; first non-empty write','strategy path bypasses custom TFO; no socket created here'])
    add(['ListenOptions.TCPFastOpen'],[
          ('sing-box','common/listener/listener_tcp.go',58,76,'typed_consumer','Exact listener TCPFastOpen flag selects tfo.ListenConfig'),
          ('tfo','tfo_darwin.go',13,70,'Darwin_effect','Darwin listener force-enables before listen and sets TCP_FASTOPEN after listen'),
          ('tfo','sockopt_darwin.go',1,None,'Darwin_effect','Darwin force-enable sockopt')],
          'Fixed Darwin listener delegates through net.ListenConfig with explicit TFO sockopts. This does not borrow the separate dialer lazy-write/AF_MULTIPATH effect.',
          conditions=['selected TCP listener, Darwin sockopt/kernel/permissions and remote support unverified','no listener created here'])
    add(['AbstractDialerOptions.TCPMultiPath'],[
      ('sing-box','common/dialer/default.go',195,227,'typed_consumer','Flag is set on dialer4 after dialer6 copy; no blanket IPv6 claim'),
      ('sing-box','common/dialer/default.go',267,340,'conditional_path','No strategy selects IPv4/IPv6 DialSlowContext; strategy copies ordinary net.Dialer and bypasses TFO custom socket'),
      ('sing-box','common/dialer/tfo.go',34,52,'conditional_path','TFO disabled/non-TCP bypasses custom TFO connection'),
      ('sing-box','common/dialer/tfo.go',71,103,'runtime_effect','First non-empty write enters TFO dependency'),
      ('tfo','tfo.go',174,187,'dependency_effect','Empty data uses ordinary Go Dialer; enabled TCP non-empty data uses platform path'),
      ('tfo','tfo_bsd+linux.go',37,46,'dependency_effect','Custom dialSingle calls d.socket'),
      ('tfo','tfo_darwin.go',73,101,'Darwin_effect','Multipath flag selects Darwin AF_MULTIPATH socket domain'),
      ('go','src/net/mptcpsock_stub.go',5,22,'OS_contrast','ordinary Go !linux path falls back to plain TCP; insufficient to infer all tfo/Darwin paths unsupported')],
      'Darwin MPTCP source path exists through TFO custom AF_MULTIPATH socket. It requires IPv4 dialer4 flag, enabled TFO and a non-empty first write. Plain Go path falls back to TCP; IPv6 copy does not receive the flag in this fixed constructor. No blanket Linux-only inference.',
      conditions=['IPv4/selected dialer4; tcp_fast_open=true; first non-empty payload','Darwin kernel/entitlement/socket compatibility and actual MPTCP unverified','network strategy path may bypass custom TFO; native source conditions retained'])
    add(['ListenOptions.TCPMultiPath'],[
      ('sing-box','common/listener/listener_tcp.go',58,76,'typed_consumer','SetMultipathTCP on net.ListenConfig passed through ordinary/TFO listener'),
      ('go','src/net/mptcpsock_stub.go',5,22,'Darwin_effect','!linux listenMPTCP falls back to plain TCP and isUsingMultipathTCP returns false'),
      ('tfo','tfo_darwin.go',20,45,'dependency_effect','TFO listener delegates to net.ListenConfig; it does not use the TFO dialer AF_MULTIPATH socket')],
      'Accepted native flag on Darwin listener, but the fixed Go listener path is a plain-TCP fallback. This accepted-no-op classification does not claim MPTCP listener functionality or propagate the dialer AF_MULTIPATH proof.',
      classification='accepted_Darwin_noop',conditions=['listener source accepts flag; no MPTCP listener effect on fixed Go Darwin path','same type/field in outbound is a different reviewed chain'])
    brutal=['BrutalOptions.Enabled','BrutalOptions.UpMbps','BrutalOptions.DownMbps']
    client_meanings={
      'Enabled':'Enables negotiation and minimum-rate validation; a supported remote Linux server is required. Darwin local SetBrutalOptions fails non-fatally; connection capability does not establish local rate control.',
      'DownMbps':'Converted to ReceiveBPS and sent in WriteBrutalRequest as the requested remote sending rate. Requires supported remote Linux server; no local Darwin kernel rate-control claim.',
      'UpMbps':'Converted to SendBPS, validated against the minimum and clamped to remote ReceiveBPS. Local SetBrutalOptions attempts send-rate tuning but Darwin stub fails non-fatally. Validation/negotiation exists; local UpMbps throughput control is unavailable.'}
    for field,meaning in client_meanings.items():
      add(['BrutalOptions.'+field],[
      ('sing-box','common/mux/router.go',20,49,'typed_consumer','Inbound brutal enabled converts Mbps to SendBPS/ReceiveBPS and passes mux.ServiceOptions'),
      ('mux','server.go',48,59,'dependency_effect','Service constructor rejects enabled Brutal when unavailable except debug bypass'),
      ('mux','server.go',141,159,'runtime_effect','Even debug bypass does not provide Darwin kernel Brutal implementation'),
      ('mux','brutal_stub.go',1,None,'Darwin_effect','!linux BrutalAvailable=false and SetBrutalOptions returns Linux-only error'),
      ('mux','brutal_linux.go',31,54,'OS_contrast','Linux implementation requires tcp-brutal kernel module and sockopts')],
      'Local enabled inbound TCP Brutal server requires the Linux kernel implementation. Disabling the option retains ordinary multiplexing; it does not implement Brutal. Debug bypass is not Darwin capability.',
      M=False,classification='other_OS_only_enabled_server_effect',conditions=['inbound multiplex brutal enabled','ordinary multiplexing/disabled draft retained in U','kernel module is not a missing App adapter or B build tag'],context='inbound')
    add(brutal,[
      ('sing-box','common/mux/client.go',20,46,'typed_consumer','Outbound options enabled converts and validates send/receive rate and passes ClientOptions'),
      ('mux','client.go',219,242,'dependency_effect','Client requests ReceiveBPS from remote peer and treats local SetBrutalOptions failure as non-fatal debug log'),
      ('mux','brutal_stub.go',1,None,'Darwin_effect','Local Darwin TCP Brutal send-rate kernel effect unavailable'),
      ('mux','server.go',127,159,'remote_effect','Remote enabled supported server negotiates requested receive/down rate')],
      meaning,
      conditions=['outbound/client occurrence; enabled supported remote server with Linux kernel Brutal','DownMbps remote effect; UpMbps local send tuning is unavailable/accepted attempt','negotiation/throughput not tested'],context='outbound')
    from reviewed_fields import more_rules
    more_rules(add)
    from reviewed_auth import auth_rules
    auth_rules(add)
    return RULES
