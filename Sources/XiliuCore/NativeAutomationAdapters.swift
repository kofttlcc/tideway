import Foundation

/// Normalization boundary for fields supplied by the existing native script/profile store.
/// Source bytes, candidate download, version approval and OS observations remain parent responsibilities.
package enum NativeAutomationAdapters {
    package static func descriptor(scriptID: UUID, profileID: UUID, configurationRevision: UInt64,
        nativeType: String, nativeEvent: String?, versions: [NativeAutomationVersion], candidateVersionID: UUID? = nil,
        cron: String? = nil, timeZoneID: String? = nil, wakePolicy: String? = nil,
        conditions: [NetworkCondition] = [], readinessPolicyID: UUID? = nil, readinessTimeoutSeconds: Double? = nil,
        panelIntervalSeconds: Double = 600, workerTimeoutSeconds: Double = 5) throws -> NativeAutomationScriptDescriptor {
        guard let kind = NativeAutomationKind(rawValue: nativeType) else { throw NativeLogbookFailure(.unsupportedVersion, "automation native type") }
        var result = NativeAutomationScriptDescriptor(scriptID: scriptID, profileID: profileID,
            configurationRevision: configurationRevision, kind: kind, versions: versions)
        if let nativeEvent { result.event = NativeAutomationTrigger(rawValue: nativeEvent) }
        result.candidateVersionID = candidateVersionID; result.cron = cron; result.timeZoneID = timeZoneID
        if let wakePolicy {
            guard let value = CronScheduleState.WakePolicy(rawValue: wakePolicy) else { throw NativeLogbookFailure(.unsupportedVersion, "automation wake policy") }
            result.wakePolicy = value
        }
        result.conditions = conditions
        if let readinessPolicyID { result.readiness = .init(policyID: readinessPolicyID, timeoutSeconds: readinessTimeoutSeconds ?? 30) }
        result.panelIntervalSeconds = panelIntervalSeconds; result.workerTimeoutSeconds = workerTimeoutSeconds
        try result.validate(); return result
    }
    package static func workerIdentity(_ run: NativeAutomationRunSpec) -> ScriptRunIdentity { run.scriptHostIdentity }
    package static func completion(identity: ScriptRunIdentity, expected: NativeAutomationRunSpec,
        outcome: NativeAutomationOutcome, panel: PanelCache.Content? = nil) -> NativeAutomationCompletion? {
        guard identity == expected.scriptHostIdentity else { return nil }
        return .init(run: expected, outcome: outcome, panel: panel)
    }
    package static func scriptNotification(identity: ScriptRunIdentity, expected: NativeAutomationRunSpec,
        eventID: UUID, payloadID: UUID, coordinator: NativeAutomationCoordinator, clock: NativeAutomationClock) -> NativeAutomationBatch? {
        guard identity == expected.scriptHostIdentity else { return nil }
        return coordinator.event(.notification, eventID: eventID, notificationOrigin: .scriptRun(identity.runID), payloadID: payloadID, at: clock)
    }
}
