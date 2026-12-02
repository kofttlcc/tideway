import Foundation

/// Immutable encrypted source references; candidate and history never execute by themselves.
public struct NativeSourceVersion: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var sourceRef: String
    public var sourceHash: String
    public var createdAt = Date()
    public var scriptSources: [String: String]?

    public init(sourceRef: String, sourceHash: String, scriptSources: [String: String]? = nil) {
        self.sourceRef = sourceRef
        self.sourceHash = sourceHash
        self.scriptSources = scriptSources
    }

    public func verify(_ bytes: Data) throws {
        guard sha256(bytes) == sourceHash else {
            throw TidewayError.conflict("版本來源雜湊不符，拒絕採用")
        }
    }

    public var sourceReferences: Set<String> {
        Set([sourceRef] + Array((scriptSources ?? [:]).values))
    }
}

public enum SourceVersioning {
    public static func retained(_ previous: NativeSourceVersion, in history: [NativeSourceVersion]?) -> [NativeSourceVersion] {
        [previous] + (history ?? []).filter {
            $0.sourceRef != previous.sourceRef || $0.scriptSources != previous.scriptSources
        }.prefix(9)
    }
}
