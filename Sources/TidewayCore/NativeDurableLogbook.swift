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
package enum NativeLogbookRotationPolicy: Sendable {
    case automatic
    case manualOnly
}

private struct LogbookRotationAnchor: Codable, Equatable {
    let schemaVersion: Int
    let storeID: UUID
    let firstRetainedSegmentIndex: UInt64
    let baseSequence: UInt64
    let baseDigest: String
    let prunedSegmentCount: UInt64
    let prunedBytes: UInt64
}

private struct LogbookFileIdentityRecord: Codable, Equatable {
    let device: Int32
    let inode: UInt64
    let size: Int64
    let modifiedSeconds: Int64
    let modifiedNanos: Int64
    let changedSeconds: Int64
    let changedNanos: Int64

    init(_ id: NativeLogbookFileIdentity) {
        self.device = id.device
        self.inode = id.inode
        self.size = id.size
        self.modifiedSeconds = id.modifiedSeconds
        self.modifiedNanos = id.modifiedNanos
        self.changedSeconds = id.changedSeconds
        self.changedNanos = id.changedNanos
    }

    func matches(_ id: NativeLogbookFileIdentity) -> Bool {
        device == id.device && inode == id.inode && size == id.size
            && modifiedSeconds == id.modifiedSeconds && modifiedNanos == id.modifiedNanos
            && changedSeconds == id.changedSeconds && changedNanos == id.changedNanos
    }
}

private struct LogbookSealedSegmentSummary: Codable, Equatable {
    let index: UInt64
    let name: String
    let identity: LogbookFileIdentityRecord
    let startSequence: UInt64
    let endSequence: UInt64
    let startDigest: String
    let endDigest: String
    let recordCount: UInt64
}

private struct LogbookCheckpointPayload: Codable, Equatable {
    let schemaVersion: Int
    let storeID: UUID
    let firstRetainedSegmentIndex: UInt64
    let sealedThroughSegment: UInt64
    let lastSequence: UInt64
    let lastDigest: String
    let totalSealedRecords: UInt64
    let segments: [LogbookSealedSegmentSummary]
}

private struct LogbookCheckpoint: Codable, Equatable {
    let payload: LogbookCheckpointPayload
    let sha256: String

    init(_ payload: LogbookCheckpointPayload) throws {
        self.payload = payload
        self.sha256 = NativeLogbookCodec.digest(try NativeLogbookCodec.encode(payload))
    }

    func isValid() throws -> Bool {
        guard NativeLogbookCodec.validDigest(sha256) else { return false }
        return sha256 == NativeLogbookCodec.digest(try NativeLogbookCodec.encode(payload))
    }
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
    var endDigest: String
    var recordCount: UInt64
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
    var nextSegmentIndex: UInt64 = 1
    var firstRetainedSegmentIndex: UInt64 = 1
    var prunedSegmentCount: UInt64 = 0
    var prunedBytes: UInt64 = 0
    var evidenceIndexComplete: Bool = true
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
    private static let rotationAnchorName = "rotation-anchor-v1.json"
    private static let checkpointName = "checkpoint-v1.json"
    private static let tempRotationAnchorName = ".rotation-anchor-v1.tmp"
    private static let tempCheckpointName = ".checkpoint-v1.tmp"
    private static let controlFileNames: Set<String> = [
        "owner-v1.json", "writer.lock", rotationAnchorName, checkpointName
    ]

    private let lock = NSLock()
    private let directory: NativeLogbookDirectory
    private let owner: LogbookOwner
    private let lockFD: Int32
    private let rotationPolicy: NativeLogbookRotationPolicy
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
    private var firstRetainedSegmentIndex: UInt64 = 1
    private var nextSegmentIndex: UInt64 = 1
    private var prunedSegmentCount: UInt64 = 0
    private var prunedBytes: UInt64 = 0
    private var evidenceIndexComplete: Bool = true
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
    package init(
        directory url: URL,
        mode: NativeLogbookOpenMode,
        limits requestedLimits: NativeLogbookLimits = .init(),
        rotationPolicy: NativeLogbookRotationPolicy = .automatic
    ) throws {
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
        directory = root; owner = marker; limits = requestedLimits; lockFD = writer; self.rotationPolicy = rotationPolicy
        if case .reopen = mode {
            if let existing = try? root.names(maximum: marker.initialLimits.maximumSegments + 72) {
                for staleTemp in [Self.tempRotationAnchorName, Self.tempCheckpointName] where existing.contains(staleTemp) {
                    try? root.unlinkFile(staleTemp)
                }
            }
        }
        let replay: LogbookReplay
        do {
            replay = try Self.replay(
                root,
                owner: marker,
                filter: nil,
                allowCheckpointFastPath: true,
                allowOverBudgetForAutoRotate: rotationPolicy == .automatic
            )
            adopt(replay)
        } catch let failure as NativeLogbookFailure {
            state = .readFailure; lastFailure = failure; return
        } catch { state = .readFailure; lastFailure = .init(.io, "initial replay"); return }
        if !replay.mayContinue { state = .readFailure; lastFailure = .init(.headerMismatch, "replay integrity"); return }
        do {
            if rotationPolicy == .automatic && (retainedBytes + 2048 > limits.maximumRetainedBytes || segmentCount >= limits.maximumSegments) {
                _ = try rotateOldestSegmentsIfNeeded(requiredBytes: 4096)
            }
            if retainedBytes > limits.maximumRetainedBytes {
                state = .capacityFull
                return
            }
            try openNewSegment()
        }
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
    private static func replay(
        _ root: NativeLogbookDirectory,
        owner: LogbookOwner,
        filter: NativeLogbookFilter?,
        allowCheckpointFastPath: Bool = false,
        allowOverBudgetForAutoRotate: Bool = false
    ) throws -> LogbookReplay {
        let initial = owner.initialLimits
        let names = try root.names(maximum: initial.maximumSegments + 72)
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
            else if !controlFileNames.contains(name) { throw NativeLogbookFailure(.externalConflict, "unexpected store file") }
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
        if !allowOverBudgetForAutoRotate {
            guard result.retainedBytes <= result.maximumRetainedBytes else { throw NativeLogbookFailure(.resourceLimit, "retained configured limit") }
        }
        if names.contains(rotationAnchorName) {
            let anchorData = try root.read(rotationAnchorName, maximumBytes: 4096)
            let anchor: LogbookRotationAnchor
            do { anchor = try JSONDecoder().decode(LogbookRotationAnchor.self, from: anchorData) }
            catch { throw NativeLogbookFailure(.ownershipMismatch, "rotation anchor decode") }
            guard anchor.schemaVersion == 1,
                  anchor.storeID == owner.ownership.storeID,
                  anchor.firstRetainedSegmentIndex >= 1,
                  NativeLogbookCodec.validDigest(anchor.baseDigest),
                  try NativeLogbookCodec.encode(anchor) == anchorData else {
                throw NativeLogbookFailure(.ownershipMismatch, "rotation anchor identity")
            }
            result.firstRetainedSegmentIndex = anchor.firstRetainedSegmentIndex
            result.lastSequence = anchor.baseSequence
            result.lastDigest = anchor.baseDigest
            result.prunedSegmentCount = anchor.prunedSegmentCount
            result.prunedBytes = anchor.prunedBytes
        }
        var replayStartOffset = 0
        if allowCheckpointFastPath, filter == nil, names.contains(checkpointName), !segments.isEmpty {
            if let cpData = try? root.read(checkpointName, maximumBytes: 4 * 1024 * 1024),
               let checkpoint = try? JSONDecoder().decode(LogbookCheckpoint.self, from: cpData),
               (try? checkpoint.isValid()) == true,
               checkpoint.payload.schemaVersion == 1,
               checkpoint.payload.storeID == owner.ownership.storeID,
               checkpoint.payload.firstRetainedSegmentIndex == result.firstRetainedSegmentIndex,
               !checkpoint.payload.segments.isEmpty,
               checkpoint.payload.segments.count <= segments.count,
               NativeLogbookCodec.validDigest(checkpoint.payload.lastDigest) {
                var allMatched = true
                for (i, summary) in checkpoint.payload.segments.enumerated() {
                    let expectedIndex = result.firstRetainedSegmentIndex + UInt64(i)
                    let diskSeg = segments[i]
                    guard summary.index == expectedIndex,
                          diskSeg.0 == expectedIndex,
                          summary.name == diskSeg.1,
                          let diskID = result.inventory[summary.name],
                          summary.identity.matches(diskID),
                          NativeLogbookCodec.validDigest(summary.startDigest),
                          NativeLogbookCodec.validDigest(summary.endDigest) else {
                        allMatched = false
                        break
                    }
                }
                if allMatched, let lastSummary = checkpoint.payload.segments.last,
                   lastSummary.index == checkpoint.payload.sealedThroughSegment,
                   lastSummary.endSequence == checkpoint.payload.lastSequence,
                   lastSummary.endDigest == checkpoint.payload.lastDigest {
                    result.segmentBounds = checkpoint.payload.segments.map {
                        LogbookSegmentBound(
                            index: $0.index,
                            name: $0.name,
                            startSequence: $0.startSequence,
                            endSequence: $0.endSequence,
                            startDigest: $0.startDigest,
                            endDigest: $0.endDigest,
                            recordCount: $0.recordCount
                        )
                    }
                    result.lastSequence = checkpoint.payload.lastSequence
                    result.lastDigest = checkpoint.payload.lastDigest
                    result.defaultPageMatching = checkpoint.payload.totalSealedRecords
                    result.evidenceIndexComplete = false
                    replayStartOffset = checkpoint.payload.segments.count
                }
            }
        }
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let defaultLimit = 256
        for offset in replayStartOffset..<segments.count {
            let item = segments[offset]
            guard item.0 == result.firstRetainedSegmentIndex + UInt64(offset) else { result.issue(.sequenceMismatch, segment: item.0, offset: 0, mayContinue: false); break }
            let segStartSeq = result.lastSequence
            let segStartDigest = result.lastDigest
            var segRecordCount: UInt64 = 0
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
                    segRecordCount += 1
                    let priorCount = result.evidenceIndex[record.eventID]?.count ?? 0
                    result.evidenceIndex[record.eventID] = .init(
                        evidenceID: record.context.evidenceID,
                        evidenceSHA256: record.context.evidenceSHA256,
                        count: priorCount + 1
                    )
                    if filter == nil {
                        result.defaultPageMatching += 1
                        if result.evidenceIndexComplete && result.defaultPageRecords.count < defaultLimit { result.defaultPageRecords.append(record) }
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
            result.segmentBounds.append(.init(
                index: item.0,
                name: item.1,
                startSequence: segStartSeq,
                endSequence: result.lastSequence,
                startDigest: segStartDigest,
                endDigest: result.lastDigest,
                recordCount: segRecordCount
            ))
        }
        if let lastSeg = segments.last {
            result.nextSegmentIndex = lastSeg.0 + 1
        } else {
            result.nextSegmentIndex = result.firstRetainedSegmentIndex
        }
        guard Set(try root.names(maximum: initial.maximumSegments + 72)) == Set(result.inventory.keys)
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
        firstRetainedSegmentIndex = replay.firstRetainedSegmentIndex
        nextSegmentIndex = replay.nextSegmentIndex
        prunedSegmentCount = replay.prunedSegmentCount
        prunedBytes = replay.prunedBytes
        evidenceIndexComplete = replay.evidenceIndexComplete
        evidenceIndex = replay.evidenceIndex
        segmentBounds = replay.segmentBounds
        initialDefaultRecords = replay.defaultPageRecords
        initialDefaultMatching = replay.defaultPageMatching
        initialDefaultValid = replay.mayContinue && replay.evidenceIndexComplete
        limits.maximumRetainedBytes = replay.maximumRetainedBytes; readIssues = replay.issues; readIssueCount = replay.issueCount
    }
    private func verifyInventory() throws {
        let names = try directory.names(maximum: owner.initialLimits.maximumSegments + 72)
        guard Set(names) == Set(inventory.keys) else { throw NativeLogbookFailure(.externalConflict, "store file inventory changed") }
        for name in names {
            guard NativeLogbookFileIdentity(try directory.fileStat(name)) == inventory[name]
            else { throw NativeLogbookFailure(.changedFile, "retained file changed") }
        }
    }
    private func updateIdentity(_ name: String) throws { inventory[name] = .init(try directory.fileStat(name)) }
    private func sealCurrent() { if currentFD >= 0 { Darwin.close(currentFD); currentFD = -1 }; currentName = ""; currentBytes = 0 }
    private func releaseWriter() { if !writerReleased { flock(lockFD, LOCK_UN); Darwin.close(lockFD); writerReleased = true } }
    private func atomicWriteControlFile(name: String, tempName: String, data: Data) throws {
        let existingNames = try directory.names(maximum: owner.initialLimits.maximumSegments + 72)
        if existingNames.contains(tempName) {
            try directory.unlinkFile(tempName)
        }
        try directory.writeNew(tempName, data: data)
        try directory.renameFile(from: tempName, to: name)
        try updateIdentity(name)
    }
    private func writeCheckpointLocked() throws {
        let sealedCount = currentFD >= 0 ? max(0, segmentBounds.count - 1) : segmentBounds.count
        guard sealedCount > 0 else { return }
        var summaries: [LogbookSealedSegmentSummary] = []
        summaries.reserveCapacity(sealedCount)
        var totalRecords: UInt64 = 0
        for bound in segmentBounds.prefix(sealedCount) {
            guard let id = inventory[bound.name] else { return }
            summaries.append(.init(
                index: bound.index,
                name: bound.name,
                identity: .init(id),
                startSequence: bound.startSequence,
                endSequence: bound.endSequence,
                startDigest: bound.startDigest,
                endDigest: bound.endDigest,
                recordCount: bound.recordCount
            ))
            totalRecords += bound.recordCount
        }
        guard let lastSealed = summaries.last else { return }
        let payload = LogbookCheckpointPayload(
            schemaVersion: 1,
            storeID: owner.ownership.storeID,
            firstRetainedSegmentIndex: firstRetainedSegmentIndex,
            sealedThroughSegment: lastSealed.index,
            lastSequence: lastSealed.endSequence,
            lastDigest: lastSealed.endDigest,
            totalSealedRecords: totalRecords,
            segments: summaries
        )
        let checkpoint = try LogbookCheckpoint(payload)
        let data = try NativeLogbookCodec.encode(checkpoint)
        let previousSize = Int(inventory[Self.checkpointName]?.size ?? 0)
        let projectedBytes = max(0, retainedBytes - previousSize) + data.count
        guard projectedBytes <= limits.maximumRetainedBytes else { return }
        try atomicWriteControlFile(name: Self.checkpointName, tempName: Self.tempCheckpointName, data: data)
        retainedBytes = projectedBytes
    }
    @discardableResult
    private func rotateOldestSegmentsIfNeeded(requiredBytes: Int) throws -> Bool {
        guard rotationPolicy == .automatic else { return false }
        let needsByteRoom = retainedBytes + requiredBytes > limits.maximumRetainedBytes
        let needsSegmentSlot = segmentCount >= limits.maximumSegments
        guard needsByteRoom || needsSegmentSlot else { return false }

        let maxPrunable = max(0, segmentBounds.count - 1)
        guard maxPrunable >= 1 else { return false }

        let targetFreeBytes = max(requiredBytes, limits.maximumRetainedBytes / 10)
        var pruneCount = 0
        var freedBytes = 0
        while pruneCount < maxPrunable {
            let needMoreBytes = (retainedBytes - freedBytes + targetFreeBytes) > limits.maximumRetainedBytes
            let needMoreSlots = (segmentCount - pruneCount) >= limits.maximumSegments
            if !needMoreBytes && !needMoreSlots { break }
            let seg = segmentBounds[pruneCount]
            freedBytes += Int(inventory[seg.name]?.size ?? 0)
            pruneCount += 1
        }
        guard pruneCount > 0, pruneCount < segmentBounds.count else { return false }

        let nextFirst = segmentBounds[pruneCount]
        let anchor = LogbookRotationAnchor(
            schemaVersion: 1,
            storeID: owner.ownership.storeID,
            firstRetainedSegmentIndex: nextFirst.index,
            baseSequence: nextFirst.startSequence,
            baseDigest: nextFirst.startDigest,
            prunedSegmentCount: prunedSegmentCount + UInt64(pruneCount),
            prunedBytes: prunedBytes + UInt64(freedBytes)
        )
        let anchorData = try NativeLogbookCodec.encode(anchor)
        let oldAnchorSize = Int(inventory[Self.rotationAnchorName]?.size ?? 0)
        // Step 1: Durably commit anchor BEFORE unlinking oldest segments so crash mid-rotation stays valid.
        try atomicWriteControlFile(name: Self.rotationAnchorName, tempName: Self.tempRotationAnchorName, data: anchorData)
        retainedBytes = max(0, retainedBytes - oldAnchorSize) + anchorData.count

        // Step 2: Unlink pruned oldest segments and update in-memory state.
        for i in 0..<pruneCount {
            let seg = segmentBounds[i]
            let size = Int(inventory[seg.name]?.size ?? 0)
            try directory.unlinkFile(seg.name)
            inventory.removeValue(forKey: seg.name)
            retainedBytes = max(0, retainedBytes - size)
        }
        segmentBounds.removeFirst(pruneCount)
        segmentCount -= pruneCount
        firstRetainedSegmentIndex = nextFirst.index
        prunedSegmentCount = anchor.prunedSegmentCount
        prunedBytes = anchor.prunedBytes
        initialDefaultValid = false
        try? writeCheckpointLocked()
        return true
    }
    private func openNewSegment() throws {
        try verifyInventory()
        guard lastSequence < UInt64.max else { state = .segmentLimit; return }
        let index = nextSegmentIndex
        let frame = try LogbookFrame(.init(schemaVersion: 1, kind: .header, previousSHA256: lastDigest,
                                          header: .init(storeID: owner.ownership.storeID, segmentID: UUID(), segmentIndex: index, nextSequence: lastSequence + 1), record: nil))
        let bytes = try frame.line()
        _ = try rotateOldestSegmentsIfNeeded(requiredBytes: bytes.count + 4096)
        guard segmentCount < limits.maximumSegments else { state = .segmentLimit; return }
        guard bytes.count <= limits.maximumRetainedBytes - retainedBytes else { state = .capacityFull; return }
        sealCurrent()
        try? writeCheckpointLocked()
        let name = Self.segmentName(index), descriptor = try directory.createFile(name)
        do {
            try NativeLogbookDirectory.writeAll(descriptor, bytes)
            guard fsync(descriptor) == 0 else { throw NativeLogbookFailure(.io, "sync segment header", errno) }
            try directory.checkDescriptor(descriptor, name: name, expectedSize: bytes.count); try directory.sync()
            let priorDigest = lastDigest
            currentFD = descriptor; currentName = name; currentBytes = bytes.count
            retainedBytes += bytes.count; segmentCount += 1; nextSegmentIndex = index + 1; lastDigest = frame.sha256; try updateIdentity(name)
            segmentBounds.append(.init(index: index, name: name, startSequence: lastSequence, endSequence: lastSequence, startDigest: priorDigest, endDigest: frame.sha256, recordCount: 0))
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
                    if bytes.count > limits.maximumRetainedBytes - retainedBytes {
                        _ = try rotateOldestSegmentsIfNeeded(requiredBytes: bytes.count)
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
                        segmentBounds[segmentBounds.count - 1].endDigest = committed.sha256
                        segmentBounds[segmentBounds.count - 1].recordCount += 1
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
                    if !evidenceIndexComplete {
                        let fullReplay = try Self.replay(directory, owner: owner, filter: nil, allowCheckpointFastPath: false)
                        readIssues = fullReplay.issues; readIssueCount = fullReplay.issueCount
                        if !fullReplay.mayContinue {
                            state = .readFailure; lastFailure = .init(.headerMismatch, "query replay integrity"); sealCurrent(); drop(.readFailure, count: queue.count); queue.removeAll(keepingCapacity: true); queuedBytes = 0
                        } else {
                            evidenceIndex = fullReplay.evidenceIndex
                            segmentBounds = fullReplay.segmentBounds
                            evidenceIndexComplete = true
                        }
                    }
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
            if queue.isEmpty {
                let canCheckpoint = (state == .ready || state == .capacityFull || state == .segmentLimit)
                sealCurrent()
                if canCheckpoint {
                    try? writeCheckpointLocked()
                }
                state = .closed
                releaseWriter()
                exportPending = nil
                spacePending = nil
            }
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
