import Foundation
import Darwin
import TidewayCore
import TidewayNativeTransport

struct NativeObservationFailure: Error, Sendable {
    let kind: NativeLogbookIssueKind
    let operation: String
    let errnoCode: Int32?
    init(_ kind: NativeLogbookIssueKind, _ operation: String, _ errnoCode: Int32? = nil) {
        self.kind = kind; self.operation = operation; self.errnoCode = errnoCode
    }
}

// A private, closed record format. Native request/message/configuration bodies,
// argv, paths, API credentials and arbitrary error strings never enter it.
enum NativeObservedCommand: String, Codable, Sendable {
    case check, apply, stop, shutdown, cancel, query, selectComposition
    case tool, apiControl, apiReadback, diagnostics, configurationSave
    case windowClose, windowReopen, applicationQuit, script, networkEvent, unknown
}
enum NativeObservedStage: String, Codable, Sendable {
    case requested, checked, effective, runningReadinessUnknown, stopped, shutdown, idle
    case restored, restoreFailed, applyFailed, cancelledComplete, rejected, compositionSelected
    case completed, failed, cancelled, receiving, running, acknowledged, unknown
    case recoveryRequired,shutdownRecoveryRequired,corePrepared,coreOwned,checking,workerExited
    init(observed value: String) { self = Self(rawValue: value) ?? .unknown }
}
enum NativeObservedFailure: String, Codable, Sendable {
    case startFailed, coreCheckRejected, checkRequired, cancelled, staleSnapshot, outcomeUnknown
    case apiDisconnected, staleBinding, grpc16, toolIdentity, toolOutputIdentity, unavailable, unknown
    case cleanupOutcomeUnknown,coreResponsibilityRetained,tunRecoveryRequired,tunOutcomeUnknown
    init(observed value: String) { self = Self(rawValue: value) ?? .unknown }
}
struct NativeSavedProcessIdentity: Codable, Sendable {
    let pid: Int32
    let instanceID: UUID
    let executableSHA256: String?
    let cdhash: String?
    let startedAt: UInt64?
    let bootID: UUID?
    let inputLength: UInt64
    let inputSHA256: String?
    let exitStatus: Int32?
    let reaped: Bool
    let alive: Bool
    let ready: Bool
    init(_ value: NativeProcessReceipt) {
        pid=value.pid;instanceID=value.instanceID;executableSHA256=NativeSavedObservation.digest(value.executableSHA256)
        cdhash=NativeSavedObservation.digest(value.cdhash,count:40);startedAt=value.startedAt
        bootID=value.bootID.flatMap(UUID.init(uuidString:));inputLength=value.inputLength
        inputSHA256=NativeSavedObservation.digest(value.inputSHA256);exitStatus=value.exitStatus
        reaped=value.reaped;alive=value.alive;ready=value.ready
    }
    func validate() throws {
        guard pid > 0, executableSHA256 == nil || NativeSavedObservation.digest(executableSHA256) != nil,
              cdhash == nil || NativeSavedObservation.digest(cdhash, count: 40) != nil,
              inputSHA256 == nil || NativeSavedObservation.digest(inputSHA256) != nil else {
            throw NativeObservationFailure(.ownershipMismatch, "saved process identity")
        }
    }
}
enum NativeSavedOutputForm: String, Codable, Sendable {
    case maskedJSONShape, textOmitted, binaryOmitted, sensitiveOmitted, overLimitOmitted, notFetched
}
enum NativeSavedFailureReason:String,Codable,Sendable {
    case listenerAddressInUse, permissionDenied, unknownField, cancelled, authenticationRejected, unknown
    static func infer(_ value:NativeRuntimeReceipt)->Self? {
        guard let code=value.code else{return nil}
        if code=="cancelled" {return .cancelled}
        guard ["startFailed","coreCheckRejected"].contains(code),let message=value.message else{return .unknown}
        if message.contains("address already in use") {return .listenerAddressInUse}
        if message.contains("permission denied") {return .permissionDenied}
        if message.contains("unknown field") {return .unknownField}
        return .unknown
    }
}
enum NativeSavedRecoveryOutcome:String,Codable,Sendable {
    case restoredAttributedConfiguration,restoredWorkerObservedCleanupUnknown,restoredWorkerIdentityUnknown, restorationFailed, ownedChildStoppedAndJoined, unknown
}
struct NativeSavedCoreDiagnostics:Codable,Sendable {
    let workerID:UUID
    let coreVersion:String?
    let apiVersion:UInt64?
    let startedMilliseconds:Int64?
    let nativeLogLevel:UInt64?
    let running:Bool?
    let memoryBytes:UInt64?
    let goroutineCount:UInt64?
    let incomingConnections:UInt64?
    let outgoingConnections:UInt64?
    let uplinkBytes:UInt64?
    let downlinkBytes:UInt64?
    let APIEvidenceSHA256:[String:String]
    static let methods:Set<String>=["GetVersion","GetStartedAt","GetDefaultLogLevel","SubscribeStatus","SubscribeServiceStatus"]
    func validate() throws {
        guard coreVersion==nil || coreVersion!.range(of:"^[0-9]{1,6}\\.[0-9]{1,6}\\.[0-9]{1,6}$",options:.regularExpression) != nil,
              nativeLogLevel==nil || nativeLogLevel!<=6,startedMilliseconds==nil || (0..<32_503_680_000_000).contains(startedMilliseconds!),
              APIEvidenceSHA256.keys.allSatisfy({Self.methods.contains($0)}),
              APIEvidenceSHA256.values.allSatisfy({NativeSavedObservation.digest($0) != nil}) else {
            throw NativeObservationFailure(.ownershipMismatch,"saved diagnostics typed values")
        }
    }
}
struct NativeSavedOutput: Codable, Equatable, Sendable {
    let slot: Int
    let byteCount: Int
    let sha256: String?
    let binary: Bool
    let form: NativeSavedOutputForm
    let maskedBody: String
}
struct NativeSavedObservation: Codable, Identifiable, Sendable {
    let schemaVersion: Int
    let id: UUID
    let createdMilliseconds: Int64
    let source: NativeLogbookSource
    let command: NativeObservedCommand
    let stage: NativeObservedStage
    let failureCode: NativeObservedFailure?
    let correlationID: UUID
    let sessionID: UUID?
    let workerID: UUID?
    let coreExecutionGeneration: UInt64?
    let configurationDraftGeneration: UInt64?
    let documentID: UUID?
    let revision: UInt64?
    let receiptSHA256: String?
    let coreSHA256: String?
    let coreCDHash: String?
    let inputSHA256: String?
    let pid: Int32?
    let processStart: UInt64?
    let bootID: UUID?
    let exitCode: Int32?
    let reaped: Bool?
    let alive: Bool?
    let ready: Bool?
    let childrenJoined: Bool?
    let priorWorker: NativeSavedProcessIdentity?
    let currentWorker: NativeSavedProcessIdentity?
    let toolKind: NativeToolKind?
    let mock: Bool
    let outputs: [NativeSavedOutput]
    let freeTextOmitted: Bool
    var failureReason:NativeSavedFailureReason? = nil
    var failureReasonBasis:String? = nil
    var recoveryOutcome:NativeSavedRecoveryOutcome? = nil
    var diagnostic:NativeSavedCoreDiagnostics? = nil
    var executionBinding:NativeSavedExecutionBinding? = nil
    var priorExecutionBinding:NativeSavedExecutionBinding? = nil
    var currentExecutionBinding:NativeSavedExecutionBinding? = nil
    var failedStartupChildren:[NativeSavedStartupFailure]? = nil
    var failedStartupChildCount:Int? = nil
    var backendBinding:NativeSavedBackendBinding? = nil
    var coreResponsibility:NativeSavedCoreResponsibility? = nil
    var scriptEvent:NativeSavedScriptEvent? = nil
    var sourceTrace:NativeLogbookRecord? = nil

    static func digest(_ value: String?, count: Int = 64) -> String? {
        guard let value, value.utf8.count == count,
              value.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        return value
    }
    var restoredIdentityConfirmed:Bool {
        priorWorker?.alive==true && priorWorker?.ready==true && priorWorker?.reaped==false
            && Self.digest(priorWorker?.inputSHA256) != nil
            && priorExecutionBinding?.state == .current && priorExecutionBinding?.matchesRole(priorWorker)==true
    }
    var startupResourcesConfirmed:Bool {
        failedStartupChildren?.isEmpty==false && failedStartupChildCount==failedStartupChildren?.count
            && failedStartupChildren?.allSatisfy {
                $0.resourcesConfirmed && $0.operationID==correlationID && $0.sessionID==sessionID
                    && ($0.child==nil || ($0.child?.instanceID != priorWorker?.instanceID && $0.child?.instanceID != currentWorker?.instanceID))
            }==true
    }
    // Existing schema-one records remain readable without rewriting history.
    // An older unchecked attribution is rendered through the same typed guard.
    var visibleRecoveryOutcome:NativeSavedRecoveryOutcome? {
        guard let recoveryOutcome else{return nil}
        if [.restoredAttributedConfiguration,.restoredWorkerObservedCleanupUnknown].contains(recoveryOutcome) {
            guard restoredIdentityConfirmed else{return .restoredWorkerIdentityUnknown}
            if recoveryOutcome == .restoredAttributedConfiguration,!startupResourcesConfirmed {return .restoredWorkerObservedCleanupUnknown}
        }
        return recoveryOutcome
    }
    static func runtime(_ value: NativeRuntimeReceipt, command: NativeObservedCommand, mock: Bool = false,composition:NativeCompatibleComposition? = nil) -> Self {
        let worker = value.worker ?? value.currentWorker ?? value.check
        let revision = value.descriptor?.revision ?? value.descriptorRevision
        // Each proof is checked only against its own B r4 role. A missing action
        // proof cannot be filled by the current owner or the restored child.
        let actionExecution=value.executionBinding.map {NativeSavedExecutionBinding($0,processes:value.worker.map {[$0]} ?? [])}
        let priorExecution=value.priorExecutionBinding.map {NativeSavedExecutionBinding($0,processes:value.priorWorker.map {[$0]} ?? [])}
        let currentExecution=value.currentExecutionBinding.map {NativeSavedExecutionBinding($0,processes:value.currentWorker.map {[$0]} ?? [])}
        let execution=value.worker != nil ? actionExecution:value.currentWorker != nil ? currentExecution:nil
        var saved = Self(schemaVersion: 1, id: UUID(), createdMilliseconds: now, source: command == .query ? .recovery : .core,
            command: command, stage: .init(observed: value.stage),failureCode:value.code.map(NativeObservedFailure.init(observed:)), correlationID: value.originalOperationID ?? value.operationID,
            sessionID: value.originalSessionID ?? value.sessionID, workerID: worker?.instanceID,
            coreExecutionGeneration: execution?.generation(for:worker), configurationDraftGeneration: revision?.draftGeneration,
            documentID: revision?.documentID, revision: revision?.savedRevision,
            receiptSHA256: (try? NativeWire.canonical(value)).map(NativeWire.digest),
            coreSHA256: digest(worker?.executableSHA256), coreCDHash: digest(worker?.cdhash, count: 40),
            inputSHA256: digest(worker?.inputSHA256), pid: worker?.pid, processStart: worker?.startedAt,
            bootID: worker?.bootID.flatMap(UUID.init(uuidString:)), exitCode: worker?.exitStatus,
            reaped: worker?.reaped, alive: worker?.alive, ready: worker?.ready, childrenJoined: value.childrenJoined,
            priorWorker:value.priorWorker.map(NativeSavedProcessIdentity.init),currentWorker:value.currentWorker.map(NativeSavedProcessIdentity.init),
            toolKind: nil, mock: mock, outputs: [], freeTextOmitted: true)
        saved.failureReason=NativeSavedFailureReason.infer(value)
        saved.executionBinding=execution
        saved.priorExecutionBinding=priorExecution;saved.currentExecutionBinding=currentExecution
        saved.failedStartupChildren=value.failedStartupChildren.map {$0.prefix(128).map(NativeSavedStartupFailure.init)}
        saved.failedStartupChildCount=value.failedStartupChildren?.count
        saved.backendBinding=value.backendBinding.map {NativeSavedBackendBinding($0,execution:currentExecution ?? execution,composition:composition)}
        saved.coreResponsibility=value.coreResponsibility.map(NativeSavedCoreResponsibility.init)
        if saved.failureReason != nil {saved.failureReasonBasis="closed native-message phrase inference; raw text omitted"}
        if value.stage=="restored",!saved.restoredIdentityConfirmed {saved.recoveryOutcome = .restoredWorkerIdentityUnknown}
        else if value.stage=="restored",value.childrenJoined,saved.startupResourcesConfirmed {saved.recoveryOutcome = .restoredAttributedConfiguration}
        else if value.stage=="restored" {saved.recoveryOutcome = .restoredWorkerObservedCleanupUnknown}
        else if value.stage=="restoreFailed" {saved.recoveryOutcome = .restorationFailed}
        else if ["stopped","shutdown","cancelledComplete"].contains(value.stage),value.childrenJoined {saved.recoveryOutcome = .ownedChildStoppedAndJoined}
        return saved
    }
    static func tool(_ value: NativeToolResult, sessionID: UUID?, outputs bytes: [String: Data]) -> Self {
        let process = value.process
        // Key-generating/sensitive jobs do not even inspect their output bytes.
        let saved = value.outputs.enumerated().map { index, output in
            NativeMaskedToolOutput.make(slot: index, specification: output,
                bytes: value.kind.sensitive || value.sensitive ? nil : bytes[output.id],
                sensitive: value.kind.sensitive || value.sensitive)
        }
        return .init(schemaVersion: 1, id: value.jobID, createdMilliseconds: now, source: .tool, command: .tool,
            stage: .init(observed: value.stage),failureCode:value.code.map(NativeObservedFailure.init(observed:)), correlationID: value.jobID, sessionID: sessionID, workerID: nil,
            coreExecutionGeneration: nil, configurationDraftGeneration: value.revision?.draftGeneration,
            documentID: value.revision?.documentID, revision: value.revision?.savedRevision,
            receiptSHA256: (try? NativeWire.canonical(value)).map(NativeWire.digest),
            coreSHA256: digest(process?.coreSHA256), coreCDHash: digest(process?.coreCDHash, count: 40),
            inputSHA256: digest(value.invocationDigest), pid: process?.pid, processStart: nil, bootID: nil, exitCode: process?.exit,
            reaped: process?.reaped, alive: nil, ready: nil, childrenJoined: value.childrenJoined,
            priorWorker:nil,currentWorker:nil,
            toolKind: value.kind, mock: value.mock, outputs: saved, freeTextOmitted: true)
    }
    static var now: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
    func validate() throws {
        guard schemaVersion == 1, (0..<32_503_680_000_000).contains(createdMilliseconds), outputs.count <= 64,
              [receiptSHA256, coreSHA256, inputSHA256].allSatisfy({ $0 == nil || Self.digest($0) != nil }),
              coreCDHash == nil || Self.digest(coreCDHash, count: 40) != nil,
              pid == nil || pid! > 0, freeTextOmitted else { throw NativeObservationFailure(.ownershipMismatch, "observation typed payload") }
        try priorWorker?.validate(); try currentWorker?.validate()
        try diagnostic?.validate()
        try executionBinding?.validate();try priorExecutionBinding?.validate();try currentExecutionBinding?.validate()
        try backendBinding?.validate();try coreResponsibility?.validate()
        try scriptEvent?.validate()
        if let original=sourceTrace {
            guard let payload=original.automationTrace,let session=original.context.sessionID,
                  original.eventID==id,original.timeMilliseconds==createdMilliseconds,original.context.correlationID==correlationID,
                  sessionID==session,try NativeAutomationTraceCodec.eventID(NativeAutomationTraceCodec.identity(sourceSessionID:session,payload:payload))==id else {
                throw NativeObservationFailure(.ownershipMismatch,"saved original source trace identity")
            }
            try payload.validate()
        }else if let scriptEvent {
            guard command == .script,source == .script,(scriptEvent.runID ?? scriptEvent.requestID ?? id) == correlationID,
                  try Self.traceID(NativeWire.digest(NativeWire.canonical(scriptEvent))) == id else {
                throw NativeObservationFailure(.ownershipMismatch,"saved script event identity")
            }
        }
        guard priorExecutionBinding?.matchesRole(priorWorker) != false,
              currentExecutionBinding?.matchesRole(currentWorker) != false else {
            throw NativeObservationFailure(.ownershipMismatch,"saved paired worker roles")
        }
        guard (failedStartupChildren?.count ?? 0)<=128,(failedStartupChildCount ?? 0)>=(failedStartupChildren?.count ?? 0) else {
            throw NativeObservationFailure(.resourceLimit,"saved startup child bounds")
        }
        for failure in failedStartupChildren ?? [] {try failure.validate()}
        if let generation=coreExecutionGeneration {
            guard executionBinding?.state != .unknown,executionBinding?.instanceID==workerID,executionBinding?.pid==pid,
                  executionBinding?.executionVersion.map(UInt64.init)==generation else{throw NativeObservationFailure(.ownershipMismatch,"saved execution generation provenance")}
        }
        guard diagnostic==nil || diagnostic?.workerID==workerID,
              failureReasonBasis==nil || failureReasonBasis=="closed native-message phrase inference; raw text omitted" else {
            throw NativeObservationFailure(.ownershipMismatch,"saved diagnostic or failure basis")
        }
        guard Set(outputs.map(\.slot)).count == outputs.count else { throw NativeObservationFailure(.ownershipMismatch, "saved output slot identity") }
        for output in outputs {
            guard output.slot >= 0, output.byteCount >= 0, output.maskedBody.utf8.count <= 131_072,
                  output.sha256 == nil || Self.digest(output.sha256) != nil else { throw NativeObservationFailure(.resourceLimit, "saved output bounds") }
            if output.form == .maskedJSONShape {
                guard toolKind?.sensitive != true, NativeMaskedToolOutput.validShape(output.maskedBody) else {
                    throw NativeObservationFailure(.ownershipMismatch, "saved output masking invalid")
                }
            } else {
                guard output.maskedBody == NativeMaskedToolOutput.omission else { throw NativeObservationFailure(.ownershipMismatch, "saved output omitted body changed") }
            }
        }
    }
}

enum NativeMaskedToolOutput {
    static let inputLimit = 65_536
    static let omission = "原生內容未寫入一般記錄；僅保存長度、身分及遮罩狀態。"
    static func validShape(_ text: String) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed]) else { return false }
        var remaining = 4096
        func valid(_ value: Any, depth: Int) -> Bool {
            guard depth <= 32, remaining > 0 else { return false }; remaining -= 1
            if let object = value as? [String: Any] {
                return object.allSatisfy { key, value in
                    key.hasPrefix("欄位") && !key.dropFirst(2).isEmpty && key.dropFirst(2).utf8.allSatisfy({ (48...57).contains($0) }) && valid(value, depth: depth + 1)
                }
            }
            if let array = value as? [Any] { return array.allSatisfy { valid($0, depth: depth + 1) } }
            return (value as? String) == "[值已遮罩]"
        }
        return valid(object, depth: 0)
    }
    static func make(slot: Int, specification: NativeToolOutput, bytes: Data?, sensitive: Bool) -> NativeSavedOutput {
        let pin = NativeSavedObservation.digest(specification.sha256)
        func omitted(_ form: NativeSavedOutputForm) -> NativeSavedOutput {
            .init(slot: slot, byteCount: specification.byteCount, sha256: pin, binary: specification.binary,
                  form: form, maskedBody: omission)
        }
        if sensitive { return omitted(.sensitiveOmitted) }
        if specification.binary { return omitted(.binaryOmitted) }
        guard let bytes else { return omitted(.notFetched) }
        guard bytes.count == specification.byteCount,
              pin == nil || NativeWire.digest(bytes) == pin else { return omitted(.notFetched) }
        guard bytes.count <= inputLimit else { return omitted(.overLimitOmitted) }
        guard let value = try? JSONSerialization.jsonObject(with: bytes, options: [.fragmentsAllowed]) else { return omitted(.textOmitted) }
        // All native keys AND scalar values are replaced. A credential can occur
        // in a tag, custom property name, number, URL, warning, or nested object.
        // This is a masked inspection copy, never an adoptable configuration.
        var remaining = 4096
        func shape(_ value: Any, depth: Int) throws -> Any {
            guard depth <= 32, remaining > 0 else { throw NativeObservationFailure(.resourceLimit, "masked output shape") }
            remaining -= 1
            if let object = value as? [String: Any] {
                var result: [String: Any] = [:]
                for (index, key) in object.keys.sorted().enumerated() {
                    result["欄位" + String(index + 1)] = try shape(object[key]!, depth: depth + 1)
                }
                return result
            }
            if let array = value as? [Any] { return try array.map { try shape($0, depth: depth + 1) } }
            return "[值已遮罩]"
        }
        guard let masked = try? shape(value, depth: 0),
              let data = try? JSONSerialization.data(withJSONObject: masked, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed]),
              data.count <= 131_072 else { return omitted(.overLimitOmitted) }
        return .init(slot: slot, byteCount: bytes.count, sha256: pin, binary: false,
            form: .maskedJSONShape, maskedBody: String(decoding: data, as: UTF8.self))
    }
}

// Descriptor-relative, exclusive IO. Parent traversal refuses symlinks. A new
// store never overwrites an old file; partial assets and prior history remain.
final class NativeObservationDirectory: @unchecked Sendable {
    let fd: Int32
    private let device: dev_t, inode: ino_t
    private let path: String
    init(_ url: URL, create: Bool = false) throws {
        guard url.isFileURL, url.path.hasPrefix("/"), !url.path.contains("\0") else { throw NativeObservationFailure(.unsafePath, "observation directory") }
        let components = url.path.split(separator: "/").map(String.init)
        var current = Darwin.open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard current >= 0 else { throw NativeObservationFailure(.io, "observation root open", errno) }
        do {
            for (index, component) in components.enumerated() {
                guard component != ".", component != ".." else { throw NativeObservationFailure(.unsafePath, "observation component") }
                if create, index == components.count - 1 {
                    guard mkdirat(current, component, 0o700) == 0 else { throw NativeObservationFailure(.externalConflict, "observation directory create", errno) }
                }
                let next = openat(current, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard next >= 0 else { throw NativeObservationFailure(.unsafePath, "observation parent open", errno) }
                Darwin.close(current); current = next
            }
            var info = stat()
            guard fstat(current, &info) == 0, info.st_uid == getuid(), info.st_mode & 0o7777 == 0o700 else {
                throw NativeObservationFailure(.unsafePermissions, "observation directory ownership")
            }
            fd = current; device = info.st_dev; inode = info.st_ino; path = url.path
        } catch { Darwin.close(current); throw error }
    }
    deinit { Darwin.close(fd) }
    private func verify() throws {
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_dev == device, info.st_ino == inode,
              info.st_uid == getuid(), info.st_mode & 0o7777 == 0o700 else {
            throw NativeObservationFailure(.changedFile, "observation directory changed")
        }
        let attached = try Self.openAttached(path)
        defer { Darwin.close(attached) }
        var other = stat()
        guard fstat(attached, &other) == 0, other.st_dev == device, other.st_ino == inode else { throw NativeObservationFailure(.changedFile, "observation directory detached") }
    }
    private static func openAttached(_ path: String) throws -> Int32 {
        var descriptor = Darwin.open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard descriptor >= 0 else { throw NativeObservationFailure(.io, "observation attached root", errno) }
        for part in path.split(separator: "/") {
            let next = openat(descriptor, String(part), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            let code = errno; Darwin.close(descriptor)
            guard next >= 0 else { throw NativeObservationFailure(.unsafePath, "observation attachment component", code) }
            descriptor = next
        }
        return descriptor
    }
    func exists(_ name: String) throws -> Bool {
        try verify(); var info = stat()
        if fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 { return true }
        guard errno == ENOENT else { throw NativeObservationFailure(.io, "observation existence", errno) }
        return false
    }
    func fileSize(_ name: String, maximum: Int) throws -> Int {
        var info = stat()
        guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            throw NativeObservationFailure(.unsafePath, "observation file stat", errno)
        }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
              info.st_nlink == 1, info.st_mode & 0o7777 == 0o600,
              info.st_size >= 0, info.st_size <= maximum else {
            throw NativeObservationFailure(.unsafePermissions, "observation file ownership or size")
        }
        return Int(info.st_size)
    }
    func read(_ name: String, maximum: Int) throws -> Data {
        try verify()
        let file = openat(fd, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard file >= 0 else { throw NativeObservationFailure(.unsafePath, "observation read open", errno) }
        defer { Darwin.close(file) }
        var before = stat()
        guard fstat(file, &before) == 0, before.st_mode & S_IFMT == S_IFREG, before.st_uid == getuid(),
              before.st_nlink == 1, before.st_mode & 0o7777 == 0o600, before.st_size >= 0, before.st_size <= maximum else {
            throw NativeObservationFailure(.unsafePermissions, "observation file ownership or size")
        }
        var result = Data(), buffer = [UInt8](repeating: 0, count: 16_384)
        while true {
            let count = Darwin.read(file, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count >= 0 else { throw NativeObservationFailure(.io, "observation file read", errno) }
            if count == 0 { break }
            guard result.count + count <= maximum else { throw NativeObservationFailure(.resourceLimit, "observation file read budget") }
            result.append(contentsOf: buffer.prefix(count))
        }
        var after = stat(), entry = stat()
        guard fstat(file, &after) == 0, fstatat(fd, name, &entry, AT_SYMLINK_NOFOLLOW) == 0,
              before.st_dev == after.st_dev, before.st_ino == after.st_ino, after.st_ino == entry.st_ino,
              before.st_size == after.st_size, result.count == after.st_size,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec, before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec,
              before.st_ctimespec.tv_sec == after.st_ctimespec.tv_sec, before.st_ctimespec.tv_nsec == after.st_ctimespec.tv_nsec,
              after.st_uid == getuid(), after.st_mode & 0o7777 == 0o600, after.st_nlink == 1 else {
            throw NativeObservationFailure(.changedFile, "observation file changed during read")
        }
        try verify()
        return result
    }
    func writeNew(_ name: String, bytes: Data) throws {
        try verify()
        guard !name.contains("/"), !name.contains("\0"), name != ".", name != ".." else { throw NativeObservationFailure(.unsafePath, "observation output name") }
        let file = openat(fd, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0 else { throw NativeObservationFailure(.externalConflict, "observation write exclusive", errno) }
        defer { Darwin.close(file) }
        try bytes.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let count = Darwin.write(file, raw.baseAddress!.advanced(by: offset), raw.count - offset)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { throw NativeObservationFailure(.io, "observation file write", errno) }
                offset += count
            }
        }
        guard fsync(file) == 0, fsync(fd) == 0 else { throw NativeObservationFailure(.io, "observation file sync", errno) }
        guard try read(name, maximum: max(bytes.count, 1)) == bytes else { throw NativeObservationFailure(.changedFile, "observation write readback") }
    }
    func remove(_ name: String) throws {
        try verify()
        guard name.hasPrefix("artifact-v1-"), name.hasSuffix(".json"), !name.contains("/"), !name.contains("\0"),
              UUID(uuidString: String(name.dropFirst(12).dropLast(5))) != nil else {
            throw NativeObservationFailure(.unsafePath, "observation remove name")
        }
        guard unlinkat(fd, name, 0) == 0 || errno == ENOENT else {
            throw NativeObservationFailure(.io, "observation file remove", errno)
        }
    }
    func names(maximum: Int) throws -> [String] {
        try verify()
        let duplicate = openat(fd, ".", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard duplicate >= 0 else { throw NativeObservationFailure(.io, "observation listing descriptor", errno) }
        guard let directory = fdopendir(duplicate) else { Darwin.close(duplicate); throw NativeObservationFailure(.io, "observation listing open", errno) }
        defer { closedir(directory) }
        rewinddir(directory)
        var result: [String] = []
        errno = 0
        while let entry = readdir(directory) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: MemoryLayout.size(ofValue: entry.pointee.d_name)) { String(cString: $0) }
            }
            if name == "." || name == ".." { continue }
            guard result.count < maximum else { throw NativeObservationFailure(.resourceLimit, "observation listing budget") }
            result.append(name)
            errno = 0
        }
        guard errno == 0 else { throw NativeObservationFailure(.io, "observation listing read", errno) }
        return result.sorted()
    }
}

struct NativeObservationArchiveRetentionPolicy: Sendable {
    let maxFiles: Int
    let maxBytes: Int
    let maxAgeDays: Int
    init(maxFiles: Int = 512, maxBytes: Int = 16 * 1024 * 1024, maxAgeDays: Int = 14) {
        self.maxFiles = maxFiles
        self.maxBytes = maxBytes
        self.maxAgeDays = maxAgeDays
    }
}
struct NativeObservationArchiveQuery: Sendable {
    let records: [NativeSavedObservation]
    let totalRecords: Int
    let resultTruncated: Bool
    let retainedBytes: Int
}
final class NativeObservationArchive: @unchecked Sendable {
    static let maximumFiles = 4096, maximumBytes = 33_554_432, maximumFileBytes = 262_144
    private let directory: NativeObservationDirectory
    private let writerFD: Int32
    private var closed = false
    init(root: URL, storeID: UUID, create: Bool) throws {
        directory = try .init(root, create: create)
        let expected = Data(("native-observation-archive-v1 " + storeID.uuidString + "\n").utf8)
        if create { try directory.writeNew("owner-v1.txt", bytes: expected); try directory.writeNew("writer.lock", bytes: expected) }
        guard try directory.read("owner-v1.txt", maximum: 128) == expected,
              try directory.read("writer.lock", maximum: 128) == expected else { throw NativeObservationFailure(.ownershipMismatch, "observation archive marker") }
        writerFD = openat(directory.fd, "writer.lock", O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard writerFD >= 0 else { throw NativeObservationFailure(.io, "observation writer open", errno) }
        guard flock(writerFD, LOCK_EX | LOCK_NB) == 0 else { Darwin.close(writerFD); throw NativeObservationFailure(.io, "observation writer active", errno) }
        do { _ = try metadataInventory() }
        catch { closed = true; flock(writerFD, LOCK_UN); Darwin.close(writerFD); throw error }
    }
    deinit { if !closed { flock(writerFD, LOCK_UN); Darwin.close(writerFD) } }
    func close() { guard !closed else { return }; closed = true; flock(writerFD, LOCK_UN); Darwin.close(writerFD) }
    private func metadataInventory() throws -> (count: Int, bytes: Int, names: Set<String>) {
        var count = 0, bytes = 0
        var knownNames: Set<String> = []
        for name in try directory.names(maximum: Self.maximumFiles + 2) {
            if name == "owner-v1.txt" || name == "writer.lock" { continue }
            guard name.hasPrefix("artifact-v1-"), name.hasSuffix(".json"),
                  UUID(uuidString: String(name.dropFirst(12).dropLast(5))) != nil else { throw NativeObservationFailure(.externalConflict, "observation archive unknown file") }
            let size = try directory.fileSize(name, maximum: Self.maximumFileBytes)
            bytes += size
            guard bytes <= Self.maximumBytes else { throw NativeObservationFailure(.resourceLimit, "observation retained bytes") }
            count += 1
            knownNames.insert(name)
        }
        return (count, bytes, knownNames)
    }
    private func inventory() throws -> [(String, Data)] {
        var records: [(String, Data)] = [], bytes = 0
        for name in try directory.names(maximum: Self.maximumFiles + 2) {
            if name == "owner-v1.txt" || name == "writer.lock" { continue }
            guard name.hasPrefix("artifact-v1-"), name.hasSuffix(".json"),
                  UUID(uuidString: String(name.dropFirst(12).dropLast(5))) != nil else { throw NativeObservationFailure(.externalConflict, "observation archive unknown file") }
            let data = try directory.read(name, maximum: Self.maximumFileBytes)
            bytes += data.count
            guard bytes <= Self.maximumBytes else { throw NativeObservationFailure(.resourceLimit, "observation retained bytes") }
            records.append((name, data))
        }
        return records
    }
    @discardableResult
    func pruneIfNeeded(
        policy: NativeObservationArchiveRetentionPolicy = .init(),
        protectedIDs: Set<UUID> = [],
        protectedSessionID: UUID? = nil,
        now: Date = Date()
    ) throws -> Int {
        guard !closed else { return 0 }
        let meta = try metadataInventory()
        guard meta.count > policy.maxFiles || meta.bytes > policy.maxBytes else { return 0 }
        let files = try inventory()
        var totalBytes = files.reduce(0) { $0 + $1.1.count }
        var totalFiles = files.count
        guard totalFiles > policy.maxFiles || totalBytes > policy.maxBytes else { return 0 }

        let decoder = JSONDecoder()
        let cutoffMs = Int64((now.timeIntervalSince1970 - Double(policy.maxAgeDays) * 86_400.0) * 1000.0)
        var candidates: [(name: String, byteCount: Int, createdMs: Int64, id: UUID)] = []
        for (name, data) in files {
            guard let record = try? decoder.decode(NativeSavedObservation.self, from: data) else { continue }
            if protectedIDs.contains(record.id) { continue }
            if let protectedSessionID, record.sessionID == protectedSessionID { continue }
            // Never remove script/source trace evidence (sequence continuity), diagnostics, or active/recovery snapshots.
            if record.sourceTrace != nil || record.scriptEvent != nil || record.traceIdentitySHA256 != nil || record.diagnostic != nil {
                continue
            }
            if [.effective, .corePrepared, .coreOwned, .recoveryRequired, .shutdownRecoveryRequired].contains(record.stage) {
                continue
            }
            candidates.append((name, data.count, record.createdMilliseconds, record.id))
        }
        candidates.sort { ($0.createdMs, $0.id.uuidString) < ($1.createdMs, $1.id.uuidString) }

        var removed = 0
        var removedNames = Set<String>()
        for entry in candidates where entry.createdMs < cutoffMs {
            guard totalFiles > policy.maxFiles || totalBytes > policy.maxBytes else { break }
            try directory.remove(entry.name)
            removedNames.insert(entry.name)
            totalFiles -= 1
            totalBytes -= entry.byteCount
            removed += 1
        }
        // Only if approaching the hard capacity ceiling, prune oldest non-protected artifacts regardless of age.
        let emergencyFiles = Self.maximumFiles - 64
        let emergencyBytes = Self.maximumBytes - (2 * Self.maximumFileBytes)
        if totalFiles >= emergencyFiles || totalBytes >= emergencyBytes {
            let targetFiles = max(policy.maxFiles, Self.maximumFiles / 2)
            let targetBytes = max(policy.maxBytes, Self.maximumBytes / 2)
            for entry in candidates where !removedNames.contains(entry.name) {
                guard totalFiles > targetFiles || totalBytes > targetBytes else { break }
                try directory.remove(entry.name)
                totalFiles -= 1
                totalBytes -= entry.byteCount
                removed += 1
            }
        }
        return removed
    }
    func save(_ value: NativeSavedObservation) throws -> String {
        guard !closed else { throw NativeObservationFailure(.io, "observation archive closed") }
        try value.validate()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        let data = try encoder.encode(value)
        guard data.count <= Self.maximumFileBytes else { throw NativeObservationFailure(.resourceLimit, "observation archive record") }
        let name = "artifact-v1-" + value.id.uuidString + ".json"
        let meta = try metadataInventory()
        if meta.names.contains(name) {
            let prior = try directory.read(name, maximum: Self.maximumFileBytes)
            guard prior == data else { throw NativeObservationFailure(.externalConflict, "observation artifact identity collision") }
            return NativeWire.digest(data)
        }
        guard meta.count < Self.maximumFiles, meta.bytes + data.count <= Self.maximumBytes else {
            throw NativeObservationFailure(.resourceLimit, "observation archive capacity full; old records retained")
        }
        try directory.writeNew(name, bytes: data)
        return NativeWire.digest(data)
    }
    func read(id:UUID)throws->(NativeSavedObservation,String)? {
        let name="artifact-v1-"+id.uuidString+".json"
        guard try directory.exists(name) else{return nil}
        let raw=try directory.read(name,maximum:Self.maximumFileBytes),value=try JSONDecoder().decode(NativeSavedObservation.self,from:raw)
        try value.validate();guard value.id==id else{throw NativeObservationFailure(.ownershipMismatch,"observation single read identity")}
        return(value,NativeWire.digest(raw))
    }
    func queryWithDigests(maximum: Int = 4096) throws -> [(record: NativeSavedObservation, sha256: String)] {
        guard (1...4096).contains(maximum) else { throw NativeObservationFailure(.resourceLimit, "observation archive query") }
        let files = try inventory(), decoder = JSONDecoder()
        var values: [(record: NativeSavedObservation, sha256: String)] = []
        values.reserveCapacity(files.count)
        for (name, data) in files {
            let value = try decoder.decode(NativeSavedObservation.self, from: data)
            try value.validate()
            guard value.schemaVersion == 1, name == "artifact-v1-" + value.id.uuidString + ".json" else { throw NativeObservationFailure(.ownershipMismatch, "observation artifact readback identity") }
            values.append((value, NativeWire.digest(data)))
        }
        values.sort { ($0.record.createdMilliseconds, $0.record.id.uuidString) < ($1.record.createdMilliseconds, $1.record.id.uuidString) }
        return Array(values.prefix(maximum))
    }
    func query(maximum: Int = 256) throws -> NativeObservationArchiveQuery {
        guard (1...4096).contains(maximum) else { throw NativeObservationFailure(.resourceLimit, "observation archive query") }
        let files = try inventory(), decoder = JSONDecoder()
        var values: [NativeSavedObservation] = []
        for (name, data) in files {
            let value = try decoder.decode(NativeSavedObservation.self, from: data)
            try value.validate()
            guard value.schemaVersion == 1, name == "artifact-v1-" + value.id.uuidString + ".json" else { throw NativeObservationFailure(.ownershipMismatch, "observation artifact readback identity") }
            values.append(value)
        }
        values.sort { ($0.createdMilliseconds, $0.id.uuidString) < ($1.createdMilliseconds, $1.id.uuidString) }
        return .init(records: Array(values.prefix(maximum)), totalRecords: values.count,
            resultTruncated: values.count > maximum, retainedBytes: files.reduce(0, { $0 + $1.1.count }))
    }
}
