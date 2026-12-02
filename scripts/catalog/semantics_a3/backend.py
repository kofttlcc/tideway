"""Parent-checked backend/source comparison. No backend execution."""
from common import ROOT,OUT,EVIDENCE,BUILD,read,save,sha,blob,evidence,now

def main():
 source=[]
 def s(repo,p,a,b,role,why):
  e=evidence(repo,p,a,b,role,why);source.append(e);return len(source)-1
 refs={
 'platform':s('sing-box','adapter/platform.go',12,103,'native_contract','Full native PlatformInterface and owner PID'),
 'libbox_platform':s('sing-box','experimental/libbox/platform.go',5,121,'gomobile_contract','Callbacks and narrower ConnectionOwner fields'),
 'libbox_tun':s('sing-box','experimental/libbox/service.go',55,92,'native_options_fd','UID restriction; force BuildAutoRouteRanges(true); OpenTun -> dup fd; ProcessPlatformOptions no-op'),
 'libbox_monitor_owner':s('sing-box','experimental/libbox/service.go',109,350,'callbacks','Network/Wi-Fi/process/neighbor/bridge/shell wrappers; no process PID copy'),
 'tun_getters':s('sing-box','experimental/libbox/tun.go',18,179,'options_surface','Gomobile TunOptions getter subset vs full Go tun.Options'),
 'dns':s('sing-box','experimental/libbox/dns.go',23,181,'dns_contract','Raw exchange vs A/AAAA-only lookup, task cancellation'),
 'check':s('sing-box','experimental/libbox/config.go',29,135,'constructor','CheckConfig creates box, uses stub, no start override'),
 'format':s('sing-box','experimental/libbox/config.go',259,271,'codec','FormatConfig typed round trip is not lossless GUI proof'),
 'setup':s('sing-box','experimental/libbox/setup.go',22,111,'global_lifecycle','Package globals/setup mkdir/stderr side effects; never called here'),
 'command':s('sing-box','experimental/libbox/command_server.go',45,338,'command_transport_lifecycle','Native grpc/x-command-secret; nonnil override; Close vs CloseService; handler toggles'),
 'daemon_options':s('sing-box','daemon/instance.go',39,168,'effective_options','Check lacks PlatformLogWriter; newInstance uses s; first-TUN overrides/OOM injection; close cancels before Box close'),
 'daemon_lifecycle':s('sing-box','daemon/started_service.go',248,341,'lifecycle','Old core close before new; failure no automatic rollback; interrupted can return nil; Close only subscribers'),
 'daemon_auth':s('sing-box','daemon/server.go',16,65,'transport_auth','Different daemon native grpc authorization Bearer contract'),
 'attached':s('sing-box','daemon/attached_service.go',10,24,'single_instance','Attached service cannot restart/close attached core'),
 'darwin_tun':s('tun','tun_darwin.go',94,173,'Darwin_fd_lifecycle','Nonzero fd does not create own interface; close flush source path'),
 'darwin_routes':s('tun','tun_darwin.go',234,524,'Darwin_resource_effect','Native address/route operations and partial-failure/update caveats'),
 'tun_defaults':s('tun','tun.go',69,175,'native_option_contract','Full options; empty DNSMode defaults to hijack'),
 'tun_ranges':s('tun','tun_rules.go',109,211,'route_range_effect','Address prefix remains in BuildAutoRouteRanges(false); exclusions applied'),
 'network':s('sing-box','route/network.go',123,145,'Darwin_native_monitor','Native default-interface monitor without platform adapter'),
 'network_reset':s('sing-box','route/network.go',481,519,'lifecycle','ResetNetwork can close tracked connections'),
 'mixed':s('sing-box','protocol/mixed/inbound.go',135,152,'physical_source','UDP OriginDestination uses LocalAddr; TCP lacks same addition'),
 'mixed_proxy':s('sing-box','protocol/mixed/inbound.go',70,78,'proxy_scope','Native set_system_proxy passed to listener'),
 'cache':s('sing-box','route/process_cache.go',38,93,'physical_source','OriginDestination vs payload Destination fallback'),
 'darwin_owner':s('sing-box','common/process/searcher_darwin_shared.go',75,168,'process_source','200ms cached sysctl snapshots can return uid-only/no path; no old libproc fallback'),
 'libbox_owner':s('sing-box','experimental/libbox/connection_owner_darwin.go',13,45,'process_contract','Built-in helper exposes uid/path, no PID'),
 'socks_handshake':s('sing','protocol/socks/handshake.go',230,275,'udp_source','Actual UDP peer metadata; response/read error paths'),
 'socks_bind':s('sing','common/bufio/bind.go',132,186,'udp_filter','No TCP peer input; each read replaces remoteAddr; fast paths exposed'),
 'socks_packet':s('sing','protocol/socks/packet.go',30,131,'udp_wrapper','Associate wrapper parses/forwards/close; no TCP-peer lock'),
 'cache_force':s('sing-box','box.go',155,160,'backend_induced_cache','Non-nil PlatformLogWriter forces needCacheFile regardless of Enabled'),
 'cache_graph':s('sing-box','box.go',247,258,'backend_induced_services','PlatformLogWriter also selects traffic manager and clash mode'),
 'cache_register':s('sing-box','box.go',425,429,'lifecycle','CacheFile constructed/registered in internalServices'),
 'cache_initialize':s('sing-box','box.go',535,551,'lifecycle','Initialize starts internal cache services; check New/Close never starts'),
 'cache_constructor':s('sing-box','experimental/cachefile/cache.go',83,120,'persistence_reference','Path/default cache.db and option maps only; no DB open in constructor'),
 'cache_start':s('sing-box','experimental/cachefile/cache.go',143,239,'source_side_effects_only','Initialize can create/open/lock/reset persistence and perform bucket cleanup. Source only; no DB/schema/resource operation'),
 'cache_close':s('sing-box','experimental/cachefile/cache.go',242,250,'lifecycle','Close handle, not normal unlink; cleanup loop not joined here'),
 'cache_box_close':s('sing-box','box.go',649,654,'lifecycle','Box closes internal lifecycle services'),
 'snapshot_call':s('sing-box','experimental/libbox/command_server.go',214,227,'pre_start_side_effect','Save raw config and optional power report copy before daemon parse/override/start'),
 'snapshot_save':s('sing-box','experimental/libbox/log.go',56,64,'sensitive_snapshot_source','Fixed sBasePath/configuration.json; raw WriteFile requested0666 and chown; errors ignored; helper never called'),
 'snapshot_copy':s('sing-box','experimental/libbox/report.go',47,82,'sensitive_snapshot_source','Read snapshot or silent skip; raw report write0666, mkdir0777/chown; errors ignored. No actual snapshot or report accessed'),
 'snapshot_oom':s('sing-box','experimental/libbox/oom_report.go',65,79,'sensitive_snapshot_source','OOM SnapshotCallback copies same configuration snapshot; not executed'),
 'snapshot_crash':s('sing-box','experimental/libbox/log.go',27,91,'source_side_effects_only','Crash archive also copies snapshot; Setup redirectStderr has archive/remove/write side effects; not executed'),
 'close_receipt':s('sing-box','daemon/started_service.go',320,341,'cleanup_failure_contract','CloseService ignores instance.Close error then sets IDLE and returns nil; success receipt is not resource cleanup proof')}
 app_ranges={
 'ManagedCore.swift':(23,177,'Executable check/run on stdin and controlled process close/wait'),
 'ProductRuntime.swift':(378,453,'Candidate start/ready Version string; not libbox API version guard'),
 'CoreAPI.swift':(54,81,'HTTP grpc-web+proto, Authorization Bearer, incompatible with direct libbox native grpc metadata'),
 'TakeoverConfiguration.swift':(54,63,'Explicit takeover template rewrites auto_route=false, dns_mode=disabled and /0 exclusions'),
 'NetworkObserver.swift':(30,125,'Observed Wi-Fi identity unknown; not full native platform callback adapter'),
 'SystemPreferenceBackend.swift':(5,63,'Root requirement in this particular preference backend only'),
 'HelperNetworkSession.swift':(5,179,'agent/core distinct PID and same boot; journal/recovery/heartbeat ownership'),
 'ObservedHelperNetworkRuntime.swift':(35,85,'core root or agent uid; observed probes still delegated'),
 'HelperNetworkIPC.swift':(98,110,'Contracts are not live helper/signing approval proof')}
 app=[]
 for name,(a,b,why) in app_ranges.items():
  p=ROOT/'Sources/TidewayCore'/name;current=p.read_bytes();data=current
  snap=EVIDENCE/'source-observations'/name;snap.parent.mkdir(parents=True,exist_ok=True)
  if snap.exists():data=snap.read_bytes()
  else:snap.write_bytes(data)
  ls=data.decode().splitlines();assert b<=len(ls)
  app.append({'path':str(p.relative_to(ROOT)),'snapshot':str(snap.relative_to(ROOT)),'sha256':sha(data),'line_start':a,'line_end':b,'excerpt':'\n'.join(ls[a-1:b]),'meaning':why,'current_as_of_sha256':sha(current),'current_matches_snapshot':current==data,'evidence_level':'Preserved App source observation, not runtime; owner T1-B may change current source; snapshot never overwritten'})
 patches=[]
 for rel in ['Vendor/patches/sing-box-v1.14.0-libproc-owner.patch','Vendor/patches/sing-v0.9.0-beta.4-udp-source.patch']:
  data=(ROOT/rel).read_bytes();patches.append({'path':rel,'sha256':sha(data),'status':'retained; neither applied nor removed nor compatibility-tested'})
 facts=[
  {'id':'native-options','refs':['libbox_tun','tun_getters','tun_defaults','tun_ranges','daemon_options','command','check'],'fact':'Full native Go options, limited gomobile getters, stock daemon overrides and explicit App takeover template are separate contracts. Empty DNSMode defaults hijack; no implicit disabled mapping. Check/Start stock effective options may differ even for identical raw bytes.','proposal':'Preserve raw/structured user model, explicit overlay provenance and effective options; check/start same prepared result or thin native adapter with complete options. No new API implemented.'},
  {'id':'close-reload','refs':['command','daemon_lifecycle','close_receipt','attached','setup'],'fact':'CommandServer.Close closes command transport/subscribers but not core instance; CloseService ignores instance.Close error, reports IDLE/nil. Reload closes old core first, ignores close error, has no built-in rollback; interrupted can return nil. Package globals/Setup side effects prohibit assumed isolation.','proposal':'One native worker generation/core; CloseService -> independently observed resource reconciliation -> close transport. A successful callback/status alone cannot prove cleanup. Verify running/status/restore policy. No constructors invoked.'},
  {'id':'control-wire','refs':['command','daemon_auth'],'fact':'Existing App HTTP grpc-web Bearer differs from libbox native gRPC x-command-secret; daemon native gRPC Bearer is another contract. Same proto subset is insufficient wire/API-version compatibility proof.','proposal':'Version-aware native gRPC client or explicit bridge to same core instance; never second core for control/metrics.'},
  {'id':'resource-owners','refs':['libbox_tun','darwin_tun','darwin_routes','dns','mixed_proxy','network_reset','close_receipt'],'fact':'Platform retains original TUN fd while core receives dup. After dupFd the stock wrapper directly returns tun.New; supplied Darwin fd configure failure directly returns error without explicit fd close in that branch. This is a source cleanup gap, not an observed leak. Raw native routes differ from supplied-fd path. Route replacement/partial failure/update cleanup and DNS cache flush require evidence; DNS transport, OS DNS/cache and system proxy have separate owners.','proposal':'Adapter/worker must explicitly own dup-fd cleanup across construction failure and independently reconcile resources after swallowed Close errors. One writer per scope, generation callbacks, original/applied journal and compare-before-restore; same core owner for helper intent/API/heartbeat. Raw=false A/AAAA limitation explicit.'},
  {'id':'callbacks','refs':['platform','libbox_platform','libbox_monitor_owner','libbox_owner','network'],'fact':'Native platform contract includes PID; libbox owner callback copies uid/name/path/packages without PID. Wi-Fi permission wrapper no-op; neighbor close passes nil. Existing observer is incomplete adapter evidence.','proposal':'Explicit required TUN/DNS/monitor/interface/Wi-Fi/process/neighbor/bridge/notification/shell lifecycle and permissions. Missing App adapter is not OS unsupported.'},
  {'id':'libproc-patch','refs':['mixed','cache','darwin_owner','libbox_owner'],'fact':'New UDP OriginDestination and sysctl owner snapshots partially overlap patch intent; TCP physical endpoint/lookup network, libproc fallback and uid-only/no-path handling are not equivalent. Old fallback rejects root/cross-user/ambiguity.','proposal':'Retain patch; plan exact v1.14.2 compatibility diff and controlled source/process tests later. No application/build/dry-run performed.'},
  {'id':'udp-patch','refs':['socks_handshake','socks_bind','socks_packet'],'fact':'New handshake fixes actual UDP peer metadata but wrapper accepts changing peers, lacks TCP-peer/first-peer lock and exposes batch/waiter paths. Error close/release differs from old patch.','proposal':'Retain patch; require source-IP/port/fast-path/reply/cleanup and process-source controlled proof before declaring full replacement.'},
  {'id':'cache-parity','refs':['daemon_options','cache_force','cache_graph','cache_register','cache_initialize','cache_constructor','cache_start','cache_close','cache_box_close'],'fact':'Daemon check New/Close has no PlatformLogWriter and never Start. Start passes s, forcing cache plus traffic/clash-mode services even if cache Enabled=false. Cache constructor does not open DB; Initialize can create/open/lock/reset/delete persistence and clean buckets. Normal close closes handle without unlink/join here. Same raw bytes/config digest do not imply equal graph or persistence side effects.','proposal':'Include backend-induced service graph, persistence path/namespace/access/cleanup policy in prepared check/start parity and ownership. Subsequent DB creation/reset/deletion/schema effects require separate applicable authorization; current package never invokes them. Preserve native M.'},
  {'id':'configuration-snapshots','refs':['snapshot_call','snapshot_save','snapshot_copy','snapshot_oom','snapshot_crash','setup'],'fact':'Stock libbox saves raw input to fixed configuration.json before parse/override/start, optionally copying it into power/OOM/crash reports. Requested creation modes0666/0777 and Chown/Write errors are ignored; no helper-level redaction/atomic replacement/generation binding. Actual contents/permissions unknown. Failed/stale-candidate snapshot is a source-based possibility, not a runtime observation or applied-options receipt.','proposal':'Treat raw configuration/report snapshot as sensitive persistence with explicit retention, access/redaction and generation policy. Capture effective options separately. Do not call stock Setup/start/report helpers under source-only authorization; no actual config/key/report access.'}]
 matrix=[
  {'backend':'executable','current':'Existing App managed process baseline; raw native options/build/platform dependencies remain field-specific','missing':'Native platform callbacks when needed, candidate integration/runtime evidence, both patch compatibility','native_options':'Preserve chosen native config; App takeover template explicit opt-in','ownership':'one process/core session; helper scoped resource mutations','permissions':'raw utun/PF/preference privilege and actual helper approvals/signing later; no universal NE entitlement assumption'},
  {'backend':'thin native adapter','current':'Native Go adapter.PlatformInterface source contract; full *tun.Options/PID extension point','missing':'native host/IPC/callback lifecycle, build/ABI integration, effective options proof','native_options':'Proposed best fit for full Go options where gomobile surface lacks fields; not implemented','ownership':'proposed separate NativeCoreWorker respects current distinct agent/core PID','permissions':'selected resources/platform services; verify prerequisites at dependent device stage'},
  {'backend':'libbox','current':'Gomobile platform callbacks and native gRPC command service source','missing':'complete adapter/native gRPC/auth/version integration, override parity, CloseService path, narrowed getters/PID gaps','native_options':'stock nonnil override rewrites first TUN AutoRedirect/packages and optional OOM; no wholesale auto_route/dns_mode rewrite in that layer','ownership':'one instance/context in separate worker; original platform fd vs core dup; package globals prohibit assumed independent sessions','permissions':'NE usage/distribution and helper/raw routes are distinct; actual entitlement/signing/helper/TUN unverified'}]
 matrix[2]['missing']+=', backend-induced cache/graph and sensitive configuration snapshot ownership, dup-fd failure cleanup'
 save(EVIDENCE/'backend-review.json',{'format':'s0-a3-backend-review-v1','as_of':now(),'source':source,'refs':refs,'app_observations':app,'patches':patches,'facts':facts,'matrix':matrix,'runtime':'unverified','R01_S4_S6':'unverified','core_invocations':0,'sole_core_constraint':True,'child_review_parent_checked':True,'profile':'Child Sol/max requested/tool accepted; T0 reported native turn_context verification. Parent did not directly inspect child runtime events.'})
 print(len(source),'fixed-source anchors;',len(app),'App source observations; backend matrix saved')

if __name__=='__main__':main()
