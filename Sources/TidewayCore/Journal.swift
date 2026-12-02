import Foundation
import Darwin

/// Typed before/ours/current values retain 'not configured' vs 'configured but empty'.
public enum NetworkSettingValue: Codable, Equatable, Sendable {
    case absent
    case strings([String])
    case proxy(enabled: Bool, host: String, port: UInt16)
}
public struct NetworkMutation: Codable, Equatable, Sendable {
    public let serviceID: String
    public let locationID: String
    public let key: String
    public let before: NetworkSettingValue
    public let written: NetworkSettingValue
    public init(serviceID: String, locationID: String, key: String, before: NetworkSettingValue, written: NetworkSettingValue) {
        self.serviceID = serviceID; self.locationID = locationID; self.key = key; self.before = before; self.written = written
    }
    public enum Reconcile: Equatable, Sendable { case restore(NetworkSettingValue), preserveExternalChange, wrongNetwork }
    public func reconcile(current: NetworkSettingValue, serviceID: String, locationID: String) -> Reconcile {
        guard self.serviceID == serviceID && self.locationID == locationID else { return .wrongNetwork }
        return current == written ? .restore(before) : .preserveExternalChange
    }
}
public struct NetworkJournal: Codable, Sendable {
    public let version: Int
    public let bootID: String
    public let sessionID: UUID
    public var worker: WorkerIdentity?
    public var configDigest: String?
    public var stage: ApplyReceipt.Stage
    public var mutations: [NetworkMutation]
    public init(bootID: String, sessionID: UUID = UUID()) {
        version = 1; self.bootID = bootID; self.sessionID = sessionID; stage = .saved; mutations = []
    }
}
public struct ExternalOperation: Codable, Sendable {
    public enum State: String, Codable, Sendable { case submitted, confirmed, rejected, unknown }
    public let id: UUID
    public let requestDigest: String
    public let run: ScriptRunIdentity
    public var state: State
    public let recordedAt: Date
    private enum CodingKeys: String, CodingKey { case id, requestDigest, run, state, recordedAt }
    public init(requestDigest: String, run: ScriptRunIdentity, recordedAt: Date = Date()) {
        id = UUID(); self.requestDigest = requestDigest; self.run = run; state = .submitted; self.recordedAt = recordedAt
    }
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        requestDigest = try container.decode(String.self, forKey: .requestDigest)
        run = try container.decode(ScriptRunIdentity.self, forKey: .run)
        state = try container.decode(State.self, forKey: .state)
        // Legacy external-operations.json files lack recordedAt; treat them as expired so stale locks can age out.
        recordedAt = try container.decodeIfPresent(Date.self, forKey: .recordedAt) ?? .distantPast
    }
}
public struct ExternalOperationLedger: Codable, Sendable {
    public static let defaultUnknownTTL: TimeInterval = 600
    public private(set) var operations: [ExternalOperation] = []
    public init() {}
    public mutating func begin(
        digest: String,
        run: ScriptRunIdentity,
        now: Date = Date(),
        unknownTTL: TimeInterval = defaultUnknownTTL,
        idempotent: Bool = false
    ) throws -> UUID {
        let effectiveTTL = max(0, unknownTTL)
        let blocked = operations.contains { operation in
            guard operation.requestDigest == digest else { return false }
            switch operation.state {
            case .submitted:
                return true
            case .unknown:
                guard !idempotent else { return false }
                return now.timeIntervalSince(operation.recordedAt) < effectiveTTL
            case .confirmed, .rejected:
                return false
            }
        }
        guard !blocked else {
            throw TidewayError.conflict("external result unknown; reconcile or explicitly authorize retry")
        }
        let operation = ExternalOperation(requestDigest: digest, run: run, recordedAt: now)
        operations.append(operation)
        return operation.id
    }
    public mutating func finish(_ id: UUID, state: ExternalOperation.State) throws {
        guard state != .submitted, let i = operations.firstIndex(where: { $0.id == id }), operations[i].state == .submitted else {
            throw TidewayError.conflict("invalid external operation transition")
        }
        operations[i].state = state
    }
    @discardableResult
    public mutating func authorizeRetry(digest: String) -> Int {
        var count = 0
        for i in operations.indices where operations[i].requestDigest == digest && operations[i].state == .unknown {
            operations[i].state = .rejected
            count += 1
        }
        return count
    }
    @discardableResult
    public mutating func reconcile(id: UUID, state: ExternalOperation.State = .rejected) -> Bool {
        guard state == .confirmed || state == .rejected,
              let i = operations.firstIndex(where: { $0.id == id }),
              operations[i].state == .unknown || operations[i].state == .submitted else {
            return false
        }
        operations[i].state = state
        return true
    }
    public mutating func prune(maxTerminal: Int = 256, maxAge: TimeInterval = 7 * 86400, now: Date = Date()) {
        let maxAge = max(0, maxAge)
        let maxTerminal = max(0, maxTerminal)
        let survivingTerminalIndices = operations.indices.filter { index in
            let operation = operations[index]
            guard operation.state == .confirmed || operation.state == .rejected else { return false }
            return now.timeIntervalSince(operation.recordedAt) <= maxAge
        }.sorted { lhs, rhs in
            let leftDate = operations[lhs].recordedAt
            let rightDate = operations[rhs].recordedAt
            if leftDate != rightDate { return leftDate > rightDate }
            return lhs > rhs
        }
        let keptTerminal = Set(survivingTerminalIndices.prefix(maxTerminal))
        operations = operations.enumerated().compactMap { index, operation in
            if operation.state == .confirmed || operation.state == .rejected {
                return keptTerminal.contains(index) ? operation : nil
            }
            return operation
        }
    }
    /// Preserve uncertainty across restoring an older data set, even if one copy says confirmed.
    public mutating func mergeForRestore(_ other:Self) {
        for var operation in other.operations {
            if operation.state == .submitted {operation.state = .unknown}
            if let index=operations.firstIndex(where:{$0.id==operation.id}) {
                if [.submitted,.unknown].contains(operation.state) {operations[index].state = .unknown}
            } else {operations.append(operation)}
        }
        reconcileAfterRestart()
    }
    public mutating func reconcileAfterRestart() {
        for i in operations.indices where operations[i].state == .submitted { operations[i].state = .unknown }
    }
}
