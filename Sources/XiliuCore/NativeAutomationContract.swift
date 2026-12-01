import Foundation
import CryptoKit

package enum NativeAutomationKind: String, Codable, Sendable { case generic, cron, event, panel }
package enum NativeAutomationTrigger: String, Codable, Sendable {
    case manual = "button", cron, engineStarted = "engine-started", profileReloaded = "profile-reloaded"
    case notification, networkChanged = "network-changed", panelMenuOpen = "panel-menu-open", panelButton = "panel-button"
}
package enum NativeAutomationOrigin: String, Codable, Sendable { case gui, appLifecycle, timer, externalNotification, scriptNotification, osProducer, syntheticFixture }
package enum NativeAutomationChangeSource: String, Codable, Sendable { case knownPhysical, explicitSelfChange, unknown }
package enum NativeAutomationChangeComponent: String, Codable, Sendable { case physical, appDNS, appProxy, appUTUN, unknown }
package enum NativeAutomationOutcome: String, Codable, Sendable { case completed, failed, cancelled, outcomeUnknown }
package enum NativeAutomationNotificationOrigin: Sendable { case externalApp, scriptRun(UUID) }
package enum NativeAutomationPhase: String, Codable, Sendable { case dispatchPrepared, running, awaitingReadiness, cancelling, awaitingJoin, recoveredUnknown }
package enum NativeAutomationStoreState: String, Codable, Sendable { case ready, capacityBlocked, corruptBlocked, ioBlocked, closed }
package enum NativeAutomationReason: String, Codable, CaseIterable, Sendable {
    case disabled, invalidDescriptor, confirmationRequired, staleVersion, definitionChanged, pendingSuperseded, latestPending
    case globalWorkerLimit, staleEpoch, staleRevision, unknownNetworkSource, selfChangeIgnored, unstableSnapshot, conditionNo, conditionUnknown
    case readinessUnknown, readinessFailed, readinessTimeout, joinRequired, staleReceipt, notificationLoop, duplicateEvent
    case clockRollback, monotonicRollback, sleeping, panelNotRequested, panelFresh, panelContentRejected, persistenceBlocked
    case recoveredOutcomeUnknown, subscriptionDisabled, cancelled, started, completed, noAction
}
package struct NativeAutomationClock: Sendable {
    package let wallTime: Date
    package let uptime: TimeInterval
    package let systemTimeZoneID: String
    package init(wallTime: Date, uptime: TimeInterval, systemTimeZoneID: String = TimeZone.current.identifier) {
        self.wallTime = wallTime; self.uptime = uptime; self.systemTimeZoneID = systemTimeZoneID
    }
    func validate() throws {
        guard wallTime.timeIntervalSince1970.isFinite, wallTime.timeIntervalSince1970 >= 0,
              wallTime.timeIntervalSince1970 < 32_503_680_000, uptime.isFinite, uptime >= 0,
              TimeZone(identifier: systemTimeZoneID) != nil else { throw NativeLogbookFailure(.resourceLimit, "automation clock") }
    }
}
package struct NativeAutomationVersion: Codable, Equatable, Sendable {
    package let versionID: UUID
    package let revision: UInt64
    package let scriptSHA256: String
    package init(versionID: UUID, revision: UInt64, scriptSHA256: String) {
        self.versionID = versionID; self.revision = revision; self.scriptSHA256 = scriptSHA256
    }
}
package struct NativeAutomationReadiness: Codable, Equatable, Sendable {
    package let policyID: UUID
    package let timeoutSeconds: Double
    package init(policyID: UUID, timeoutSeconds: Double = 30) { self.policyID = policyID; self.timeoutSeconds = timeoutSeconds }
}
package struct NativeAutomationScriptDescriptor: Sendable {
    package let scriptID: UUID
    package let profileID: UUID
    package var configurationRevision: UInt64
    package var kind: NativeAutomationKind
    package var event: NativeAutomationTrigger?
    package var versions: [NativeAutomationVersion]
    package var candidateVersionID: UUID?
    package var cron: String?
    package var timeZoneID: String?
    package var wakePolicy: CronScheduleState.WakePolicy = .skipMissed
    package var conditions: [NetworkCondition] = []
    package var readiness: NativeAutomationReadiness?
    package var panelIntervalSeconds: Double = 600
    package var workerTimeoutSeconds: Double = 5
    package init(scriptID: UUID, profileID: UUID, configurationRevision: UInt64,
                 kind: NativeAutomationKind = .generic, versions: [NativeAutomationVersion]) {
        self.scriptID = scriptID; self.profileID = profileID; self.configurationRevision = configurationRevision
        self.kind = kind; self.versions = versions
    }
    func validate() throws {
        guard (1...32).contains(versions.count), Set(versions.map(\.versionID)).count == versions.count,
              versions.allSatisfy({ NativeAutomationCodec.validSHA($0.scriptSHA256) }),
              candidateVersionID == nil || versions.contains(where: { $0.versionID == candidateVersionID }),
              conditions.count <= 16, conditions.allSatisfy({ $0.equals.utf8.count <= 512 }),
              panelIntervalSeconds.isFinite, (0...86_400).contains(panelIntervalSeconds),
              workerTimeoutSeconds.isFinite, (0.1...300).contains(workerTimeoutSeconds),
              timeZoneID == nil || (timeZoneID!.utf8.count <= 128 && TimeZone(identifier: timeZoneID!) != nil)
        else { throw NativeLogbookFailure(.resourceLimit, "automation descriptor") }
        if kind == .cron { guard let cron, cron.utf8.count <= 256 else { throw NativeLogbookFailure(.resourceLimit, "automation cron") }; _ = try CronExpression(cron) }
        if kind == .event {
            guard let event, [.engineStarted, .profileReloaded, .notification, .networkChanged].contains(event)
            else { throw NativeLogbookFailure(.resourceLimit, "automation event kind") }
        }
        if let readiness {
            guard kind == .event, event == .networkChanged, readiness.timeoutSeconds.isFinite, (1...300).contains(readiness.timeoutSeconds)
            else { throw NativeLogbookFailure(.resourceLimit, "automation readiness") }
        }
    }
    func definitionSHA256() throws -> String {
        struct Definition: Encodable {
            let scriptID: UUID, profileID: UUID
            let kind: NativeAutomationKind, event: NativeAutomationTrigger?
            let cron: String?, timeZoneID: String?, wakePolicy: CronScheduleState.WakePolicy
            let conditions: [NetworkCondition], readiness: NativeAutomationReadiness?
            let panelIntervalSeconds: Double, workerTimeoutSeconds: Double
        }
        return NativeAutomationCodec.sha(try NativeAutomationCodec.encode(Definition(scriptID: scriptID, profileID: profileID,
            kind: kind, event: event, cron: cron, timeZoneID: timeZoneID, wakePolicy: wakePolicy,
            conditions: conditions, readiness: readiness, panelIntervalSeconds: panelIntervalSeconds, workerTimeoutSeconds: workerTimeoutSeconds)))
    }
}
package struct NativeAutomationNetworkObservation: Sendable {
    package let snapshot: NetworkSnapshot
    package let observationID: UUID
    package let sequence: UInt64
    package let source: NativeAutomationChangeSource
    package let origin: NativeAutomationOrigin
    package let components: Set<NativeAutomationChangeComponent>
    package let ownMutationID: UUID?
    package let evidenceSHA256: String?
    package init(snapshot: NetworkSnapshot, observationID: UUID = UUID(), sequence: UInt64,
                 source: NativeAutomationChangeSource, origin: NativeAutomationOrigin,
                 components: Set<NativeAutomationChangeComponent> = [.physical], ownMutationID: UUID? = nil,
                 evidenceSHA256: String? = nil) {
        self.snapshot = snapshot; self.observationID = observationID; self.sequence = sequence
        self.source = source; self.origin = origin; self.components = components
        self.ownMutationID = ownMutationID; self.evidenceSHA256 = evidenceSHA256
    }
}
package struct NativeAutomationRunSpec: Codable, Equatable, Sendable {
    package let runID: UUID, scriptID: UUID, profileID: UUID, eventID: UUID
    package let version: NativeAutomationVersion
    package let configurationRevision: UInt64
    package let definitionSHA256: String
    package let networkEpoch: UInt64
    package let trigger: NativeAutomationTrigger
    package let origin: NativeAutomationOrigin
    package let sourceEvidenceSHA256: String?
    package let notificationPayloadID: UUID?
    package let createdAt: Date
    package let workerTimeoutSeconds: Double
    package var scriptHostIdentity: ScriptRunIdentity {
        .init(runID: runID, revision: configurationRevision, scriptHash: version.scriptSHA256,
              networkEpoch: networkEpoch, event: trigger.rawValue)
    }
}
package enum NativeAutomationAction: Sendable {
    case start(NativeAutomationRunSpec)
    case cancel(NativeAutomationRunSpec)
    case checkReadiness(NativeAutomationRunSpec, policyID: UUID, deadlineUptime: Double)
    case checkSubscription(subscriptionID: UUID, checkID: UUID, autoApply: Bool)
    case cancelSubscription(subscriptionID: UUID, checkID: UUID)
}
package struct NativeAutomationBatch: Sendable {
    package let actions: [NativeAutomationAction]
    package let reasons: [NativeAutomationReason]
    package let checkpointSequence: UInt64
    package let persistence: NativeAutomationStoreState
    package let checkpointWritten: Bool
    package var blocked: Bool { persistence != .ready }
}
package struct NativeAutomationCompletion: Sendable {
    package let run: NativeAutomationRunSpec
    package let outcome: NativeAutomationOutcome
    package let panel: PanelCache.Content?
    package init(run: NativeAutomationRunSpec, outcome: NativeAutomationOutcome, panel: PanelCache.Content? = nil) {
        self.run = run; self.outcome = outcome; self.panel = panel
    }
}
package struct NativeAutomationSubscriptionDescriptor: Sendable {
    package let id: UUID
    package var cron: String = "0 0 * * *"
    package var timeZoneID: String?
    package var wakePolicy: CronScheduleState.WakePolicy = .skipMissed
    package init(id: UUID) { self.id = id }
}
package enum NativeAutomationPanelFreshness: String, Sendable { case neverSucceeded, fresh, expired, failedRefresh, clockRollback }
package struct NativeAutomationPanelStatus: Sendable {
    package let lastSuccess: PanelCache.Content?
    package let updatedAt: Date?
    package let expiresAt: Date?
    package let freshness: NativeAutomationPanelFreshness
}
package struct NativeAutomationStatus: Sendable {
    package let persistence: NativeAutomationStoreState
    package let checkpointSequence: UInt64
    package let retainedBytes: Int
    package let persistenceFailure: NativeLogbookFailure?
    package let sleeping: Bool
    package let networkEpoch: UInt64
    package let networkSource: NativeAutomationChangeSource
    package let active: [NativeAutomationRunSpec]
    package let pending: [NativeAutomationRunSpec]
    package let activePhases: [UUID: NativeAutomationPhase]
    package let selectedVersions: [UUID: NativeAutomationVersion]
    package let enabledScriptIDs: Set<UUID>
    package let subscriptions: [UUID: NativeAutomationSubscriptionStatus]
    package let outcomes: [UUID: NativeAutomationOutcome]
    package let reasons: [NativeAutomationReason: UInt64]
    package let countersScope: String // latest checkpoint plus this process; not every no-action tick is persisted.
}
package struct NativeAutomationSubscriptionStatus: Sendable {
    package let enabled: Bool
    package let activeCheckID: UUID?
    package let lastOutcome: NativeAutomationOutcome?
}
package struct NativeAutomationLimits: Codable, Equatable, Sendable {
    package var maximumRecordBytes = 1_048_576
    package var maximumRetainedBytes = 67_108_864
    package var maximumRecords = 4096
    package var maximumScripts = 64
    package var maximumHistory = 128
    package init() {}
    func validate() throws {
        guard (2048...4_194_304).contains(maximumRecordBytes), (4096...268_435_456).contains(maximumRetainedBytes),
              (1...8192).contains(maximumRecords), (1...64).contains(maximumScripts), (1...512).contains(maximumHistory)
        else { throw NativeLogbookFailure(.resourceLimit, "automation limits") }
    }
}

enum NativeAutomationCodec {
    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .millisecondsSince1970; return try encoder.encode(value)
    }
    static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .millisecondsSince1970; return try decoder.decode(type, from: data)
    }
    static func sha(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    static func validSHA(_ value: String) -> Bool { value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } }
    static let genesis = String(repeating: "0", count: 64)
}
