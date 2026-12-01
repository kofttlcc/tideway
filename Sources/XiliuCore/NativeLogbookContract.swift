import Foundation

// Package visibility keeps the existing public ProductEvent contract unchanged.
package enum NativeLogbookSource: String, Codable, CaseIterable, Sendable {
    case configuration, core, network, script, tool, failure, recovery, unknown
}
package enum NativeLogbookAction: String, Codable, CaseIterable, Sendable {
    case configurationSaved, configurationActivated, coreStarted, coreStopped, coreSwitched
    case coreControlRequested, coreControlChanged, apiStatusObserved, diagnosticsCaptured
    case networkChanged, networkTakeover, networkRestored, scriptStarted, scriptFinished
    case toolStarted, toolFinished, operationFailed, recoveryAttempted, legacyEvent, unknown
    package var title: String {
        switch self {
        case .configurationSaved: "配置保存"
        case .configurationActivated: "配置套用"
        case .coreStarted: "核心啟動"
        case .coreStopped: "核心停止"
        case .coreSwitched: "核心切換"
        case .coreControlRequested: "核心控制請求"
        case .coreControlChanged: "核心控制觀察"
        case .apiStatusObserved: "API 狀態觀察"
        case .diagnosticsCaptured: "診斷資料收集"
        case .networkChanged: "網路變更"
        case .networkTakeover: "網路接管"
        case .networkRestored: "網路恢復"
        case .scriptStarted: "腳本開始"
        case .scriptFinished: "腳本結束"
        case .toolStarted: "工具開始"
        case .toolFinished: "工具結束"
        case .operationFailed: "操作失敗"
        case .recoveryAttempted: "恢復嘗試"
        case .legacyEvent: "既有事件（正文已移除）"
        case .unknown: "事件尚未分類"
        }
    }
}
package enum NativeLogbookSeverity: String, Codable, CaseIterable, Sendable { case info, warning, error }
package enum NativeLogbookOutcome: String, Codable, Sendable { case unknown, requested, observedSuccess, observedFailure, cancelled }
package enum NativeLogbookObservation: String, Codable, Sendable {
    case unknown, guiIntent, legacyProductEvent, coreReceipt, platformReceipt, scriptReceipt, toolReceipt, fileReceipt
    var isReceipt: Bool {
        switch self { case .coreReceipt, .platformReceipt, .scriptReceipt, .toolReceipt, .fileReceipt: true; default: false }
    }
}
package enum NativeLogbookGenerationBasis: String, Codable, Sendable {
    case unknown, configurationDraft, coreExecutionReceipt, platformExecutionReceipt, scriptExecutionReceipt, toolExecutionReceipt, fileCommitReceipt
}

/// The caller must verify a runtime receipt before supplying receipt identity/pins.
/// A well-formed digest is a provenance reference, not authentication performed by this logger.
package struct NativeLogbookContext: Codable, Equatable, Sendable {
    package var correlationID: UUID
    package var sessionID: UUID?
    package var instanceID: UUID?
    package var generation: UInt64?
    package var generationBasis: NativeLogbookGenerationBasis
    package var observation: NativeLogbookObservation
    package var evidenceID: UUID?
    package var evidenceSHA256: String?
    package init(correlationID: UUID, sessionID: UUID? = nil, instanceID: UUID? = nil,
                 generation: UInt64? = nil, generationBasis: NativeLogbookGenerationBasis = .unknown, observation: NativeLogbookObservation = .unknown,
                 evidenceID: UUID? = nil, evidenceSHA256: String? = nil) {
        self.correlationID = correlationID; self.sessionID = sessionID; self.instanceID = instanceID
        self.generation = generation; self.generationBasis = generationBasis; self.observation = observation
        self.evidenceID = evidenceID; self.evidenceSHA256 = evidenceSHA256
    }
    var hasCompleteReceiptIdentity: Bool {
        let matchedBasis: Bool
        switch (observation, generationBasis) {
        case (.coreReceipt, .coreExecutionReceipt), (.platformReceipt, .platformExecutionReceipt),
             (.scriptReceipt, .scriptExecutionReceipt), (.toolReceipt, .toolExecutionReceipt), (.fileReceipt, .fileCommitReceipt): matchedBasis = true
        default: matchedBasis = false
        }
        return matchedBasis && sessionID != nil && instanceID != nil && generation != nil && evidenceID != nil && evidenceSHA256 != nil
    }
}
package struct NativeLogbookMetrics: Codable, Equatable, Sendable {
    package var revision: UInt64?
    package var networkEpoch: UInt64?
    package var itemCount: UInt64?
    package var byteCount: UInt64?
    package var durationMilliseconds: UInt64?
    package var exitCode: Int32?
    package init(revision: UInt64? = nil, networkEpoch: UInt64? = nil, itemCount: UInt64? = nil,
                 byteCount: UInt64? = nil, durationMilliseconds: UInt64? = nil, exitCode: Int32? = nil) {
        self.revision = revision; self.networkEpoch = networkEpoch; self.itemCount = itemCount
        self.byteCount = byteCount; self.durationMilliseconds = durationMilliseconds; self.exitCode = exitCode
    }
}
package struct NativeLogbookDraft: Sendable {
    package var eventID: UUID
    package var time: Date
    package var source: NativeLogbookSource
    package var action: NativeLogbookAction
    package var severity: NativeLogbookSeverity
    package var outcome: NativeLogbookOutcome
    package var context: NativeLogbookContext
    package var metrics: NativeLogbookMetrics
    // These values are never admitted to the queue or persisted record.
    package var freeText: String?
    package var configuration: String?
    package var errorDump: String?
    package var automationTrace:NativeAutomationTracePayload? = nil
    package init(eventID: UUID = UUID(), time: Date = Date(), source: NativeLogbookSource,
                 action: NativeLogbookAction, severity: NativeLogbookSeverity = .info,
                 outcome: NativeLogbookOutcome = .unknown, context: NativeLogbookContext,
                 metrics: NativeLogbookMetrics = .init(), freeText: String? = nil,
                 configuration: String? = nil, errorDump: String? = nil) {
        self.eventID = eventID; self.time = time; self.source = source; self.action = action
        self.severity = severity; self.outcome = outcome; self.context = context; self.metrics = metrics
        self.freeText = freeText; self.configuration = configuration; self.errorDump = errorDump
    }
}
package enum NativeLogbookRedaction: String, Codable, Sendable {
    case freeTextOmitted, configurationOmitted, errorDumpOmitted, invalidEvidencePinOmitted, unprovenSuccessDowngraded
}
package struct NativeLogbookRecord: Codable, Equatable, Sendable {
    package let schemaVersion: Int
    package let eventID: UUID
    package let sequence: UInt64
    package let timeMilliseconds: Int64
    package let source: NativeLogbookSource
    package let action: NativeLogbookAction
    package let severity: NativeLogbookSeverity
    package let outcome: NativeLogbookOutcome
    package let context: NativeLogbookContext
    package let metrics: NativeLogbookMetrics
    package let redactions: [NativeLogbookRedaction]
    package var automationTrace:NativeAutomationTracePayload? = nil
    package var title: String { action.title }
    func sequenced(_ value: UInt64) -> Self {
        .init(schemaVersion: schemaVersion, eventID: eventID, sequence: value, timeMilliseconds: timeMilliseconds,
              source: source, action: action, severity: severity, outcome: outcome, context: context,
              metrics: metrics, redactions: redactions,automationTrace:automationTrace)
    }
}
package enum NativeLogbookDropReason: String, Codable, CaseIterable, Sendable {
    case queueFull, recordTooLarge, rawInputTooLarge, capacityFull, segmentLimit, ioFailure, readFailure, closed, invalidContext, explicitDiscard
}
package enum NativeLogbookState: String, Codable, Sendable { case ready, capacityFull, segmentLimit, ioFailure, readFailure, closed }
package enum NativeLogbookIssueKind: String, Codable, Sendable {
    case truncatedTail, malformedTail, checksumMismatch, unsupportedVersion, sequenceMismatch, headerMismatch
    case unsafePath, externalConflict, ownershipMismatch, unsafePermissions, changedFile, resourceLimit, io, cancelled, staleConfirmation, confirmationRequired
}
package struct NativeLogbookFailure: Error, Codable, Equatable, Sendable {
    package let kind: NativeLogbookIssueKind
    package let operation: String // Only static operation labels supplied by this implementation.
    package let errnoCode: Int32?
    init(_ kind: NativeLogbookIssueKind, _ operation: String, _ errnoCode: Int32? = nil) {
        self.kind = kind; self.operation = operation; self.errnoCode = errnoCode
    }
}
package struct NativeLogbookReadIssue: Codable, Equatable, Sendable {
    package let segmentIndex: UInt64
    package let kind: NativeLogbookIssueKind
    package let byteOffset: Int
    package let persistenceMayContinue: Bool
}
package struct NativeLogbookStatus: Codable, Sendable {
    package let state: NativeLogbookState
    package let storeID: UUID
    package let lastPersistedSequence: UInt64
    package let pendingRecords: Int
    package let pendingBytes: Int
    package let retainedBytes: Int
    package let maximumRetainedBytes: Int
    package let drops: [NativeLogbookDropReason: UInt64]
    package let lastFailure: NativeLogbookFailure?
    package let readIssues: [NativeLogbookReadIssue]
    package let readIssueCount: UInt64
    package let uncertainEventID: UUID?
    package let retainedBytesIsExact: Bool
    package let acceptingEvents: Bool
    // Counters are process-local. No capacity remains to promise durable drop counters when full.
    package var dropCounterScope: String = "current-process"
}
package struct NativeLogbookLimits: Codable, Equatable, Sendable {
    package var maximumQueuedRecords: Int = 128
    package var maximumQueuedBytes: Int = 1_048_576
    package var maximumRecordBytes: Int = 8_192
    package var maximumSegmentBytes: Int = 262_144
    package var maximumRetainedBytes: Int = 33_554_432
    package var maximumSegments: Int = 512
    package var maximumRawInputBytes: Int = 65_536
    package init() {}
    func validate() throws {
        guard (1...4096).contains(maximumQueuedRecords), (1024...16_777_216).contains(maximumQueuedBytes),
              (1024...65_536).contains(maximumRecordBytes),
              maximumSegmentBytes >= maximumRecordBytes + 1024, maximumSegmentBytes <= 4_194_304,
              maximumRetainedBytes >= 4096, maximumRetainedBytes <= 1_073_741_824,
              (1...4096).contains(maximumSegments), (0...1_048_576).contains(maximumRawInputBytes)
        else { throw NativeLogbookFailure(.resourceLimit, "limits") }
    }
}
package struct NativeLogbookFilter: Codable, Equatable, Sendable {
    package var sources: Set<NativeLogbookSource> = []
    package var severities: Set<NativeLogbookSeverity> = []
    package var actions: Set<NativeLogbookAction> = []
    package var correlationID: UUID?
    package var sessionID: UUID?
    package var instanceID: UUID?
    package var generation: UInt64?
    package var generationBasis: NativeLogbookGenerationBasis?
    package var afterSequence: UInt64 = 0
    package var fromMilliseconds: Int64?
    package var throughMilliseconds: Int64?
    package var search: String = ""
    package var maximumResults: Int = 256
    package init() {}
    func validate() throws {
        guard search.utf8.count <= 512, (1...4096).contains(maximumResults),
              fromMilliseconds == nil || throughMilliseconds == nil || fromMilliseconds! <= throughMilliseconds!
        else { throw NativeLogbookFailure(.resourceLimit, "filter") }
    }
    func accepts(_ record: NativeLogbookRecord) -> Bool {
        guard record.sequence > afterSequence,
              sources.isEmpty || sources.contains(record.source), severities.isEmpty || severities.contains(record.severity),
              actions.isEmpty || actions.contains(record.action), correlationID == nil || correlationID == record.context.correlationID,
              sessionID == nil || sessionID == record.context.sessionID,
              instanceID == nil || instanceID == record.context.instanceID,
              generation == nil || generation == record.context.generation,
              generationBasis == nil || generationBasis == record.context.generationBasis,
              fromMilliseconds == nil || record.timeMilliseconds >= fromMilliseconds!,
              throughMilliseconds == nil || record.timeMilliseconds <= throughMilliseconds! else { return false }
        let haystack = [record.title, record.source.rawValue, record.action.rawValue, record.outcome.rawValue,
                        record.context.observation.rawValue, record.context.generationBasis.rawValue, record.eventID.uuidString, record.context.correlationID.uuidString,
                        record.context.sessionID?.uuidString ?? "", record.context.instanceID?.uuidString ?? "",
                        record.context.evidenceID?.uuidString ?? "", record.context.evidenceSHA256 ?? "",
                        record.context.generation.map(String.init) ?? ""].joined(separator: " ")
        return search.isEmpty || haystack.localizedCaseInsensitiveContains(search)
    }
}
package struct NativeLogbookQuery: Sendable {
    package let records: [NativeLogbookRecord]
    package let matchingRecords: UInt64
    package let resultTruncated: Bool
    package let issues: [NativeLogbookReadIssue]
    package let issueCount: UInt64
}
package struct NativeLogbookEnqueueReceipt: Sendable {
    package let eventID: UUID
    package let queued: Bool
    package let dropReason: NativeLogbookDropReason?
    package let redactions: [NativeLogbookRedaction]
}
package struct NativeLogbookFlushReceipt: Sendable {
    package let persistedRecords: Int
    package let pendingRecords: Int
    package let cancelled: Bool
    package let state: NativeLogbookState
}
package final class NativeLogbookCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    package init() {}
    package func cancel() { lock.withLock { value = true } }
    package var isCancelled: Bool { lock.withLock { value } }
}
package struct NativeLogbookOwnership: Codable, Equatable, Sendable {
    package let storeID: UUID
    package let capability: UUID
}
package enum NativeLogbookOpenMode: Sendable { case createNew, reopen(NativeLogbookOwnership) }
package struct NativeLogbookExportPreview: Codable, Sendable {
    package let confirmationID: UUID
    package let storeID: UUID
    package let throughSequence: UInt64
    package let recordCount: Int
    package let matchingRecords: UInt64
    package let resultTruncated: Bool
    package let sanitizedPayloadBytes: Int
    package let payloadSHA256: String
    package let readIssueCount: UInt64
    package let expiresMilliseconds: Int64
}
package struct NativeLogbookExportReceipt: Sendable {
    package let directory: URL
    package let recordCount: Int
    package let payloadSHA256: String
}
/// A failed export retains its new assets. This path is for the user-facing result, never a log body.
package struct NativeLogbookExportFailure: Error, Sendable {
    package let failure: NativeLogbookFailure
    package let retainedDirectory: URL
}
package struct NativeLogbookSpacePreview: Codable, Sendable {
    package let confirmationID: UUID
    package let currentMaximumBytes: Int
    package let proposedMaximumBytes: Int
    package let retainedBytes: Int
    package let expiresMilliseconds: Int64
}
