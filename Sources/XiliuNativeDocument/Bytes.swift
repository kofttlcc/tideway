import Foundation
import CryptoKit

/// Offsets are UTF-8 bytes in an immutable source, never String character indices.
package struct NativeByteSpan: Hashable, Sendable {
    package let lower: Int
    package let upper: Int
    package var count: Int { upper - lower }
    package init(_ lower: Int, _ upper: Int) throws {
        guard lower >= 0, upper >= lower else { throw NativeDocumentFailure.invalidSpan }
        self.lower = lower
        self.upper = upper
    }
    init(unchecked lower: Int, _ upper: Int) { self.lower = lower; self.upper = upper }
    func contains(_ other: Self) -> Bool { lower <= other.lower && upper >= other.upper }
    func intersects(_ other: Self) -> Bool { lower < other.upper && other.lower < upper }
}

package struct NativeDigest: Hashable, Sendable, CustomStringConvertible {
    package let hex: String
    package var description: String { hex }
    package static let empty = Self.hash(Data())
    package static func hash(_ data: Data) -> Self {
        data.withUnsafeBytes { hash(buffer: $0) }
    }
    static func hash(buffer: UnsafeRawBufferPointer) -> Self {
        var hash = SHA256()
        hash.update(bufferPointer: buffer)
        return NativeDigest(hex: hash.finalize().map { String(format: "%02x", $0) }.joined())
    }
}

/// Data has value semantics/COW. No parser-wide String or byte-array copy is made.
package struct NativeByteSource: Sendable {
    package let identity: UUID
    package let bytes: Data
    package let digest: NativeDigest
    package var count: Int { bytes.count }
    package init(_ bytes: Data, identity: UUID = UUID()) {
        self.identity = identity
        self.bytes = bytes
        self.digest = .hash(bytes)
    }
    package func data(in span: NativeByteSpan) throws -> Data {
        try check(span)
        let lower = bytes.index(bytes.startIndex, offsetBy: span.lower)
        let upper = bytes.index(bytes.startIndex, offsetBy: span.upper)
        return bytes.subdata(in: lower..<upper)
    }
    package func digest(in span: NativeByteSpan) throws -> NativeDigest {
        try check(span)
        return bytes.withUnsafeBytes { raw in
            NativeDigest.hash(buffer: UnsafeRawBufferPointer(rebasing: raw[span.lower..<span.upper]))
        }
    }
    func check(_ span: NativeByteSpan) throws {
        guard span.lower >= 0, span.upper >= span.lower, span.upper <= count else {
            throw NativeDocumentFailure.invalidSpan
        }
    }
    func hasNewline(from lower: Int, to upper: Int) -> Bool {
        bytes.withUnsafeBytes { raw in
            let b = raw.bindMemory(to: UInt8.self)
            for i in lower..<upper where b[i] == 10 || b[i] == 13 { return true }
            return false
        }
    }
    func equals(_ span: NativeByteSpan, _ replacement: Data) throws -> Bool {
        try check(span)
        guard span.count == replacement.count else { return false }
        return bytes.withUnsafeBytes { sourceRaw in
            replacement.withUnsafeBytes { replacementRaw in
                UnsafeRawBufferPointer(rebasing: sourceRaw[span.lower..<span.upper]).elementsEqual(replacementRaw)
            }
        }
    }
    func append(_ span: NativeByteSpan, to output: inout Data) throws {
        try check(span)
        let lower = bytes.index(bytes.startIndex, offsetBy: span.lower)
        let upper = bytes.index(bytes.startIndex, offsetBy: span.upper)
        output.append(contentsOf: bytes[lower..<upper])
    }
}

package struct NativeResourceBudget: Sendable {
    /// Explicit caller budget; nil has no artificial legacy-size/depth policy.
    package let maximumEstimatedBytes: Int?
    package init(maximumEstimatedBytes: Int? = nil) {
        self.maximumEstimatedBytes = maximumEstimatedBytes
    }
}

package final class NativeCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var observationCount: UInt64 = 0
    package init() {}
    package func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    package var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        if observationCount < UInt64.max { observationCount += 1 }
        return cancelled
    }
    /// Progress of cancellation checkpoints, useful to coordinate cancellation without timing guesses.
    package var observedCheckpoints: UInt64 {
        lock.lock(); defer { lock.unlock() }; return observationCount
    }
}

package enum NativeDocumentFailure: Error, Equatable, Sendable {
    case invalidSpan
    case syntax(code: String, span: NativeByteSpan)
    case resourceUnavailable(requiredEstimate: Int, budget: Int)
    case cancelled
    case staleRevision
    case staleNode
    case invalidPointer
    case invalidArrayIndex
    case missing
    case ambiguous
    case wrongKind
    case duplicateKey
    case invalidEditValue
    case overlappingEdits
    case invalidOrder
    case commentPolicyRequired
    case invalidRawDraft
    case acknowledgementRequired
    case operationPayloadConflict
    case foreignPreview
    case revisionOverflow
    case arithmeticOverflow
    case tooManyPreviews(limit: Int)
    case previewDiscarded
    case operationAlreadyCommitted
}

package struct NativeDiagnostic: Sendable, Equatable {
    package let code: String
    package let span: NativeByteSpan
}

struct NativeParseControl {
    let budget: NativeResourceBudget
    let cancellation: NativeCancellation?
    var estimate: Int
    init(sourceBytes: Int, budget: NativeResourceBudget, cancellation: NativeCancellation?) throws {
        self.budget = budget; self.cancellation = cancellation; self.estimate = sourceBytes
        try checkpoint()
    }
    func checkpoint() throws {
        if cancellation?.isCancelled == true || Task.isCancelled { throw NativeDocumentFailure.cancelled }
        if let limit = budget.maximumEstimatedBytes, estimate > limit {
            throw NativeDocumentFailure.resourceUnavailable(requiredEstimate: estimate, budget: limit)
        }
    }
    mutating func account(_ amount: Int) throws {
        let (next, overflow) = estimate.addingReportingOverflow(amount)
        guard !overflow, amount >= 0 else { throw NativeDocumentFailure.arithmeticOverflow }
        estimate = next
        try checkpoint()
    }
}
