import Foundation
import Darwin

private struct LogbookOwner: Codable, Equatable {
    let schemaVersion: Int
    let ownership: NativeLogbookOwnership
    let initialLimits: NativeLogbookLimits
}
private struct LogbookHeader: Codable, Equatable {
    let storeID: UUID, segmentID: UUID
    let segmentIndex: UInt64, nextSequence: UInt64
}
private struct LogbookPayload: Codable, Equatable {
    enum Kind: String, Codable { case header, record }
    let schemaVersion: Int
    let kind: Kind
    let previousSHA256: String
    let header: LogbookHeader?
    let record: NativeLogbookRecord?
}
private struct LogbookFrame: Codable, Equatable {
    let payload: LogbookPayload
    let sha256: String
    init(_ payload: LogbookPayload) throws { self.payload = payload; sha256 = NativeLogbookCodec.digest(try NativeLogbookCodec.encode(payload)) }
    func line() throws -> Data { var data = try NativeLogbookCodec.encode(self); data.append(10); return data }
}
private struct LogbookBudget: Codable, Equatable {
    let schemaVersion: Int
    let storeID: UUID
    let index: UInt64
    let previousMaximumBytes: Int
    let maximumBytes: Int
    let confirmationID: UUID
    let confirmedAtMilliseconds: Int64
}
package struct NativeLogbookEvidenceRef: Equatable, Sendable {
    package let evidenceID: UUID?
    package let evidenceSHA256: String?
    package let count: Int
    package init(evidenceID: UUID?, evidenceSHA256: String?, count: Int = 1) {
        self.evidenceID = evidenceID
        self.evidenceSHA256 = evidenceSHA256
        self.count = count
    }
}
private struct LogbookSegmentBound: Equatable {
    let index: UInt64
    let name: String
    let startSequence: UInt64
    var endSequence: UInt64
    let startDigest: String
}
private struct LogbookReplay {
    var lastSequence: UInt64 = 0
    var lastDigest = NativeLogbookCodec.genesis
    var segmentCount = 0
    var controlCount = 0
    var retainedBytes = 0
    var maximumRetainedBytes = 0
    var issues: [NativeLogbookReadIssue] = []
    var issueCount: UInt64 = 0
    var mayContinue = true
    var records: [NativeLogbookRecord] = []
    var matchingRecords: UInt64 = 0
    var inventory: [String: NativeLogbookFileIdentity] = [:]
    var evidenceIndex: [UUID: NativeLogbookEvidenceRef] = [:]
    var segmentBounds: [LogbookSegmentBound] = []
    var defaultPageRecords: [NativeLogbookRecord] = []
    var defaultPageMatching: UInt64 = 0
    mutating func issue(_ kind: NativeLogbookIssueKind, segment: UInt64, offset: Int, mayContinue: Bool) {
        issueCount = issueCount == UInt64.max ? UInt64.max : issueCount + 1
        if issues.count < 64 { issues.append(.init(segmentIndex: segment, kind: kind, byteOffset: offset, persistenceMayContinue: mayContinue)) }
        self.mayContinue = self.mayContinue && mayContinue
    }
}
#if LOGBOOK_TESTING
package struct NativeLogbookTestFaults: Sendable {
    package var writeByteBudget: Int?
    package var failSync: Bool = false
    package var cancelAfterPersisted: Int?
    package var exportByteBudget: Int?
    package init() {}
}
#endif

/// One process/writer per owned directory. Enqueue is bounded; the caller schedules flush away from the UI actor.
package final class NativeDurableLogbook: @unchecked Sendable {
    private let lock = NSLock()
    private let directory: NativeLogbookDirectory
    private let owner: LogbookOwner
    private let lockFD: Int32
    private var limits: NativeLogbookLimits
    private var state: NativeLogbookState = .ready
    private var acceptingEvents = true
    private var writerReleased = false
    private var queue: [(record: NativeLogbookRecord, estimate: Int)] = []
    private var queuedBytes = 0
    private var drops: [NativeLogbookDropReason: UInt64] = [:]
    private var lastFailure: NativeLogbookFailure?
    private var readIssues: [NativeLogbookReadIssue] = []
    private var readIssueCount: UInt64 = 0
    private var uncertainEventID: UUID?
    private var lastSequence: UInt64 = 0
    private var lastDigest = NativeLogbookCodec.genesis
    private var retainedBytes = 0
    private var segmentCount = 0
    private var controlCount = 0
    private var inventory: [String: NativeLogbookFileIdentity] = [:]
    private var evidenceIndex: [UUID: NativeLogbookEvidenceRef] = [:]
    private var segmentBounds: [LogbookSegmentBound] = []
    private var initialDefaultRecords: [NativeLogbookRecord] = []
    private var initialDefaultMatching: UInt64 = 0
    private var initialDefaultValid = false
    private var currentFD: Int32 = -1
    private var currentName = ""
    private var currentBytes = 0
    private var exportPending: (preview: NativeLogbookExportPreview, payload: Data)?
    private var spacePending: NativeLogbookSpacePreview?
    #if LOGBOOK_TESTING
    private var testFaults = NativeLogbookTestFaults()
    package func setTestFaults(_ value: NativeLogbookTestFaults) { lock.withLock { testFaults = value } }
    #endif
    package var ownership: NativeLogbookOwnership { owner.ownership }
    package init(directory url: URL, mode: NativeLogbookOpenMode, limits requestedLimits: NativeLogbookLimits = .init()) throws {
        try requestedLimits.validate()
        guard url.isFileURL else { throw NativeLogbookFailure(.unsafePath, "store URL") }
        let path = url.path
        let root: NativeLogbookDirectory
        let marker: LogbookOwner
        switch mode {
        case .createNew:
            let name = url.lastPathComponent; try NativeLogbookDirectory.component(name)
            let parent = try NativeLogbookDirectory.openAbsolute(url.deletingLastPathComponent().path)
            root = try parent.createDirectory(name)
            marker = .init(schemaVersion: 1, ownership: .init(storeID: UUID(), capability: UUID()), initialLimits: requestedLimits)
            let markerData = try NativeLogbookCodec.encode(marker)
            try root.writeNew("owner-v1.json", data: markerData)
            try root.writeNew("writer.lock", data: Self.lockBytes(marker.ownership.storeID))
        case .reopen(let expected):
            root = try NativeLogbookDirectory.openAbsolute(path); try root.checkOwned()
            let data = try root.read("owner-v1.json", maximumBytes: 4096)
            do { marker = try JSONDecoder().decode(LogbookOwner.self, from: data) }
            catch { throw NativeLogbookFailure(.ownershipMismatch, "ownership marker decode") }
            guard marker.schemaVersion == 1, marker.ownership == expected, marker.initialLimits == requestedLimits,
                  try NativeLogbookCodec.encode(marker) == data
            else { throw NativeLogbookFailure(.ownershipMismatch, "ownership marker identity or limits") }
        }
        guard try root.read("writer.lock", maximumBytes: 128) == Self.lockBytes(marker.ownership.storeID)
        else { throw NativeLogbookFailure(.ownershipMismatch, "writer marker") }
        let writer = openat(root.fd, "writer.lock", O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard writer >= 0 else { throw NativeLogbookFailure(.unsafePath, "writer lock open", errno) }
        do {
            try root.checkDescriptor(writer, name: "writer.lock", expectedSize: Self.lockBytes(marker.ownership.storeID).count)
            guard flock(writer, LOCK_EX | LOCK_NB) == 0 else { throw NativeLogbookFailure(.io, "writer already active", errno) }
        } catch { Darwin.close(writer); throw error }
        directory = root; owner = marker; limits = requestedLimits; lockFD = writer
        let replay: LogbookReplay
        do {
            replay = try Self.replay(root, owner: marker, filter: nil)
            adopt(replay)
        } catch let failure as NativeLogbookFailure {
            state = .readFailure; lastFailure = failure; return
        } catch { state = .readFailure; lastFailure = .init(.io, "initial replay"); return }
        if !replay.mayContinue { state = .readFailure; lastFailure = .init(.headerMismatch, "replay integrity"); return }
        do { try openNewSegment() }
        catch let failure as NativeLogbookFailure { state = .ioFailure; lastFailure = failure }
        catch { state = .ioFailure; lastFailure = .init(.io, "initial segment creation") }
    }
    deinit {
        if currentFD >= 0 { Darwin.close(currentFD) }
        if !writerReleased { flock(lockFD, LOCK_UN); Darwin.close(lockFD) }
    }
    private static func lockBytes(_ storeID: UUID) -> Data { Data("native-logbook-writer-v1 \(storeID.uuidString)\n".utf8) }
    private static func segmentName(_ index: UInt64) -> String { String(format: "segment-v1-%016llu.jsonl", index) }
    private static func budgetName(_ index: UInt64) -> String { String(format: "budget-v1-%016llu.json", index) }
    private static func index(_ name: String, prefix: String, suffix: String) -> UInt64? {
        guard name.hasPrefix(prefix), name.hasSuffix(suffix) else { return nil }
        let value = name.dropFirst(prefix.count).dropLast(suffix.count)
        guard value.utf8.count == 16, value.utf8.allSatisfy({ (48...57).contains($0) }), let number = UInt64(value), number > 0 else { return nil }
        return number
    }
    private static func replay(_ root: NativeLogbookDirectory, owner: LogbookOwner, filter: NativeLogbookFilter?) throws -> LogbookReplay {
        let initial = owner.initialLimits
        let names = try root.names(maximum: initial.maximumSegments + 66)
        var result = LogbookReplay(); result.maximumRetainedBytes = initial.maximumRetainedBytes
        var segments: [(UInt64, String)] = [], budgets: [(UInt64, String)] = []
        guard names.contains("owner-v1.json"), names.contains("writer.lock") else { throw NativeLogbookFailure(.ownershipMismatch, "metadata missing") }
        // Recheck metadata every replay; an attached directory alone does not bind its files.
        guard try root.read("owner-v1.json", maximumBytes: 4096) == NativeLogbookCodec.encode(owner),
              try root.read("writer.lock", maximumBytes: 128) == lockBytes(owner.ownership.storeID)
        else { throw NativeLogbookFailure(.ownershipMismatch, "metadata changed") }
        for name in names {
            if let index = index(name, prefix: "segment-v1-", suffix: ".jsonl") { segments.append((index, name)) }
            else if let index = index(name, prefix: "budget-v1-", suffix: ".json") { budgets.append((index, name)) }
            else if name != "owner-v1.json", name != "writer.lock" { throw NativeLogbookFailure(.externalConflict, "unexpected store file") }
            let value = try root.fileStat(name)
            guard value.st_size <= 1_073_741_824, result.retainedBytes <= 1_073_741_824 - Int(value.st_size)
            else { throw NativeLogbookFailure(.resourceLimit, "retained hard ceiling") }
            result.retainedBytes += Int(value.st_size); result.inventory[name] = .init(value)
        }
        guard segments.count <= initial.maximumSegments, budgets.count <= 64 else { throw NativeLogbookFailure(.resourceLimit, "segment or budget count") }
        segments.sort { $0.0 < $1.0 }; budgets.sort { $0.0 < $1.0 }
        for (offset, item) in budgets.enumerated() {
            let data = try root.read(item.1, maximumBytes: 2048)
            let budget: LogbookBudget
            do { budget = try JSONDecoder().decode(LogbookBudget.self, from: data) }
            catch { throw NativeLogbookFailure(.ownershipMismatch, "budget marker decode") }
            guard budget.schemaVersion == 1, budget.storeID == owner.ownership.storeID, budget.index == UInt64(offset + 1), item.0 == budget.index,
                  budget.previousMaximumBytes == result.maximumRetainedBytes, budget.maximumBytes > budget.previousMaximumBytes,
                  budget.maximumBytes <= 1_073_741_824, try NativeLogbookCodec.encode(budget) == data
            else { throw NativeLogbookFailure(.ownershipMismatch, "budget marker identity") }
            result.maximumRetainedBytes = budget.maximumBytes
        }
        result.controlCount = budgets.count; result.segmentCount = segments.count
        guard result.retainedBytes <= result.maximumRetainedBytes else { throw NativeLogbookFailure(.resourceLimit, "retained configured limit") }
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let defaultLimit = 256
        for (offset, item) in segments.enumerated() {
            guard item.0 == UInt64(offset + 1) else { result.issue(.sequenceMismatch, segment: item.0, offset: 0, mayContinue: false); break }
            let segStartSeq = result.lastSequence
            let segStartDigest = result.lastDigest
            let data = try root.read(item.1, maximumBytes: initial.maximumSegmentBytes)
            var lineOffset = 0
            let lines = data.split(separator: 10, omittingEmptySubsequences: false)
            var hadHeader = false
            for (lineIndex, line) in lines.enumerated() {
                if lineIndex == lines.count - 1 && line.isEmpty && data.last == 10 { break }
                if lineIndex == lines.count - 1 && data.last != 10 {
                    result.issue(.truncatedTail, segment: item.0, offset: lineOffset, mayContinue: hadHeader); break
                }
                guard line.count + 1 <= initial.maximumRecordBytes else {
                    result.issue(.resourceLimit, segment: item.0, offset: lineOffset, mayContinue: false); break
                }
                let lineData = Data(line)
                let frame: LogbookFrame
                do { frame = try decoder.decode(LogbookFrame.self, from: lineData) }
                catch { result.issue(.malformedTail, segment: item.0, offset: lineOffset, mayContinue: hadHeader); break }
                guard frame.payload.schemaVersion == 1, frame.payload.record?.schemaVersion == nil || frame.payload.record?.schemaVersion == 1
                else { result.issue(.unsupportedVersion, segment: item.0, offset: lineOffset, mayContinue: false); break }
                guard NativeLogbookCodec.validDigest(frame.sha256), NativeLogbookCodec.validDigest(frame.payload.previousSHA256),
                      frame.sha256 == NativeLogbookCodec.digest(try encoder.encode(frame.payload)),
                      try encoder.encode(frame) == lineData, frame.payload.previousSHA256 == result.lastDigest
                else { result.issue(.checksumMismatch, segment: item.0, offset: lineOffset, mayContinue: false); break }
                if lineIndex == 0 {
                    guard frame.payload.kind == .header, frame.payload.record == nil, let header = frame.payload.header,
                          header.storeID == owner.ownership.storeID, header.segmentIndex == item.0, header.nextSequence == result.lastSequence + 1
                    else { result.issue(.headerMismatch, segment: item.0, offset: lineOffset, mayContinue: false); break }
                    hadHeader = true
                } else {
                    guard frame.payload.kind == .record, frame.payload.header == nil, let record = frame.payload.record,
                          record.sequence == result.lastSequence + 1, record.timeMilliseconds >= 0, record.timeMilliseconds < 32_503_680_000_000,
                          record.context.evidenceSHA256 == nil || NativeLogbookCodec.validDigest(record.context.evidenceSHA256!),
                          record.outcome != .observedSuccess || record.context.hasCompleteReceiptIdentity
                    else { result.issue(.sequenceMismatch, segment: item.0, offset: lineOffset, mayContinue: false); break }
                    result.lastSequence = record.sequence
                    let priorCount = result.evidenceIndex[record.eventID]?.count ?? 0
                    result.evidenceIndex[record.eventID] = .init(
                        evidenceID: record.context.evidenceID,
                        evidenceSHA256: record.context.evidenceSHA256,
                        count: priorCount + 1
                    )
                    if filter == nil {
                        result.defaultPageMatching += 1
                        if result.defaultPageRecords.count < defaultLimit { result.defaultPageRecords.append(record) }
                    }
                    if let filter, filter.accepts(record) {
                        result.matchingRecords += 1
                        if result.records.count < filter.maximumResults { result.records.append(record) }
                    }
                }
                result.lastDigest = frame.sha256; lineOffset += line.count + 1
            }
            if !hadHeader && data.isEmpty { result.issue(.truncatedTail, segment: item.0, offset: 0, mayContinue: false) }
            if !result.mayContinue { break }
            result.segmentBounds.append(.init(index: item.0, name: item.1, startSequence: segStartSeq, endSequence: result.lastSequence, startDigest: segStartDigest))
        }
        guard Set(try root.names(maximum: initial.maximumSegments + 66)) == Set(result.inventory.keys)
        else { throw NativeLogbookFailure(.externalConflict, "replay inventory changed") }
        for (name, identity) in result.inventory {
            guard NativeLogbookFileIdentity(try root.fileStat(name)) == identity
            else { throw NativeLogbookFailure(.changedFile, "replay file changed") }
        }
        try root.checkAttached(); return result
    }
    private static func replayTail(
        _ root: NativeLogbookDirectory,
        owner: LogbookOwner,
        bounds: [LogbookSegmentBound],
        startIndex: Int,
        filter: NativeLogbookFilter
    ) throws -> (records: [NativeLogbookRecord], matchingRecords: UInt64, issues: [NativeLogbookReadIssue], issueCount: UInt64, mayContinue: Bool) {
        let initial = owner.initialLimits
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var expectedSeq = bounds[startIndex].startSequence
        var expectedDigest = bounds[startIndex].startDigest
        var records: [NativeLogbookRecord] = []
        var matchingRecords: UInt64 = 0
        var issues: [NativeLogbookReadIssue] = []
        var issueCount: UInt64 = 0
        var mayContinue = true
        func recordIssue(_ kind: NativeLogbookIssueKind, segment: UInt64, offset: Int, canContinue: Bool) {
            issueCount = issueCount == UInt64.max ? UInt64.max : issueCount + 1
            if issues.count < 64 { issues.append(.init(segmentIndex: segment, kind: kind, byteOffset: offset, persistenceMayContinue: canContinue)) }
            mayContinue = mayContinue && canContinue
        }
        for seg in bounds[startIndex...] {
            let data = try root.read(seg.name, maximumBytes: initial.maximumSegmentBytes)
            var lineOffset = 0
            let lines = data.split(separator: 10, omittingEmptySubsequences: false)
            var hadHeader = false
            for (lineIndex, line) in lines.enumerated() {
                if lineIndex == lines.count - 1 && line.isEmpty && data.last == 10 { break }
                if lineIndex == lines.count - 1 && data.last != 10 {
                    recordIssue(.truncatedTail, segment: seg.index, offset: lineOffset, canContinue: hadHeader); break
                }
                guard line.count + 1 <= initial.maximumRecordBytes else {
                    recordIssue(.resourceLimit, segment: seg.index, offset: lineOffset, canContinue: false); break
                }
                let lineData = Data(line)
                let frame: LogbookFrame
                do { frame = try decoder.decode(LogbookFrame.self, from: lineData) }
                catch { recordIssue(.malformedTail, segment: seg.index, offset: lineOffset, canContinue: hadHeader); break }
                guard frame.payload.schemaVersion == 1, frame.payload.record?.schemaVersion == nil || frame.payload.record?.schemaVersion == 1
                else { recordIssue(.unsupportedVersion, segment: seg.index, offset: lineOffset, canContinue: false); break }
                guard NativeLogbookCodec.validDigest(frame.sha256), NativeLogbookCodec.validDigest(frame.payload.previousSHA256),
                      frame.sha256 == NativeLogbookCodec.digest(try encoder.encode(frame.payload)),
                      try encoder.encode(frame) == lineData, frame.payload.previousSHA256 == expectedDigest
                else { recordIssue(.checksumMismatch, segment: seg.index, offset: lineOffset, canContinue: false); break }
                if lineIndex == 0 {
                    guard frame.payload.kind == .header, frame.payload.record == nil, let header = frame.payload.header,
                          header.storeID == owner.ownership.storeID, header.segmentIndex == seg.index, header.nextSequence == expectedSeq + 1
                    else { recordIssue(.headerMismatch, segment: seg.index, offset: lineOffset, canContinue: false); break }
                    hadHeader = true
                } else {
                    guard frame.payload.kind == .record, frame.payload.header == nil, let record = frame.payload.record,
                          record.sequence == expectedSeq + 1, record.timeMilliseconds >= 0, record.timeMilliseconds < 32_503_680_000_000,
                          record.context.evidenceSHA256 == nil || NativeLogbookCodec.validDigest(record.context.evidenceSHA256!),
                          record.outcome != .observedSuccess || record.context.hasCompleteReceiptIdentity
                    else { recordIssue(.sequenceMismatch, segment: seg.index, offset: lineOffset, canContinue: false); break }
                    expectedSeq = record.sequence
                    if filter.accepts(record) {
                        matchingRecords += 1
                        if records.count < filter.maximumResults { records.append(record) }
                    }
                }
                expectedDigest = frame.sha256; lineOffset += line.count + 1
            }
            if !hadHeader && data.isEmpty { recordIssue(.truncatedTail, segment: seg.index, offset: 0, canContinue: false) }
            if !mayContinue { break }
        }
        try root.checkAttached()
        return (records, matchingRecords, issues, issueCount, mayContinue)
    }
    private func adopt(_ replay: LogbookReplay) {
        lastSequence = replay.lastSequence; lastDigest = replay.lastDigest; retainedBytes = replay.retainedBytes
        segmentCount = replay.segmentCount; controlCount = replay.controlCount; inventory = replay.inventory
        evidenceIndex = replay.evidenceIndex
        segmentBounds = replay.segmentBounds
        initialDefaultRecords = replay.defaultPageRecords
        initialDefaultMatching = replay.defaultPageMatching
        initialDefaultValid = replay.mayContinue
        limits.maximumRetainedBytes = replay.maximumRetainedBytes; readIssues = replay.issues; readIssueCount = replay.issueCount
    }
    private func verifyInventory() throws {
        let names = try directory.names(maximum: owner.initialLimits.maximumSegments + 66)
        guard Set(names) == Set(inventory.keys) else { throw NativeLogbookFailure(.externalConflict, "store file inventory changed") }
        for name in names {
            guard NativeLogbookFileIdentity(try directory.fileStat(name)) == inventory[name]
            else { throw NativeLogbookFailure(.changedFile, "retained file changed") }
        }
    }
    private func updateIdentity(_ name: String) throws { inventory[name] = .init(try directory.fileStat(name)) }
    private func sealCurrent() { if currentFD >= 0 { Darwin.close(currentFD); currentFD = -1 }; currentName = ""; currentBytes = 0 }
    private func releaseWriter() { if !writerReleased { flock(lockFD, LOCK_UN); Darwin.close(lockFD); writerReleased = true } }
    private func openNewSegment() throws {
        try verifyInventory()
        guard segmentCount < limits.maximumSegments else { state = .segmentLimit; return }
        guard lastSequence < UInt64.max else { state = .segmentLimit; return }
        let index = UInt64(segmentCount + 1)
        let frame = try LogbookFrame(.init(schemaVersion: 1, kind: .header, previousSHA256: lastDigest,
                                          header: .init(storeID: owner.ownership.storeID, segmentID: UUID(), segmentIndex: index, nextSequence: lastSequence + 1), record: nil))
        let bytes = try frame.line()
        guard bytes.count <= limits.maximumRetainedBytes - retainedBytes else { state = .capacityFull; return }
        sealCurrent()
        let name = Self.segmentName(index), descriptor = try directory.createFile(name)
        do {
            try NativeLogbookDirectory.writeAll(descriptor, bytes)
            guard fsync(descriptor) == 0 else { throw NativeLogbookFailure(.io, "sync segment header", errno) }
            try directory.checkDescriptor(descriptor, name: name, expectedSize: bytes.count); try directory.sync()
            let priorDigest = lastDigest
            currentFD = descriptor; currentName = name; currentBytes = bytes.count
            retainedBytes += bytes.count; segmentCount += 1; lastDigest = frame.sha256; try updateIdentity(name)
            segmentBounds.append(.init(index: index, name: name, startSequence: lastSequence, endSequence: lastSequence, startDigest: priorDigest))
        } catch { Darwin.close(descriptor); throw error }
    }
    private func drop(_ reason: NativeLogbookDropReason, count: Int = 1) {
        let previous = drops[reason, default: 0], value = UInt64(count)
        drops[reason] = previous > UInt64.max - value ? UInt64.max : previous + value
    }
    private func reasonForState() -> NativeLogbookDropReason {
        switch state { case .capacityFull: .capacityFull; case .segmentLimit: .segmentLimit; case .readFailure: .readFailure; case .ioFailure: .ioFailure; case .closed: .closed; case .ready: .invalidContext }
    }
    private func fail(_ failure: NativeLogbookFailure, uncertain: UUID? = nil) {
        state = .ioFailure; lastFailure = failure; uncertainEventID = uncertain; sealCurrent()
        drop(.ioFailure, count: queue.count); queue.removeAll(keepingCapacity: true); queuedBytes = 0
        exportPending = nil; spacePending = nil
    }
    package func status() -> NativeLogbookStatus {
        lock.withLock { .init(state: state, storeID: owner.ownership.storeID, lastPersistedSequence: lastSequence,
                             pendingRecords: queue.count, pendingBytes: queuedBytes, retainedBytes: retainedBytes,
                             maximumRetainedBytes: limits.maximumRetainedBytes, drops: drops, lastFailure: lastFailure,
                             readIssues: readIssues, readIssueCount: readIssueCount, uncertainEventID: uncertainEventID,
                             retainedBytesIsExact: state != .ioFailure && state != .readFailure && uncertainEventID == nil && lastFailure == nil, acceptingEvents: acceptingEvents && state == .ready) }
    }
    package func enqueue(_ draft: NativeLogbookDraft) -> NativeLogbookEnqueueReceipt {
        // Sanitization occurs before locking, before queue retention and before any disk operation.
        let record: NativeLogbookRecord
        do { record = try NativeLogbookSanitizer.prepare(draft, limits: owner.initialLimits) }
        catch let failure as NativeLogbookPreparationFailure {
            return lock.withLock { drop(failure.reason); return .init(eventID: draft.eventID, queued: false, dropReason: failure.reason, redactions: []) }
        } catch { return lock.withLock { drop(.invalidContext); return .init(eventID: draft.eventID, queued: false, dropReason: .invalidContext, redactions: []) } }
        let estimated: Int
        do {
            let frame = try LogbookFrame(.init(schemaVersion: 1, kind: .record, previousSHA256: NativeLogbookCodec.genesis, header: nil, record: record.sequenced(UInt64.max)))
            estimated = try frame.line().count
        } catch { return lock.withLock { drop(.invalidContext); return .init(eventID: draft.eventID, queued: false, dropReason: .invalidContext, redactions: record.redactions) } }
        return lock.withLock {
            let reason: NativeLogbookDropReason?
            if !acceptingEvents { reason = .closed }
            else if state != .ready { reason = reasonForState() }
            else if estimated > limits.maximumRecordBytes { reason = .recordTooLarge }
            else if queue.count >= limits.maximumQueuedRecords || estimated > limits.maximumQueuedBytes - queuedBytes { reason = .queueFull }
            else { reason = nil }
            if let reason { drop(reason); return .init(eventID: draft.eventID, queued: false, dropReason: reason, redactions: record.redactions) }
            queue.append((record, estimated)); queuedBytes += estimated
            return .init(eventID: draft.eventID, queued: true, dropReason: nil, redactions: record.redactions)
        }
    }
    /// Cancellation retains unwritten queued records. Cancellation never truncates an in-progress record.
    package func flush(cancellation: NativeLogbookCancellation? = nil) async -> NativeLogbookFlushReceipt {
        await Task.yield()
        return lock.withLock {
            var persisted = 0, cancelled = false
            while !queue.isEmpty, state == .ready {
                if Task.isCancelled || cancellation?.isCancelled == true { cancelled = true; break }
                let entry = queue[0]
                do {
                    try verifyInventory()
                    let record = entry.record.sequenced(lastSequence + 1)
                    let frame = try LogbookFrame(.init(schemaVersion: 1, kind: .record, previousSHA256: lastDigest, header: nil, record: record))
                    var bytes = try frame.line()
                    if bytes.count > limits.maximumSegmentBytes - currentBytes {
                        try openNewSegment()
                        if state != .ready { break }
                        // Rotation changes the chain head, so the record frame must be rebuilt.
                        bytes = try LogbookFrame(.init(schemaVersion: 1, kind: .record, previousSHA256: lastDigest, header: nil, record: record)).line()
                    }
                    guard bytes.count <= limits.maximumRetainedBytes - retainedBytes else { state = .capacityFull; sealCurrent(); break }
                    guard currentFD >= 0 else { throw NativeLogbookFailure(.io, "missing append descriptor") }
                    try directory.checkDescriptor(currentFD, name: currentName, expectedSize: currentBytes)
                    #if LOGBOOK_TESTING
                    try NativeLogbookDirectory.writeAll(currentFD, bytes, byteBudget: testFaults.writeByteBudget)
                    if testFaults.failSync { throw NativeLogbookFailure(.io, "fixture sync failure", EIO) }
                    #else
                    try NativeLogbookDirectory.writeAll(currentFD, bytes)
                    #endif
                    guard fsync(currentFD) == 0 else { throw NativeLogbookFailure(.io, "sync record", errno) }
                    currentBytes += bytes.count; retainedBytes += bytes.count
                    try directory.checkDescriptor(currentFD, name: currentName, expectedSize: currentBytes); try updateIdentity(currentName)
                    let committed = try JSONDecoder().decode(LogbookFrame.self, from: bytes.dropLast())
                    lastDigest = committed.sha256; lastSequence = record.sequence
                    let priorCount = evidenceIndex[record.eventID]?.count ?? 0
                    evidenceIndex[record.eventID] = .init(
                        evidenceID: record.context.evidenceID,
                        evidenceSHA256: record.context.evidenceSHA256,
                        count: priorCount + 1
                    )
                    if !segmentBounds.isEmpty {
                        segmentBounds[segmentBounds.count - 1].endSequence = record.sequence
                    }
                    initialDefaultValid = false
                    queuedBytes -= entry.estimate; queue.removeFirst(); persisted += 1
                    exportPending = nil
                    #if LOGBOOK_TESTING
                    if let count = testFaults.cancelAfterPersisted, persisted >= count { cancellation?.cancel() }
                    #endif
                } catch let failure as NativeLogbookFailure { fail(failure, uncertain: entry.record.eventID) }
                catch { fail(.init(.io, "flush encoding"), uncertain: entry.record.eventID) }
            }
            if state != .ready, !queue.isEmpty { drop(reasonForState(), count: queue.count); queue.removeAll(keepingCapacity: true); queuedBytes = 0 }
            return .init(persistedRecords: persisted, pendingRecords: queue.count, cancelled: cancelled, state: state)
        }
    }
    package func initialQuery() throws -> NativeLogbookQuery {
        try lock.withLock {
            guard state != .closed else { throw NativeLogbookFailure(.io, "query closed store") }
            if initialDefaultValid, (state == .ready || state == .capacityFull || state == .segmentLimit) {
                do {
                    try verifyInventory()
                    try directory.checkAttached()
                    return .init(
                        records: initialDefaultRecords,
                        matchingRecords: initialDefaultMatching,
                        resultTruncated: initialDefaultMatching > UInt64(initialDefaultRecords.count),
                        issues: readIssues,
                        issueCount: readIssueCount
                    )
                } catch let failure as NativeLogbookFailure {
                    state = .readFailure; lastFailure = failure; sealCurrent(); drop(.readFailure, count: queue.count); queue.removeAll(keepingCapacity: true); queuedBytes = 0; throw failure
                }
            }
            return try queryLocked(.init())
        }
    }
    package func committedEvidence(for eventID: UUID) throws -> NativeLogbookEvidenceRef? {
        try committedEvidenceMap(for: [eventID])[eventID]
    }
    package func committedEvidenceMap(for eventIDs: Set<UUID>) throws -> [UUID: NativeLogbookEvidenceRef] {
        try lock.withLock {
            guard state != .closed else { throw NativeLogbookFailure(.io, "query closed store") }
            do {
                if state == .ready || state == .capacityFull || state == .segmentLimit {
                    try verifyInventory()
                    try directory.checkAttached()
                    var result: [UUID: NativeLogbookEvidenceRef] = [:]
                    result.reserveCapacity(eventIDs.count)
                    for id in eventIDs {
                        if let ref = evidenceIndex[id] {
                            result[id] = ref
                        }
                    }
                    return result
                }
                let replay = try Self.replay(directory, owner: owner, filter: nil)
                readIssues = replay.issues; readIssueCount = replay.issueCount
                if !replay.mayContinue {
                    state = .readFailure; lastFailure = .init(.headerMismatch, "query replay integrity"); sealCurrent(); drop(.readFailure, count: queue.count); queue.removeAll(keepingCapacity: true); queuedBytes = 0
                } else {
                    evidenceIndex = replay.evidenceIndex
                    segmentBounds = replay.segmentBounds
                }
                var result: [UUID: NativeLogbookEvidenceRef] = [:]
                result.reserveCapacity(eventIDs.count)
                for id in eventIDs {
                    if let ref = replay.evidenceIndex[id] {
                        result[id] = ref
                    }
                }
                return result
            } catch let failure as NativeLogbookFailure {
                state = .readFailure; lastFailure = failure; sealCurrent(); drop(.readFailure, count: queue.count); queue.removeAll(keepingCapacity: true); queuedBytes = 0; throw failure
            }
        }
    }
    package func query(_ filter: NativeLogbookFilter = .init()) throws -> NativeLogbookQuery {
        try filter.validate()
        return try lock.withLock {
            try queryLocked(filter)
        }
    }
    private func queryLocked(_ filter: NativeLogbookFilter) throws -> NativeLogbookQuery {
        guard state != .closed else { throw NativeLogbookFailure(.io, "query closed store") }
        do {
            let canUseTailFastPath = (state == .ready || state == .capacityFull || state == .segmentLimit)
            if canUseTailFastPath {
                try verifyInventory()
                try directory.checkAttached()
                if readIssueCount == 0, filter.afterSequence > 0, !segmentBounds.isEmpty, segmentBounds.count == segmentCount {
                    if filter.afterSequence >= lastSequence {
                        return .init(records: [], matchingRecords: 0, resultTruncated: false, issues: readIssues, issueCount: readIssueCount)
                    }
                    if let startIdx = segmentBounds.firstIndex(where: { $0.endSequence > filter.afterSequence }) {
                        let tail = try Self.replayTail(directory, owner: owner, bounds: segmentBounds, startIndex: startIdx, filter: filter)
                        if !tail.mayContinue {
                            readIssues = tail.issues; readIssueCount = tail.issueCount
                            state = .readFailure; lastFailure = .init(.headerMismatch, "query replay integrity"); sealCurrent(); drop(.readFailure, count: queue.count); queue.removeAll(keepingCapacity: true); queuedBytes = 0
                        }
                        return .init(
                            records: tail.records,
                            matchingRecords: tail.matchingRecords,
                            resultTruncated: tail.matchingRecords > UInt64(tail.records.count),
                            issues: tail.issues,
                            issueCount: tail.issueCount
                        )
                    }
                }
            }
            let replay = try Self.replay(directory, owner: owner, filter: filter)
            readIssues = replay.issues; readIssueCount = replay.issueCount
            if !replay.mayContinue { state = .readFailure; lastFailure = .init(.headerMismatch, "query replay integrity"); sealCurrent(); drop(.readFailure, count: queue.count); queue.removeAll(keepingCapacity: true); queuedBytes = 0 }
            else { evidenceIndex = replay.evidenceIndex; segmentBounds = replay.segmentBounds }
            return .init(records: replay.records, matchingRecords: replay.matchingRecords,
                         resultTruncated: replay.matchingRecords > UInt64(replay.records.count), issues: replay.issues, issueCount: replay.issueCount)
        } catch let failure as NativeLogbookFailure {
            state = .readFailure; lastFailure = failure; sealCurrent(); drop(.readFailure, count: queue.count); queue.removeAll(keepingCapacity: true); queuedBytes = 0; throw failure
        }
    }
    package func close(cancellation: NativeLogbookCancellation? = nil) async -> NativeLogbookFlushReceipt {
        lock.withLock { acceptingEvents = false }
        let result = await flush(cancellation: cancellation)
        return lock.withLock {
            if queue.isEmpty { state = .closed; sealCurrent(); releaseWriter(); exportPending = nil; spacePending = nil }
            return .init(persistedRecords: result.persistedRecords, pendingRecords: queue.count, cancelled: result.cancelled, state: state)
        }
    }
    package func closeDiscardingPending() {
        lock.withLock { acceptingEvents = false; drop(.explicitDiscard, count: queue.count); queue.removeAll(keepingCapacity: true); queuedBytes = 0; state = .closed; sealCurrent(); releaseWriter(); exportPending = nil; spacePending = nil }
    }
    package func prepareExport(_ filter: NativeLogbookFilter = .init()) throws -> NativeLogbookExportPreview {
        try filter.validate()
        return try lock.withLock {
            guard state != .closed else { throw NativeLogbookFailure(.io, "export closed store") }
            if state != .ioFailure && state != .readFailure { try verifyInventory() }
            let replay = try Self.replay(directory, owner: owner, filter: filter)
            guard replay.mayContinue else { throw NativeLogbookFailure(.headerMismatch, "export integrity failure") }
            var payload = Data()
            for record in replay.records {
                var line = try NativeLogbookCodec.encode(record); line.append(10)
                guard line.count <= 8_388_608 - payload.count else { throw NativeLogbookFailure(.resourceLimit, "export byte limit") }
                payload.append(line)
            }
            let preview = NativeLogbookExportPreview(confirmationID: UUID(), storeID: owner.ownership.storeID,
                throughSequence: replay.lastSequence, recordCount: replay.records.count, matchingRecords: replay.matchingRecords,
                resultTruncated: replay.matchingRecords > UInt64(replay.records.count), sanitizedPayloadBytes: payload.count,
                payloadSHA256: NativeLogbookCodec.digest(payload), readIssueCount: replay.issueCount,
                expiresMilliseconds: try NativeLogbookCodec.milliseconds(Date()) + 300_000)
            exportPending = (preview, payload); return preview
        }
    }
    /// The App must display the preview and obtain an explicit confirmation before passing true.
    package func confirmExport(confirmationID: UUID, userConfirmed: Bool, parentDirectory: URL) throws -> NativeLogbookExportReceipt {
        try lock.withLock {
            guard userConfirmed else { throw NativeLogbookFailure(.confirmationRequired, "export confirmation") }
            guard let pending = exportPending, pending.preview.confirmationID == confirmationID, state != .closed,
                  pending.preview.expiresMilliseconds >= (try NativeLogbookCodec.milliseconds(Date()))
            else { throw NativeLogbookFailure(.staleConfirmation, "export preview expired or changed") }
            let replay = try Self.replay(directory, owner: owner, filter: nil)
            guard replay.mayContinue, replay.lastSequence == pending.preview.throughSequence,
                  replay.inventory == inventory
            else { throw NativeLogbookFailure(.staleConfirmation, "export basis changed") }
            guard parentDirectory.isFileURL else { throw NativeLogbookFailure(.unsafePath, "export parent") }
            let parent = try NativeLogbookDirectory.openAbsolute(parentDirectory.path)
            let name = "logbook-export-" + UUID().uuidString
            let export = try parent.createDirectory(name)
            // Consume the preview before writing: a failed export is retained and never overwritten/retried in-place.
            exportPending = nil
            do {
                #if LOGBOOK_TESTING
                try export.writeNew("records-v1.jsonl", data: pending.payload, byteBudget: testFaults.exportByteBudget)
                #else
                try export.writeNew("records-v1.jsonl", data: pending.payload)
                #endif
                try export.writeNew("manifest-v1.json", data: NativeLogbookCodec.encode(pending.preview))
            } catch let failure as NativeLogbookFailure {
                throw NativeLogbookExportFailure(failure: failure, retainedDirectory: URL(fileURLWithPath: export.path, isDirectory: true))
            } catch {
                throw NativeLogbookExportFailure(failure: .init(.io, "export write"), retainedDirectory: URL(fileURLWithPath: export.path, isDirectory: true))
            }
            return .init(directory: URL(fileURLWithPath: export.path, isDirectory: true), recordCount: pending.preview.recordCount,
                         payloadSHA256: pending.preview.payloadSHA256)
        }
    }
    package func prepareRetainedSpaceIncrease(to maximumBytes: Int) throws -> NativeLogbookSpacePreview {
        try lock.withLock {
            guard state == .ready || state == .capacityFull, maximumBytes > limits.maximumRetainedBytes,
                  maximumBytes <= 1_073_741_824, controlCount < 64
            else { throw NativeLogbookFailure(.resourceLimit, "retained space increase") }
            try verifyInventory()
            let preview = NativeLogbookSpacePreview(confirmationID: UUID(), currentMaximumBytes: limits.maximumRetainedBytes,
                proposedMaximumBytes: maximumBytes, retainedBytes: retainedBytes,
                expiresMilliseconds: try NativeLogbookCodec.milliseconds(Date()) + 300_000)
            spacePending = preview; return preview
        }
    }
    /// Retains every existing file. This interface only raises the budget after explicit confirmation.
    package func confirmRetainedSpaceIncrease(confirmationID: UUID, userConfirmed: Bool) throws {
        try lock.withLock {
            guard userConfirmed else { throw NativeLogbookFailure(.confirmationRequired, "space confirmation") }
            guard let pending = spacePending, pending.confirmationID == confirmationID,
                  pending.currentMaximumBytes == limits.maximumRetainedBytes, pending.retainedBytes == retainedBytes,
                  state == .ready || state == .capacityFull,
                  pending.expiresMilliseconds >= (try NativeLogbookCodec.milliseconds(Date()))
            else { throw NativeLogbookFailure(.staleConfirmation, "space preview expired or changed") }
            try verifyInventory()
            let budget = LogbookBudget(schemaVersion: 1, storeID: owner.ownership.storeID, index: UInt64(controlCount + 1),
                previousMaximumBytes: limits.maximumRetainedBytes, maximumBytes: pending.proposedMaximumBytes,
                confirmationID: confirmationID, confirmedAtMilliseconds: try NativeLogbookCodec.milliseconds(Date()))
            let bytes = try NativeLogbookCodec.encode(budget)
            guard bytes.count <= pending.proposedMaximumBytes - retainedBytes else { throw NativeLogbookFailure(.resourceLimit, "space marker byte limit") }
            spacePending = nil
            do {
                let name = Self.budgetName(budget.index); try directory.writeNew(name, data: bytes)
                retainedBytes += bytes.count; controlCount += 1; limits.maximumRetainedBytes = pending.proposedMaximumBytes; try updateIdentity(name)
                state = .ready; sealCurrent(); try openNewSegment()
            } catch let failure as NativeLogbookFailure { fail(failure); throw failure }
            catch { let failure = NativeLogbookFailure(.io, "space marker write"); fail(failure); throw failure }
        }
    }
}
