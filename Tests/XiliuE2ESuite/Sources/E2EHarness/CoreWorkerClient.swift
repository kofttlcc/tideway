import Foundation
import Darwin

public struct CoreWorkerResponse: Sendable {
    public let version: Int
    public let sequence: UInt64
    public let requestID: String
    public let ok: Bool
    public let error: String?
    public let errorDetail: String?
    public let result: String?
    public let coreVersion: String
    public let parentTrustMode: String?
    public let workerPID: Int
    public let hasParentProof: Bool
    public let principalUID: UInt32?
    public let ownerPrincipalAuthorized: Bool
    public let ownerPrincipalError: String?
}

public final class CoreWorkerClient: @unchecked Sendable {
    private var parentFD: Int32
    private var extraParentFD: Int32?
    private let pid: pid_t
    private var sequence: UInt64 = 0
    private var closed = false
    private var didShutdown = false

    public var workerPID: Int32 { pid }

    private init(parentFD: Int32, extraParentFD: Int32?, pid: pid_t) {
        self.parentFD = parentFD
        self.extraParentFD = extraParentFD
        self.pid = pid
    }

    public static func version() throws -> ProcessResult {
        try ProcessRunner.run(
            executable: E2EEnvironment.nativeCoreWorkerBinary.path,
            arguments: ["--version"],
            timeout: 5.0
        )
    }

    public static func check(configData: Data, in dir: URL) throws -> ProcessResult {
        let cfgURL = dir.appendingPathComponent("worker-check-\(UUID().uuidString).json")
        try configData.write(to: cfgURL)
        return try ProcessRunner.run(
            executable: E2EEnvironment.nativeCoreWorkerBinary.path,
            arguments: ["--mode", "check", "--config", cfgURL.path, "--working-dir", dir.path],
            cwd: dir,
            timeout: 10.0
        )
    }

    public static func spawnWorker(workingDir: URL, attachOriginAgentFD4: Bool = false) throws -> CoreWorkerClient {
        var fds: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0 else {
            throw E2EError.message("socketpair FD 3 failed: errno=\(errno)")
        }
        // Relocate child socket FDs >= 10 so adddup2(..., 3/4) + addclose never collide with FD 3 or 4.
        let parentSock = fcntl(fds[0], F_DUPFD_CLOEXEC, 10)
        let childSock = fcntl(fds[1], F_DUPFD_CLOEXEC, 10)
        Darwin.close(fds[0])
        Darwin.close(fds[1])
        guard parentSock >= 0, childSock >= 0 else {
            if parentSock >= 0 { Darwin.close(parentSock) }
            if childSock >= 0 { Darwin.close(childSock) }
            throw E2EError.message("F_DUPFD_CLOEXEC failed for channel socketpair")
        }
        var nosig: Int32 = 1
        setsockopt(parentSock, SOL_SOCKET, SO_NOSIGPIPE, &nosig, socklen_t(MemoryLayout<Int32>.size))

        var extraParent: Int32?
        var extraChild: Int32?
        if attachOriginAgentFD4 {
            var extraFDs: [Int32] = [-1, -1]
            guard socketpair(AF_UNIX, SOCK_STREAM, 0, &extraFDs) == 0 else {
                Darwin.close(parentSock)
                Darwin.close(childSock)
                throw E2EError.message("socketpair FD 4 failed: errno=\(errno)")
            }
            let ep = fcntl(extraFDs[0], F_DUPFD_CLOEXEC, 10)
            let ec = fcntl(extraFDs[1], F_DUPFD_CLOEXEC, 10)
            Darwin.close(extraFDs[0])
            Darwin.close(extraFDs[1])
            guard ep >= 0, ec >= 0 else {
                if ep >= 0 { Darwin.close(ep) }
                if ec >= 0 { Darwin.close(ec) }
                Darwin.close(parentSock)
                Darwin.close(childSock)
                throw E2EError.message("F_DUPFD_CLOEXEC failed for extra FD 4 socketpair")
            }
            extraParent = ep
            extraChild = ec
        }

        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else {
            Darwin.close(parentSock); Darwin.close(childSock)
            if let extraParent { Darwin.close(extraParent) }
            if let extraChild { Darwin.close(extraChild) }
            throw E2EError.message("posix_spawn_file_actions_init failed")
        }
        defer { posix_spawn_file_actions_destroy(&actions) }

        posix_spawn_file_actions_adddup2(&actions, childSock, 3)
        posix_spawn_file_actions_addclose(&actions, parentSock)
        posix_spawn_file_actions_addclose(&actions, childSock)
        if let extraParent, let extraChild {
            posix_spawn_file_actions_adddup2(&actions, extraChild, 4)
            posix_spawn_file_actions_addclose(&actions, extraParent)
            posix_spawn_file_actions_addclose(&actions, extraChild)
        }
        posix_spawn_file_actions_addchdir_np(&actions, workingDir.path)

        let workerPath = E2EEnvironment.nativeCoreWorkerBinary.path
        let args = [workerPath, "--mode", "worker", "--channel-fd", "3"]
        var cArgs: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) } + [nil]
        defer { for ptr in cArgs { if let ptr { free(ptr) } } }

        let envPairs = ["PATH=/usr/bin:/bin", "HOME=\(workingDir.path)"]
        var cEnv: [UnsafeMutablePointer<CChar>?] = envPairs.map { strdup($0) } + [nil]
        defer { for ptr in cEnv { if let ptr { free(ptr) } } }

        var childPID: pid_t = 0
        let spawnRc = posix_spawn(&childPID, workerPath, &actions, nil, &cArgs, &cEnv)
        Darwin.close(childSock)
        if let extraChild { Darwin.close(extraChild) }

        guard spawnRc == 0, childPID > 0 else {
            Darwin.close(parentSock)
            if let extraParent { Darwin.close(extraParent) }
            throw E2EError.message("posix_spawn NativeCoreWorker failed: \(spawnRc)")
        }

        return CoreWorkerClient(
            parentFD: parentSock,
            extraParentFD: extraParent,
            pid: childPID
        )
    }

    public func call(
        method: String,
        configuration: Data? = nil,
        workingDir: String? = nil,
        hasTunFD: Bool = false,
        group: String? = nil,
        member: String? = nil,
        timeout: TimeInterval = 10.0
    ) throws -> CoreWorkerResponse {
        sequence += 1
        let reqID = UUID().uuidString
        var payload: [String: Any] = [
            "version": 1,
            "sequence": sequence,
            "requestID": reqID,
            "method": method
        ]
        if let configuration {
            payload["configuration"] = configuration.base64EncodedString()
        }
        if let workingDir {
            payload["workingDir"] = workingDir
        }
        if hasTunFD {
            payload["hasTunFD"] = true
        }
        if let group { payload["group"] = group }
        if let member { payload["member"] = member }

        let body = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        var frame = Data()
        var lenBE = UInt32(body.count).bigEndian
        withUnsafeBytes(of: &lenBE) { frame.append(contentsOf: $0) }
        frame.append(body)

        try frame.withUnsafeBytes { raw in
            var sent = 0
            while sent < raw.count {
                let n = Darwin.write(parentFD, raw.baseAddress!.advanced(by: sent), raw.count - sent)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw E2EError.message("CoreWorker write failed: errno=\(errno)") }
                sent += n
            }
        }

        let deadline = Date().addingTimeInterval(timeout)
        let hdr = try readExact(count: 4, timeout: max(0.05, deadline.timeIntervalSinceNow))
        let respLen = Int(UInt32(hdr[0]) << 24 | UInt32(hdr[1]) << 16 | UInt32(hdr[2]) << 8 | UInt32(hdr[3]))
        guard respLen > 0, respLen <= 8 * 1024 * 1024 else {
            throw E2EError.message("Invalid CoreWorker response frame length: \(respLen)")
        }
        let respData = try readExact(count: respLen, timeout: max(0.05, deadline.timeIntervalSinceNow))
        guard let obj = try JSONSerialization.jsonObject(with: respData) as? [String: Any] else {
            throw E2EError.message("CoreWorker response is not JSON object")
        }
        let ok = obj["ok"] as? Bool ?? false
        if method == "shutdown" && ok {
            didShutdown = true
        }
        let statusObj = obj["status"] as? [String: Any]
        return CoreWorkerResponse(
            version: obj["version"] as? Int ?? 0,
            sequence: (obj["sequence"] as? NSNumber)?.uint64Value ?? 0,
            requestID: obj["requestID"] as? String ?? "",
            ok: ok,
            error: obj["error"] as? String,
            errorDetail: obj["errorDetail"] as? String,
            result: obj["result"] as? String,
            coreVersion: obj["coreVersion"] as? String ?? "",
            parentTrustMode: obj["parentTrustMode"] as? String,
            workerPID: obj["workerPID"] as? Int ?? 0,
            hasParentProof: statusObj?["hasParentProof"] as? Bool ?? false,
            principalUID: (statusObj?["principalUID"] as? NSNumber)?.uint32Value,
            ownerPrincipalAuthorized: statusObj?["ownerPrincipalAuthorized"] as? Bool ?? false,
            ownerPrincipalError: statusObj?["ownerPrincipalError"] as? String
        )
    }

    private func readExact(count: Int, timeout: TimeInterval) throws -> Data {
        var result = Data()
        let deadline = Date().addingTimeInterval(timeout)
        while result.count < count {
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { throw E2EError.message("CoreWorker read timed out") }
            var pfd = pollfd(fd: parentFD, events: Int16(POLLIN), revents: 0)
            let polled = poll(&pfd, 1, max(10, Int32(remaining * 1000)))
            if polled == 0 { continue }
            if polled < 0 {
                if errno == EINTR { continue }
                throw E2EError.message("CoreWorker poll error: errno=\(errno)")
            }
            var chunk = [UInt8](repeating: 0, count: count - result.count)
            let n = Darwin.read(parentFD, &chunk, chunk.count)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { throw E2EError.message("CoreWorker EOF") }
            result.append(contentsOf: chunk.prefix(n))
        }
        return result
    }

    public func close() -> Int32 {
        guard !closed else { return 0 }
        closed = true
        if parentFD >= 0 {
            if !didShutdown {
                if (try? call(method: "stop", timeout: 1.0)) != nil {
                    _ = try? call(method: "shutdown", timeout: 1.0)
                }
            }
            Darwin.close(parentFD); parentFD = -1
        }
        if let extraParentFD, extraParentFD >= 0 { Darwin.close(extraParentFD); self.extraParentFD = nil }

        var status: Int32 = 0
        let deadline = Date().addingTimeInterval(1.0)
        while Date() < deadline {
            let r = waitpid(pid, &status, WNOHANG)
            if r == pid { return status }
            if r < 0 { return -1 }
            usleep(10_000)
        }
        kill(pid, SIGKILL)
        _ = waitpid(pid, &status, 0)
        return status
    }

    deinit {
        _ = close()
    }
}
