import Foundation
import Network
import SystemConfiguration
import CoreWLAN

package protocol NativeNetworkWiFiReader: Sendable {
    func read(interface: String, at uptime: Double) -> NativeNetworkWiFiSample
}
/// Permission is an explicit, already-readable parent input. No location requests, scan, association or writes.
package final class NativeNetworkNoPromptWiFiReader: NativeNetworkWiFiReader, @unchecked Sendable {
    private let permission: @Sendable () -> NativeNetworkPermission
    package init(permission: @escaping @Sendable () -> NativeNetworkPermission = { .unknown }) { self.permission = permission }
    package func read(interface: String, at uptime: Double) -> NativeNetworkWiFiSample {
        let value = permission()
        guard value == .alreadyAuthorized else {
            let reason: NativeNetworkReason = switch value {
                case .denied: .permissionDenied; case .restricted: .permissionRestricted; case .notDetermined: .permissionNotDetermined
                case .unsupported: .unsupportedWiFi; default: .redactedWiFi
            }
            return .unknown(reason, permission:value, uptime:uptime)
        }
        guard let wifi = CWWiFiClient.shared().interface(withName:interface) else { return .unknown(.wifiReadFailure, permission:value, uptime:uptime) }
        return .init(permission:value, ssid:wifi.ssid().map { .init(known:$0) } ?? .init(unknown:.redactedWiFi),
            bssid:wifi.bssid().map { .init(known:$0) } ?? .init(unknown:.redactedWiFi), uptime:uptime, source:.coreWLAN)
    }
}
private final class NativeNetworkStoreContext {
    weak var source: NativeNetworkOSCaptureSource?
    let generation: UUID
    init(source: NativeNetworkOSCaptureSource, generation: UUID) { self.source=source; self.generation=generation }
}
/// Read-only source. One SCDynamicStoreCopyMultiple per capture, with a timestamped retained NWPath sample.
/// This is source consistency, not a claim of atomic hardware state across Network/SystemConfiguration/Wi-Fi.
package final class NativeNetworkOSCaptureSource: NativeNetworkCaptureSource, @unchecked Sendable {
    private let queue = DispatchQueue(label:"local.tideway.private.network-source")
    private let key = DispatchSpecificKey<Bool>()
    private let wifiReader: any NativeNetworkWiFiReader
    private var monitor: NWPathMonitor?
    private var store: SCDynamicStore?
    private var generation: UUID?
    private var deliver: (@Sendable (NativeNetworkCapture) -> Void)?
    private var path: NWPath?
    private var pathUptime: Double?
    private var sequence: UInt64 = 0
    package init(wifiReader: any NativeNetworkWiFiReader = NativeNetworkNoPromptWiFiReader()) {
        self.wifiReader=wifiReader; queue.setSpecific(key:key,value:true)
    }
    private func serial(_ action:()->Void) {
        if DispatchQueue.getSpecific(key:key)==true { action() } else { queue.sync(execute:action) }
    }
    package func start(generation: UUID, deliver: @escaping @Sendable (NativeNetworkCapture) -> Void) {
        serial {
            guard self.generation == nil else { return }
            self.generation=generation; self.deliver=deliver; sequence=0; path=nil; pathUptime=nil
            let box=NativeNetworkStoreContext(source:self,generation:generation)
            var context=SCDynamicStoreContext(version:0,info:Unmanaged.passUnretained(box).toOpaque(),retain:{ pointer in
                UnsafeRawPointer(Unmanaged<NativeNetworkStoreContext>.fromOpaque(pointer).retain().toOpaque())
            },release:{ pointer in Unmanaged<NativeNetworkStoreContext>.fromOpaque(pointer).release() },copyDescription:nil)
            store=SCDynamicStoreCreate(nil,"local.tideway.private.network-source" as CFString,{ _,keys,info in
                guard let info else { return }
                let context=Unmanaged<NativeNetworkStoreContext>.fromOpaque(info).takeUnretainedValue()
                context.source?.capture(generation:context.generation,cause:.storeCallback,changed:Set(keys as? [String] ?? []))
            },&context)
            if let store {
                let success=SCDynamicStoreSetNotificationKeys(store,["State:/Network/Global/IPv4","State:/Network/Global/IPv6"] as CFArray,
                    ["State:/Network/Service/.*/IPv[46]","State:/Network/Service/.*/DNS","State:/Network/Service/.*/Proxies",
                     "Setup:/Network/Service/.*/Interface","State:/Network/Interface/.*/Link","State:/Network/Interface/.*/AirPort"] as CFArray)
                    && SCDynamicStoreSetDispatchQueue(store,queue)
                if !success { self.store=nil }
            }
            let monitor=NWPathMonitor(); self.monitor=monitor
            monitor.pathUpdateHandler={ [weak self] path in
                guard let self, self.generation==generation else { return }
                self.path=path; self.pathUptime=ProcessInfo.processInfo.systemUptime
                self.capture(generation:generation,cause:.pathCallback,changed:[])
            }
            monitor.start(queue:queue)
            capture(generation:generation,cause:.initial,changed:[])
        }
    }
    package func stop() {
        serial {
            generation=nil; deliver=nil; monitor?.cancel(); monitor=nil
            if let store { SCDynamicStoreSetDispatchQueue(store,nil) }; store=nil; path=nil; pathUptime=nil
        }
    }
    package func refresh() { queue.async { [weak self] in if let self, let generation=self.generation { self.capture(generation:generation,cause:.requestedRefresh,changed:[]) } } }
    deinit { monitor?.cancel(); if let store { SCDynamicStoreSetDispatchQueue(store,nil) } }
    private func capture(generation: UUID, cause: NativeNetworkCause, changed: Set<String>) {
        guard self.generation==generation, let deliver, sequence < .max else { return }
        let began=ProcessInfo.processInfo.systemUptime
        let all=store.flatMap { SCDynamicStoreCopyMultiple($0,["State:/Network/Global/IPv4","State:/Network/Global/IPv6"] as CFArray,
            ["State:/Network/Service/.*/IPv[46]","Setup:/Network/Service/.*/Interface","State:/Network/Interface/.*/Link",
             "State:/Network/Service/.*/DNS","State:/Network/Service/.*/Proxies"] as CFArray) as? [String:Any] }
        var state: NativeNetworkReadState = store == nil ? .unavailable : all == nil ? .readFailure : .readable
        let values=all ?? [:]
        func dictionary(_ key:String)->[String:Any] { values[key] as? [String:Any] ?? [:] }
        let v4=dictionary("State:/Network/Global/IPv4"),v6=dictionary("State:/Network/Global/IPv6")
        let global=v4["PrimaryInterface"] != nil ? v4:v6
        var services: [String:PhysicalNetworkService]=[:]
        if values.count > 1024 { state = .resourceLimit }
        for key in values.keys.sorted().prefix(1024) where key.hasPrefix("State:/Network/Service/") && (key.hasSuffix("/IPv4") || key.hasSuffix("/IPv6")) {
            let pieces=key.split(separator:"/"); guard pieces.count==5 else { continue }
            let id=String(pieces[3]),detail=dictionary(key),setup=dictionary("Setup:/Network/Service/"+id+"/Interface")
            guard let interface=detail["InterfaceName"] as? String ?? setup["DeviceName"] as? String else { continue }
            if dictionary("State:/Network/Interface/"+interface+"/Link")["Active"] as? Bool == false { continue }
            let previous=services[id]
            services[id] = .init(id:id,interface:interface,addresses:Array(Set((previous?.addresses ?? [])+(detail["Addresses"] as? [String] ?? []))),
                router:previous?.router ?? detail["Router"] as? String)
        }
        var kinds: [String:String]=[:],wifi: [String:NativeNetworkWiFiSample]=[:]
        for interface in path?.availableInterfaces ?? [] {
            kinds[interface.name] = switch interface.type {
                case .wifi:"wifi"; case .wiredEthernet:"ethernet"; case .cellular:"cellular"; case .loopback:"loopback"; default:"other"
            }
            if interface.type == .wifi { wifi[interface.name]=wifiReader.read(interface:interface.name,at:began) }
        }
        // Do not fingerprint arbitrary dictionaries: proxy authorization/userinfo/body data is excluded.
        // Parent writer receipts must use this exact allowlist to prove before/after effects.
        var hashes: [String:String]=[:]
        for key in values.keys.sorted().prefix(1024) {
            do { hashes[key]=try NativeNetworkComponentFingerprint.digest(key:key,dictionary:dictionary(key)) }
            catch { state = .resourceLimit }
        }
        let finished=ProcessInfo.processInfo.systemUptime
        if finished < began || finished-began > 5 { state = .incoherent }
        let pathState: NativeNetworkReadState = path == nil ? .unavailable : (pathUptime.map { finished < $0 } ?? true) ? .incoherent : .readable
        sequence += 1
        deliver(.init(generation:generation,sequence:sequence,capturedAt:Date(),uptime:finished,origin:.osProducer,cause:cause,
            pathState:pathState,storeState:state,satisfied:path.map { $0.status == .satisfied },
            primaryService:global["PrimaryService"] as? String,primaryInterface:global["PrimaryInterface"] as? String,
            services:Array(services.values).sorted { $0.id < $1.id },interfaceKinds:kinds,wifi:wifi,changedKeys:changed,componentSHA256:hashes))
    }
}
