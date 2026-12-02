import Foundation
import Darwin

private struct AutomationOwner: Codable, Equatable {
    let schemaVersion: Int
    let family: String
    let ownership: NativeLogbookOwnership
    let limits: NativeAutomationLimits
}
private struct AutomationFrame: Codable {
    let schemaVersion: Int
    let storeID: UUID
    let sequence: UInt64
    let previousSHA256: String
    let payload: Data // Exact encoded snapshot bytes. Hashing does not re-encode public Cron Set values.
    let payloadSHA256: String
}
#if AUTOMATION_TESTING
package struct NativeAutomationStoreFault: Sendable {
    package var nextWriteByteBudget: Int?
    package init() {}
}
#endif
final class NativeAutomationStateStore {
    private let directory: NativeLogbookDirectory
    private let owner: AutomationOwner
    private var writerFD: Int32
    private var inventory: [String: NativeLogbookFileIdentity] = [:]
    private var lastSHA256 = NativeAutomationCodec.genesis
    private(set) var sequence: UInt64 = 0
    private(set) var retainedBytes = 0
    private(set) var state: NativeAutomationStoreState = .ready
    private(set) var failure: NativeLogbookFailure?
    private(set) var loaded = NativeAutomationPersistentState()
    private(set) var consumedEvents: Set<UUID> = []
    var ownership: NativeLogbookOwnership { owner.ownership }
    #if AUTOMATION_TESTING
    var testFault = NativeAutomationStoreFault()
    #endif
    init(url: URL, mode: NativeLogbookOpenMode, limits: NativeAutomationLimits) throws {
        try limits.validate()
        guard url.isFileURL else { throw NativeLogbookFailure(.unsafePath, "automation store URL") }
        let root: NativeLogbookDirectory, marker: AutomationOwner
        switch mode {
        case .createNew:
            let parent = try NativeLogbookDirectory.openAbsolute(url.deletingLastPathComponent().path)
            root = try parent.createDirectory(url.lastPathComponent)
            marker = .init(schemaVersion: 1, family: "automation-core", ownership: .init(storeID: UUID(), capability: UUID()), limits: limits)
            try root.writeNew("automation-owner-v1.json", data: NativeAutomationCodec.encode(marker))
            try root.writeNew("automation-writer.lock", data: Self.lockData(marker.ownership.storeID))
        case .reopen(let expected):
            root = try NativeLogbookDirectory.openAbsolute(url.path); try root.checkOwned()
            let data = try root.read("automation-owner-v1.json", maximumBytes: 4096)
            do { marker = try NativeAutomationCodec.decode(AutomationOwner.self, data) }
            catch { throw NativeLogbookFailure(.ownershipMismatch, "automation owner decode") }
            guard marker.schemaVersion == 1, marker.family == "automation-core", marker.ownership == expected,
                  marker.limits == limits, try NativeAutomationCodec.encode(marker) == data
            else { throw NativeLogbookFailure(.ownershipMismatch, "automation owner identity") }
        }
        guard try root.read("automation-writer.lock", maximumBytes: 128) == Self.lockData(marker.ownership.storeID)
        else { throw NativeLogbookFailure(.ownershipMismatch, "automation writer marker") }
        let descriptor = openat(root.fd, "automation-writer.lock", O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard descriptor >= 0 else { throw NativeLogbookFailure(.unsafePath, "automation writer open", errno) }
        do {
            try root.checkDescriptor(descriptor, name: "automation-writer.lock", expectedSize: Self.lockData(marker.ownership.storeID).count)
            guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { throw NativeLogbookFailure(.io, "automation writer busy", errno) }
        } catch { Darwin.close(descriptor); throw error }
        directory = root; owner = marker; writerFD = descriptor
        do { try replay() }
        catch let error as NativeLogbookFailure { state = .corruptBlocked; failure = error }
        catch { state = .corruptBlocked; failure = .init(.malformedTail, "automation replay") }
    }
    deinit { close() }
    func close() { if writerFD >= 0 { flock(writerFD, LOCK_UN); Darwin.close(writerFD); writerFD = -1 }; state = .closed }
    private static let compactTempName = ".compact-v1.tmp"
    private static func lockData(_ id: UUID) -> Data { Data("automation-writer-v1 \(id.uuidString)\n".utf8) }
    private static func recordName(_ sequence: UInt64) -> String { String(format: "checkpoint-v1-%016llu.json", sequence) }
    private static func parseRecordSequence(_ name: String) -> UInt64? {
        guard name.hasPrefix("checkpoint-v1-"), name.hasSuffix(".json") else { return nil }
        let start = name.index(name.startIndex, offsetBy: "checkpoint-v1-".count)
        let end = name.index(name.endIndex, offsetBy: -".json".count)
        let digits = String(name[start..<end])
        guard digits.count == 16, let value = UInt64(digits), value > 0, recordName(value) == name else { return nil }
        return value
    }
    private func snapshotInventory() throws -> [String: NativeLogbookFileIdentity] {
        let names = try directory.names(maximum: owner.limits.maximumRecords + 4)
        var result: [String: NativeLogbookFileIdentity] = [:]
        for name in names { result[name] = .init(try directory.fileStat(name)) }
        return result
    }
    private var metadataRetainedBytes: Int {
        Int((inventory["automation-owner-v1.json"]?.size ?? 0) + (inventory["automation-writer.lock"]?.size ?? 0))
    }
    private var activeRecordNames: [String] {
        inventory.keys.filter { $0.hasPrefix("checkpoint-v1-") }.sorted()
    }
    private func decodeVerifiedFrame(named name: String, expectedSequence: UInt64, expectedPreviousSHA256: String?) throws -> (frame: AutomationFrame, data: Data, state: NativeAutomationPersistentState) {
        let data = try directory.read(name, maximumBytes: owner.limits.maximumRecordBytes)
        let frame: AutomationFrame
        do { frame = try NativeAutomationCodec.decode(AutomationFrame.self, data) }
        catch { throw NativeLogbookFailure(.malformedTail, "automation frame decode") }
        guard frame.schemaVersion == 1, frame.storeID == owner.ownership.storeID, frame.sequence == expectedSequence else {
            throw NativeLogbookFailure(.checksumMismatch, "automation frame identity")
        }
        if let expectedPreviousSHA256 {
            guard frame.previousSHA256 == expectedPreviousSHA256 else {
                throw NativeLogbookFailure(.checksumMismatch, "automation frame chain")
            }
        }
        guard frame.payloadSHA256 == NativeAutomationCodec.sha(frame.payload),
              try NativeAutomationCodec.encode(frame) == data else {
            throw NativeLogbookFailure(.checksumMismatch, "automation frame identity")
        }
        let next: NativeAutomationPersistentState
        do { next = try NativeAutomationCodec.decode(NativeAutomationPersistentState.self, frame.payload); try next.validate(limits: owner.limits) }
        catch { throw NativeLogbookFailure(.malformedTail, "automation state decode") }
        return (frame, data, next)
    }
    private func replay() throws {
        var observed = try snapshotInventory()
        if observed[Self.compactTempName] != nil {
            try directory.unlinkFile(Self.compactTempName)
            observed = try snapshotInventory()
        }
        guard try directory.read("automation-owner-v1.json", maximumBytes: 4096) == NativeAutomationCodec.encode(owner),
              try directory.read("automation-writer.lock", maximumBytes: 128) == Self.lockData(owner.ownership.storeID)
        else { throw NativeLogbookFailure(.ownershipMismatch, "automation metadata changed") }
        let records = observed.keys.filter { $0.hasPrefix("checkpoint-v1-") }.sorted()
        guard observed.count == records.count + 2 else { throw NativeLogbookFailure(.externalConflict, "automation foreign file") }

        var parsedSequences: [UInt64] = []
        parsedSequences.reserveCapacity(records.count)
        for name in records {
            guard let seq = Self.parseRecordSequence(name) else {
                throw NativeLogbookFailure(.sequenceMismatch, "automation record name")
            }
            parsedSequences.append(seq)
        }

        // Only the final record can legitimately be an un-cleaned mid-compaction genesis anchor
        // (crash after renameat(targetName) before unlinking obsolete older checkpoints).
        // Checking only records.last avoids re-reading uncompacted stores twice and prevents
        // silently dropping tampered earlier records when a mid-chain record claims genesis.
        var anchorIndex = 0
        var predecodedAnchor: (frame: AutomationFrame, data: Data, state: NativeAutomationPersistentState)?
        if records.count > 1,
           let lastName = records.last,
           let lastSeq = parsedSequences.last,
           let candidate = try? decodeVerifiedFrame(named: lastName, expectedSequence: lastSeq, expectedPreviousSHA256: NativeAutomationCodec.genesis) {
            anchorIndex = records.count - 1
            predecodedAnchor = candidate
        }

        // Remove any obsolete pre-anchor records left over from an interrupted compaction.
        if anchorIndex > 0 {
            for idx in 0..<anchorIndex {
                try directory.unlinkFile(records[idx])
            }
            observed = try snapshotInventory()
        }

        let activeRecords = Array(records[anchorIndex...])
        let activeSequences = Array(parsedSequences[anchorIndex...])
        let metadataBytes = Int((observed["automation-owner-v1.json"]?.size ?? 0) + (observed["automation-writer.lock"]?.size ?? 0))
        retainedBytes = metadataBytes
        guard retainedBytes <= owner.limits.maximumRetainedBytes else {
            throw NativeLogbookFailure(.resourceLimit, "automation total byte limit")
        }
        var lastRecordSize = 0
        for name in activeRecords {
            guard let identity = observed[name],
                  identity.size <= owner.limits.maximumRetainedBytes,
                  retainedBytes <= owner.limits.maximumRetainedBytes - Int(identity.size)
            else { throw NativeLogbookFailure(.resourceLimit, "automation total byte limit") }
            retainedBytes += Int(identity.size)
            lastRecordSize = Int(identity.size)
        }
        if let firstSequence = activeSequences.first {
            // Uncompacted chains start at sequence 1; compacted chains start at their genesis anchor sequence.
            for (offset, name) in activeRecords.enumerated() {
                let expected = firstSequence + UInt64(offset)
                guard name == Self.recordName(expected) else { throw NativeLogbookFailure(.sequenceMismatch, "automation record name") }
                let decoded: (frame: AutomationFrame, data: Data, state: NativeAutomationPersistentState)
                if offset == 0, let predecodedAnchor {
                    decoded = predecodedAnchor
                } else {
                    let expectedPrev = offset == 0 ? NativeAutomationCodec.genesis : lastSHA256
                    decoded = try decodeVerifiedFrame(named: name, expectedSequence: expected, expectedPreviousSHA256: expectedPrev)
                }
                consumedEvents.formUnion(decoded.state.consumedEventIDs)
                guard consumedEvents.count <= 65_536 else { throw NativeLogbookFailure(.resourceLimit, "automation event identity count") }
                loaded = decoded.state; sequence = decoded.frame.sequence; lastSHA256 = NativeAutomationCodec.sha(decoded.data)
            }
        }
        guard try snapshotInventory() == observed else { throw NativeLogbookFailure(.changedFile, "automation replay changed") }
        inventory = observed
        // Only enter capacityBlocked if even a single compacted snapshot cannot fit within maximumRetainedBytes.
        if activeRecords.count <= 1 && (activeRecords.count >= owner.limits.maximumRecords || retainedBytes >= owner.limits.maximumRetainedBytes) {
            if metadataBytes + lastRecordSize >= owner.limits.maximumRetainedBytes {
                state = .capacityBlocked
            }
        }
    }
    private func compactCommit(_ next: NativeAutomationPersistentState, payload: Data, payloadSHA: String) throws -> Bool {
        let nextSeq = sequence + 1
        let frame = AutomationFrame(schemaVersion: 1, storeID: owner.ownership.storeID, sequence: nextSeq,
            previousSHA256: NativeAutomationCodec.genesis, payload: payload, payloadSHA256: payloadSHA)
        let bytes = try NativeAutomationCodec.encode(frame)
        let metaBytes = metadataRetainedBytes
        guard bytes.count <= owner.limits.maximumRecordBytes,
              bytes.count <= owner.limits.maximumRetainedBytes - metaBytes else {
            state = .capacityBlocked
            failure = .init(.resourceLimit, "automation checkpoint byte limit")
            return false
        }
        let targetName = Self.recordName(nextSeq)
        let oldRecords = activeRecordNames
        #if AUTOMATION_TESTING
        let budget = testFault.nextWriteByteBudget; testFault.nextWriteByteBudget = nil
        try directory.writeNew(Self.compactTempName, data: bytes, byteBudget: budget)
        #else
        try directory.writeNew(Self.compactTempName, data: bytes)
        #endif
        try directory.renameFile(from: Self.compactTempName, to: targetName)
        for old in oldRecords where old != targetName {
            try directory.unlinkFile(old)
            inventory.removeValue(forKey: old)
        }
        consumedEvents.formUnion(next.consumedEventIDs)
        if consumedEvents.count > 65_536 {
            consumedEvents = Set(next.consumedEventIDs)
        }
        loaded = next
        sequence = nextSeq
        lastSHA256 = NativeAutomationCodec.sha(bytes)
        retainedBytes = metaBytes + bytes.count
        inventory[targetName] = .init(try directory.fileStat(targetName))
        return true
    }
    @discardableResult func commit(_ next: NativeAutomationPersistentState) -> Bool {
        guard state == .ready else { return false }
        do {
            try next.validate(limits: owner.limits)
            guard try snapshotInventory() == inventory else { throw NativeLogbookFailure(.changedFile, "automation store changed") }
            let payload = try NativeAutomationCodec.encode(next)
            let payloadSHA = NativeAutomationCodec.sha(payload)
            let frame = AutomationFrame(schemaVersion: 1, storeID: owner.ownership.storeID, sequence: sequence + 1,
                previousSHA256: lastSHA256, payload: payload, payloadSHA256: payloadSHA)
            let bytes = try NativeAutomationCodec.encode(frame)
            guard bytes.count <= owner.limits.maximumRecordBytes else {
                state = .capacityBlocked
                failure = .init(.resourceLimit, "automation checkpoint byte limit")
                return false
            }
            let currentRecordCount = activeRecordNames.count
            let proactiveByteThreshold = max(owner.limits.maximumRecordBytes, owner.limits.maximumRetainedBytes / 2)
            let needsCompaction = currentRecordCount >= owner.limits.maximumRecords
                || bytes.count > owner.limits.maximumRetainedBytes - retainedBytes
                || (currentRecordCount >= 32 && retainedBytes >= proactiveByteThreshold)
            if needsCompaction {
                return try compactCommit(next, payload: payload, payloadSHA: payloadSHA)
            }
            let name = Self.recordName(frame.sequence)
            #if AUTOMATION_TESTING
            let budget = testFault.nextWriteByteBudget; testFault.nextWriteByteBudget = nil
            try directory.writeNew(name, data: bytes, byteBudget: budget)
            #else
            try directory.writeNew(name, data: bytes)
            #endif
            consumedEvents.formUnion(next.consumedEventIDs)
            loaded = next; sequence = frame.sequence; lastSHA256 = NativeAutomationCodec.sha(bytes); retainedBytes += bytes.count
            inventory[name] = .init(try directory.fileStat(name)); return true
        } catch let error as NativeLogbookFailure { state = .ioBlocked; failure = error; return false }
        catch { state = .ioBlocked; failure = .init(.io, "automation checkpoint encode"); return false }
    }
}
