import Foundation
import Darwin
import Security

public struct ScriptExecution: Codable, Sendable, Identifiable {
    public var id: UUID { identity.runID }
    public let identity: ScriptRunIdentity
    public var name: String
    public var status: String
    public var startedAt: Date
    public var elapsedMS: Double = 0
    public var peakSampledRSS: UInt64 = 0
    public var childReaped = false
    public var externalOutcome = "none"
    public var value: Data?
    public var logs: [String] = []
}

public final class ScriptCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false

    public init() {}
    public func cancel() { lock.withLock { stopped = true } }
    public var cancelled: Bool { lock.withLock { stopped } }

    // Serialize the last admission check with cancel, so an old run cannot
    // launch after cancellation has returned.
    func launchIfActive(_ launch: () throws -> Void) rethrows -> Bool {
        try lock.withLock {
            guard !stopped else { return false }
            try launch()
            return true
        }
    }
}

package struct NativeScriptWorkerFDReceipt: Codable, Sendable {
    package let label: String, fd: Int32, closed: Bool
    package var closeReturned: Bool?, beforeCloseFDAbsent: Bool?, afterCloseFDAbsent: Bool?
    package var errorDomain: String?, errorCode: Int?, errorMessage: String?
}

package struct NativeScriptWorkerOwnership: Codable, Sendable {
    package let run: ScriptRunIdentity
    package var pid: Int32?, startedAt: UInt64?, bootID: String?, executionVersion: UInt32?
    package var executableSHA256: String?, cdhash: String?
    package var processLaunchThreadID: UInt64?, processWaitThreadID: UInt64?
    package var ownWait = false, readerReturned = false, callbacksJoined = false, didNotLaunch = false
    package var exitStatus: Int32?, failure: String?
    package var descriptors: [NativeScriptWorkerFDReceipt] = []
    package var joined: Bool {
        (didNotLaunch || ownWait) && readerReturned && callbacksJoined && descriptors.allSatisfy(\.closed)
    }
}

package struct NativeOwnedScriptResult: Sendable {
    package let execution: ScriptExecution, ownership: NativeScriptWorkerOwnership
}

private final class ScriptWorkerOwnershipBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: NativeScriptWorkerOwnership

    init(run: ScriptRunIdentity) { value = .init(run: run) }

    func launched(pid: Int32, threadID: UInt64?) {
        lock.withLock { value.pid = pid; value.didNotLaunch = false; value.processLaunchThreadID = threadID }
    }

    func observed(_ proof: ProcessExecutionObservation) {
        lock.withLock {
            value.pid = proof.identity.pid
            value.startedAt = proof.identity.startedAt
            value.bootID = proof.identity.bootID
            value.executionVersion = proof.executionVersion
            value.executableSHA256 = proof.identity.executableDigest
            value.cdhash = proof.cdhash
        }
    }

    func waited(pid: Int32, status: Int32, threadID: UInt64?) {
        lock.withLock {
            if value.pid == nil { value.pid = pid }
            value.ownWait = value.pid == pid
            value.exitStatus = status
            value.processWaitThreadID = threadID
        }
    }

    func notLaunched() {
        lock.withLock { value.didNotLaunch = true; value.readerReturned = true; value.callbacksJoined = true }
    }

    func readerReturned() { lock.withLock { value.readerReturned = true } }
    func callbacksReturned() { lock.withLock { value.callbacksJoined = true } }
    func closed(_ receipt: NativeScriptWorkerFDReceipt) { lock.withLock { value.descriptors.append(receipt) } }
    func failed(_ reason: String) { lock.withLock { value.failure = String(reason.prefix(1024)) } }
    func receipt() -> NativeScriptWorkerOwnership { lock.withLock { value } }
}

private final class ScriptCallbacks: @unchecked Sendable {
    private let lock = NSLock()
    private var tasks: [Task<Void, Never>] = []

    func append(_ task: Task<Void, Never>) { lock.withLock { tasks.append(task) } }

    func closeAndJoin() async {
        let own = lock.withLock { tasks }
        for task in own { await task.value }
        lock.withLock { tasks = [] }
    }
}

private final class ScriptReplyQueue: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Data] = []
    private var size = 0
    private var exceeded = false

    func append(_ value: Data) {
        lock.withLock {
            if size + value.count > 40 * 1024 * 1024 { exceeded = true; return }
            values.append(value)
            size += value.count
        }
    }

    func drain() -> [Data] {
        lock.withLock {
            let result = values
            values = []
            size = 0
            return result
        }
    }

    var overflow: Bool { lock.withLock { exceeded } }
}

/// Unified sandboxed script worker supervisor owning the child Process, all pipe FDs,
/// runtime identity observation, and RPC callback lifetime.
package final class ScriptSupervisor: Sendable {
    private static let slots = DispatchSemaphore(value: 2)
    private static func acquireSlot() -> Bool { slots.wait(timeout: .now()) == .success }
    private static func currentThreadID() -> UInt64? {
        var id: UInt64 = 0
        return pthread_threadid_np(nil, &id) == 0 && id > 0 ? id : nil
    }

    private let executable: URL
    private let expectedSHA256, expectedCDHash, expectedRequirement: String
    private let fdClose: NativeScriptFDCloser.Operation?

    package init(
        executable: URL,
        sha256: String,
        cdhash: String,
        requirement: String,
        fdClose: NativeScriptFDCloser.Operation? = nil
    ) throws {
        guard geteuid() != 0 else { throw TidewayError.invalid("root worker forbidden") }
        var code: SecStaticCode?, info: CFDictionary?
        guard SecStaticCodeCreateWithPath(executable as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, [], nil) == errSecSuccess,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dictionary = info as? [String: Any],
              let entitlements = dictionary[kSecCodeInfoEntitlementsDict as String] as? [String: Any],
              entitlements["com.apple.security.app-sandbox"] as? Bool == true,
              entitlements["com.apple.security.network.client"] as? Bool != true else {
            throw TidewayError.invalid("ScriptWorker requires signed App Sandbox without direct network entitlement")
        }
        self.executable = executable
        expectedSHA256 = sha256
        expectedCDHash = cdhash
        expectedRequirement = requirement
        self.fdClose = fdClose
    }

    package func run(
        source: String,
        globals: Data,
        name: String,
        timeout: Double,
        context: ScriptHostContext,
        host: ScriptHost,
        cancellation: ScriptCancellation = ScriptCancellation(),
        externalCancel: @escaping @Sendable () async -> Void = {},
        observed: @escaping @Sendable (NativeScriptWorkerOwnership) async -> Void = { _ in }
    ) async -> NativeOwnedScriptResult {
        let ownership = ScriptWorkerOwnershipBox(run: context.run), callbacks = ScriptCallbacks()
        guard !cancellation.cancelled, await host.begin(context.run.runID) else {
            ownership.notLaunched()
            return .init(execution: ScriptExecution(identity: context.run, name: name, status: "cancelled", startedAt: Date()), ownership: ownership.receipt())
        }
        let result = await Task.detached { [executable, expectedSHA256, expectedCDHash, expectedRequirement, fdClose] in
            var result = ScriptExecution(identity: context.run, name: name, status: "running", startedAt: Date())
            guard Self.acquireSlot() else {
                ownership.notLaunched()
                result.status = "concurrency-limit"
                return result
            }
            defer { Self.slots.signal() }
            guard timeout > 0, timeout <= 300, timeout.isFinite, source.utf8.count <= 4 * 1024 * 1024 else {
                ownership.notLaunched()
                result.status = "invalid-run"
                return result
            }
            let process = Process(), input = Pipe(), output = Pipe(), errors = Pipe(), queue = ScriptReplyQueue()
            process.executableURL = executable
            process.environment = ["PATH": "/usr/bin:/bin"]
            // Passing FileHandle keeps each parent-owned end with this executor;
            // Foundation Process does not close Pipe child ends after run().
            process.standardInput = input.fileHandleForReading
            process.standardOutput = output.fileHandleForWriting
            process.standardError = errors.fileHandleForWriting
            let start = DispatchTime.now().uptimeNanoseconds
            var lastMemory = start
            var outgoing = Data(), buffer = Data(), emitted = 0
            var pendingHTTP = Set<String>(), pendingControls = Set<String>()
            var stdoutEOF = false, stderrEOF = false
            let handles: [(String, FileHandle)] = [
                ("stdin-child", input.fileHandleForReading), ("stdin-parent", input.fileHandleForWriting),
                ("stdout-parent", output.fileHandleForReading), ("stdout-child", output.fileHandleForWriting),
                ("stderr-parent", errors.fileHandleForReading), ("stderr-child", errors.fileHandleForWriting)
            ]
            let descriptors = handles.map { ($0.0, $0.1, $0.1.fileDescriptor) }
            var closedLabels = Set<String>()
            defer {
                if process.isRunning {
                    process.terminate()
                    let deadline = DispatchTime.now().uptimeNanoseconds + 200_000_000
                    while process.isRunning && DispatchTime.now().uptimeNanoseconds < deadline { _ = poll(nil, 0, 5) }
                    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                }
                if process.processIdentifier > 0 {
                    let threadID = Self.currentThreadID()
                    process.waitUntilExit()
                    result.childReaped = true
                    ownership.waited(pid: process.processIdentifier, status: process.terminationStatus, threadID: threadID)
                } else {
                    ownership.notLaunched()
                }
                ownership.readerReturned()
                for (label, handle, fd) in descriptors where !closedLabels.contains(label) {
                    ownership.closed(NativeScriptFDCloser.close(handle, label: label, fd: fd, operation: fdClose))
                    closedLabels.insert(label)
                }
            }
            func enqueue(_ object: [String: Any]) throws {
                outgoing += try JSONSerialization.data(withJSONObject: object, options: .sortedKeys) + Data([10])
                if outgoing.count > 40 * 1024 * 1024 { throw TidewayError.invalid("IPC output limit") }
            }
            do {
                let globalObject = try JSONSerialization.jsonObject(with: globals) as? [String: Any] ?? [:]
                guard try cancellation.launchIfActive({ try process.run() }) else { result.status = "cancelled"; return result }
                ownership.launched(pid: process.processIdentifier, threadID: Self.currentThreadID())
                for (label, handle, fd) in descriptors where label.hasSuffix("-child") {
                    ownership.closed(NativeScriptFDCloser.close(handle, label: label, fd: fd, operation: fdClose))
                    closedLabels.insert(label)
                }
                let observation = try ProcessExecutionObservation.observe(
                    pid: process.processIdentifier,
                    expectedUID: geteuid(),
                    expectedExecutable: executable,
                    expectedSHA256: expectedSHA256,
                    expectedCDHash: expectedCDHash,
                    expectedRequirement: expectedRequirement
                )
                ownership.observed(observation)
                try observation.revalidate()
                let originalObservation = ownership.receipt()
                callbacks.append(Task { await observed(originalObservation) })
                guard !cancellation.cancelled else { result.status = "cancelled"; return result }
                try observation.revalidate()
                for fd in [input.fileHandleForWriting.fileDescriptor, output.fileHandleForReading.fileDescriptor, errors.fileHandleForReading.fileDescriptor] {
                    let flags = fcntl(fd, F_GETFL)
                    guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else {
                        throw TidewayError.unavailable("nonblocking pipe")
                    }
                }
                guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else {
                    throw TidewayError.unavailable("pipe signal protection")
                }
                try enqueue(["source": source, "globals": globalObject, "nativeFullLogs": true])
                while result.status == "running" || (result.status == "success" && (process.isRunning || !stdoutEOF || !stderrEOF)) {
                    let now = DispatchTime.now().uptimeNanoseconds
                    if cancellation.cancelled { result.status = "cancelled"; break }
                    if Double(now - start) / 1_000_000_000 >= timeout { result.status = "timeout"; break }
                    if now - lastMemory >= 100_000_000 {
                        var task = proc_taskinfo()
                        let size = Int32(MemoryLayout<proc_taskinfo>.size)
                        let received = proc_pidinfo(process.processIdentifier, PROC_PIDTASKINFO, 0, &task, size)
                        if received == size {
                            result.peakSampledRSS = max(result.peakSampledRSS, task.pti_resident_size)
                            if task.pti_resident_size > 256 * 1024 * 1024 { result.status = "memory-limit"; break }
                        }
                        lastMemory = now
                    }
                    let pending = result.status == "running" ? queue.drain() : []
                    if queue.overflow { throw TidewayError.invalid("IPC pending limit") }
                    for bytes in pending {
                        guard let object = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] else { continue }
                        if let requestID = object["requestID"] as? String {
                            pendingHTTP.remove(requestID)
                            pendingControls.remove(requestID)
                        }
                        if object["type"] as? String == "control.result", let error = object["error"] as? String {
                            result.logs.append("策略重測：" + String(error.prefix(300)))
                        }
                        if let outcome = object["externalOutcome"] as? String, ["confirmed", "unknown"].contains(outcome),
                           result.externalOutcome != "unknown" {
                            result.externalOutcome = outcome
                        }
                        try enqueue(object)
                    }
                    var pollFDs = [
                        pollfd(fd: stdoutEOF ? -1 : output.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0),
                        pollfd(fd: stderrEOF ? -1 : errors.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0),
                        pollfd(fd: result.status == "success" ? -1 : input.fileHandleForWriting.fileDescriptor, events: outgoing.isEmpty ? 0 : Int16(POLLOUT), revents: 0)
                    ]
                    _ = poll(&pollFDs, 3, 10)
                    if pollFDs[2].revents & Int16(POLLOUT) != 0, !outgoing.isEmpty {
                        let written = outgoing.withUnsafeBytes { Darwin.write(pollFDs[2].fd, $0.baseAddress, min($0.count, 65536)) }
                        if written > 0 {
                            outgoing = Data(outgoing.dropFirst(written))
                        } else if errno != EAGAIN && errno != EINTR {
                            throw TidewayError.unavailable("worker input")
                        }
                    }
                    for index in 0...1 where pollFDs[index].revents & Int16(POLLIN | POLLHUP) != 0 {
                        var chunk = [UInt8](repeating: 0, count: 65536)
                        let count = Darwin.read(pollFDs[index].fd, &chunk, chunk.count)
                        if count == 0 {
                            if index == 0 { stdoutEOF = true } else { stderrEOF = true }
                            continue
                        }
                        if count < 0 { continue }
                        emitted += count
                        if emitted > 2 * 1024 * 1024 { result.status = "output-limit"; break }
                        if index == 0 { buffer.append(contentsOf: chunk.prefix(count)) }
                    }
                    while let newline = buffer.firstIndex(of: 10), result.status == "running" {
                        let line = Data(buffer[..<newline])
                        buffer = Data(buffer[buffer.index(after: newline)...])
                        guard let event = try JSONSerialization.jsonObject(with: line) as? [String: Any],
                              let type = event["type"] as? String else {
                            throw TidewayError.invalid("worker output")
                        }
                        switch type {
                        case "done":
                            guard let value = event["json"] as? String, let bytes = value.data(using: .utf8) else {
                                throw TidewayError.invalid("done value")
                            }
                            _ = try JSONSerialization.jsonObject(with: bytes, options: .fragmentsAllowed)
                            result.value = bytes
                            result.status = "success"
                        case "log":
                            struct LogMessage: Decodable { let message: String }
                            result.logs.append((try? JSONDecoder().decode(LogMessage.self, from: line).message) ?? "")
                        case "exception", "fatal":
                            result.status = "exception"
                        case "rpc":
                            guard let id = event["id"] as? Int, let body = event["body"] as? [String: Any] else {
                                throw TidewayError.invalid("RPC envelope")
                            }
                            let rpc = try JSONSerialization.data(withJSONObject: body, options: .sortedKeys)
                            if ["http.start", "tideway.retest"].contains(body["op"] as? String ?? "") {
                                let control = body["op"] as? String == "tideway.retest"
                                guard pendingHTTP.count + pendingControls.count < 8 else {
                                    try enqueue(["type": "reply", "id": id, "body": ["error": "pending-request-limit"]])
                                    continue
                                }
                                let requestID = UUID().uuidString
                                if control { pendingControls.insert(requestID) } else { pendingHTTP.insert(requestID) }
                                try enqueue(["type": "reply", "id": id, "body": ["requestID": requestID]])
                                callbacks.append(Task {
                                    let reply = await host.call(rpc, context: context)
                                    var result = (try? JSONSerialization.jsonObject(with: reply)) as? [String: Any] ?? ["error": "broker-error"]
                                    result["type"] = control ? "control.result" : "http.result"
                                    result["requestID"] = requestID
                                    queue.append((try? JSONSerialization.data(withJSONObject: result)) ?? Data())
                                })
                            } else {
                                callbacks.append(Task {
                                    let reply = await host.call(rpc, context: context)
                                    let object = (try? JSONSerialization.jsonObject(with: reply)) ?? ["error": "broker-error"]
                                    queue.append((try? JSONSerialization.data(withJSONObject: ["type": "reply", "id": id, "body": object])) ?? Data())
                                })
                            }
                        default:
                            break
                        }
                    }
                    if !process.isRunning && result.status == "running" && buffer.isEmpty { result.status = "worker-exited" }
                }
            } catch {
                result.status = "broker-interrupted"
                ownership.failed(String(describing: error))
            }
            if !pendingHTTP.isEmpty { result.externalOutcome = "unknown" }
            result.elapsedMS = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            if process.processIdentifier > 0 {
                process.waitUntilExit()
                result.childReaped = true
                if result.status == "success", process.terminationStatus != 0 { result.status = "worker-exited" }
            }
            return result
        }.value
        await externalCancel()
        await host.cancel(context.run.runID)
        await callbacks.closeAndJoin()
        ownership.callbacksReturned()
        await host.discardFinished(context.run.runID)
        return .init(execution: result, ownership: ownership.receipt())
    }

    public func execute(
        source: String,
        globals: Data,
        name: String,
        timeout: Double,
        context: ScriptHostContext,
        host: ScriptHost,
        cancellation: ScriptCancellation = ScriptCancellation()
    ) async -> ScriptExecution {
        await run(
            source: source,
            globals: globals,
            name: name,
            timeout: timeout,
            context: context,
            host: host,
            cancellation: cancellation
        ).execution
    }
}
