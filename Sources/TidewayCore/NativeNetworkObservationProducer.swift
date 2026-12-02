import Foundation

private final class NativeNetworkInbox: @unchecked Sendable {
    let lock = NSLock()
    var generation: UUID?
    var pending: [NativeNetworkCapture] = []
    var overflowLatest: NativeNetworkCapture?
    var scheduled = false
    var dropped: UInt64 = 0
    var stale: UInt64 = 0
}
/// All state/output is serialized. stop() is a publication barrier, including reentrant handler stop.
package final class NativeNetworkObservationProducer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "local.tideway.private.network-producer")
    private let queueKey = DispatchSpecificKey<Bool>()
    private let source: any NativeNetworkCaptureSource
    private let now: @Sendable () -> Double
    private let limits: NativeNetworkProducerLimits
    private let inbox = NativeNetworkInbox()
    private var generation: UUID?
    private var handler: (@Sendable (NativeNetworkObservationReceipt) -> Void)?
    private var sequence: UInt64
    private var sourceSequence: UInt64 = 0
    private var previousCapture: NativeNetworkCapture?
    private var previousSnapshot: NetworkSnapshot?
    private var lastEffectivePhysicalSourceKnown = false
    private var lastReceipt: NativeNetworkObservationReceipt?
    private var ownership: NativeNetworkOwnership?
    private var mutations: [UUID: NativeNetworkMutationEvidence] = [:]
    private var counters: [NativeNetworkReason: UInt64] = [:]
    package init(source: any NativeNetworkCaptureSource, limits: NativeNetworkProducerLimits = .init(),
                 initialSequence: UInt64 = 0, uptime: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime }) throws {
        guard (1...256).contains(limits.maximumPendingCaptures), (1...64).contains(limits.maximumMutations),
              limits.maximumSampleAgeSeconds.isFinite, (0.1...30).contains(limits.maximumSampleAgeSeconds)
        else { throw TidewayError.invalid("network producer limits") }
        self.source = source; self.limits = limits; now = uptime; sequence = initialSequence
        queue.setSpecific(key: queueKey, value: true)
    }
    private func serialized<T>(_ body: () throws -> T) rethrows -> T {
        if DispatchQueue.getSpecific(key: queueKey) == true { return try body() }
        return try queue.sync(execute: body)
    }
    private func count(_ reason: NativeNetworkReason) { counters[reason, default: 0] = counters[reason, default: 0] == .max ? .max : counters[reason, default: 0] + 1 }
    package func start(handler: @escaping @Sendable (NativeNetworkObservationReceipt) -> Void) {
        serialized {
            guard generation == nil else { return }
            let id = UUID(); generation = id; self.handler = handler
            sourceSequence = 0; previousCapture = nil; previousSnapshot = nil; lastEffectivePhysicalSourceKnown = false; lastReceipt = nil; mutations.removeAll()
            inbox.lock.withLock { inbox.generation = id; inbox.pending.removeAll(); inbox.overflowLatest = nil }
            source.start(generation: id) { [weak self] capture in self?.enqueue(capture, expected: id) }
        }
    }
    package func stop() {
        serialized {
            guard generation != nil else { return }
            generation = nil; handler = nil; previousCapture = nil; previousSnapshot = nil; lastEffectivePhysicalSourceKnown = false; mutations.removeAll()
            inbox.lock.withLock { inbox.generation = nil; inbox.pending.removeAll(); inbox.overflowLatest = nil }
            source.stop(); count(.stopped)
        }
    }
    deinit { source.stop() }
    package func refresh() { serialized { if generation != nil { source.refresh() } } }
    package func synchronize() { serialized {} }
    package func updateOwnership(_ next: NativeNetworkOwnership) throws {
        try serialized {
            guard next.interfaces.count <= 16, next.interfaces.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 128 && !$0.contains("/") }),
                  NativeAutomationCodec.validSHA(next.evidenceSHA256), ownership == nil || next.revision > ownership!.revision
            else { throw TidewayError.invalid("network ownership receipt") }
            ownership = next
        }
    }
    package func noteOwnMutation(_ proof: NativeNetworkMutationEvidence) throws {
        try serialized {
            func componentKey(_ key: String) -> Bool {
                if proof.component == .appDNS { return key.hasSuffix("/DNS") }
                if proof.component == .appProxy { return key.hasSuffix("/Proxies") }
                let owned = ownership?.interfaces ?? []
                if owned.contains(where: { key == "State:/Network/Interface/"+$0+"/Link" }) { return true }
                return previousCapture?.services.contains(where: { owned.contains($0.interface)
                    && ["State:/Network/Service/"+$0.id+"/IPv4","State:/Network/Service/"+$0.id+"/IPv6"].contains(key) }) ?? false
            }
            guard generation != nil, [.appDNS,.appProxy,.appUTUN].contains(proof.component),
                  NativeAutomationCodec.validSHA(proof.physicalSnapshotSHA256), NativeAutomationCodec.validSHA(proof.writerReceiptSHA256),
                  !proof.before.isEmpty, proof.before.count <= 16, Set(proof.before.keys) == Set(proof.after.keys),
                  proof.before.values.allSatisfy(NativeAutomationCodec.validSHA), proof.after.values.allSatisfy(NativeAutomationCodec.validSHA),
                  proof.before != proof.after, proof.before.keys.allSatisfy({ $0.utf8.count <= 512 }),
                  proof.before.keys.allSatisfy(componentKey),
                  proof.issuedUptime.isFinite, proof.issuedUptime >= 0, proof.expiresUptime.isFinite, proof.issuedUptime <= now(),
                  proof.expiresUptime > now(), proof.expiresUptime - proof.issuedUptime <= 30,
                  mutations[proof.id] == nil, mutations.count < limits.maximumMutations
            else { throw TidewayError.invalid("network mutation receipt") }
            mutations[proof.id] = proof
        }
    }
    private func enqueue(_ capture: NativeNetworkCapture, expected: UUID) {
        let schedule = inbox.lock.withLock { () -> Bool in
            guard inbox.generation == expected else { inbox.stale = inbox.stale == .max ? .max : inbox.stale + 1; return false }
            if inbox.overflowLatest != nil || inbox.pending.count >= limits.maximumPendingCaptures {
                if inbox.overflowLatest != nil { inbox.dropped = inbox.dropped == .max ? .max : inbox.dropped + 1 }
                inbox.overflowLatest = capture
            } else { inbox.pending.append(capture) }
            guard !inbox.scheduled else { return false }; inbox.scheduled = true; return true
        }
        if schedule { queue.async { [weak self] in self?.drain() } }
    }
    private func drain() {
        while true {
            let next = inbox.lock.withLock { () -> (NativeNetworkCapture, Bool)? in
                if !inbox.pending.isEmpty { return (inbox.pending.removeFirst(), false) }
                if let latest = inbox.overflowLatest { inbox.overflowLatest = nil; return (latest, true) }
                inbox.scheduled = false; return nil
            }
            guard let (capture, gap) = next else { return }; publish(capture, gap: gap)
        }
    }
    private func publish(_ capture: NativeNetworkCapture, gap: Bool) {
        guard let generation, capture.generation == generation, handler != nil else { count(.staleGeneration); return }
        guard capture.sequence > sourceSequence else { count(.staleSequence); return }
        sourceSequence = capture.sequence
        guard sequence < .max else { count(.sequenceExhausted); stop(); return }
        let received = now(); var reasons: [NativeNetworkReason] = gap ? [.queueOverflow] : []
        let age = received - capture.uptime
        let fresh = received.isFinite && received >= 0 && capture.uptime.isFinite && capture.uptime >= 0 && age >= 0 && age <= limits.maximumSampleAgeSeconds
        if !fresh { reasons.append(age < 0 ? .clockRollback : .expiredSample) }
        let bounded = capture.services.count <= 128 && capture.componentSHA256.count <= 1024 && capture.changedKeys.count <= 64
            && capture.interfaceKinds.count <= 32 && capture.wifi.count <= 16
            && capture.services.allSatisfy { $0.id.utf8.count <= 512 && $0.interface.utf8.count <= 128 && $0.addresses.count <= 16
                && $0.addresses.allSatisfy({ $0.utf8.count <= 128 }) && ($0.router?.utf8.count ?? 0) <= 512 }
            && capture.changedKeys.allSatisfy { $0.utf8.count <= 512 }
            && capture.componentSHA256.allSatisfy { $0.key.utf8.count <= 512 && NativeAutomationCodec.validSHA($0.value) }
            && capture.interfaceKinds.allSatisfy { $0.key.utf8.count <= 128 && ["wifi","ethernet","cellular","loopback","other"].contains($0.value) }
            && (capture.primaryService?.utf8.count ?? 0) <= 512 && (capture.primaryInterface?.utf8.count ?? 0) <= 128
            && capture.capturedAt.timeIntervalSince1970.isFinite && (0..<32_503_680_000).contains(capture.capturedAt.timeIntervalSince1970)
        if !bounded { reasons.append(.resourceLimit) }
        let sourceOriginKnown = capture.origin == .osProducer || capture.origin == .syntheticFixture
        if !sourceOriginKnown { reasons.append(.unknownChangeOrigin) }
        let readable = sourceOriginKnown && fresh && bounded && capture.storeState == .readable && capture.pathState == .readable && capture.satisfied != nil
        if capture.storeState != .readable || capture.pathState != .readable { reasons.append(.sourceReadFailure) }
        let service = readable ? PhysicalServiceResolver.select(primaryService: capture.primaryService,
            primaryInterface: capture.primaryInterface, ownInterfaces: ownership?.interfaces ?? [], services: capture.services) : nil
        let kind = service.flatMap { capture.interfaceKinds[$0.interface] }
        let physicalKnown = readable && service != nil && ["wifi","ethernet","cellular"].contains(kind ?? "")
        if readable && service == nil { reasons.append(.ambiguousPhysicalService) }
        if service != nil && !physicalKnown { reasons.append(.unclassifiedInterface) }
        var wifi = service.flatMap { capture.wifi[$0.interface] } ?? .unknown(.unsupportedWiFi, permission: .unsupported, uptime: capture.uptime)
        if !fresh || !wifi.uptime.isFinite || wifi.uptime > capture.uptime || received < wifi.uptime || received - wifi.uptime > limits.maximumSampleAgeSeconds {
            wifi = .unknown(.expiredSample, permission: wifi.permission, uptime: capture.uptime)
        } else if wifi.permission != .alreadyAuthorized {
            let reason: NativeNetworkReason = switch wifi.permission {
                case .denied: .permissionDenied; case .restricted: .permissionRestricted; case .notDetermined: .permissionNotDetermined
                case .unsupported: .unsupportedWiFi; default: .redactedWiFi
            }
            wifi = .unknown(reason, permission: wifi.permission, uptime: wifi.uptime)
        } else if wifi.source == .unavailable
            || (wifi.source == .syntheticFixture && capture.origin != .syntheticFixture)
            || (wifi.source == .parentReadableInput && !NativeAutomationCodec.validSHA(wifi.evidenceSHA256 ?? "")) {
            wifi = .unknown(.wifiReadFailure, permission: wifi.permission, uptime: wifi.uptime)
        }
        func normalized(_ identity: NativeNetworkWiFiIdentity) -> NativeNetworkWiFiIdentity {
            if let reason = identity.reason { return .init(unknown: reason) }
            guard let text = identity.value else { return .init(unknown: .redactedWiFi) }
            guard !text.isEmpty, text.utf8.count <= 512 else { return .init(unknown: .invalidValue) }
            return identity
        }
        wifi = .init(permission: wifi.permission, ssid: normalized(wifi.ssid), bssid: normalized(wifi.bssid),
            uptime: wifi.uptime, source: wifi.source, evidenceSHA256: wifi.evidenceSHA256)
        for reason in [wifi.ssid.reason,wifi.bssid.reason].compactMap({ $0 }) where !reasons.contains(reason) { reasons.append(reason) }
        func identity(_ value: NativeNetworkWiFiIdentity) -> String? {
            guard let text = value.value, !text.isEmpty, text.utf8.count <= 512 else { return nil }; return text
        }
        let snapshot = NetworkSnapshot(interfaceType: kind, interfaceName: service?.interface,
            addresses: service?.addresses ?? [], router: service?.router, ssid: identity(wifi.ssid), bssid: identity(wifi.bssid),
            satisfied: readable ? capture.satisfied! : false)
        let snapshotSHA = (try? NativeAutomationCodec.encode(snapshot)).map(NativeAutomationCodec.sha)
        var baseline = snapshot; baseline.ssid = nil; baseline.bssid = nil
        var oldBaseline = previousSnapshot; oldBaseline?.ssid = nil; oldBaseline?.bssid = nil
        let knownWiFiChange = previousSnapshot.flatMap { old -> Bool? in
            if let a=old.ssid, let b=snapshot.ssid, a != b { return true }
            if let a=old.bssid, let b=snapshot.bssid, a != b { return true }; return false
        } ?? false
        let tupleChanged = previousSnapshot != nil && (baseline != oldBaseline || knownWiFiChange)
        let before = previousCapture?.componentSHA256 ?? [:]
        let previousSnapshotSHA = previousSnapshot.flatMap { try? NativeAutomationCodec.encode($0) }.map(NativeAutomationCodec.sha)
        var matched: [NativeNetworkMutationEvidence] = []
        for proof in mutations.values.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            if received > proof.expiresUptime { reasons.append(.expiredMutation); continue }
            if fresh && !gap && proof.issuedUptime <= capture.uptime && Set(proof.after.keys).isSubset(of:capture.changedKeys)
                && proof.before.allSatisfy({ before[$0.key] == $0.value })
                && proof.after.allSatisfy({ capture.componentSHA256[$0.key] == $0.value })
                && previousSnapshotSHA == proof.physicalSnapshotSHA256 { matched.append(proof) }
        }
        let expired = mutations.values.filter { received > $0.expiresUptime }.map(\.id)
        for id in expired { mutations.removeValue(forKey: id) }
        var components: Set<NativeAutomationChangeComponent> = []
        var provenance: [NativeNetworkComponentProvenance] = []
        for proof in matched {
            components.insert(proof.component)
            provenance.append(.init(component: proof.component, source: .explicitSelfChange, mutationID: proof.id, evidenceSHA256: proof.writerReceiptSHA256))
            mutations.removeValue(forKey: proof.id)
        }
        let provenOwnKeys = Set(matched.flatMap { $0.after.keys })
        let physicalKeySet = Set(capture.changedKeys.subtracting(provenOwnKeys).filter { key in
            capture.services.contains { service in
                !((ownership?.interfaces ?? []).contains(service.interface))
                && ["wifi","ethernet","cellular"].contains(capture.interfaceKinds[service.interface] ?? "")
                && ["State:/Network/Service/"+service.id+"/IPv4","State:/Network/Service/"+service.id+"/IPv6",
                    "State:/Network/Interface/"+service.interface+"/Link","State:/Network/Interface/"+service.interface+"/AirPort"].contains(key)
            }
        })
        let physicalKeys = !physicalKeySet.isEmpty
        let knownPhysicalEvent = physicalKnown && (previousSnapshot == nil || tupleChanged || physicalKeys || capture.cause == .initial || capture.cause == .requestedRefresh)
        let unprovenKeys = capture.changedKeys.subtracting(provenOwnKeys).subtracting(physicalKeySet)
        let ownedInterfaces = Set(ownership?.interfaces ?? [])
        let isBenignStoreEchoKey: (String) -> Bool = { key in
            if ["State:/Network/Global/IPv4", "State:/Network/Global/IPv6"].contains(key)
                || (key.hasPrefix("Setup:/Network/Service/") && key.hasSuffix("/Interface")) {
                return before[key] != nil && before[key] == capture.componentSHA256[key]
            }
            if key.hasPrefix("State:/Network/Interface/"),
               key.hasSuffix("/Link") || key.hasSuffix("/AirPort") {
                let parts = key.split(separator: "/")
                if parts.count == 5 {
                    let iface = String(parts[3])
                    let ifaceKind = capture.interfaceKinds[iface]
                    return !ownedInterfaces.contains(iface)
                        && (ifaceKind == nil || ifaceKind == "other" || ifaceKind == "loopback")
                }
            }
            return false
        }
        // Keep physical baseline intact when a harmless same-snapshot follow-up (e.g. NWPathMonitor .pathCallback
        // with empty changedKeys or an unchanged auxiliary/global store echo) arrives during debounce.
        let isBenignNoOpFollowUp = physicalKnown
            && !gap
            && previousSnapshot != nil
            && lastEffectivePhysicalSourceKnown
            && !tupleChanged
            && matched.isEmpty
            && !physicalKeys
            && ((capture.cause == .pathCallback && unprovenKeys.isEmpty)
                || (capture.cause == .storeCallback && !unprovenKeys.isEmpty && unprovenKeys.allSatisfy(isBenignStoreEchoKey)))
        let source: NativeAutomationChangeSource
        let mutationID: UUID?
        if knownPhysicalEvent {
            source = .knownPhysical; mutationID = nil; components.insert(.physical)
            reasons.append(tupleChanged ? .physicalTupleChanged : previousSnapshot == nil ? .initialBaseline : capture.cause == .requestedRefresh ? .explicitRefresh : .physicalStoreChanged)
        } else if isBenignNoOpFollowUp {
            source = .knownPhysical; mutationID = nil; components.insert(.physical)
            reasons.append(.explicitRefresh)
        } else if physicalKnown && !tupleChanged && matched.count == 1 && !gap
                    && Set(matched[0].after.keys) == capture.changedKeys && snapshotSHA == matched[0].physicalSnapshotSHA256 {
            source = .explicitSelfChange; mutationID = matched[0].id; reasons.append(.verifiedSelfMutation)
        } else { source = .unknown; mutationID = nil; components.insert(.unknown); reasons.append(.unknownChangeOrigin) }
        if gap { components.insert(.unknown) }
        if knownPhysicalEvent && !unprovenKeys.isEmpty {
            components.insert(.unknown); if !reasons.contains(.unknownChangeOrigin) { reasons.append(.unknownChangeOrigin) }
        }
        struct Evidence: Encodable {
            let generation: UUID, sourceGeneration: UUID
            let sourceSequence: UInt64, sequence: UInt64
            let capturedAt: Date, receivedUptime: Double
            let snapshotSHA256: String?, source: NativeAutomationChangeSource
            let origin: NativeAutomationOrigin, cause: NativeNetworkCause
            let pathState: NativeNetworkReadState, storeState: NativeNetworkReadState
            let wifiSource: NativeNetworkWiFiSource, wifiPermission: NativeNetworkPermission
            let ssidReason: NativeNetworkReason?, bssidReason: NativeNetworkReason?, wifiInputEvidenceSHA256: String?
            let changedKeys: [String], componentSHA256: [String:String], reasons: [NativeNetworkReason]
            let mutations: [NativeNetworkComponentProvenance], ownershipSHA256: String?
        }
        sequence += 1
        let evidence = Evidence(generation:generation, sourceGeneration:capture.generation, sourceSequence:capture.sequence,
            sequence:sequence, capturedAt:capture.capturedAt, receivedUptime:received, snapshotSHA256:snapshotSHA, source:source,
            origin:capture.origin, cause:capture.cause,
            pathState:capture.pathState, storeState:capture.storeState,
            wifiSource:wifi.source, wifiPermission:wifi.permission, ssidReason:wifi.ssid.reason, bssidReason:wifi.bssid.reason,
            wifiInputEvidenceSHA256:wifi.evidenceSHA256, changedKeys:bounded ? capture.changedKeys.sorted():[],
            componentSHA256:bounded ? capture.componentSHA256 : [:], reasons:reasons, mutations:provenance, ownershipSHA256:ownership?.evidenceSHA256)
        let digest = (try? NativeAutomationCodec.encode(evidence)).map(NativeAutomationCodec.sha)
        if source == .knownPhysical { provenance.insert(.init(component:.physical, source:.knownPhysical, mutationID:nil, evidenceSHA256:digest),at:0) }
        if components.contains(.unknown) { provenance.append(.init(component:.unknown, source:.unknown, mutationID:nil, evidenceSHA256:digest)) }
        let receipt = NativeNetworkObservationReceipt(observation:.init(snapshot:snapshot, sequence:sequence, source:source,
            origin:capture.origin, components:components, ownMutationID:mutationID, evidenceSHA256:digest),
            producerGeneration:generation, sourceGeneration:capture.generation, sourceSequence:capture.sequence,
            capturedAt:capture.capturedAt, receivedUptime:received, ageSeconds:age.isFinite ? age:nil,
            pathState:capture.pathState, storeState:capture.storeState, wifi:wifi, componentProvenance:provenance, reasons:reasons,
            ownershipRevision:ownership?.revision, droppedCaptures:inbox.lock.withLock { inbox.dropped })
        if source == .knownPhysical {
            lastEffectivePhysicalSourceKnown = !components.contains(.unknown)
        } else if source == .unknown {
            lastEffectivePhysicalSourceKnown = false
        }
        previousCapture = fresh && bounded ? capture:nil; previousSnapshot = physicalKnown ? snapshot:nil; lastReceipt = receipt
        for reason in reasons { count(reason) }; handler?(receipt)
    }
    package func status() -> NativeNetworkProducerStatus {
        serialized {
            let pending = inbox.lock.withLock { (inbox.pending.count + (inbox.overflowLatest == nil ? 0:1), inbox.dropped, inbox.stale) }
            var allCounters = counters; allCounters[.staleGeneration, default:0] = allCounters[.staleGeneration, default:0] > .max-pending.2 ? .max:allCounters[.staleGeneration, default:0]+pending.2
            return .init(running:generation != nil, generation:generation, publishedSequence:sequence, sourceSequence:sourceSequence,
                lastReceipt:lastReceipt, counters:allCounters, pendingCaptures:pending.0, droppedCaptures:pending.1,
                counterScope:"This producer object's memory only; no persistence/cross-process counts.")
        }
    }
}
