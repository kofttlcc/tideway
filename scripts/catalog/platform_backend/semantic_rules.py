# -*- coding: utf-8 -*-
"""Claim-specific semantic guardrails for manually reviewed source anchors.

This is an evidence checker, not a general truth or runtime verifier. Each rule
requires decisive source fragments in that claim's actual selected excerpts;
whole-file existence and equal bytes alone cannot satisfy a rule. Whitespace
is collapsed only for comparison; the preserved source excerpts stay verbatim.
"""
P='NEW.source/apple-core-client/Library/Network/ExtensionPlatformInterface.swift'
EP='NEW.source/apple-core-client/Library/Network/ExtensionProvider.swift'
DOC='NEW.official-docs/'
CI='NEW.source/sing-box/.github/workflows/build.yml'
RULES={
'C01':[
 ('FIXED.native-platform',['type PlatformInterface interface {','CreateBridge(options BridgeOptions) (BridgeSession, error)']),
 ('FIXED.stock-platform',['type PlatformInterface interface {','OpenTun(options TunOptions) (int32, error)','LookupUser']),
 ('FIXED.command-handler',['type CommandServerHandler interface {','ConnectSSHAgent() (int32, error)']),
 ('FIXED.tun-getters',['GetHTTPProxyMatchDomain() StringIterator','GetDNSMode() *StringBox']),
 ('FIXED.native-options',['type Options struct {','EXP_MultiPendingPackets bool','EXP_SendMsgX bool'])],
'C02':[
 ('FIXED.stock-wrapper',['UsePlatformInterface() bool { return true','ProcessPlatformOptions(options option.TunPlatformOptions) error { return nil','UsePlatformDefaultInterfaceMonitor() bool { return true','UsePlatformNetworkInterfaces() bool { return true','UsePlatformWIFIMonitor() bool { return true','UsePlatformConnectionOwnerFinder() bool { return true','UsePlatformNotification() bool { return true','UsePlatformNeighborResolver() bool { return true','unsupported uid options','unsupported android_user option'])],
'C03':[
 ('FIXED.native-platform',['type ConnectionOwner struct {','ProcessID uint32','UserId int32']),
 ('FIXED.stock-platform',['type ConnectionOwner struct {','UserId int32','ProcessPath string'],['ProcessID']),
 ('FIXED.stock-wrapper',['FindConnectionOwner','UserId:','ProcessPath:'],['ProcessID:']),
 ('A3.darwin_owner',['owner := &adapter.ConnectionOwner{','UserId: entry.uid','owner.ProcessPath = processPath'],['ProcessID:'])],
'C04':[
 ('NEW.source/sing-box/common/settings/wifi_stub.go',['//go:build !linux && !windows','NewWIFIMonitor','return nil, os.ErrInvalid']),
 ('NEW.source/sing-box/common/settings/wifi.go',['ReadWIFIState(ctx context.Context) adapter.WIFIState'])],
'C05':[
 (P,['if options.getAutoRoute() {','settings.mtu','settings.dnsSettings','settings.ipv4Settings','settings.ipv6Settings','if options.isHTTPProxyEnabled() {','autoRouteUseSubRangesByDefault','excludeAPNs','excludeDefaultRoute']),
 (EP,['public struct OverridePreferences','systemProxyEnabled: Bool = true','excludeAPNsRoute: Bool = false'])],
'C06':[(P,['if options.isHTTPProxyEnabled() {','NEProxyServer(address: options.getHTTPProxyServer(), port: Int(options.getHTTPProxyServerPort()))','proxySettings.httpServer = proxyServer','proxySettings.httpsServer = proxyServer','if systemProxyEnabled {','if excludeAPNs {','bypassDomains.append("push.apple.com")','if !bypassDomains.isEmpty {','proxySettings.exceptionList = bypassDomains','if !matchDomains.isEmpty {','proxySettings.matchDomains = matchDomains'])],
'C07':[(P,['LibboxDNSModeDisabled','let hasDefaultRoute = ipv4Routes.contains','"0.0.0.0"','if !hasDefaultRoute {','dnsSettings?.matchDomains = [""]','dnsSettings?.matchDomainsNoSearch = true'],['let hasDefaultRoute = ipv6Routes'])],
'C08':[
 (DOC+'networkextension--neproxysettings--matchdomains.md',['destination host name of a HTTP connection shares a suffix','Otherwise the proxy settings will not be used']),
 (DOC+'networkextension--nednssettings--matchdomains.md',['“split DNS”','empty string','default route','list is ignored'])],
'C09':[(DOC+'technotes--tn3120-expected-use-cases-for-network-extension-packet-tunnel-providers.md',['remote VPN server','Unsupported uses','Do not use a packet tunnel provider to intercept all DNS traffic','Do not use a packet tunnel provider to host a network listener or proxy server'])],
'C10':[
 (P,['packetFlow.value(forKeyPath: "socket.fileDescriptor")','LibboxGetTunnelFileDescriptor()','Missing file descriptor']),
 (DOC+'networkextension--nepackettunnelprovider--packetflow.md',['receive IP packets routed to the tunnel’s virtual interface','inject IP packets into the networking stack']),
 ('A3.libbox_tun',['dupFd, err := dup(int(tunFd))','options.FileDescriptor = dupFd','return tun.New(*options)'])],
'C11':[
 (EP,['ExtensionProvider: NEPacketTunnelProvider','platformInterface = ExtensionPlatformInterface(self)']),
 ('NEW.source/apple-core-client/Extension/PacketTunnelProvider.swift',['PacketTunnelProvider: ExtensionProvider']),
 ('NEW.source/apple-core-client/SystemExtension/PacketTunnelProvider.swift',['PacketTunnelProvider: ExtensionProvider']),
 ('NEW.source/apple-core-client/SystemExtension/main.swift',['Variant.useSystemExtension = true','NEProvider.startSystemExtensionMode()'])],
'C12':[(P,['let semaphore = DispatchSemaphore(value: 0)','semaphore.wait()','nwMonitor?.cancel()','nwMonitor = nil','interface.name = it.name','interface.index = Int32(it.index)','interface.type = LibboxInterfaceTypeWIFI'],['interface.mtu =','interface.setAddresses','semaphore.wait(timeout:'])],
'C13':[
 (P,['self.tunnel.setTunnelNetworkSettings(nil) { _ in','self.tunnel.setTunnelNetworkSettings(networkSettings) { _ in','localDNSTransport()','nil']),
 ('FIXED.stock-wrapper',['RequestPermissionForWIFIState() error { return nil']),
 ('A3.check',['LocalDNSTransport(); localTransport != nil','newPlatformTransport'])],
'C14':[
 (P,['#if os(macOS)','if Variant.useSystemExtension {','RootHelperClient.shared.findConnectionOwner','Not implemented']),
 ('NEW.source/apple-core-client/Library/Network/RootHelperXPC.swift',['(proxy as! RootHelperProtocol).findConnectionOwner']),
 ('NEW.source/apple-core-client/HelperService/RootHelperService.swift',['ConnectionOwnerLookup.find(','processPath: result.processPath']),
 ('NEW.source/apple-core-client/Library/Network/ConnectionOwnerLookup.swift',['LibboxFindConnectionOwner(','processPath: result.processPath']),
 ('A3.libbox_owner',['process.FindDarwinConnectionOwner','UserId: owner.UserId','ProcessPath: owner.ProcessPath'],['ProcessID:'])],
'C15':[
 (P,['#elseif os(macOS)','if Variant.useSystemExtension {','UserServiceClient.shared.readWIFIState()','CWWiFiClient.shared().interface()','interface.ssid()','interface.bssid()']),
 ('NEW.source/apple-core-client/Library/Network/UserServiceXPC.swift',['no UserService connection','DispatchTime.now() + .seconds(5)','semaphore.wait(timeout: timeout) == .timedOut','return nil']),
 ('NEW.source/apple-core-client/Library/Network/UserServiceEndpointPublisher.swift',['CWWiFiClient.shared()','reply(ssid, bssid, nil)'])],
'C16':[(P,['usePlatformShell() -> Bool { #if os(macOS) return Variant.useSystemExtension','usePlatformBridge() -> Bool { #if os(macOS) return Variant.useSystemExtension','lookupSFTPServer','lookupSFTPServer is not supported on Apple platforms','tailscaleHostname() -> String { #if os(iOS) || os(tvOS)','readSystemSSHHostKey','lookupUser','getpwnam(username)','getgrouplist'])],
'C17':[
 (P,['dup(handshake.fileHandle.fileDescriptor)','try? handshake.fileHandle.close()','fileDescriptor: tunFd','func fileDescriptor() -> Int32 { tunFileDescriptor','Darwin.close(tunFileDescriptor)']),
 ('FIXED.bridge-backend',['FileDescriptor: session.FileDescriptor()','EXP_ExternalConfiguration: true','b.tunInterface.Close()','_ = b.session.Close()'],['dup(']),
 ('A3.darwin_tun',['if options.FileDescriptor == 0 {','tunFd = options.FileDescriptor','os.NewFile(uintptr(tunFd), "utun")','if t.options.EXP_ExternalConfiguration {','err := t.tunFile.Close()'])],
'C18':[( 'NEW.source/sing-box/protocol/bridge/service_darwin.go',['createBridgeTun(s.mtu)','s.tunFileDescriptor = tunFileDescriptor','_ = unix.Close(s.tunFileDescriptor)','s.tunFileDescriptor = -1','unix.Socket(unix.AF_SYSTEM, unix.SOCK_DGRAM, 2)'])],
'C19':[
 ('FIXED.shell-backend',['syscall.Dup(int(session.MasterFD()))','common.Close(s.master, s.session)']),
 ('NEW.source/sing-box/adapter/tailscale.go',['type ShellSession interface {','MasterFD() int32','Resize(rows int32, cols int32) error','Signal(signal int32) error','WaitExit() (int32, error)','Close() error']),
 ('NEW.source/sing-box/experimental/libbox/ssh_shell.go',['type ShellSession interface {','MasterFD() int32','WaitExit() (int32, error)'])],
'C20':[
 ('A3.darwin_tun',['if options.FileDescriptor == 0 {','tunFd = options.FileDescriptor','err := configure(tunFd, options.EXP_MultiPendingPackets, batchSize) if err != nil { return nil, err }','t.setRoutes()','E.Errors(t.unsetRoutes(), t.tunFile.Close())']),
 ('A3.darwin_routes',['func (t *NativeTun) setRoutes() error','errors.Is(err, unix.EEXIST)','t.routeSet = true','func (t *NativeTun) unsetRoutes() error','if !t.routeSet { return nil'])],
'C21':[
 ('A3.snapshot_call',['saveConfigSnapshot(configContent)','s.StartedService.StartOrReloadService']),
 ('A3.snapshot_save',['os.WriteFile(snapshotPath, []byte(configContent), 0o666)','chownReport(snapshotPath)']),
 ('A3.snapshot_copy',['os.WriteFile(filePath, content, 0o666)','os.MkdirAll(path, 0o777)','os.Chown(path, sUserID, sGroupID)']),
 ('A3.setup',['sBasePath string','sWorkingPath string','sCommandServerSecret string','func Setup(options *SetupOptions) error']),
 ('A3.daemon_lifecycle',['s.lifecycleAccess.Lock()','s.newInstance(ctx, profileContent, options)']),
 ('A3.daemon_options',['parseConfig(ctx, profileContent)'])],
'C22':[
 ('A3.daemon_options',['func (s *StartedService) CheckConfig','box.New(box.Options{','instance.Close()','PlatformLogWriter: s']),
 ('A3.cache_force',['experimentalOptions.CacheFile.Enabled || options.PlatformLogWriter != nil','needCacheFile = true']),
 ('A3.cache_graph',['if needCacheFile {','cachefile.New(','service.MustRegister[adapter.CacheFile]','internalServices = append(internalServices, cacheFile)']),
 ('A3.cache_start',['case adapter.StartStateInitialize:','os.O_RDWR|os.O_CREATE','bbolt.Open','filemanager.Remove','DeleteBucket']),
 ('A3.cache_close',['func (c *CacheFile) Close() error','return db.Close()'],['Remove(','Wait('])],
'C23':[
 ('A3.command',['func (s *CommandServer) Close()','s.grpcServer.Stop()','s.StartedService.Close()','s.oomRecorder.Close()','s.powerManager.Close()'],['CloseService(']),
 ('A3.daemon_lifecycle',['_ = oldInstance.Close()','s.newInstance(ctx, profileContent, options)','s.serviceStatusSubscriber.Close()']),
 ('A3.close_receipt',['_ = instance.Close()','s.updateStatus(ServiceStatus_IDLE)','return nil'])],
'C24':[
 ('NEW.source/sing/service/context.go',['registry.Clone()']),
 ('NEW.source/sing/service/registry.go',['maps.Copy(serviceTypes, r.serviceTypes)']),
 ('FIXED.command-handler',['platformWrapper := &platformInterfaceWrapper{','service.MustRegister[adapter.PlatformInterface](ctx, platformWrapper)']),
 ('A3.daemon_options',['ctx = service.ExtendContext(ctx)','instance.Close()']),
 ('A3.cache_force',['platformInterface.Initialize(networkManager)']),
 ('FIXED.stock-wrapper',['w.networkManager = networkManager']),
 ('FIXED.network-manager',['r.interfaceMonitor.Close()']),
 ('FIXED.monitor-wrapper',['m.iif.CloseDefaultInterfaceMonitor(m)'])],
'C25':[
 ('FIXED.api-server',['daemon.NewAttachedService(s.ctx)','daemon.NewServer(s.startedService, s.options.Secret)','h2c.NewHandler']),
 ('FIXED.api-web',['contentTypeGRPCWeb','b.grpcServer.ServeHTTP(response, grpcRequest)']),
 ('A3.daemon_auth',['NewServer(startedService *StartedService, secret string)','md.Get("authorization")','strings.CutPrefix(values[0], "Bearer ")']),
 ('A3.attached',['instance := attachInstance(ctx)','s.instance = instance']),
 ('APP.CoreAPI',['application/grpc-web+proto','"Bearer "+secret'])],
'C26':[
 ('A3.command',['md.Get("x-command-secret")','s.grpcServer = grpc.NewServer(serverOptions...)']),
 ('A3.attached',['StartOrReloadService and CloseService must not be called on an attached service']),
 ('APP.CoreAPI',['application/grpc-web+proto','"Bearer "+secret'])],
'C27':[
 ('FIXED.monitor-darwin',['go m.loopUpdate()','listen network update:','unix.Socket(unix.AF_ROUTE, unix.SOCK_RAW, 0)','close(m.done)']),
 ('FIXED.monitor-shared',['time.AfterFunc(time.Second, m.postCheckUpdate)','func (m *defaultInterfaceMonitor) Close() error','m.networkMonitor.UnregisterCallback'],['checkUpdateTimer.Stop()'])],
'C28':[
 ('FIXED.native-options',['io.ReadWriter','UpdateRouteOptions(tunOptions Options) error','type DarwinTUN interface {','BatchWrite(buffers []*buf.Buffer) error']),
 ('FIXED.stack-gvisor',['type GVisorTun interface {','WritePacket(pkt *stack.PacketBuffer) (int, error)','NewEndpoint() (stack.LinkEndpoint, stack.NICOptions, error)','options.Tun.(GVisorTun)']),
 ('FIXED.stack-mixed',['system.(*System).tun.(GVisorTun)']),
 ('FIXED.stack-system',['s.tun.(DarwinTUN)','s.batchLoopDarwin(darwinTUN)','PacketOffset'])],
'C29':[(CI,['go run ./cmd/internal/build_libbox -target apple','git submodule update --init --recursive clients/apple',"github.ref == 'refs/heads/stable' && github.event_name != 'workflow_dispatch'",'git checkout main',"github.ref == 'refs/heads/testing'",'git checkout dev','actions/download-artifact@v4','update_apple_version'])],
'C30':[
 ('APP.HelperNetworkSession.identity',['public let agent:WorkerIdentity','public let core:WorkerIdentity','agent.pid != core.pid']),
 ('APP.ManagedCore',['OwnedChild(binary:binary,arguments:["check","-c","stdin"])','child.stopAndReap()']),
 ('APP.ProductRuntime',['core.start(','core.stop()']),
 ('APP.TakeoverConfiguration',['preparedInbound(assignedInterface:String)','"type":"tun"','"auto_route":false','"dns_mode":"disabled"'])],
'C31':[
 ('FIXED.native-options',['func (o *Options) Inet4DNSAddress()','if len(o.Inet4Address) == 0','if len(o.DNSAddress) > 0','HasNextAddress(o.Inet4Address[0], 1)','o.Inet6Address[0], " for DNS"']),
 ('FIXED.stack-selector',['checkAddr = checkAddr.Next()','return prefix.Contains(checkAddr)'])],
'C32':[
 (P,['options.bridgeName','options.mtu','options.inet4Port','options.inet6Port','options.interface'],['options.ruleIndex','options.routeTable']),
 ('FIXED.stock-wrapper',['RuleIndex: int32(options.RuleIndex)','RouteTable: int32(options.RouteTable)']),
 ('FIXED.bridge-backend',['session, err := b.platform.CreateBridge(adapter.BridgeOptions{','Interface: b.boundInterface, })'],['RuleIndex:','RouteTable:'])],
'C33':[
 ('A3.daemon_lifecycle',['const APIVersion = 4','Version: C.Version','ApiVersion: APIVersion']),
 ('APP.ProductRuntime.readiness',['private func ready(_ api:CoreAPI)','api.call("GetVersion").string(1)'],['string(2)','apiVersion'])],
'C34':[( 'FIXED.tun-inbound',['tunOptions := t.tunOptions','t.platformInterface.OpenInterface(&tunOptions, t.platformOptions)','t.tunOptions.Name = tunOptions.Name','TunOptions: t.tunOptions'])],
'C35':[( 'A3.dns',['func (p *platformTransport) Close() error { return nil','func (p *platformTransport) Reset() { }','go func() { exchangeErr := p.iif.Exchange','go func() { lookupErr := p.iif.Lookup','case <-ctx.Done():','func (c *ExchangeContext) OnCancel(callback Func) { go func() {','callback.Invoke()'])],
}

def compact(text):
 return ' '.join(text.split())

def verify_semantics(claim):
 rules=RULES[claim['id']]
 for rule in rules:
  key,fragments=rule[:2];absent=rule[2] if len(rule)>2 else []
  selected=[b['excerpt'] for b in claim['bindings'] if b['ref']==key]
  assert selected,('missing decisive binding',claim['id'],key)
  text=compact('\n'.join(selected))
  for fragment in fragments:
   assert compact(fragment) in text,('semantic fragment absent from selected lines',claim['id'],key,fragment)
  for fragment in absent:
   assert compact(fragment) not in text,('contradictory fragment in selected lines',claim['id'],key,fragment)
 return len(rules)
