import Foundation
import Testing

public enum Milestone: String, Sendable {
    case m1 = "M1"
    case m2 = "M2"
    case m3 = "M3"
    case m4 = "M4"
}

public enum E2EReadiness {
    public static var isStrict: Bool {
        ProcessInfo.processInfo.environment["TIDEWAY_E2E_STRICT"] == "1"
    }

    public static func isRequired(_ milestone: Milestone) -> Bool {
        if isStrict { return true }
        return ProcessInfo.processInfo.environment["TIDEWAY_E2E_REQUIRE_\(milestone.rawValue)"] == "1"
    }

    public static func gate(
        _ milestone: Milestone,
        _ comment: String,
        sourceLocation: SourceLocation = #_sourceLocation,
        _ body: () throws -> Void
    ) throws {
        if isRequired(milestone) {
            try body()
        } else {
            withKnownIssue(
                Comment(rawValue: "Pending \(milestone.rawValue): \(comment)"),
                isIntermittent: true,
                sourceLocation: sourceLocation
            ) {
                try body()
            }
        }
    }

    public static func gateAsync(
        _ milestone: Milestone,
        _ comment: String,
        sourceLocation: SourceLocation = #_sourceLocation,
        _ body: @Sendable () async throws -> Void
    ) async throws {
        if isRequired(milestone) {
            try await body()
        } else {
            await withKnownIssue(
                Comment(rawValue: "Pending \(milestone.rawValue): \(comment)"),
                isIntermittent: true,
                sourceLocation: sourceLocation
            ) {
                try await body()
            }
        }
    }
}
