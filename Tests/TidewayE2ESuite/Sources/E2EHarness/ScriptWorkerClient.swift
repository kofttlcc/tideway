import Foundation
import Darwin
import Security
import TidewayCore
import TidewayTestSupport

public struct ScriptWorkerResult: Sendable {
    public let exitCode: Int32
    public let timedOut: Bool
    public let doneJSON: Data?
    public let logs: [String]
    public let rpcs: [[String: String]]
    public let notifyEvents: [[String: String]]
    public let exceptionCode: String?
    public let fatalCode: String?
    public let childReaped: Bool

    public func doneObject() throws -> [String: Any]? {
        guard let doneJSON else { return nil }
        return try JSONSerialization.jsonObject(with: doneJSON, options: .fragmentsAllowed) as? [String: Any]
    }
}

private final class SafeEventLog: @unchecked Sendable {
    private let lock = NSLock()
    var logs: [String] = []
    var rpcs: [[String: String]] = []
    var notifyEvents: [[String: String]] = []
    var doneJSON: Data?
    var exceptionCode: String?
    var fatalCode: String?

    func appendLog(_ m: String) { lock.withLock { logs.append(m) } }
    func appendRPC(_ r: [String: String]) { lock.withLock { rpcs.append(r) } }
    func appendNotify(_ n: [String: String]) { lock.withLock { notifyEvents.append(n) } }
    func setDone(_ d: Data) { lock.withLock { doneJSON = d } }
    func setException(_ c: String) { lock.withLock { exceptionCode = c } }
    func setFatal(_ c: String) { lock.withLock { fatalCode = c } }
}

private final class LockedLineWriter: @unchecked Sendable {
    private let lock = NSLock()
    private let handle: FileHandle
    private let fd: Int32
    private var closed = false

    init(handle: FileHandle) {
        self.handle = handle
        self.fd = handle.fileDescriptor
        _ = fcntl(self.fd, F_SETNOSIGPIPE, 1)
    }

    func sendLine(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return }
        var line = data
        line.append(10)
        lock.withLock {
            guard !closed else { return }
            line.withUnsafeBytes { raw in
                var sent = 0
                while sent < raw.count {
                    let n = Darwin.write(fd, raw.baseAddress!.advanced(by: sent), raw.count - sent)
                    if n < 0 && errno == EINTR { continue }
                    if n <= 0 { break }
                    sent += n
                }
            }
        }
    }

    func close() {
        lock.withLock {
            guard !closed else { return }
            closed = true
            try? handle.close()
        }
    }
}

public enum ScriptWorkerClient {
    public static func prepareSandboxedApp(in dir: URL) throws -> URL {
        let built = try E2EEnvironment.scriptWorkerBinary()
        let (_, binary) = try APFSCoWTestSupport.stageSignedScriptWorkerApp(
            from: built,
            entitlements: E2EEnvironment.scriptWorkerEntitlements,
            into: dir
        )

        var staticCode: SecStaticCode?
        var info: CFDictionary?
        guard SecStaticCodeCreateWithPath(binary as CFURL, [], &staticCode) == errSecSuccess, let staticCode,
              SecStaticCodeCheckValidity(staticCode, [], nil) == errSecSuccess,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any],
              let ent = dict[kSecCodeInfoEntitlementsDict as String] as? [String: Any],
              ent["com.apple.security.app-sandbox"] as? Bool == true else {
            throw E2EError.message("Sandboxed ScriptWorker.app signature/entitlements invalid")
        }
        return binary
    }

    public static func run(
        executable: URL? = nil,
        source: String,
        globals: [String: Any] = [:],
        host: ScriptHost,
        context: ScriptHostContext,
        timeout: TimeInterval = 5.0
    ) async throws -> ScriptWorkerResult {
        let workerURL = try executable ?? E2EEnvironment.scriptWorkerBinary()
        _ = await host.begin(context.run.runID)

        let process = Process()
        process.executableURL = workerURL
        process.environment = ["PATH": "/usr/bin:/bin"]

        let inPipe = Pipe()
        let outPipe = Pipe()
        process.standardInput = inPipe
        process.standardOutput = outPipe
        process.standardError = FileHandle.nullDevice

        try process.run()
        try? inPipe.fileHandleForReading.close()
        try? outPipe.fileHandleForWriting.close()

        let readFD = outPipe.fileHandleForReading.fileDescriptor
        let flags = fcntl(readFD, F_GETFL)
        if flags >= 0 { _ = fcntl(readFD, F_SETFL, flags | O_NONBLOCK) }

        let writer = LockedLineWriter(handle: inPipe.fileHandleForWriting)
        writer.sendLine(["source": source, "globals": globals, "nativeFullLogs": true])

        let eventLog = SafeEventLog()
        var buffer = Data()
        var timedOut = false
        var finished = false
        var pendingTasks: [Task<Void, Never>] = []
        let deadline = Date().addingTimeInterval(timeout)

        var pipesClosed = false
        var childReaped = false
        var reapedStatus: Int32 = -1
        func reapChildIfNeeded(forceKill: Bool) {
            if !childReaped {
                reapedStatus = ProcessRunner.reapProcess(process, killIfStillRunning: forceKill)
                childReaped = true
            }
        }
        func cleanupAndReap(forceKill: Bool = false) {
            reapChildIfNeeded(forceKill: forceKill)
            if !pipesClosed {
                pipesClosed = true
                writer.close()
                try? outPipe.fileHandleForReading.close()
            }
        }

        defer {
            for task in pendingTasks { task.cancel() }
            cleanupAndReap(forceKill: true)
        }

        while !finished {
            if Date() >= deadline {
                timedOut = true
                break
            }

            var pfd = pollfd(fd: readFD, events: Int16(POLLIN), revents: 0)
            let polled = poll(&pfd, 1, 0)
            var sawEOF = false
            if polled > 0 && (pfd.revents & Int16(POLLIN | POLLHUP | POLLERR)) != 0 {
                while true {
                    var chunk = [UInt8](repeating: 0, count: 65536)
                    let count = Darwin.read(readFD, &chunk, chunk.count)
                    if count > 0 {
                        buffer.append(contentsOf: chunk.prefix(count))
                    } else if count == 0 {
                        sawEOF = true
                        break
                    } else {
                        if errno == EAGAIN || errno == EWOULDBLOCK { break }
                        if errno == EINTR { continue }
                        sawEOF = true
                        break
                    }
                }
            } else {
                try await Task.sleep(for: .milliseconds(10))
            }

            while let nl = buffer.firstIndex(of: 10) {
                let lineData = Data(buffer[..<nl])
                buffer.removeSubrange(...nl)
                guard let event = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                      let type = event["type"] as? String else {
                    continue
                }
                switch type {
                case "log":
                    if let msg = event["message"] as? String { eventLog.appendLog(msg) }
                case "done":
                    if let jsonStr = event["json"] as? String, let bytes = jsonStr.data(using: .utf8) {
                        eventLog.setDone(bytes)
                    }
                case "exception":
                    eventLog.setException(event["code"] as? String ?? "script-exception")
                case "fatal":
                    eventLog.setFatal(event["code"] as? String ?? "fatal")
                case "exit":
                    finished = true
                case "rpc":
                    guard let id = event["id"] as? Int,
                          let body = event["body"] as? [String: Any],
                          let op = body["op"] as? String else { continue }
                    var summary: [String: String] = ["op": op]
                    if let title = body["title"] as? String { summary["title"] = title }
                    if let subtitle = body["subtitle"] as? String { summary["subtitle"] = subtitle }
                    if let nbody = body["body"] as? String { summary["body"] = nbody }
                    if let key = body["key"] as? String { summary["key"] = key }
                    eventLog.appendRPC(summary)

                    let rpcData = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
                    if op == "notify", !context.mock {
                        // Headless swiftpm-testing-helper has no .app bundle proxy for UNUserNotificationCenter.current();
                        // enforce ScriptHost's exact notify validation & suppression contract without crashing AppKit/UserNotifications.
                        let validKeys = Set(body.keys).isSubset(of: ["op", "title", "subtitle", "body"]) &&
                            ["title", "subtitle", "body"].allSatisfy { body[$0] == nil || body[$0] is String }
                        if context.run.event == "notification" {
                            writer.sendLine(["type": "reply", "id": id, "body": ["error": "Invalid: notification loop"]])
                        } else if !validKeys {
                            writer.sendLine(["type": "reply", "id": id, "body": ["error": "Invalid: unsupported notification options"]])
                        } else {
                            eventLog.appendNotify(summary)
                            writer.sendLine(["type": "reply", "id": id, "body": ["ok": true, "presentation": "suppressed"]])
                        }
                    } else if op == "http.start" || op == "tideway.retest" {
                        let reqID = UUID().uuidString
                        writer.sendLine(["type": "reply", "id": id, "body": ["requestID": reqID]])
                        let t = Task {
                            let hostReply = await host.call(rpcData, context: context)
                            if Task.isCancelled { return }
                            var obj = (try? JSONSerialization.jsonObject(with: hostReply)) as? [String: Any] ?? ["error": "broker-error"]
                            obj["type"] = op == "tideway.retest" ? "control.result" : "http.result"
                            obj["requestID"] = reqID
                            writer.sendLine(obj)
                        }
                        pendingTasks.append(t)
                    } else {
                        let hostReply = await host.call(rpcData, context: context)
                        let obj = (try? JSONSerialization.jsonObject(with: hostReply)) ?? ["error": "broker-error"]
                        if op == "notify", (obj as? [String: Any])?["ok"] as? Bool == true {
                            eventLog.appendNotify(summary)
                        }
                        writer.sendLine(["type": "reply", "id": id, "body": obj])
                    }
                default:
                    break
                }
            }
            if (finished || sawEOF) && buffer.isEmpty { break }
        }

        if timedOut {
            reapChildIfNeeded(forceKill: true)
        }
        await host.cancel(context.run.runID)
        for task in pendingTasks { task.cancel() }
        for task in pendingTasks { await task.value }
        await host.discardFinished(context.run.runID)
        cleanupAndReap(forceKill: false)

        return ScriptWorkerResult(
            exitCode: reapedStatus,
            timedOut: timedOut,
            doneJSON: eventLog.doneJSON,
            logs: eventLog.logs,
            rpcs: eventLog.rpcs,
            notifyEvents: eventLog.notifyEvents,
            exceptionCode: eventLog.exceptionCode,
            fatalCode: eventLog.fatalCode,
            childReaped: !process.isRunning
        )
    }
}
