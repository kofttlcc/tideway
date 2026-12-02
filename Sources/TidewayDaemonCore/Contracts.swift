import Foundation
import CryptoKit

public enum TidewayError: Error, LocalizedError, Equatable, CustomStringConvertible {
    case invalid(String), conflict(String), unsupported(String), timeout, unavailable(String)
    public var description: String {
        switch self {
        case .invalid(let s): "Invalid: \(s)"
        case .conflict(let s): "Conflict: \(s)"
        case .unsupported(let s): "Unsupported: \(s)"
        case .timeout: "Timed out"
        case .unavailable(let s): "Unavailable: \(s)"
        }
    }
    public var errorDescription: String? { description }
}
public func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
public struct Operation: Codable, Equatable, Sendable {
    public var interfaceVersion: Int = 1
    public let id: UUID
    public let expectedRevision: UInt64
    public init(id: UUID = UUID(), expectedRevision: UInt64) { self.id = id; self.expectedRevision = expectedRevision }
    public func validate(currentRevision: UInt64) throws {
        guard interfaceVersion == 1 else { throw TidewayError.unsupported("IPC interface version") }
        guard expectedRevision == currentRevision else { throw TidewayError.conflict("stale revision") }
    }
}
public enum TriState: String, Codable, Sendable { case yes, no, unknown
    public var negated: Self { switch self { case .yes: .no; case .no: .yes; case .unknown: .unknown } }
    public static func all(_ values: [Self]) -> Self { values.contains(.no) ? .no : values.contains(.unknown) ? .unknown : .yes }
}
public struct CompatibilityIssue: Codable, Equatable, Sendable {
    public enum Severity: String, Codable, Sendable { case difference, blocking }
    public let severity: Severity
    public let source: String
    public let line: Int
    public let key: String
    public let reason: String
    public init(_ severity: Severity, source: String, line: Int, key: String, reason: String) {
        self.severity = severity; self.source = source; self.line = line; self.key = key; self.reason = reason
    }
}
public struct CompatibilityReport: Codable, Sendable {
    public var issues: [CompatibilityIssue] = []
    public var canApply: Bool { !issues.contains { $0.severity == .blocking } }
    public init() {}
}
public struct ApplyReceipt: Codable, Sendable {
    public enum Stage: String, Codable, Sendable { case saved, validating, stopped, starting, checking, effective, restoring, restored, failed }
    public let operationID: UUID
    public let revision: UInt64
    public let digest: String
    public var stage: Stage
    public var detail: String
}
