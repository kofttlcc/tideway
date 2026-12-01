import Foundation

public struct NetworkSnapshot: Codable, Equatable, Sendable {
    public var interfaceType: String?
    public var interfaceName: String?
    public var addresses: [String]
    public var router: String?
    public var ssid: String?
    public var bssid: String?
    public var satisfied: Bool
    public init(interfaceType: String? = nil, interfaceName: String? = nil, addresses: [String] = [], router: String? = nil,
                ssid: String? = nil, bssid: String? = nil, satisfied: Bool = false) {
        self.interfaceType = interfaceType; self.interfaceName = interfaceName; self.addresses = addresses.sorted()
        self.router = router; self.ssid = ssid; self.bssid = bssid; self.satisfied = satisfied
    }
}
public struct NetworkCondition: Codable, Equatable, Sendable {
    public enum Field: String, Codable, CaseIterable, Sendable { case interfaceType, interfaceName, router, ssid, bssid, address, subnet }
    public let field: Field
    public let equals: String
    public let inverted: Bool
    public init(_ field: Field, equals: String, inverted: Bool = false) { self.field = field; self.equals = equals; self.inverted = inverted }
    public func evaluate(_ snapshot: NetworkSnapshot) -> TriState {
        if field == .address || field == .subnet {
            guard !snapshot.addresses.isEmpty, let network = try? IPNetwork(equals) else { return .unknown }
            let matches = snapshot.addresses.contains { network.contains($0) }
            let value: TriState = matches ? .yes : .no
            return inverted ? value.negated : value
        }
        let v: String?
        switch field {
        case .interfaceType: v = snapshot.interfaceType
        case .interfaceName: v = snapshot.interfaceName
        case .router: v = snapshot.router
        case .ssid: v = snapshot.ssid
        case .bssid: v = snapshot.bssid
        case .address, .subnet: v = nil
        }
        let value: TriState = v.map { $0 == equals ? .yes : .no } ?? .unknown
        return inverted ? value.negated : value
    }
}
/// Driven by a monotonic clock. Physical snapshots exclude App DNS/proxy/utun writes at the observer boundary.
public struct NetworkEpochReducer: Sendable {
    public private(set) var snapshot: NetworkSnapshot?
    public private(set) var epoch: UInt64 = 0
    public private(set) var changedAt: TimeInterval = 0
    public private(set) var lastEmittedEpoch: UInt64 = 0
    public init() {}
    @discardableResult public mutating func observe(_ next: NetworkSnapshot, at now: TimeInterval) -> Bool {
        guard next != snapshot else { return false }
        snapshot = next; epoch += 1; changedAt = now; return true
    }
    public mutating func stableEpoch(at now: TimeInterval) -> UInt64? {
        guard snapshot != nil, now >= changedAt + 2, epoch != lastEmittedEpoch else { return nil }
        lastEmittedEpoch = epoch; return epoch
    }
}
public struct ScriptRunIdentity: Codable, Equatable, Sendable {
    public let runID: UUID
    public let revision: UInt64
    public let scriptHash: String
    public let networkEpoch: UInt64
    public let event: String
    public init(runID: UUID = UUID(), revision: UInt64, scriptHash: String, networkEpoch: UInt64, event: String) {
        self.runID = runID; self.revision = revision; self.scriptHash = scriptHash; self.networkEpoch = networkEpoch; self.event = event
    }
}
public struct SingleFlight: Sendable {
    public private(set) var active: ScriptRunIdentity?
    public private(set) var pending: ScriptRunIdentity?
    public init() {}
    /// Caller must terminate an obsolete active worker; only latest pending survives.
    public mutating func submit(_ run: ScriptRunIdentity) -> UUID? {
        if let active {
            guard run.networkEpoch > active.networkEpoch else { return nil }
            if pending == nil || run.networkEpoch > pending!.networkEpoch { pending = run }
            return active.runID
        }
        active = run; return nil
    }
    public mutating func complete(_ id: UUID) -> ScriptRunIdentity? {
        guard active?.runID == id else { return nil }
        active = pending; pending = nil; return active
    }
}
public struct PanelCache: Codable, Sendable {
    public struct Content: Codable, Equatable, Sendable {
        public var title: String
        public var content: String
        public init(title: String, content: String) { self.title = title; self.content = content }
    }
    public private(set) var lastSuccess: Content?
    public private(set) var updatedAt: Date?
    public private(set) var error: String?
    public init() {}
    public func needsRefreshOnMenuOpen(at now: Date, interval: TimeInterval) -> Bool {
        updatedAt.map { now.timeIntervalSince($0) >= max(0, interval) } ?? true
    }
    public mutating func succeeded(_ content: Content, at now: Date) { lastSuccess = content; updatedAt = now; error = nil }
    public mutating func failed(_ message: String) { error = message }
}
