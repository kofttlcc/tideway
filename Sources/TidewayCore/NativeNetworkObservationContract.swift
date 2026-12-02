import Foundation

package enum NativeNetworkReadState: String, Codable, Sendable { case readable, unavailable, readFailure, incoherent, resourceLimit }
package enum NativeNetworkReason: String, Codable, Sendable {
    case stopped, staleGeneration, staleSequence, expiredSample, clockRollback, sourceUnavailable, sourceReadFailure
    case ambiguousPhysicalService, unclassifiedInterface, unknownChangeOrigin, initialBaseline, explicitRefresh
    case physicalTupleChanged, physicalStoreChanged, verifiedSelfMutation, mutationMismatch, expiredMutation
    case permissionDenied, permissionRestricted, permissionNotDetermined, unsupportedWiFi, redactedWiFi, wifiReadFailure
    case invalidValue, queueOverflow, resourceLimit, sequenceExhausted
}
package enum NativeNetworkPermission: String, Codable, Sendable { case alreadyAuthorized, denied, restricted, notDetermined, unsupported, unknown }
package enum NativeNetworkWiFiSource: String, Codable, Sendable { case coreWLAN, parentReadableInput, syntheticFixture, unavailable }
package struct NativeNetworkWiFiIdentity: Codable, Equatable, Sendable {
    package let value: String?
    package let reason: NativeNetworkReason?
    package init(known value: String) { self.value = value; reason = nil }
    package init(unknown reason: NativeNetworkReason) { value = nil; self.reason = reason }
}
package struct NativeNetworkWiFiSample: Codable, Equatable, Sendable {
    package let permission: NativeNetworkPermission
    package let ssid: NativeNetworkWiFiIdentity
    package let bssid: NativeNetworkWiFiIdentity
    package let uptime: Double
    package let source: NativeNetworkWiFiSource
    package let evidenceSHA256: String?
    package init(permission: NativeNetworkPermission, ssid: NativeNetworkWiFiIdentity, bssid: NativeNetworkWiFiIdentity, uptime: Double,
                 source: NativeNetworkWiFiSource = .parentReadableInput, evidenceSHA256: String? = nil) {
        self.permission = permission; self.ssid = ssid; self.bssid = bssid; self.uptime = uptime
        self.source = source; self.evidenceSHA256 = evidenceSHA256
    }
    package static func unknown(_ reason: NativeNetworkReason, permission: NativeNetworkPermission = .unknown, uptime: Double) -> Self {
        .init(permission: permission, ssid: .init(unknown: reason), bssid: .init(unknown: reason), uptime: uptime, source: .unavailable)
    }
}
package enum NativeNetworkCause: String, Codable, Sendable { case initial, pathCallback, storeCallback, requestedRefresh }
package struct NativeNetworkCapture: Sendable {
    package let generation: UUID // Source cancellation session, never core executionGeneration.
    package let sequence: UInt64
    package let capturedAt: Date
    package let uptime: Double
    package let origin: NativeAutomationOrigin
    package let cause: NativeNetworkCause
    package let pathState: NativeNetworkReadState
    package let storeState: NativeNetworkReadState
    package let satisfied: Bool?
    package let primaryService: String?
    package let primaryInterface: String?
    package let services: [PhysicalNetworkService]
    package let interfaceKinds: [String: String]
    package let wifi: [String: NativeNetworkWiFiSample]
    package let changedKeys: Set<String>
    package let componentSHA256: [String: String]
    package init(generation: UUID, sequence: UInt64, capturedAt: Date, uptime: Double, origin: NativeAutomationOrigin,
                 cause: NativeNetworkCause, pathState: NativeNetworkReadState, storeState: NativeNetworkReadState,
                 satisfied: Bool?, primaryService: String?, primaryInterface: String?, services: [PhysicalNetworkService],
                 interfaceKinds: [String: String], wifi: [String: NativeNetworkWiFiSample], changedKeys: Set<String>,
                 componentSHA256: [String: String]) {
        self.generation=generation; self.sequence=sequence; self.capturedAt=capturedAt; self.uptime=uptime
        self.origin=origin; self.cause=cause; self.pathState=pathState; self.storeState=storeState; self.satisfied=satisfied
        self.primaryService=primaryService; self.primaryInterface=primaryInterface; self.services=services
        self.interfaceKinds=interfaceKinds; self.wifi=wifi; self.changedKeys=changedKeys; self.componentSHA256=componentSHA256
    }
}
package protocol NativeNetworkCaptureSource: AnyObject, Sendable {
    func start(generation: UUID, deliver: @escaping @Sendable (NativeNetworkCapture) -> Void)
    func stop()
    func refresh()
}
package struct NativeNetworkOwnership: Sendable {
    package let revision: UInt64
    package let interfaces: Set<String>
    package let evidenceID: UUID
    package let evidenceSHA256: String
    package init(revision: UInt64, interfaces: Set<String>, evidenceID: UUID, evidenceSHA256: String) {
        self.revision = revision; self.interfaces = interfaces; self.evidenceID = evidenceID; self.evidenceSHA256 = evidenceSHA256
    }
}
/// Caller-supplied writer receipt. It is not matched by key names alone or an utun prefix.
package struct NativeNetworkMutationEvidence: Sendable {
    package let id: UUID
    package let component: NativeAutomationChangeComponent
    package let physicalSnapshotSHA256: String
    package let before: [String: String]
    package let after: [String: String]
    package let writerReceiptSHA256: String
    package let issuedUptime: Double
    package let expiresUptime: Double
    package init(id: UUID, component: NativeAutomationChangeComponent, physicalSnapshotSHA256: String,
                 before: [String: String], after: [String: String], writerReceiptSHA256: String,
                 issuedUptime: Double, expiresUptime: Double) {
        self.id=id; self.component=component; self.physicalSnapshotSHA256=physicalSnapshotSHA256
        self.before=before; self.after=after; self.writerReceiptSHA256=writerReceiptSHA256
        self.issuedUptime=issuedUptime; self.expiresUptime=expiresUptime
    }
}
package struct NativeNetworkComponentProvenance: Codable, Sendable {
    package let component: NativeAutomationChangeComponent
    package let source: NativeAutomationChangeSource
    package let mutationID: UUID?
    package let evidenceSHA256: String?
}
package struct NativeNetworkObservationReceipt: Sendable {
    package let observation: NativeAutomationNetworkObservation
    package let producerGeneration: UUID
    package let sourceGeneration: UUID
    package let sourceSequence: UInt64
    package let capturedAt: Date
    package let receivedUptime: Double
    package let ageSeconds: Double?
    package let pathState: NativeNetworkReadState
    package let storeState: NativeNetworkReadState
    package let wifi: NativeNetworkWiFiSample
    package let componentProvenance: [NativeNetworkComponentProvenance]
    package let reasons: [NativeNetworkReason]
    package let ownershipRevision: UInt64?
    package let droppedCaptures: UInt64
}
package struct NativeNetworkProducerStatus: Sendable {
    package let running: Bool
    package let generation: UUID?
    package let publishedSequence: UInt64
    package let sourceSequence: UInt64
    package let lastReceipt: NativeNetworkObservationReceipt?
    package let counters: [NativeNetworkReason: UInt64]
    package let pendingCaptures: Int
    package let droppedCaptures: UInt64
    package let counterScope: String // This producer object's memory only, not persistent or cross-process.
}
package struct NativeNetworkProducerLimits: Sendable {
    package var maximumPendingCaptures = 64
    package var maximumSampleAgeSeconds: Double = 5
    package var maximumMutations = 64
    package init() {}
}
package enum NativeNetworkObservationAdapter {
    package static func snapshotFingerprint(_ receipt: NativeNetworkObservationReceipt) throws -> String {
        NativeAutomationCodec.sha(try NativeAutomationCodec.encode(receipt.observation.snapshot))
    }
    package static func consume(_ receipt: NativeNetworkObservationReceipt, coordinator: NativeAutomationCoordinator,
                                at clock: NativeAutomationClock) -> NativeAutomationBatch {
        coordinator.observeNetwork(receipt.observation, at: clock)
    }
}
/// The same allowlist/canonicalization is shared with a parent's verified before/after writer receipt.
/// Only SHA256 is returned; arbitrary SC dictionaries and authorization/PAC content are never returned.
package enum NativeNetworkComponentFingerprint {
    package static func digest(key: String, dictionary: [String: Any]) throws -> String {
        guard !key.isEmpty, key.utf8.count <= 512, dictionary.count <= 128 else { throw TidewayError.invalid("network fingerprint bounds") }
        let allowed: Set<String>
        if key.hasSuffix("/DNS") { allowed=["ServerAddresses","InterfaceName"] }
        else if key.hasSuffix("/Proxies") { allowed=["HTTPEnable","HTTPPort","HTTPProxy","HTTPSEnable","HTTPSPort","HTTPSProxy","SOCKSEnable","SOCKSPort","SOCKSProxy","ProxyAutoConfigEnable"] }
        else { allowed=["PrimaryService","PrimaryInterface","InterfaceName","Addresses","Router","DeviceName","Active"] }
        let filtered=dictionary.filter { allowed.contains($0.key) && JSONSerialization.isValidJSONObject([$0.value]) }
        let bytes=try JSONSerialization.data(withJSONObject:filtered,options:[.sortedKeys,.withoutEscapingSlashes])
        guard bytes.count <= 32_768 else { throw TidewayError.invalid("network fingerprint bytes") }
        return NativeAutomationCodec.sha(bytes)
    }
}
