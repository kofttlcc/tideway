import Foundation

struct NativeAutomationEnabled: Codable { let version: NativeAutomationVersion, definitionSHA256: String, confirmationID: UUID }
struct NativeAutomationActive: Codable {
    var run: NativeAutomationRunSpec
    var phase: NativeAutomationPhase
    var readinessDeadlineUptime: Double?
    var outcome: NativeAutomationOutcome?
    var probeClaimed = false
}
struct NativeAutomationScriptState: Codable {
    var definitionSHA256: String
    var enabled: NativeAutomationEnabled?
    var active: NativeAutomationActive?
    var pending: NativeAutomationRunSpec?
    var cron: CronScheduleState?
    var panel = PanelCache()
}
struct NativeAutomationSubscriptionState: Codable {
    var definitionSHA256: String
    var enabled = false
    var confirmationID: UUID?
    var cron: CronScheduleState?
    var activeCheckID: UUID?
    var lastOutcome: NativeAutomationOutcome?
    var activeDefinitionSHA256: String?
    var checkClaimed = false
    var recoveredCheck = false
}
struct NativeAutomationHistory: Codable { let run: NativeAutomationRunSpec, outcome: NativeAutomationOutcome }
struct NativeAutomationPersistentState: Codable {
    var schemaVersion = 1
    var scripts: [String: NativeAutomationScriptState] = [:]
    var subscriptions: [String: NativeAutomationSubscriptionState] = [:]
    var history: [NativeAutomationHistory] = []
    var consumedEventIDs: [UUID] = []
    var counters: [String: UInt64] = [:]
    var networkEpoch: UInt64 = 0
    var lastWallHighWater: Date?
    var sleeping = false
    func validate(limits: NativeAutomationLimits) throws {
        guard schemaVersion == 1, scripts.count <= limits.maximumScripts, subscriptions.count <= limits.maximumScripts,
              history.count <= limits.maximumHistory, consumedEventIDs.count <= 128,
              scripts.keys.allSatisfy({ UUID(uuidString: $0) != nil }), subscriptions.keys.allSatisfy({ UUID(uuidString: $0) != nil }),
              counters.keys.allSatisfy({ NativeAutomationReason(rawValue: $0) != nil }),
              scripts.values.allSatisfy({ NativeAutomationCodec.validSHA($0.definitionSHA256) && ($0.enabled == nil || NativeAutomationCodec.validSHA($0.enabled!.version.scriptSHA256)) })
        else { throw NativeLogbookFailure(.resourceLimit, "automation state bounds") }
        for value in scripts.values {
            for run in [value.active?.run, value.pending].compactMap({ $0 }) {
                guard NativeAutomationCodec.validSHA(run.definitionSHA256), NativeAutomationCodec.validSHA(run.version.scriptSHA256),
                      run.sourceEvidenceSHA256 == nil || NativeAutomationCodec.validSHA(run.sourceEvidenceSHA256!)
                else { throw NativeLogbookFailure(.checksumMismatch, "automation run pins") }
            }
            if let content = value.panel.lastSuccess, !NativeAutomationPanelSanitizer.accepts(content) {
                throw NativeLogbookFailure(.resourceLimit, "automation panel state")
            }
        }
    }
}
enum NativeAutomationPanelSanitizer {
    static func accepts(_ content: PanelCache.Content) -> Bool {
        guard content.title.utf8.count <= 256, content.content.utf8.count <= 8192 else { return false }
        let text = (content.title + " " + content.content).lowercased()
        return !["authorization", "bearer ", "password", "private_key", "-----begin", "://"].contains { text.contains($0) }
    }
}

/// Pure coordinator: typed action proposals only. The parent owns workers, OS producers and authoritative receipts.
package final class NativeAutomationCoordinator: @unchecked Sendable {
    private let lock = NSLock()
    private let store: NativeAutomationStateStore
    private let limits: NativeAutomationLimits
    private let trace:NativeAutomationTraceStore?
    private struct TraceBinding {let version:NativeAutomationVersion,definitionSHA256:String,binding:NativeAutomationTraceBinding}
    private var traceBindings:[UUID:TraceBinding]=[:]
    private var persisted: NativeAutomationPersistentState
    private var scripts: [UUID: NativeAutomationScriptDescriptor] = [:]
    private var subscriptions: [UUID: NativeAutomationSubscriptionDescriptor] = [:]
    private var reducer = NetworkEpochReducer()
    private var epochBase: UInt64
    private var source: NativeAutomationChangeSource = .unknown
    private var networkOrigin: NativeAutomationOrigin = .osProducer
    private var networkEvidence: String?
    private var networkEventID = UUID()
    private var sourceSequence: UInt64 = 0
    private var lastUptime: Double?
    private var firstTickAfterReopen: Bool
    private var resumedFromSleep = false
    private struct OwnMutation { let component: NativeAutomationChangeComponent, physicalSHA256: String?, epoch: UInt64 }
    private var ownMutations: [UUID: OwnMutation] = [:]
    private var ownMutationOrder: [UUID] = []
    package var ownership: NativeLogbookOwnership { store.ownership }
    package init(directory: URL, mode: NativeLogbookOpenMode, limits: NativeAutomationLimits = .init(),trace:NativeAutomationTraceStore?=nil) throws {
        self.trace=trace
        self.limits = limits; store = try NativeAutomationStateStore(url: directory, mode: mode, limits: limits)
        persisted = store.loaded; epochBase = persisted.networkEpoch
        if case .reopen = mode { firstTickAfterReopen = true } else { firstTickAfterReopen = false }
        var recovered = false
        for key in persisted.scripts.keys.sorted() {
            if var active = persisted.scripts[key]!.active {
                active.phase = .recoveredUnknown; active.outcome = .outcomeUnknown; active.readinessDeadlineUptime = nil
                persisted.scripts[key]!.active = active; recordOutcome(active.run, .outcomeUnknown); recovered = true
            }
            if let pending = persisted.scripts[key]!.pending { recordOutcome(pending, .outcomeUnknown); persisted.scripts[key]!.pending = nil; recovered = true }
        }
        for key in persisted.subscriptions.keys {
            if persisted.subscriptions[key]!.activeCheckID != nil {
                persisted.subscriptions[key]!.lastOutcome = .outcomeUnknown; recovered = true
                persisted.subscriptions[key]!.recoveredCheck = true
            }
        }
        if recovered { count(.recoveredOutcomeUnknown); _ = store.commit(persisted) }
    }
    #if AUTOMATION_TESTING
    package func setStoreFault(_ value: NativeAutomationStoreFault) { lock.withLock { store.testFault = value } }
    #endif
    private func count(_ reason: NativeAutomationReason) {
        let old = persisted.counters[reason.rawValue, default: 0]; persisted.counters[reason.rawValue] = old == UInt64.max ? old : old + 1
    }
    private func recordOutcome(_ run: NativeAutomationRunSpec, _ outcome: NativeAutomationOutcome) {
        trace?.record(.init(kind:.runOutcome,originalEventID:run.eventID,scriptID:run.scriptID,version:run.version,
            definitionSHA256:run.definitionSHA256,binding:traceBinding(for:run),run:run,trigger:run.trigger,origin:run.origin,outcome:outcome),at:Date())
        persisted.history.removeAll { $0.run.runID == run.runID }
        persisted.history.append(.init(run: run, outcome: outcome))
        if persisted.history.count > limits.maximumHistory { persisted.history.removeFirst(persisted.history.count - limits.maximumHistory) }
    }
    package func setTraceBinding(descriptor:NativeAutomationScriptDescriptor,binding:NativeAutomationTraceBinding) throws {
        let digest=try descriptor.definitionSHA256()
        guard descriptor.versions.count==1 else{throw NativeLogbookFailure(.ownershipMismatch,"trace activation version")}
        lock.withLock{traceBindings[descriptor.scriptID] = .init(version:descriptor.versions[0],definitionSHA256:digest,binding:binding)}
    }
    private func traceBinding(for run:NativeAutomationRunSpec)->NativeAutomationTraceBinding? {
        guard let item=traceBindings[run.scriptID],item.version==run.version,item.definitionSHA256==run.definitionSHA256,
              item.binding.documentID==run.profileID,item.binding.savedRevision==run.configurationRevision else{return nil}
        return item.binding
    }
    package func traceNetwork(_ receipt:NativeNetworkObservationReceipt,batch:NativeAutomationBatch) {
        lock.withLock {
            do {
                let network=try NativeAutomationTraceNetwork(receipt,networkEpoch:persisted.networkEpoch)
                trace?.record(.init(kind:.networkObserved,originalEventID:network.observationID,trigger:.networkChanged,origin:network.origin,reason:batch.reasons.first,network:network),at:receipt.capturedAt)
            }catch{trace?.recordProjectionFailure(eventID:receipt.observation.observationID,kind:(error as? NativeLogbookFailure)?.kind ?? .ownershipMismatch)}
        }
    }
    private func traceRejection(_ id:UUID?,eventID:UUID,trigger:NativeAutomationTrigger,reason:NativeAutomationReason,clock:NativeAutomationClock,origin:NativeAutomationOrigin?=nil) {
        let state=id.flatMap{persisted.scripts[$0.uuidString]},descriptor=id.flatMap{scripts[$0]}
        // Only the original selected version is known here. A disabled source
        // with no selection does not acquire a version from a candidate list.
        let version=state?.enabled?.version
        let definition=version.flatMap{v in descriptor?.versions.contains(v)==true ? state?.definitionSHA256:nil}
        let item=id.flatMap{traceBindings[$0]}
        let binding=(item?.version==version && item?.definitionSHA256==definition) ? item?.binding:nil
        trace?.record(.init(kind:.admissionRejected,originalEventID:eventID,scriptID:id,version:version,
            definitionSHA256:definition,binding:binding,trigger:trigger,origin:origin,reason:reason),at:clock.wallTime)
    }
    private func tracedSubmission(_ result:([NativeAutomationAction],NativeAutomationReason),run:NativeAutomationRunSpec,clock:NativeAutomationClock)->([NativeAutomationAction],NativeAutomationReason) {
        trace?.record(.init(kind:.admission,originalEventID:run.eventID,scriptID:run.scriptID,version:run.version,
            definitionSHA256:run.definitionSHA256,binding:traceBinding(for:run),run:run,trigger:run.trigger,origin:run.origin,reason:result.1),at:clock.wallTime)
        return result
    }
    private func batch(_ reasons: [NativeAutomationReason], checkpoint: Bool) -> NativeAutomationBatch { batch([], reasons, checkpoint: checkpoint) }
    private func batch(_ actions: [NativeAutomationAction], _ reasons: [NativeAutomationReason], checkpoint: Bool) -> NativeAutomationBatch {
        reasons.forEach { count($0) }
        let committed = checkpoint ? store.commit(persisted) : false
        if checkpoint && !committed {
            var withheldRunIDs: Set<UUID> = []
            var withheldCheckIDs: Set<UUID> = []
            for action in actions {
                switch action {
                case .start(let run), .checkReadiness(let run, _, _):
                    withheldRunIDs.insert(run.runID)
                case .checkSubscription(_, let checkID, _):
                    withheldCheckIDs.insert(checkID)
                case .cancel, .cancelSubscription:
                    break
                }
            }
            for key in persisted.scripts.keys {
                if var active = persisted.scripts[key]!.active {
                    if withheldRunIDs.contains(active.run.runID) {
                        // Withheld before dispatch — no script worker or probe was ever launched.
                        recordOutcome(active.run, .outcomeUnknown)
                        persisted.scripts[key]!.active = nil
                    } else {
                        active.outcome = .outcomeUnknown
                        active.phase = .recoveredUnknown
                        persisted.scripts[key]!.active = active
                        recordOutcome(active.run, .outcomeUnknown)
                    }
                }
                if let pending = persisted.scripts[key]!.pending {
                    recordOutcome(pending, .outcomeUnknown)
                    persisted.scripts[key]!.pending = nil
                }
            }
            for key in persisted.subscriptions.keys {
                if let checkID = persisted.subscriptions[key]!.activeCheckID, withheldCheckIDs.contains(checkID) {
                    persisted.subscriptions[key]!.activeCheckID = nil
                    persisted.subscriptions[key]!.lastOutcome = .outcomeUnknown
                }
            }
        }
        return .init(actions: store.state == .ready && (!checkpoint || committed) ? actions : [],
                     reasons: store.state == .ready ? reasons : reasons + [.persistenceBlocked],
                     checkpointSequence: store.sequence, persistence: store.state, checkpointWritten: committed)
    }
    private func clockAccepted(_ clock: NativeAutomationClock, allowWallRollback: Bool = false) -> NativeAutomationReason? {
        guard store.state == .ready else { return .persistenceBlocked }
        guard (try? clock.validate()) != nil else { return .clockRollback }
        if let lastUptime, clock.uptime < lastUptime { return .monotonicRollback }
        self.lastUptime = clock.uptime
        if let high = persisted.lastWallHighWater, clock.wallTime < high { return allowWallRollback ? nil : .clockRollback }
        persisted.lastWallHighWater = clock.wallTime; return nil
    }
    private func isEnabled(_ id: UUID) -> Bool {
        guard let descriptor = scripts[id], let state = persisted.scripts[id.uuidString], let enabled = state.enabled,
              enabled.definitionSHA256 == state.definitionSHA256, descriptor.versions.contains(enabled.version)
        else { return false }
        return true
    }
    private func activeCount() -> Int { persisted.scripts.values.filter { $0.active != nil }.count }
    private func consume(_ eventID: UUID) -> Bool {
        guard !store.consumedEvents.contains(eventID), !persisted.consumedEventIDs.contains(eventID) else { return false }
        persisted.consumedEventIDs.append(eventID)
        if persisted.consumedEventIDs.count > 128 { persisted.consumedEventIDs.removeFirst() }
        return true
    }
    package func register(_ descriptor: NativeAutomationScriptDescriptor, at clock: NativeAutomationClock) -> NativeAutomationBatch {
        lock.withLock {
            guard store.state == .ready else { return batch([.persistenceBlocked], checkpoint: false) }
            if let reason = clockAccepted(clock) { return batch([reason], checkpoint: false) }
            do {
                try descriptor.validate(); let digest = try descriptor.definitionSHA256()
                guard scripts[descriptor.scriptID] != nil || scripts.count < limits.maximumScripts,
                      persisted.scripts[descriptor.scriptID.uuidString] != nil || persisted.scripts.count < limits.maximumScripts
                else { return batch([.invalidDescriptor], checkpoint: false) }
                let key = descriptor.scriptID.uuidString; var actions: [NativeAutomationAction] = [], reasons: [NativeAutomationReason] = []
                if var state = persisted.scripts[key] {
                    // Preserve the user's selected version for a candidate-only update, while never dispatching an old revision.
                    if var active = state.active, active.run.configurationRevision != descriptor.configurationRevision,
                       [.dispatchPrepared, .running, .awaitingReadiness].contains(active.phase) {
                        active.phase = .cancelling; active.outcome = .outcomeUnknown; state.active = active
                        actions.append(.cancel(active.run))
                        reasons.append(.staleRevision)
                    }
                    if let pending = state.pending, pending.configurationRevision != descriptor.configurationRevision {
                        recordOutcome(pending, .outcomeUnknown); state.pending = nil; count(.staleRevision)
                    }
                    if state.definitionSHA256 != digest {
                        reasons.append(.definitionChanged)
                        state.definitionSHA256 = digest
                        if var active = state.active, active.phase != .cancelling { active.phase = .cancelling; state.active = active; actions.append(.cancel(active.run)) }
                        if let pending = state.pending { recordOutcome(pending, .cancelled); state.pending = nil }
                    }
                    if let enabled = state.enabled, !descriptor.versions.contains(enabled.version) {
                        reasons.append(.staleVersion)
                        if var active = state.active, [.dispatchPrepared, .running, .awaitingReadiness].contains(active.phase) {
                            active.phase = .cancelling; active.outcome = .outcomeUnknown; state.active = active; actions.append(.cancel(active.run))
                        }
                        if let pending = state.pending { recordOutcome(pending, .outcomeUnknown); state.pending = nil }
                    }
                    persisted.scripts[key] = state
                } else { persisted.scripts[key] = .init(definitionSHA256: digest); reasons.append(.disabled) }
                scripts[descriptor.scriptID] = descriptor
                return batch(actions, reasons.isEmpty ? [.noAction] : reasons, checkpoint: true)
            } catch { return batch([.invalidDescriptor], checkpoint: false) }
        }
    }
    package func enable(scriptID: UUID, version: NativeAutomationVersion, confirmationID: UUID, userConfirmed: Bool,
                        at clock: NativeAutomationClock) -> NativeAutomationBatch {
        lock.withLock {
            guard store.state == .ready else { return batch([.persistenceBlocked], checkpoint: false) }
            if let reason = clockAccepted(clock) { return batch([reason], checkpoint: false) }
            guard userConfirmed else { return batch([.confirmationRequired], checkpoint: false) }
            guard let descriptor = scripts[scriptID], descriptor.versions.contains(version), var state = persisted.scripts[scriptID.uuidString]
            else { return batch([.staleVersion], checkpoint: false) }
            var actions: [NativeAutomationAction] = []
            if state.enabled?.version != version, var active = state.active {
                active.phase = .cancelling; state.active = active; actions.append(.cancel(active.run))
            }
            if let pending = state.pending { recordOutcome(pending, .cancelled); state.pending = nil }
            state.enabled = .init(version: version, definitionSHA256: state.definitionSHA256, confirmationID: confirmationID)
            persisted.scripts[scriptID.uuidString] = state
            return batch(actions, [.noAction], checkpoint: true)
        }
    }
    package func disable(scriptID: UUID, at clock: NativeAutomationClock) -> NativeAutomationBatch {
        lock.withLock {
            if let reason = clockAccepted(clock) { return batch([reason], checkpoint: false) }
            guard var state = persisted.scripts[scriptID.uuidString] else { return batch([.disabled], checkpoint: false) }
            state.enabled = nil; var actions: [NativeAutomationAction] = []
            if var active = state.active { active.phase = .cancelling; state.active = active; actions.append(.cancel(active.run)) }
            if let pending = state.pending { recordOutcome(pending, .cancelled); state.pending = nil }
            persisted.scripts[scriptID.uuidString] = state; return batch(actions, [.disabled], checkpoint: true)
        }
    }
    private func makeRun(_ descriptor: NativeAutomationScriptDescriptor, trigger: NativeAutomationTrigger, eventID: UUID,
                         origin: NativeAutomationOrigin, payloadID: UUID?, clock: NativeAutomationClock) -> NativeAutomationRunSpec {
        let state = persisted.scripts[descriptor.scriptID.uuidString]!
        return .init(runID: UUID(), scriptID: descriptor.scriptID, profileID: descriptor.profileID, eventID: eventID,
            version: state.enabled!.version, configurationRevision: descriptor.configurationRevision,
            definitionSHA256: state.definitionSHA256, networkEpoch: persisted.networkEpoch, trigger: trigger,
            origin: origin, sourceEvidenceSHA256: trigger == .networkChanged ? networkEvidence : nil,
            notificationPayloadID: payloadID, createdAt: clock.wallTime, workerTimeoutSeconds: descriptor.workerTimeoutSeconds)
    }
    private func activate(_ run: NativeAutomationRunSpec, clock: NativeAutomationClock) -> NativeAutomationAction {
        let key = run.scriptID.uuidString
        if run.trigger == .networkChanged, let readiness = scripts[run.scriptID]?.readiness {
            let deadline = clock.uptime + readiness.timeoutSeconds
            persisted.scripts[key]!.active = .init(run: run, phase: .awaitingReadiness, readinessDeadlineUptime: deadline)
            return .checkReadiness(run, policyID: readiness.policyID, deadlineUptime: deadline)
        }
        persisted.scripts[key]!.active = .init(run: run, phase: .dispatchPrepared)
        return .start(run)
    }
    private func submit(_ run: NativeAutomationRunSpec, clock: NativeAutomationClock) -> ([NativeAutomationAction], NativeAutomationReason) {
        let key = run.scriptID.uuidString
        if let active = persisted.scripts[key]!.active {
            if let old = persisted.scripts[key]!.pending { recordOutcome(old, .cancelled); count(.pendingSuperseded) }
            persisted.scripts[key]!.pending = run
            if run.trigger == .networkChanged && run.networkEpoch > active.run.networkEpoch && active.phase != .cancelling {
                persisted.scripts[key]!.active!.phase = .cancelling; return tracedSubmission(([.cancel(active.run)], .latestPending),run:run,clock:clock)
            }
            return tracedSubmission(([], .joinRequired),run:run,clock:clock)
        }
        if activeCount() >= 2 {
            if let old = persisted.scripts[key]!.pending { recordOutcome(old, .cancelled); count(.pendingSuperseded) }
            persisted.scripts[key]!.pending = run; return tracedSubmission(([], .globalWorkerLimit),run:run,clock:clock)
        }
        return tracedSubmission(([activate(run, clock: clock)], .started),run:run,clock:clock)
    }
    private func promotePending(clock: NativeAutomationClock) -> [NativeAutomationAction] {
        if let high = persisted.lastWallHighWater, clock.wallTime < high { return [] }
        var actions: [NativeAutomationAction] = []
        for key in persisted.scripts.keys.sorted() where activeCount() < 2 {
            guard persisted.scripts[key]!.active == nil, let run = persisted.scripts[key]!.pending else { continue }
            persisted.scripts[key]!.pending = nil
            guard !persisted.sleeping, isEnabled(run.scriptID), persisted.scripts[key]!.enabled?.version == run.version,
                  persisted.scripts[key]!.definitionSHA256 == run.definitionSHA256,
                  scripts[run.scriptID]?.configurationRevision == run.configurationRevision,
                  run.trigger != .networkChanged || (run.networkEpoch == persisted.networkEpoch && source == .knownPhysical)
            else { recordOutcome(run, .outcomeUnknown); count(.staleEpoch); continue }
            actions.append(activate(run, clock: clock))
        }
        return actions
    }
    package func manual(scriptID: UUID, eventID: UUID, at clock: NativeAutomationClock) -> NativeAutomationBatch {
        lock.withLock {
            if let reason = clockAccepted(clock) {traceRejection(scriptID,eventID:eventID,trigger:.manual,reason:reason,clock:clock,origin:.gui);return batch([reason], checkpoint: false) }
            guard !persisted.sleeping else {traceRejection(scriptID,eventID:eventID,trigger:.manual,reason:.sleeping,clock:clock,origin:.gui);return batch([.sleeping], checkpoint: false) }
            guard let descriptor = scripts[scriptID], descriptor.kind != .panel, isEnabled(scriptID) else {traceRejection(scriptID,eventID:eventID,trigger:.manual,reason:.disabled,clock:clock,origin:.gui);return batch([.disabled], checkpoint: false) }
            guard consume(eventID) else {traceRejection(scriptID,eventID:eventID,trigger:.manual,reason:.duplicateEvent,clock:clock,origin:.gui);return batch([.duplicateEvent], checkpoint: false) }
            let run = makeRun(descriptor, trigger: .manual, eventID: eventID, origin: .gui, payloadID: nil, clock: clock)
            let result = submit(run, clock: clock); return batch(result.0, [result.1], checkpoint: true)
        }
    }
    package func event(_ trigger: NativeAutomationTrigger, eventID: UUID, notificationOrigin: NativeAutomationNotificationOrigin? = nil,
                       payloadID: UUID? = nil, at clock: NativeAutomationClock) -> NativeAutomationBatch {
        lock.withLock {
            if let reason = clockAccepted(clock) {traceRejection(nil,eventID:eventID,trigger:trigger,reason:reason,clock:clock);return batch([reason], checkpoint: false) }
            guard !persisted.sleeping else {traceRejection(nil,eventID:eventID,trigger:trigger,reason:.sleeping,clock:clock);return batch([.sleeping], checkpoint: false) }
            guard [.engineStarted, .profileReloaded, .notification].contains(trigger) else { return batch([.invalidDescriptor], checkpoint: false) }
            var origin: NativeAutomationOrigin = .appLifecycle
            if trigger == .notification {
                switch notificationOrigin {
                case .externalApp: origin = .externalNotification
                case .scriptRun(let originatingRunID):
                    guard let active = persisted.scripts.values.compactMap(\.active).first(where: { $0.run.runID == originatingRunID }),
                          active.phase == .running, active.run.trigger != .notification else {traceRejection(nil,eventID:eventID,trigger:trigger,reason:.notificationLoop,clock:clock);return batch([.notificationLoop], checkpoint: false) }
                    origin = .scriptNotification
                case nil:traceRejection(nil,eventID:eventID,trigger:trigger,reason:.notificationLoop,clock:clock);return batch([.notificationLoop], checkpoint: false)
                }
            }
            guard consume(eventID) else {traceRejection(nil,eventID:eventID,trigger:trigger,reason:.duplicateEvent,clock:clock,origin:origin);return batch([.duplicateEvent], checkpoint: false) }
            var actions: [NativeAutomationAction] = [], reasons: [NativeAutomationReason] = []
            for descriptor in scripts.values.sorted(by: { $0.scriptID.uuidString < $1.scriptID.uuidString }) where descriptor.kind == .event && descriptor.event == trigger && isEnabled(descriptor.scriptID) {
                let run = makeRun(descriptor, trigger: trigger, eventID: eventID,
                    origin: origin,
                    payloadID: payloadID, clock: clock)
                let result = submit(run, clock: clock); actions += result.0; reasons.append(result.1)
            }
            return batch(actions, reasons.isEmpty ? [.noAction] : reasons, checkpoint: true)
        }
    }
    package func noteOwnChange(id: UUID, component: NativeAutomationChangeComponent) {
        lock.withLock {
            guard [.appDNS, .appProxy, .appUTUN].contains(component) else { return }
            let digest = reducer.snapshot.flatMap { try? NativeAutomationCodec.encode($0) }.map(NativeAutomationCodec.sha)
            ownMutations[id] = .init(component: component, physicalSHA256: digest, epoch: persisted.networkEpoch)
            ownMutationOrder.removeAll { $0 == id }; ownMutationOrder.append(id)
            if ownMutationOrder.count > 64 { ownMutations.removeValue(forKey: ownMutationOrder.removeFirst()) }
        }
    }
    package func observeNetwork(_ observation: NativeAutomationNetworkObservation, at clock: NativeAutomationClock) -> NativeAutomationBatch {
        lock.withLock {
            if let reason = clockAccepted(clock, allowWallRollback: true) { return batch([reason], checkpoint: false) }
            guard observation.sequence > sourceSequence else { return batch([.staleEpoch], checkpoint: false) }
            guard observation.snapshot.addresses.count <= 16,
                  [observation.snapshot.interfaceType, observation.snapshot.interfaceName, observation.snapshot.router,
                   observation.snapshot.ssid, observation.snapshot.bssid].compactMap({ $0 }).allSatisfy({ $0.utf8.count <= 512 }),
                  observation.snapshot.addresses.allSatisfy({ $0.utf8.count <= 128 })
            else { return batch([.invalidDescriptor], checkpoint: false) }
            sourceSequence = observation.sequence
            let digest = (try? NativeAutomationCodec.encode(observation.snapshot)).map(NativeAutomationCodec.sha)
            if observation.source == .explicitSelfChange, let mutationID = observation.ownMutationID,
               let known = ownMutations[mutationID], known.physicalSHA256 != nil, known.physicalSHA256 == digest,
               known.epoch == persisted.networkEpoch, observation.components == [known.component] {
                ownMutations.removeValue(forKey: mutationID); ownMutationOrder.removeAll { $0 == mutationID }
                return batch([.selfChangeIgnored], checkpoint: false)
            }
            let physicalKnown = observation.source == .knownPhysical && observation.components.contains(.physical)
                && observation.evidenceSHA256.map(NativeAutomationCodec.validSHA) == true
            source = physicalKnown ? .knownPhysical : .unknown; networkOrigin = observation.origin
            networkEvidence = observation.evidenceSHA256.flatMap { NativeAutomationCodec.validSHA($0) ? $0 : nil }
            networkEventID = observation.observationID
            let changed = reducer.observe(observation.snapshot, at: clock.uptime)
            guard reducer.epoch <= UInt64.max - epochBase else { return batch([.staleEpoch], checkpoint: false) }
            persisted.networkEpoch = epochBase + reducer.epoch
            var actions: [NativeAutomationAction] = []
            if changed {
                for key in persisted.scripts.keys {
                    if var active = persisted.scripts[key]!.active, active.run.trigger == .networkChanged,
                       active.run.networkEpoch < persisted.networkEpoch, active.phase != .cancelling {
                        active.phase = .cancelling; persisted.scripts[key]!.active = active; actions.append(.cancel(active.run))
                    }
                }
            }
            return batch(actions, source == .unknown ? [.unknownNetworkSource] : [.unstableSnapshot], checkpoint: changed || !actions.isEmpty)
        }
    }
    package func tick(at clock: NativeAutomationClock) -> NativeAutomationBatch {
        lock.withLock {
            if let reason = clockAccepted(clock, allowWallRollback: true) { return batch([reason], checkpoint: false) }
            guard !persisted.sleeping else { return batch([.sleeping], checkpoint: false) }
            var actions: [NativeAutomationAction] = [], reasons: [NativeAutomationReason] = [], checkpoint = false
            for key in persisted.scripts.keys {
                if var active = persisted.scripts[key]!.active, active.phase == .awaitingReadiness,
                   let deadline = active.readinessDeadlineUptime, clock.uptime >= deadline {
                    active.phase = .cancelling; active.outcome = .outcomeUnknown; persisted.scripts[key]!.active = active
                    actions.append(.cancel(active.run)); reasons.append(.readinessTimeout); checkpoint = true
                }
            }
            if let high = persisted.lastWallHighWater, clock.wallTime < high {
                return batch(actions, reasons + [.clockRollback], checkpoint: checkpoint)
            }
            if source == .knownPhysical, reducer.stableEpoch(at: clock.uptime) != nil {
                let newEvent = consume(networkEventID)
                if !newEvent { reasons.append(.duplicateEvent) }
                checkpoint = checkpoint || newEvent
                for descriptor in scripts.values where newEvent && descriptor.kind == .event && descriptor.event == .networkChanged && isEnabled(descriptor.scriptID) {
                    let condition = TriState.all(descriptor.conditions.map { $0.evaluate(reducer.snapshot!) })
                    if condition != .yes {
                        let reason:NativeAutomationReason=condition == .unknown ? .conditionUnknown:.conditionNo
                        reasons.append(reason);traceRejection(descriptor.scriptID,eventID:networkEventID,trigger:.networkChanged,reason:reason,clock:clock,origin:networkOrigin);continue
                    }
                    let run = makeRun(descriptor, trigger: .networkChanged, eventID: networkEventID, origin: networkOrigin, payloadID: nil, clock: clock)
                    let result = submit(run, clock: clock); actions += result.0; reasons.append(result.1); checkpoint = true
                }
            } else if reducer.snapshot != nil && source == .unknown {
                reasons.append(.unknownNetworkSource)
                for descriptor in scripts.values where descriptor.kind == .event && descriptor.event == .networkChanged && isEnabled(descriptor.scriptID) {
                    traceRejection(descriptor.scriptID,eventID:networkEventID,trigger:.networkChanged,reason:.unknownNetworkSource,clock:clock,origin:networkOrigin)
                }
            }
            for descriptor in scripts.values where descriptor.kind == .cron && isEnabled(descriptor.scriptID) {
                let key = descriptor.scriptID.uuidString
                var schedule = persisted.scripts[key]!.cron ?? .init(timeZone: TimeZone(identifier: descriptor.timeZoneID ?? clock.systemTimeZoneID)!, wakePolicy: descriptor.wakePolicy)
                schedule.timeZoneID = descriptor.timeZoneID ?? clock.systemTimeZoneID
                schedule.wakePolicy = firstTickAfterReopen ? .skipMissed : descriptor.wakePolicy
                let due = (try? schedule.due(CronExpression(descriptor.cron!), at: clock.wallTime, resumedFromSleep: resumedFromSleep || firstTickAfterReopen)) ?? false
                persisted.scripts[key]!.cron = schedule
                if due {
                    let run = makeRun(descriptor, trigger: .cron, eventID: UUID(), origin: .timer, payloadID: nil, clock: clock)
                    let result = submit(run, clock: clock); actions += result.0; reasons.append(result.1); checkpoint = true
                }
            }
            for descriptor in subscriptions.values where persisted.subscriptions[descriptor.id.uuidString]?.enabled == true {
                let key = descriptor.id.uuidString
                var schedule = persisted.subscriptions[key]!.cron ?? .init(timeZone: TimeZone(identifier: descriptor.timeZoneID ?? clock.systemTimeZoneID)!, wakePolicy: descriptor.wakePolicy)
                schedule.timeZoneID = descriptor.timeZoneID ?? clock.systemTimeZoneID
                schedule.wakePolicy = firstTickAfterReopen ? .skipMissed : descriptor.wakePolicy
                let due = (try? schedule.due(CronExpression(descriptor.cron), at: clock.wallTime, resumedFromSleep: resumedFromSleep || firstTickAfterReopen)) ?? false
                persisted.subscriptions[key]!.cron = schedule
                if due, persisted.subscriptions[key]!.activeCheckID == nil {
                    let id = UUID(); persisted.subscriptions[key]!.activeCheckID = id
                    persisted.subscriptions[key]!.activeDefinitionSHA256 = persisted.subscriptions[key]!.definitionSHA256
                    persisted.subscriptions[key]!.checkClaimed = false; persisted.subscriptions[key]!.recoveredCheck = false
                    actions.append(.checkSubscription(subscriptionID: descriptor.id, checkID: id, autoApply: false)); checkpoint = true
                }
            }
            resumedFromSleep = false; firstTickAfterReopen = false
            return batch(actions, reasons.isEmpty ? [.noAction] : reasons, checkpoint: checkpoint)
        }
    }
    package func readiness(_ run: NativeAutomationRunSpec, result: TriState, probeJoined: TriState,
                           at clock: NativeAutomationClock) -> NativeAutomationBatch {
        lock.withLock {
            if let reason = clockAccepted(clock) { return batch([reason], checkpoint: false) }
            let key = run.scriptID.uuidString
            guard let active = persisted.scripts[key]?.active, active.run == run, active.phase == .awaitingReadiness, active.probeClaimed,
                  run.networkEpoch == persisted.networkEpoch, source == .knownPhysical,
                  scripts[run.scriptID]?.configurationRevision == run.configurationRevision,
                  clock.uptime < (active.readinessDeadlineUptime ?? 0), !persisted.sleeping, isEnabled(run.scriptID)
            else { return batch([.staleReceipt], checkpoint: false) }
            if result == .yes && probeJoined == .yes {
                persisted.scripts[key]!.active!.phase = .dispatchPrepared; persisted.scripts[key]!.active!.readinessDeadlineUptime = nil
                return batch([.start(run)], [.started], checkpoint: true)
            }
            if result == .unknown || probeJoined != .yes { return batch([.readinessUnknown], checkpoint: false) }
            persisted.scripts[key]!.active!.phase = .awaitingJoin; persisted.scripts[key]!.active!.outcome = .failed
            recordOutcome(run, .failed); return batch([.readinessFailed], checkpoint: true)
        }
    }
    package func claimStart(_ run: NativeAutomationRunSpec, at clock: NativeAutomationClock) -> Bool {
        lock.withLock {
            if clockAccepted(clock) != nil || persisted.sleeping || !isEnabled(run.scriptID) { return false }
            let key = run.scriptID.uuidString
            guard let active = persisted.scripts[key]?.active, active.run == run, active.phase == .dispatchPrepared,
                  scripts[run.scriptID]?.configurationRevision == run.configurationRevision,
                  persisted.scripts[key]!.enabled?.version == run.version,
                  persisted.scripts[key]!.definitionSHA256 == run.definitionSHA256,
                  run.trigger != .networkChanged || (run.networkEpoch == persisted.networkEpoch && source == .knownPhysical)
            else { return false }
            persisted.scripts[key]!.active!.phase = .running
            let committed = store.commit(persisted)
            if !committed {
                // claimStart gates process launch; returning false guarantees the child was never started.
                persisted.scripts[key]!.active = nil
                recordOutcome(run, .outcomeUnknown)
            }
            return committed
        }
    }
    package func claimReadinessProbe(_ run: NativeAutomationRunSpec, at clock: NativeAutomationClock) -> Bool {
        lock.withLock {
            if clockAccepted(clock) != nil || persisted.sleeping || !isEnabled(run.scriptID) { return false }
            let key = run.scriptID.uuidString
            guard let active = persisted.scripts[key]?.active, active.run == run, active.phase == .awaitingReadiness,
                  scripts[run.scriptID]?.configurationRevision == run.configurationRevision,
                  !active.probeClaimed, run.networkEpoch == persisted.networkEpoch, source == .knownPhysical,
                  clock.uptime < (active.readinessDeadlineUptime ?? 0) else { return false }
            persisted.scripts[key]!.active!.probeClaimed = true
            let committed = store.commit(persisted)
            if !committed {
                // claimReadinessProbe gates probe launch; returning false guarantees no probe started.
                persisted.scripts[key]!.active = nil
                recordOutcome(run, .outcomeUnknown)
            }
            return committed
        }
    }
    package func complete(_ completion: NativeAutomationCompletion, at clock: NativeAutomationClock) -> NativeAutomationBatch {
        lock.withLock {
            if let reason = clockAccepted(clock, allowWallRollback: true) { return batch([reason], checkpoint: false) }
            let run = completion.run, key = run.scriptID.uuidString
            guard var active = persisted.scripts[key]?.active, active.run == run,
                  active.phase == .running || active.phase == .cancelling else { return batch([.staleReceipt], checkpoint: false) }
            let current = active.phase == .running && !persisted.sleeping && isEnabled(run.scriptID)
                && clock.wallTime >= (persisted.lastWallHighWater ?? clock.wallTime)
                && persisted.scripts[key]!.enabled?.version == run.version
                && scripts[run.scriptID]?.configurationRevision == run.configurationRevision
                && (run.trigger != .networkChanged || run.networkEpoch == persisted.networkEpoch)
            active.outcome = current ? completion.outcome : .outcomeUnknown; active.phase = .awaitingJoin
            var reasons: [NativeAutomationReason] = [.completed, .joinRequired]
            if scripts[run.scriptID]?.kind == .panel {
                if current, completion.outcome == .completed, let content = completion.panel, NativeAutomationPanelSanitizer.accepts(content) {
                    persisted.scripts[key]!.panel.succeeded(content, at: clock.wallTime)
                } else {
                    persisted.scripts[key]!.panel.failed("refresh-failed")
                    if current && completion.outcome == .completed {
                        active.outcome = .outcomeUnknown; reasons = [.panelContentRejected, .joinRequired]
                    }
                }
            }
            persisted.scripts[key]!.active = active; recordOutcome(run, active.outcome!)
            return batch(reasons, checkpoint: true)
        }
    }
    package func acknowledgeJoin(_ run: NativeAutomationRunSpec, terminated: TriState, callbacksJoined: TriState,
                                 at clock: NativeAutomationClock) -> NativeAutomationBatch {
        lock.withLock {
            let key = run.scriptID.uuidString
            if store.state != .ready {
                if let active = persisted.scripts[key]?.active, active.run == run,
                   [.cancelling, .awaitingJoin, .recoveredUnknown, .running].contains(active.phase),
                   terminated == .yes && callbacksJoined == .yes {
                    recordOutcome(run, active.outcome ?? .cancelled)
                    persisted.scripts[key]!.active = nil
                }
                return batch([.persistenceBlocked], checkpoint: false)
            }
            if let reason = clockAccepted(clock, allowWallRollback: true) { return batch([reason], checkpoint: false) }
            guard let active = persisted.scripts[key]?.active, active.run == run,
                  [.cancelling, .awaitingJoin, .recoveredUnknown].contains(active.phase)
            else { return batch([.staleReceipt], checkpoint: false) }
            guard terminated == .yes && callbacksJoined == .yes else { return batch([.joinRequired], checkpoint: false) }
            recordOutcome(run, active.outcome ?? .cancelled); persisted.scripts[key]!.active = nil
            let actions = promotePending(clock: clock); return batch(actions, [.completed], checkpoint: true)
        }
    }
    package func panelMenuOpened(at clock: NativeAutomationClock,eventID:UUID=UUID(),refreshIncomplete:Set<UUID>=[]) -> NativeAutomationBatch { panelRequest(scriptID: nil, button: false, clock: clock,eventID:eventID,refreshIncomplete:refreshIncomplete) }
    package func panelButton(scriptID: UUID, at clock: NativeAutomationClock,eventID:UUID=UUID()) -> NativeAutomationBatch { panelRequest(scriptID: scriptID, button: true, clock: clock,eventID:eventID) }
    private func panelRequest(scriptID: UUID?, button: Bool, clock: NativeAutomationClock,eventID:UUID,refreshIncomplete:Set<UUID>=[]) -> NativeAutomationBatch {
        lock.withLock {
            if let reason = clockAccepted(clock) {traceRejection(scriptID,eventID:eventID,trigger:button ? .panelButton:.panelMenuOpen,reason:reason,clock:clock,origin:.gui);return batch([reason], checkpoint: false) }
            guard !persisted.sleeping else {traceRejection(scriptID,eventID:eventID,trigger:button ? .panelButton:.panelMenuOpen,reason:.sleeping,clock:clock,origin:.gui);return batch([.sleeping], checkpoint: false) }
            var actions: [NativeAutomationAction] = [], reasons: [NativeAutomationReason] = [], submitted = false
            for descriptor in scripts.values where descriptor.kind == .panel && (scriptID == nil || scriptID == descriptor.scriptID) && isEnabled(descriptor.scriptID) {
                let panel = persisted.scripts[descriptor.scriptID.uuidString]!.panel
                let stale = refreshIncomplete.contains(descriptor.scriptID) || panel.error != nil || panel.updatedAt.map { clock.wallTime < $0 } == true || panel.needsRefreshOnMenuOpen(at: clock.wallTime, interval: descriptor.panelIntervalSeconds)
                guard button || stale else { reasons.append(.panelFresh); continue }
                guard persisted.scripts[descriptor.scriptID.uuidString]!.active == nil else {
                    reasons.append(.joinRequired);traceRejection(descriptor.scriptID,eventID:eventID,trigger:button ? .panelButton:.panelMenuOpen,reason:.joinRequired,clock:clock,origin:.gui);continue
                }
                let run = makeRun(descriptor, trigger: button ? .panelButton : .panelMenuOpen, eventID: eventID, origin: .gui, payloadID: nil, clock: clock)
                let result = submit(run, clock: clock); actions += result.0; reasons.append(result.1); submitted = true
            }
            return batch(actions, reasons.isEmpty ? [.panelNotRequested] : reasons, checkpoint: submitted)
        }
    }
    package func panelStatus(scriptID: UUID, at now: Date) -> NativeAutomationPanelStatus {
        lock.withLock {
            let panel = persisted.scripts[scriptID.uuidString]?.panel ?? PanelCache()
            let expiry = panel.updatedAt.map { $0.addingTimeInterval(scripts[scriptID]?.panelIntervalSeconds ?? 600) }
            let freshness: NativeAutomationPanelFreshness
            if panel.lastSuccess == nil { freshness = .neverSucceeded }
            else if panel.error != nil { freshness = .failedRefresh }
            else if let date = panel.updatedAt, now < date { freshness = .clockRollback }
            else if expiry.map({ now >= $0 }) == true { freshness = .expired }
            else { freshness = .fresh }
            return .init(lastSuccess: panel.lastSuccess, updatedAt: panel.updatedAt, expiresAt: expiry, freshness: freshness)
        }
    }
    package func sleep(at clock: NativeAutomationClock) -> NativeAutomationBatch {
        lock.withLock {
            if let reason = clockAccepted(clock, allowWallRollback: true) { return batch([reason], checkpoint: false) }
            persisted.sleeping = true; var actions: [NativeAutomationAction] = []
            for key in persisted.scripts.keys {
                if var active = persisted.scripts[key]!.active { active.phase = .cancelling; persisted.scripts[key]!.active = active; actions.append(.cancel(active.run)) }
                if let pending = persisted.scripts[key]!.pending { recordOutcome(pending, .cancelled); persisted.scripts[key]!.pending = nil }
            }
            return batch(actions, [.sleeping], checkpoint: true)
        }
    }
    package func wake(at clock: NativeAutomationClock) -> NativeAutomationBatch {
        lock.withLock {
            if let reason = clockAccepted(clock, allowWallRollback: true) { return batch([reason], checkpoint: false) }
            persisted.sleeping = false; resumedFromSleep = true
            return batch([.noAction], checkpoint: true)
        }
    }
    package func registerSubscription(_ descriptor: NativeAutomationSubscriptionDescriptor) -> NativeAutomationBatch {
        lock.withLock {
            guard store.state == .ready else { return batch([.persistenceBlocked], checkpoint: false) }
            guard descriptor.cron.utf8.count <= 256, (try? CronExpression(descriptor.cron)) != nil,
                  descriptor.timeZoneID == nil || TimeZone(identifier: descriptor.timeZoneID!) != nil,
                  persisted.subscriptions[descriptor.id.uuidString] != nil || persisted.subscriptions.count < limits.maximumScripts
            else { return batch([.invalidDescriptor], checkpoint: false) }
            let digest = NativeAutomationCodec.sha(Data((descriptor.cron + "|" + (descriptor.timeZoneID ?? "system") + "|" + descriptor.wakePolicy.rawValue).utf8))
            let key = descriptor.id.uuidString
            var actions: [NativeAutomationAction] = []
            if var old = persisted.subscriptions[key] {
                if old.definitionSHA256 != digest {
                    old.definitionSHA256 = digest; old.enabled = false
                    if let checkID = old.activeCheckID { old.lastOutcome = .outcomeUnknown; actions.append(.cancelSubscription(subscriptionID: descriptor.id, checkID: checkID)) }
                }
                persisted.subscriptions[key] = old
            } else { persisted.subscriptions[key] = .init(definitionSHA256: digest) }
            subscriptions[descriptor.id] = descriptor; return batch(actions, [.subscriptionDisabled], checkpoint: true)
        }
    }
    package func enableSubscription(id: UUID, confirmationID: UUID, userConfirmed: Bool) -> NativeAutomationBatch {
        lock.withLock {
            guard store.state == .ready else { return batch([.persistenceBlocked], checkpoint: false) }
            guard userConfirmed else { return batch([.confirmationRequired], checkpoint: false) }
            guard subscriptions[id] != nil else { return batch([.invalidDescriptor], checkpoint: false) }
            persisted.subscriptions[id.uuidString]!.enabled = true; persisted.subscriptions[id.uuidString]!.confirmationID = confirmationID
            return batch([.noAction], checkpoint: true)
        }
    }
    package func completeSubscription(id: UUID, checkID: UUID, outcome: NativeAutomationOutcome,
                                      transportJoined: TriState = .unknown) -> NativeAutomationBatch {
        lock.withLock {
            guard store.state == .ready else { return batch([.persistenceBlocked], checkpoint: false) }
            guard persisted.subscriptions[id.uuidString]?.activeCheckID == checkID else { return batch([.staleReceipt], checkpoint: false) }
            let key = id.uuidString
            let current = persisted.subscriptions[key]!.activeDefinitionSHA256 == persisted.subscriptions[key]!.definitionSHA256
                && !persisted.subscriptions[key]!.recoveredCheck && persisted.subscriptions[key]!.checkClaimed
            persisted.subscriptions[key]!.lastOutcome = current ? outcome : .outcomeUnknown
            if transportJoined == .yes { persisted.subscriptions[key]!.activeCheckID = nil }
            return batch([transportJoined == .yes ? .completed : .joinRequired], checkpoint: true)
        }
    }
    package func claimSubscriptionCheck(id: UUID, checkID: UUID) -> Bool {
        lock.withLock {
            let key = id.uuidString
            guard store.state == .ready, !persisted.sleeping, subscriptions[id] != nil,
                  let state = persisted.subscriptions[key], state.enabled, state.activeCheckID == checkID,
                  state.activeDefinitionSHA256 == state.definitionSHA256, !state.checkClaimed, !state.recoveredCheck
            else { return false }
            persisted.subscriptions[key]!.checkClaimed = true
            let committed = store.commit(persisted)
            if !committed {
                persisted.subscriptions[key]!.activeCheckID = nil
                persisted.subscriptions[key]!.checkClaimed = false
                persisted.subscriptions[key]!.lastOutcome = .outcomeUnknown
            }
            return committed
        }
    }
    package func disableSubscription(id: UUID) -> NativeAutomationBatch {
        lock.withLock {
            guard store.state == .ready else { return batch([.persistenceBlocked], checkpoint: false) }
            guard var value = persisted.subscriptions[id.uuidString] else { return batch([.subscriptionDisabled], checkpoint: false) }
            value.enabled = false; var actions: [NativeAutomationAction] = []
            if let checkID = value.activeCheckID { value.lastOutcome = .outcomeUnknown; value.recoveredCheck = true; actions.append(.cancelSubscription(subscriptionID: id, checkID: checkID)) }
            persisted.subscriptions[id.uuidString] = value
            return batch(actions, [.subscriptionDisabled], checkpoint: true)
        }
    }
    package func acknowledgeSubscriptionJoin(id: UUID, checkID: UUID, terminated: TriState, callbacksJoined: TriState) -> NativeAutomationBatch {
        lock.withLock {
            guard store.state == .ready else { return batch([.persistenceBlocked], checkpoint: false) }
            guard persisted.subscriptions[id.uuidString]?.activeCheckID == checkID else { return batch([.staleReceipt], checkpoint: false) }
            guard terminated == .yes, callbacksJoined == .yes else { return batch([.joinRequired], checkpoint: false) }
            persisted.subscriptions[id.uuidString]!.activeCheckID = nil
            return batch([.completed], checkpoint: true)
        }
    }
    package func status() -> NativeAutomationStatus {
        lock.withLock { .init(persistence: store.state, checkpointSequence: store.sequence, retainedBytes: store.retainedBytes,
            persistenceFailure: store.failure, sleeping: persisted.sleeping, networkEpoch: persisted.networkEpoch, networkSource: source,
            active: persisted.scripts.values.compactMap { $0.active?.run }, pending: persisted.scripts.values.compactMap(\.pending),
            activePhases: Dictionary(uniqueKeysWithValues: persisted.scripts.values.compactMap { $0.active.map { ($0.run.runID, $0.phase) } }),
            selectedVersions: Dictionary(uniqueKeysWithValues: persisted.scripts.compactMap { key, value in value.enabled.flatMap { enabled in UUID(uuidString: key).map { ($0, enabled.version) } } }),
            enabledScriptIDs: Set(scripts.keys.filter { isEnabled($0) }),
            subscriptions: Dictionary(uniqueKeysWithValues: persisted.subscriptions.compactMap { key, value in UUID(uuidString: key).map { ($0, .init(enabled: value.enabled, activeCheckID: value.activeCheckID, lastOutcome: value.lastOutcome)) } }),
            outcomes: Dictionary(uniqueKeysWithValues: persisted.history.map { ($0.run.runID, $0.outcome) }),
            reasons: Dictionary(uniqueKeysWithValues: persisted.counters.compactMap { key, value in NativeAutomationReason(rawValue: key).map { ($0, value) } }),
            countersScope: "latest-checkpoint-plus-current-process") }
    }
    /// Persistence-only close. The parent must cancel/join real workers before ordinary shutdown.
    package func close() { lock.withLock { store.close() } }
}
