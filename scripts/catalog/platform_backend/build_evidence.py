"""Read fixed public source bytes and emit a research catalogue. Never execute source."""
import json,re
from pathlib import Path
from common import ROOT,OUT,EVIDENCE,BOX,baseline,read,save,sha,blob,stamp

CLIENT='9f828a26c8ef437ffc0660693acf794a1649bd5e'
old=read(ROOT/'docs/evidence/v3-s0-a3/backend-review.json')
acq=read(EVIDENCE/'acquisition.json')
refs={}
def ref(key,path,start=1,end=None,repo=None,commit=None,remote=None,kind='production-source',direction='source contract / consumer',platform='fixed build/platform conditions; execution unverified'):
 p=ROOT/path;data=p.read_bytes();lines=data.decode('utf-8').splitlines()
 if end is None:end=len(lines)
 assert 1<=start<=end<=len(lines),(key,start,end,len(lines))
 value={'id':key,'local_path':path,'line_start':start,'line_end':end,'excerpt':'\n'.join(lines[start-1:end]),'bytes':len(data),'sha256':sha(data),'git_blob_sha1':blob(data) if kind=='production-source' else None,'repository':repo,'commit':commit,'path':remote,'direction':direction,'platform':platform,'evidence_level':'source only; no constructor/check/start/compile or network/resource execution','kind':kind}
 if repo and commit and remote:value['url']=f'https://github.com/{repo}/blob/{commit}/{remote}#L{start}'
 refs[key]=value
 return key

baseline()
for alias,n in old['refs'].items():
 r=old['source'][n];key='A3.'+alias
 value=ref(key,r['local_path'],r['line_start'],r['line_end'],'SagerNet/'+('sing-box' if r['repository']=='sing-box' else 'sing-tun' if r['repository']=='tun' else r['repository']),r['commit'],r['path'],direction=r['role'])
 assert refs[value]['sha256']==r['sha256'] and refs[value]['git_blob_sha1']==r['git_blob_sha1']
 assert refs[value]['excerpt']==r['excerpt']
for row in acq:
 data=(ROOT/row['local_path']).read_bytes();assert sha(data)==row['sha256'] and len(data)==row['bytes']
 if row['expected_git_blob']:assert blob(data)==row['expected_git_blob']
 path=row['local_path'];prefix=str(OUT.relative_to(ROOT))+'/'
 assert path.startswith(prefix)
 key='NEW.'+path[len(prefix):]
 raw=row['url'].split('/')
 repo=commit=remote=None
 if raw[2]=='raw.githubusercontent.com':
  repo='/'.join(raw[3:5]);commit=raw[5];remote='/'.join(raw[6:])
  assert len(commit)==40,'fixed raw source/recipe/manifest commit required'
 ref(key,path,repo=repo,commit=commit,remote=remote,kind=row['kind'],direction=row['reason'])
 refs[key]['acquired_UTC']=row['acquired_UTC'];refs[key]['retrieval_URL']=row['url']
 if repo:refs[key]['git_blob_sha1']=blob(data)
 if not repo:refs[key]['url']=row['url']

# Existing production sources are read only; find their immutable provenance in
# the accepted dependency locks and source anchors, rather than refetching them.
lock=read(ROOT/'Vendor/candidates/sing-box-1.14.2/refinements/s0-a3/dependency-lock.json')
addendum=read(ROOT/'docs/evidence/v3-s0-a4/backend-source-addendum.json')
core_tree=read(ROOT/'Vendor/candidates/sing-box-1.14.2/metadata/tree.json')
tun_tree=read(ROOT/'Vendor/candidates/sing-box-1.14.2/refinements/s0-a3/metadata/tun/tree.json')
sing_tree=read(ROOT/'Vendor/candidates/sing-box-1.14.2/refinements/s0-a2/metadata/sing-tree.json')
assert core_tree['sha']==BOX and not core_tree['truncated']
assert not tun_tree['truncated']
nodes=[]
def walk(v):
 if isinstance(v,dict):
  if 'local_path' in v and 'sha256' in v:nodes.append(v)
  for x in v.values():walk(x)
 elif isinstance(v,list):
  for x in v:walk(x)
walk(addendum)
def inherited(key,path,start=1,end=None,repo='sing-box'):
 data=(ROOT/path).read_bytes()
 if repo in ['tun','sing']:
  target='SagerNet/sing-tun' if repo=='tun' else 'SagerNet/sing';commit=lock['repositories'][repo]['commit'];remote=path.split('/source/'+repo+'/',1)[1]
  matches=[r for r in lock['repositories'][repo]['files'] if r['path']==remote]
 else:
  target='SagerNet/sing-box';commit=BOX
  remote=path.split('/upstream/',1)[1] if '/upstream/' in path else path.split('/source/sing-box/',1)[1]
  matches=[]
 matches += [r for r in old['source']+nodes if r.get('local_path')==path]
 valid=[r for r in matches if r['sha256']==sha(data) and r.get('git_blob_sha1')==blob(data)]
 tree=tun_tree if repo=='tun' else sing_tree if repo=='sing' else core_tree
 match=[x for x in tree['tree'] if x['path']==remote and x['type']=='blob']
 assert valid or (len(match)==1 and match[0]['sha']==blob(data)),('no accepted provenance',path)
 return ref(key,path,start,end,target,commit,remote,direction='fixed accepted source; extra bounded callback/return-object readback')

U='Vendor/candidates/sing-box-1.14.2/upstream/'
A3='Vendor/candidates/sing-box-1.14.2/refinements/s0-a3/source/'
A4='Vendor/candidates/sing-box-1.14.2/refinements/s0-a4/source/'
for key,path,repo in [
 ('native-platform',U+'adapter/platform.go','sing-box'),('stock-platform',U+'experimental/libbox/platform.go','sing-box'),
 ('stock-wrapper',U+'experimental/libbox/service.go','sing-box'),('tun-getters',U+'experimental/libbox/tun.go','sing-box'),
 ('native-options',A3+'tun/tun.go','tun'),('platform-options',U+'option/tun_platform.go','sing-box'),
 ('server-options',U+'option/outbound.go','sing-box'),
 ('libbox-neighbor',U+'experimental/libbox/neighbor.go','sing-box'),
 ('command-handler',A3+'sing-box/experimental/libbox/command_server.go','sing-box'),
 ('monitor-wrapper',U+'experimental/libbox/monitor.go','sing-box'),('monitor-darwin',A3+'tun/monitor_darwin.go','tun'),
 ('monitor-contract',A3+'tun/monitor.go','tun'),('tun-inbound',U+'protocol/tun/inbound.go','sing-box'),
 ('control-interface',A3+'sing/common/control/bind_finder.go','sing'),
 ('monitor-shared',A3+'tun/monitor_shared.go','tun'),('network-manager',U+'route/network.go','sing-box'),
 ('api-server',U+'service/api/server.go','sing-box'),('api-web',U+'service/api/web_bridge.go','sing-box'),
 ('bridge-backend',A3+'sing-box/protocol/bridge/backend_darwin.go','sing-box'),
 ('shell-backend',U+'protocol/tailscale/tailssh/session_platform.go','sing-box'),
 ('stack-system',A4+'tun/stack_system.go','tun'),('stack-mixed',A4+'tun/stack_mixed.go','tun'),('stack-gvisor',A4+'tun/stack_gvisor.go','tun'),
 ('stack-selector',A4+'tun/stack.go','tun'),
 ]:inherited('FIXED.'+key,path,repo=repo)

# Preserved App snapshots are observations, not a new implementation or runtime proof.
for i,r in enumerate(old['app_observations']):
 ref('APP.'+Path(r['path']).stem,r['snapshot'],r['line_start'],r['line_end'],kind='preserved-App-source',direction=r['meaning'])
 assert refs['APP.'+Path(r['path']).stem]['sha256']==r['sha256']
ref('APP.ProductRuntime.readiness','docs/evidence/v3-s0-a3/source-observations/ProductRuntime.swift',445,454,kind='preserved-App-source',direction='App readiness GetVersion.string(1), not API request headers; exact retained snapshot')
ref('APP.HelperNetworkSession.identity','docs/evidence/v3-s0-a3/source-observations/HelperNetworkSession.swift',5,22,kind='preserved-App-source',direction='HelperNetworkOwner distinct agent/core WorkerIdentity and agent.pid != core.pid; declaration plus validation guard, not actual PID execution')

def method_lines(path,type_name):
 lines=(ROOT/path).read_text().splitlines();start=next(i for i,x in enumerate(lines) if x.strip()==f'type {type_name} interface {{')
 end=next(i for i in range(start+1,len(lines)) if lines[i]=='}')
 out=[]
 for i in range(start+1,end):
  x=lines[i].strip();m=re.match(r'(\w+)\(',x)
  if m:out.append({'method':m[1],'signature':x,'line':i+1})
 return out

apple_key='NEW.source/apple-core-client/Library/Network/ExtensionPlatformInterface.swift'
P=refs[apple_key]['local_path'];plines=(ROOT/P).read_text().splitlines()
def apple_anchor(name):
 # Swift names are observations of consumer source, not proof of the generated ABI.
 name={'UsePlatformAutoDetectInterfaceControl':'usePlatformAutoDetectControl','AutoDetectInterfaceControl':'autoDetectControl','OpenTun':'openTun','SendNotification':'send','CancelNotification':'cancelNotification'}.get(name,name[0].lower()+name[1:])
 hits=[i+1 for i,x in enumerate(plines) if re.search(r'func '+re.escape(name)+r'\(',x)]
 return hits

groups={
 'Initialize':'context','UsePlatformAutoDetectInterfaceControl':'bind','AutoDetectInterfaceControl':'bind',
 'UsePlatformInterface':'tun','OpenInterface':'tun','ProcessPlatformOptions':'tun',
 'UsePlatformDefaultInterfaceMonitor':'monitor','CreateDefaultInterfaceMonitor':'monitor',
 'UsePlatformNetworkInterfaces':'interfaces','NetworkInterfaces':'interfaces','UnderNetworkExtension':'NE','NetworkExtensionIncludeAllNetworks':'NE',
 'ClearDNSCache':'dns','RequestPermissionForWIFIState':'wifi','ReadWIFIState':'wifi','UsePlatformWIFIMonitor':'wifi',
 'UsePlatformConnectionOwnerFinder':'owner','FindConnectionOwner':'owner','UsePlatformNotification':'notification','SendNotification':'notification','CancelNotification':'notification',
 'MyInterfaceAddress':'tun','UsePlatformNeighborResolver':'neighbor','StartNeighborMonitor':'neighbor','CloseNeighborMonitor':'neighbor',
 'UsePlatformShell':'shell','CheckPlatformShell':'shell','OpenShellSession':'shell','LookupUser':'shell','LookupSFTPServer':'shell','ReadSystemSSHHostKey':'shell','TailscaleHostname':'shell',
 'UsePlatformBridge':'bridge','CreateBridge':'bridge'}
stock_rules={
 'Initialize':'assigns mutable wrapper.networkManager; no per-generation identity check',
 'UsePlatformAutoDetectInterfaceControl':'forward bool','AutoDetectInterfaceControl':'int→int32 FD; forwards callback',
 'UsePlatformInterface':'constant true','OpenInterface':'reject nonempty IncludeUID/ExcludeUID/IncludeAndroidUser; BuildAutoRouteRanges(true); OpenTun→query name→register→dup→tun.New; original and duplicate owners differ',
 'ProcessPlatformOptions':'returns nil without applying options',
 'UsePlatformDefaultInterfaceMonitor':'constant true','CreateDefaultInterfaceMonitor':'returns wrapper; Start/Close delegate to supplied host listener callbacks',
 'UsePlatformNetworkInterfaces':'constant true','NetworkInterfaces':'iterator→native interface; addresses MustParsePrefix; flags/MTU/DNS/gateway/metered fields consumed',
 'UnderNetworkExtension':'forward UnderNetworkExtension','NetworkExtensionIncludeAllNetworks':'forward IncludeAllNetworks',
 'ClearDNSCache':'forward void; no result/error receipt', 'RequestPermissionForWIFIState':'returns nil; no permission API',
 'ReadWIFIState':'drops ctx; nil callback result→empty WIFIState','UsePlatformWIFIMonitor':'constant true',
 'UsePlatformConnectionOwnerFinder':'constant true','FindConnectionOwner':'UseProcFS cached at creation; procfs branch UID-only; other forwards 5 tuple; copies UID/name/path/packages, omits ProcessID',
 'UsePlatformNotification':'constant true','SendNotification':'forwards same fields','CancelNotification':'forwards identifier/typeID',
 'MyInterfaceAddress':'stored original tun address slice','UsePlatformNeighborResolver':'constant true',
 'StartNeighborMonitor':'wraps entries, filters malformed IP/MAC; forwards listener', 'CloseNeighborMonitor':'passes nil to host instead of original listener',
 'UsePlatformShell':'forward bool','CheckPlatformShell':'forward error','OpenShellSession':'native int UID/GID/groups→int32; env slice→iterator; returns session; no wrapper duplication',
 'LookupUser':'int32 UID/GID/groups→native int; error forwarded','LookupSFTPServer':'forward string/error',
 'ReadSystemSSHHostKey':'string→[]byte/error; declaration only, never invoke or read key material in this package',
 'TailscaleHostname':'forward string','UsePlatformBridge':'forward bool',
 'CreateBridge':'BridgeOptions int/uint32→int32 and addresses→strings; wrapper returns same session FD without duplication'}
native_to_stock={'OpenInterface':['OpenTun','RegisterMyInterface'],'ProcessPlatformOptions':[], 'Initialize':[],
 'CreateDefaultInterfaceMonitor':['StartDefaultInterfaceMonitor','CloseDefaultInterfaceMonitor'],
 'NetworkInterfaces':['GetInterfaces'],'NetworkExtensionIncludeAllNetworks':['IncludeAllNetworks'],
 'FindConnectionOwner':['UseProcFS','FindConnectionOwner'],'MyInterfaceAddress':[]}
apple_state={
 'context':'ExtensionProvider creates one platform instance and LibboxCommandServer; shared wrapper Initialize belongs to Go layer',
 'bind':'source returns false / no-op; usePlatformAutoDetectControl spelling needs fixed generated-binding verification',
 'tun':'NE consumer OpenTun; MTU/address/DNS/routes gated by auto_route, HTTP proxy outside that guard; no raw consumer established; prefs alter effective settings; KVC/fallback FD is nonpublic strategy',
 'monitor':'NWPathMonitor start waits first update without timeout; close cancel/nil; no queue join or generation token observed',
 'interfaces':'NWPathMonitor availableInterfaces; sets Name/Index/Type only; other declared fields not assigned here',
 'NE':'UnderNE true; IncludeAllNetworks tvOS false, otherwise override preference/default false',
 'dns':'clearDNSCache clears/reapplies NE settings; ignores completion error; LocalDNSTransport nil; no OS-wide cache-flush proof',
 'wifi':'macOS AppExtension CoreWLAN; macOS SystemExtension UserService→CoreWLAN; nil/error/timeout means unavailable, actual permission unverified',
 'owner':'macOS SystemExtension RootHelper→ConnectionOwnerLookup→Darwin finder; macOS AppExtension throws Not implemented; returned libbox owner has no PID',
 'notification':'macOS SystemExtension UserService; other non-tvOS UNUserNotificationCenter; tvOS no-op; submitted != visible',
 'neighbor':'macOS SystemExtension RootHelper/anonymous XPC callback; other branch no-op; close suppresses helper errors; wrapper host close receives nil listener',
 'shell':'macOS shell selector true only SystemExtension; JAILBREAK branch true; helper session FD; LookupSFTPServer unsupported in !JAILBREAK branch (ordinary macOS build); macOS TailscaleHostname empty; host-key declaration never invoked/read',
 'bridge':'selector: macOS SystemExtension / JAILBREAK true; CreateBridge implementation compileguard macOS or JAILBREAK has no Variant guard. Swift duplicates handoff FD and session.Close closes same duplicate also handed to Go tun; repeated-close attempts source-derived, execution unverified. Swift reads 5 bridge option fields, not RuleIndex/RouteTable; normal Darwin producer currently leaves those zero, arbitrary caller not covered'}
exe_state={
 'context':'no external PlatformInterface registered in the inspected executable path; native box/network constructor ownership',
 'bind':'native interface-bind/default-route control; external callback not injectable into an unmodified executable',
 'tun':'native Darwin utun/options path; platform TUN proxy options not equivalent to raw mixed-inbound system proxy; full field/platform constraints remain',
 'monitor':'native Darwin route monitor/default monitor; background AF_ROUTE error can follow Start nil; Close without join; default timer stop not observed',
 'interfaces':'native interface finder/network manager path; exact values require runtime evidence',
 'NE':'native executable path is not an NE-host callback instance; no automatic NE matchDomains implementation',
 'dns':'native core DNS/cache/reset path; no NE host callback or system DNS restoration proof',
 'wifi':'Darwin !linux&&!windows Wi-Fi monitor stub returns os.ErrInvalid; not implemented by official executable',
 'owner':'native Darwin finder source returns UID/path, not ProcessID; protected libproc-owner patch remains untested for 1.14.2',
 'notification':'no externally supplied platform notification callback; native source/build behavior cannot prove App Notification Center display',
 'neighbor':'native default/build path rather than Apple XPC callback; no host callback values proved',
 'shell':'native/default tailscale shell path and build/permissions apply; no Apple helper callback automatically available',
 'bridge':'native Darwin bridge backend, different from Apple helper callback; resources and privileges unverified'}

native=[]
for r in method_lines(U+'adapter/platform.go','PlatformInterface'):
 name=r['method'];group=groups[name]
 stock=native_to_stock.get(name,[name] if name not in ['UsePlatformInterface','UsePlatformDefaultInterfaceMonitor','UsePlatformNetworkInterfaces','RequestPermissionForWIFIState','UsePlatformWIFIMonitor','UsePlatformConnectionOwnerFinder','UsePlatformNotification','UsePlatformNeighborResolver'] else [])
 consumer=apple_state[group]
 if name=='LookupUser':consumer='macOS or JAILBREAK directly getpwnam/getgrouplist (847–890), not SystemExtension-only; nil/name-not-found/group-error throws; UID/GID/groups produced'
 native.append(dict(r,group=group,source_ref='FIXED.native-platform',direction='native core→platform; selector return chooses callback/default, Initialize stores manager',stock_mapping=stock,stock_behavior=stock_rules[name],stock_ref='FIXED.stock-wrapper',official_Apple_consumer=consumer,official_Apple_method_lines={x:apple_anchor(x) for x in stock},Apple_ref=apple_key,existing_App='separate ManagedCore executable supervisor/control plus scoped helper; no adapter.PlatformInterface implementation in inspected App source snapshots',App_refs=['APP.ManagedCore','APP.CoreAPI','APP.HelperNetworkSession'],official_executable=exe_state[group],thin_adapter='proposed; preserve exact native signature/full Options and per-generation context; host implementation/build/runtime missing',PID_FD_context_Close='see payload-contracts.json and internal-contract.json; returned-object ownership distinct from selector presence',runtime='unverified'))
assert len(native)==34 and len({r['method'] for r in native})==34
lib=[]
for r in method_lines(U+'experimental/libbox/platform.go','PlatformInterface'):
 name=r['method'];associated=[x['method'] for x in native if name in x['stock_mapping']]
 if name=='LocalDNSTransport':desc='baseContext uses nonnil transport to replace local DNS registration; nil keeps ordinary core path; ExchangeContext completion/cancel required'
 elif name=='RegisterMyInterface':
  associated=['OpenInterface'];desc='associated setup hook invoked by wrapper OpenInterface after name/dup; not native MyInterfaceAddress getter mapping; host receives TUN name for registration'
 else:desc='; '.join(stock_rules[x] for x in associated) or 'stock host callback; no corresponding native selector declaration'
 apple_description='; '.join(x['official_Apple_consumer'] for x in native if x['method'] in associated)
 if name=='LocalDNSTransport':apple_description='returns nil (663–665); no custom local-DNS transport installed by this consumer'
 if name=='UseProcFS':apple_description='returns false (274–276); fixed at wrapper creation, not native PID provider'
 if name=='RegisterMyInterface':apple_description='macOS SystemExtension helper setup hook (642–648); suppresses helper error with try?; not MyInterfaceAddress getter'
 lib.append(dict(r,source_ref='FIXED.stock-platform',direction='Go libbox→supplied host; returned session Close is core→host; listener Update callbacks separately host→Go',native_mapping=associated,mapping_kind='associated OpenInterface setup hook' if name=='RegisterMyInterface' else 'direct callback or native wrapper projection',behavior=desc,Apple_consumer_lines=apple_anchor(name),Apple_behavior=apple_description,Apple_ref=apple_key,status='declaration and selected official source consumer established; fixed framework ABI/build/runtime unverified'))
assert len(lib)==27
handlers=[]
for r in method_lines(A3+'sing-box/experimental/libbox/command_server.go','CommandServerHandler'):
 handlers.append(dict(r,source_ref='FIXED.command-handler',direction='CommandServer/platformHandler→supplied lifecycle/UI host; not existing CoreAPI wire',Apple_consumer_lines=apple_anchor(r['method']),Apple_ref=apple_key,scope='lifecycle/proxy status and toggle, debug/crash/SSH agent; source only; no call executed',thin_adapter='proposed private lifecycle protocol; do not add/alter existing public API'))
assert len(handlers)==7
getters=[]
for r in method_lines(U+'experimental/libbox/tun.go','TunOptions'):
 swift={'IsHTTPProxyEnabled':'isHTTPProxyEnabled'}.get(r['method'],r['method'][0].lower()+r['method'][1:])
 hits=[i+1 for i,x in enumerate(plines[:224]) if re.search(r'\.'+swift+r'\(',x)]
 getters.append(dict(r,source_ref='FIXED.tun-getters',direction='platform consumer→libbox Options projection; not native denominator',Apple_OpenTun_use_lines=hits,Apple_ref=apple_key,status='concrete consumer call observed' if hits else 'exposed by Go but not called by this fixed Apple OpenTun consumer; retain native field/gap'))
assert len(getters)==20
save(EVIDENCE/'callback-catalog.json',{'format':'s0-backend-1-complete-callbacks-v1','native_count':34,'libbox_count':27,'handler_count':7,'tun_getter_count':20,'native':native,'libbox':lib,'CommandServerHandler':handlers,'TunOptions':getters,'U_M':'native source/GUI coverage unchanged; no getter or candidate binary tag subset used as denominator','runtime':'none executed; source catalog only'})

def members(path,type_name,kind='struct'):
 lines=(ROOT/path).read_text().splitlines();start=next(i for i,x in enumerate(lines) if x.strip()==f'type {type_name} {kind} {{');end=next(i for i in range(start+1,len(lines)) if lines[i]=='}')
 out=[]
 for i in range(start+1,end):
  x=lines[i].strip()
  if x and not x.startswith('//'):out.append({'declaration':x,'line':i+1})
 return out
payloads=[]
def payload(label,key,type_name,kind='struct',policy='preserve original native representation; no execution'):
 operations=[]
 for n,line in enumerate((ROOT/refs[key]['local_path']).read_text().splitlines()):
  match=re.match(r'^func \([^)]*\b'+re.escape(type_name)+r'\) (\w+)\(',line)
  if match:operations.append({'method':match[1],'signature':line.rstrip().removesuffix(' {'),'line':n+1})
 payloads.append({'name':label,'declaration_type':type_name,'source_ref':key,'kind':kind,'members':members(refs[key]['local_path'],type_name,kind),'operations':operations,'policy':policy})
for t in ['BridgeOptions','BridgeSession','PlatformUser','FindConnectionOwnerRequest','ConnectionOwner','Notification','SystemProxyStatus']:
 payload('native.'+t,'FIXED.native-platform',t,'interface' if t=='BridgeSession' else 'struct')
for t in ['BridgeOptions','BridgeSession','PlatformUser','ConnectionOwner','InterfaceUpdateListener','NetworkInterface','WIFIState','NeighborUpdateListener','Notification']:
 payload('libbox.'+t,'FIXED.stock-platform',t,'interface' if t in ['BridgeSession','InterfaceUpdateListener','NeighborUpdateListener'] else 'struct')
payload('native.tun.Options','FIXED.native-options','Options',policy='all native/internal/EXP fields enumerated; platform applicability retains original source conditions; this is not a GUI edit nor permission to use unsafe/internal values')
payload('native.tun.Tun','FIXED.native-options','Tun','interface',policy='io.ReadWriter + Name/Start/Close/UpdateRouteOptions; all required by any proposed packetFlow-backed adapter')
payload('native.tun.DarwinTUN','FIXED.native-options','DarwinTUN','interface',policy='Tun plus BatchRead/BatchWrite; optional fast path is conditional')
payload('native.tun.GVisorTun','FIXED.stack-gvisor','GVisorTun','interface',policy='Tun plus WritePacket and NewEndpoint mandatory for gvisor; Mixed type-asserts this too; ReadWriter-only is insufficient')
payload('native.tun.DefaultInterfaceMonitor','FIXED.monitor-contract','DefaultInterfaceMonitor','interface',policy='Start/Close/DefaultInterface/Android flags/register-unregister callback token/own-interface registration; cancellation and drain receipts are additional proposed private ownership, not existing methods')
payload('native.tun.NetworkUpdateMonitor','FIXED.monitor-contract','NetworkUpdateMonitor','interface')
payload('native.NetworkManager','NEW.source/sing-box/adapter/network.go','NetworkManager','interface')
payload('native.Lifecycle','NEW.source/sing-box/adapter/lifecycle.go','Lifecycle','interface',policy='borrowed NetworkManager embeds Start(stage StartStage)/Close; core retains lifecycle ownership, platform Initialize must not close it; StartStage enum source includes initialize/start/post-start/started')
payload('native.NetworkInterface','NEW.source/sing-box/adapter/network.go','NetworkInterface',policy='embedded control.Interface carries Index/MTU/Name/HardwareAddr/Flags/Addresses; Type/DNSServers/Gateways/Expensive/Constrained also retained; exact declaration is source proof, full producer values/runtime remain unverified')
payload('native.WIFIState','NEW.source/sing-box/adapter/network.go','WIFIState')
payload('native.control.Interface','FIXED.control-interface','Interface')
payload('native.control.InterfaceFinder','FIXED.control-interface','InterfaceFinder','interface')
payload('native.ShellSession','NEW.source/sing-box/adapter/tailscale.go','ShellSession','interface',policy='master FD plus Resize/Signal/WaitExit/Close; platform shell consumer duplicates FD separately; not OpenTun/Bridge ownership')
payload('libbox.ShellSession','NEW.source/sing-box/experimental/libbox/ssh_shell.go','ShellSession','interface')
payload('native.NeighborEntry','NEW.source/sing-box/adapter/neighbor.go','NeighborEntry')
payload('native.NeighborUpdateListener','NEW.source/sing-box/adapter/neighbor.go','NeighborUpdateListener','interface')
payload('libbox.LocalDNSTransport','A3.dns','LocalDNSTransport','interface',policy='Raw/Lookup/Exchange with ExchangeContext completion and context cancellation; no live DNS exchange')
payload('libbox.ExchangeContext','A3.dns','ExchangeContext',policy='private context/message/addresses/error with OnCancel(Func), Success(string), RawSuccess(bytes), ErrorCode/ErrnoCode(int32); caller cancel is not proof of host goroutine drain')
payload('native.TunPlatformOptions','FIXED.platform-options','TunPlatformOptions')
payload('native.HTTPProxyOptions','FIXED.platform-options','HTTPProxyOptions')
payload('native.HTTPProxyOptions.ServerOptions','FIXED.server-options','ServerOptions',policy='embedded native Server string and ServerPort uint16; libbox getter int32 conversion preserved and range errors not hidden')
payload('libbox.SystemProxyStatus','NEW.source/sing-box/experimental/libbox/command_types.go','SystemProxyStatus',policy='direct handler return Available/Enabled bool; same fields as native but not one identical declaration/type')
for name in ['StringIterator','Int32Iterator']:
 payload('libbox.'+name,'NEW.source/sing-box/experimental/libbox/iterator.go',name,'interface',policy='original Len int32/HasNext bool/Next string or int32; consume bounded snapshots, not a native GUI denominator; no live iterator executed')
payload('libbox.NetworkInterfaceIterator','FIXED.stock-platform','NetworkInterfaceIterator','interface')
payload('libbox.NeighborEntry','FIXED.libbox-neighbor','NeighborEntry',policy='Address/MacAddress/Hostname strings; native parsed IP/MAC representation remains separate; malformed entries filtered by stock wrapper')
payload('libbox.NeighborEntryIterator','FIXED.libbox-neighbor','NeighborEntryIterator','interface')
payload('libbox.RoutePrefix','FIXED.tun-getters','RoutePrefix',policy='private address/prefix plus Address()string/Prefix()int32/Mask()string/String()string methods; Swift address/prefix/mask consumer retained, not field-only proof')
payload('libbox.RoutePrefixIterator','FIXED.tun-getters','RoutePrefixIterator','interface')
payload('libbox.Func','A3.dns','Func','interface',policy='Invoke() error used by ExchangeContext.OnCancel; error result is not propagated by observed Go callback goroutine; cancellation/drain remains separate')
unresolved=[{'name':'libbox.StringBox','usage_source_ref':'FIXED.tun-getters','usage_lines':[21,98,99],'Apple_consumer_ref':apple_key,'Apple_consumer_lines':[47,48],'declaration':'unverified: no fixed declaration located in bounded retained production files; do not infer members from Apple .value usage or HEAD','selection_prerequisite':'fixed declaration plus generated framework/binding ABI before full backend selection','runtime':'unverified'}]
save(EVIDENCE/'payload-contracts.json',{'format':'s0-backend-1-original-payloads-v2','payloads':payloads,'unresolved_direct_types':unresolved,'direct_type_closure':'unverified while any unresolved direct type remains; complete retained-list equality alone cannot prove B1 direct-type completeness','scope':'declarations/receiver methods and source behavior only; no credential/key/packet/resource calls','PID':'native ProcessID exists; libbox type/copy drops it; native Darwin finder itself does not populate it; custom full-PID producer needed and protected patch compatibility remains unverified','FD':'integer is process-local; resource identity/transfer/dup/original-owner/close errors require proposed private resource ledger, not implicit ownership','native_NetworkInterface_declaration':'exact fixed native declaration and embedded control.Interface acquired/readback; source contract complete, full-value host producer/runtime still unverified.','BridgeOptions_consumer_gap':'all7 native/libbox fields retained in declarations; Swift reads BridgeName/MTU/Inet4Port/Inet6Port/Interface only. Normal Darwin constructor leaves RuleIndex/RouteTable zero; other caller values are not proved preserved.','native_Options_field_count':len(members(refs['FIXED.native-options']['local_path'],'Options'))})

save(EVIDENCE/'source-refs.json',{'format':'s0-backend-1-source-refs-v1','as_of_UTC':stamp(),'fixed_core_commit':BOX,'fixed_Apple_core_gitlink_commit':CLIENT,'refs':refs,'acquisition_receipts':'acquisition.json','lineage':'core-source-correlation.json','A3_reused_exact_anchors':42,'no_execution':'production text is data; it is never imported/compiled/run'})
print(json.dumps({'refs':len(refs),'native_callbacks':len(native),'stock_callbacks':len(lib),'handler_callbacks':len(handlers),'TunOptions_getters':len(getters),'native_Options_fields':len(members(refs['FIXED.native-options']['local_path'],'Options')),'return_payloads':len(payloads)}))
