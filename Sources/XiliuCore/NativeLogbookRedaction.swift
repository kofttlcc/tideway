import Foundation
import CryptoKit

enum NativeLogbookCodec {
    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }
    static func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    static func validDigest(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    static let genesis = String(repeating: "0", count: 64)
    static func milliseconds(_ date: Date) throws -> Int64 {
        let value = date.timeIntervalSince1970 * 1000
        guard value.isFinite, value >= 0, value < 32_503_680_000_000 else { throw NativeLogbookFailure(.resourceLimit, "event time") }
        return Int64(value.rounded(.down))
    }
}
enum NativeLogbookSanitizer {
    static func prepare(_ draft: NativeLogbookDraft, limits: NativeLogbookLimits) throws -> NativeLogbookRecord {
        do{try draft.automationTrace?.validate()}catch{throw NativeLogbookPreparationFailure(.invalidContext)}
        // Whitelist typed fields; never try to recover arbitrary free text with regex replacement.
        for value in [draft.freeText, draft.configuration, draft.errorDump] {
            if let value, value.utf8.prefix(limits.maximumRawInputBytes + 1).count > limits.maximumRawInputBytes {
                throw NativeLogbookPreparationFailure(.rawInputTooLarge)
            }
        }
        var flags: [NativeLogbookRedaction] = []
        if draft.freeText != nil { flags.append(.freeTextOmitted) }
        if draft.configuration != nil { flags.append(.configurationOmitted) }
        if draft.errorDump != nil { flags.append(.errorDumpOmitted) }
        var context = draft.context
        if let pin = context.evidenceSHA256, !NativeLogbookCodec.validDigest(pin) {
            context.evidenceSHA256 = nil; flags.append(.invalidEvidencePinOmitted)
        }
        var outcome = draft.outcome
        if outcome == .observedSuccess, !context.hasCompleteReceiptIdentity {
            outcome = .unknown; flags.append(.unprovenSuccessDowngraded)
        }
        let time: Int64
        do { time = try NativeLogbookCodec.milliseconds(draft.time) }
        catch { throw NativeLogbookPreparationFailure(.invalidContext) }
        return .init(schemaVersion: 1, eventID: draft.eventID, sequence: 0, timeMilliseconds: time,
                     source: draft.source, action: draft.action, severity: draft.severity, outcome: outcome,
                     context: context, metrics: draft.metrics, redactions: flags,automationTrace:draft.automationTrace)
    }
}
struct NativeLogbookPreparationFailure: Error { let reason: NativeLogbookDropReason; init(_ reason: NativeLogbookDropReason) { self.reason = reason } }
