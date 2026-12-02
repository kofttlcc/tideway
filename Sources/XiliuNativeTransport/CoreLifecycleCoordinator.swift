import Foundation
import Darwin
import XiliuCore
import XiliuNativeDocument
import ProcessIdentityBridge
import NativeListenerBridge
import NativeRouteBridge

// MARK: - Go NativeCoreWorker Wire v1 Contracts

package struct CoreWireRequest: Codable, Sendable {
    package var version: Int = 1
    package var sequence: UInt64
    package var requestID: String?
    package var method: String
    package var deadlineUnixNano: Int64?
    package var configuration: Data?
    package var workingDir: String?
    package var hasTunFD: Bool?
    package var group: String?
    package var member: String?
    package var cancelRequestID: String?
    package var outboundTags: [String]?
    package var testURL: String?
    package var timeoutMs: Int?

    package init(
        sequence: UInt64,
        requestID: String = UUID().uuidString,
        method: String,
        deadlineUnixNano: Int64? = nil,
        configuration: Data? = nil,
        workingDir: String? = nil,
        hasTunFD: Bool? = nil,
        group: String? = nil,
        member: String? = nil,
        cancelRequestID: String? = nil,
        outboundTags: [String]? = nil,
        testURL: String? = nil,
        timeoutMs: Int? = nil
    ) {
        self.sequence = sequence
        self.requestID = requestID
        self.method = method
        self.deadlineUnixNano = deadlineUnixNano
        self.configuration = configuration
        self.workingDir = workingDir
        self.hasTunFD = hasTunFD
        self.group = group
        self.member = member
        self.cancelRequestID = cancelRequestID
        self.outboundTags = outboundTags
        self.testURL = testURL
        self.timeoutMs = timeoutMs
    }
}

package struct CoreWireProtocolReceipt: Codable, Sendable {
    package let lastSequence: UInt64
    package let inFlight: Int
    package let inFlightLimit: Int
    package let accepted: UInt64
    package let rejected: UInt64
    package let overflow: UInt64
}

package struct CoreWireStopReceipt: Codable, Sendable {
    package let boxClosed: Bool
    package let platformClosed: Bool
    package let resourcesReleased: Bool
    package let confirmed: Bool
    package let error: String?
}

package struct CoreWireStatus: Codable, Sendable {
    package let state: String
    package let workerPID: Int
    package let hasParentProof: Bool
    package let parentPID: Int?
    package let parentMode: String?
    package let principalUID: UInt32?
    package let ownerPrincipalAuthorized: Bool
    package let ownerPrincipalError: String?
    package let hasTunFD: Bool
    package let workingDir: String?
    package let sourceDigest: String?
    package let boxCreations: UInt64
    package let boxCloses: UInt64
    package let dirty: Bool
    package let firstError: String?
    package let stop: CoreWireStopReceipt?
}

package struct CoreWireSourceMetadata: Codable, Sendable {
    package let coreVersion: String
    package let coreCommit: String?
    package let buildRevision: String?
    package let buildTimestamp: String?
    package let sourceKind: String
}

package struct CoreWireResponse: Codable, Sendable {
    package let version: Int
    package let sequence: UInt64
    package let requestID: String
    package let ok: Bool
    package let error: String?
    package let errorDetail: String?
    package let result: String?
    package let sourceDigest: String?
    package let workerPID: Int
    package let workerSHA256: String?
    package let coreVersion: String
    package let coreCommit: String
    package let sourceMetadata: CoreWireSourceMetadata
    package let sourceMetadataDigest: String
    package let parentTrustMode: String?
    package let `protocol`: CoreWireProtocolReceipt
    package let status: CoreWireStatus
    package let outboundTests: [NativeNodeConnectivityResult]?
}

package struct CoreWireCheckOutput: Codable, Sendable {
    package let ok: Bool
    package let coreVersion: String
    package let sourceDigest: String
}

package struct CoreWireVersionOutput: Codable, Sendable {
    package let worker: String
    package let coreVersion: String
    package let coreCommit: String
    package let sourceMetadata: CoreWireSourceMetadata
    package let sourceMetadataDigest: String
}

// MARK: - Length-Prefixed AF_UNIX Framing + SCM_RIGHTS FD Transfer

package enum CoreWireFrameIO {
    package static let maxFrameSize = 8 * 1024 * 1024

    @inline(__always)
    private static func darwinAlign32(_ size: Int) -> Int {
        (size + 3) & ~3
    }

    private static func waitForSocket(fd: Int32, events: Int16, deadline: DispatchTime, context: String) throws {
        while true {
            let now = DispatchTime.now().uptimeNanoseconds
            let end = deadline.uptimeNanoseconds
            if now >= end {
                throw NativeRuntimeFailure("wireTimeout", "NativeCoreWorker 控制通道逾時（\(context)）")
            }
            let remainingNs = end - now
            let timeoutMs = Int32(min(UInt64(Int32.max), max(1, (remainingNs + 999_999) / 1_000_000)))
            var pfd = pollfd(fd: fd, events: events, revents: 0)
            let rc = Darwin.poll(&pfd, 1, timeoutMs)
            if rc < 0 {
                if errno == EINTR { continue }
                throw NativeRuntimeFailure("wirePollFailed", "等待 NativeCoreWorker socket 失敗（\(context)）：errno \(errno)")
            }
            if rc == 0 {
                throw NativeRuntimeFailure("wireTimeout", "NativeCoreWorker 控制通道逾時（\(context)）")
            }
            if (pfd.revents & Int16(POLLNVAL)) != 0 {
                throw NativeRuntimeFailure("wireClosed", "NativeCoreWorker 控制通道已失效（\(context)）")
            }
            return
        }
    }

    private static func withNonBlockingIfNeeded<T>(fd: Int32, enabled: Bool, _ body: () throws -> T) throws -> T {
        guard enabled else { return try body() }
        let originalFlags = Darwin.fcntl(fd, F_GETFL)
        guard originalFlags >= 0 else {
            throw NativeRuntimeFailure("wirePollFailed", "讀取 NativeCoreWorker socket 旗標失敗：errno \(errno)")
        }
        let needsToggle = (originalFlags & O_NONBLOCK) == 0
        if needsToggle, Darwin.fcntl(fd, F_SETFL, originalFlags | O_NONBLOCK) != 0 {
            throw NativeRuntimeFailure("wirePollFailed", "設定 NativeCoreWorker socket 非阻塞模式失敗：errno \(errno)")
        }
        defer {
            if needsToggle {
                _ = Darwin.fcntl(fd, F_SETFL, originalFlags)
            }
        }
        return try body()
    }

    package static func writeFrame(_ payload: Data, to fd: Int32, attachingFD attachedFD: Int32? = nil, deadline: DispatchTime? = nil) throws {
        guard !payload.isEmpty, payload.count <= maxFrameSize else {
            throw NativeRuntimeFailure("wireFrameSize", "NativeCoreWorker frame 大小不符")
        }
        var header = UInt32(payload.count).bigEndian
        var frame = withUnsafeBytes(of: &header) { Data($0) }
        frame.append(payload)

        let ioFlags: Int32 = deadline != nil ? MSG_DONTWAIT : 0
        try withNonBlockingIfNeeded(fd: fd, enabled: deadline != nil) {
            var offset = 0
            if let attachedFD {
                guard attachedFD >= 0 else {
                    throw NativeRuntimeFailure("tunDescriptorInvalid", "無效的 utun FD")
                }
                let cmsgHeaderAligned = darwinAlign32(MemoryLayout<cmsghdr>.stride)
                let cmsgLen = socklen_t(cmsgHeaderAligned + MemoryLayout<Int32>.size)
                let cmsgSpace = cmsgHeaderAligned + darwinAlign32(MemoryLayout<Int32>.size)
                var control = [UInt8](repeating: 0, count: cmsgSpace)
                // Keep the SCM_RIGHTS sendmsg payload small (<= 1024 B, well under macOS AF_UNIX 8 KiB SO_SNDBUF)
                // and use O_NONBLOCK + MSG_DONTWAIT when a deadline is set so it can never block in the kernel past deadline.
                let initialLen = min(frame.count, 1024)
                let sentFirst: Int = try control.withUnsafeMutableBytes { ctrlBuf in
                    var hdr = cmsghdr(cmsg_len: cmsgLen, cmsg_level: SOL_SOCKET, cmsg_type: SCM_RIGHTS)
                    withUnsafeBytes(of: &hdr) { hdrBytes in
                        ctrlBuf.baseAddress!.copyMemory(from: hdrBytes.baseAddress!, byteCount: MemoryLayout<cmsghdr>.stride)
                    }
                    var fdCopy = attachedFD
                    withUnsafeBytes(of: &fdCopy) { fdBytes in
                        ctrlBuf.baseAddress!.advanced(by: cmsgHeaderAligned).copyMemory(from: fdBytes.baseAddress!, byteCount: MemoryLayout<Int32>.size)
                    }
                    return try frame.withUnsafeBytes { frameBuf in
                        var iov = iovec(
                            iov_base: UnsafeMutableRawPointer(mutating: frameBuf.baseAddress!),
                            iov_len: initialLen
                        )
                        return try withUnsafeMutablePointer(to: &iov) { iovPtr in
                            var msg = msghdr()
                            msg.msg_iov = iovPtr
                            msg.msg_iovlen = 1
                            msg.msg_control = ctrlBuf.baseAddress
                            msg.msg_controllen = socklen_t(cmsgSpace)
                            while true {
                                if let deadline {
                                    try waitForSocket(fd: fd, events: Int16(POLLOUT), deadline: deadline, context: "sendmsg")
                                }
                                let n = Darwin.sendmsg(fd, &msg, ioFlags)
                                if n < 0 {
                                    let err = errno
                                    if err == EINTR { continue }
                                    if deadline != nil && (err == EAGAIN || err == EWOULDBLOCK) { continue }
                                    throw NativeRuntimeFailure("wireSendFailed", "透過 SCM_RIGHTS 送出 utun FD 與請求失敗：errno \(err)")
                                }
                                if n == 0 {
                                    throw NativeRuntimeFailure("wireSendFailed", "透過 SCM_RIGHTS 送出 utun FD 與請求失敗：errno \(errno)")
                                }
                                return n
                            }
                        }
                    }
                }
                offset = sentFirst
            }

            while offset < frame.count {
                let chunkSent: Int = try frame.withUnsafeBytes { buf in
                    while true {
                        if let deadline {
                            try waitForSocket(fd: fd, events: Int16(POLLOUT), deadline: deadline, context: "send")
                        }
                        let chunkLen = deadline != nil ? min(buf.count - offset, 8192) : (buf.count - offset)
                        let n = Darwin.send(fd, buf.baseAddress!.advanced(by: offset), chunkLen, ioFlags)
                        if n < 0 {
                            let err = errno
                            if err == EINTR { continue }
                            if deadline != nil && (err == EAGAIN || err == EWOULDBLOCK) { continue }
                            throw NativeRuntimeFailure("wireSendFailed", "寫入 NativeCoreWorker socket 失敗：errno \(err)")
                        }
                        if n == 0 {
                            throw NativeRuntimeFailure("wireSendFailed", "寫入 NativeCoreWorker socket 失敗：errno \(errno)")
                        }
                        return n
                    }
                }
                offset += chunkSent
            }
        }
    }

    package static func readFrame(from fd: Int32, deadline: DispatchTime? = nil) throws -> Data {
        let headerData = try readExact(4, from: fd, deadline: deadline)
        let length = headerData.withUnsafeBytes { ptr -> UInt32 in
            ptr.load(as: UInt32.self).bigEndian
        }
        guard length > 0, length <= UInt32(maxFrameSize) else {
            throw NativeRuntimeFailure("wireFrameSize", "NativeCoreWorker 回應 frame 長度不合法：\(length)")
        }
        return try readExact(Int(length), from: fd, deadline: deadline)
    }

    private static func readExact(_ count: Int, from fd: Int32, deadline: DispatchTime? = nil) throws -> Data {
        let ioFlags: Int32 = deadline != nil ? MSG_DONTWAIT : 0
        return try withNonBlockingIfNeeded(fd: fd, enabled: deadline != nil) {
            var data = Data(count: count)
            var offset = 0
            while offset < count {
                let received: Int = try data.withUnsafeMutableBytes { buf in
                    while true {
                        if let deadline {
                            try waitForSocket(fd: fd, events: Int16(POLLIN), deadline: deadline, context: "recv")
                        }
                        let n = Darwin.recv(fd, buf.baseAddress!.advanced(by: offset), count - offset, ioFlags)
                        if n < 0 {
                            let err = errno
                            if err == EINTR { continue }
                            if deadline != nil && (err == EAGAIN || err == EWOULDBLOCK) { continue }
                            throw NativeRuntimeFailure("wireReadFailed", "讀取 NativeCoreWorker 回應失敗：errno \(err)")
                        }
                        if n == 0 {
                            throw NativeRuntimeFailure("wireEOF", "NativeCoreWorker 控制通道已結束")
                        }
                        return n
                    }
                }
                offset += received
            }
            return data
        }
    }
}

// MARK: - Live NativeCoreWorker Session (Wire v1 + Single-Reap Wait)

/// Owns a spawned Go NativeCoreWorker process connected via AF_UNIX socketpair
/// (FD 3), enforces single waitpid reap, preserves the first lifecycle error,
/// and exposes kernel-observed TCP listener and execution identities.
package final class CoreWorkerSession: NativeWorker, @unchecked Sendable {
    package let instanceID: UUID
    package let codePin: NativeCodePin
    package let directory: NativeDirectoryPin
    package let pid: Int32

    private let lock = NSLock()
    private let rpcLock = NSLock()
    private var channelFD: Int32
    private var outputFD: Int32
    private var outputTask: Task<Void, Never>?
    private var outputBuffer = Data()
    private var _diagnosticsRevision: UInt64 = 1
    private var streamFinished = false
    private var ownWaitConfirmed = false
    private var reaped = false
    private var waitStatus: Int32 = 0
    private var ready = false
    private var stopTask: Task<NativeProcessReceipt, Never>?
    private var ioCloseFailures: [String] = []
    private var firstErrorMessage: String?
    private var nextSequence: UInt64 = 1
    private var inputDigest = ""
    private var inputLength: UInt64 = 0
    private var observation: ProcessExecutionObservation?
    private var coreClaim: NativeCoreArbiter.Claim?
    private var apiConnectionProofs: [NativeAPIConnectionProof] = []
    private var lastResponse: CoreWireResponse?

    private init(
        instanceID: UUID,
        codePin: NativeCodePin,
        directory: NativeDirectoryPin,
        pid: Int32,
        channelFD: Int32,
        outputFD: Int32,
        claim: NativeCoreArbiter.Claim?,
        observation: ProcessExecutionObservation?
    ) {
        self.instanceID = instanceID
        self.codePin = codePin
        self.directory = directory
        self.pid = pid
        self.channelFD = channelFD
        self.outputFD = outputFD
        self.coreClaim = claim
        self.observation = observation

        let capturedFD = outputFD
        self.outputTask = Task.detached { [weak self] in
            var buffer = [UInt8](repeating: 0, count: 8192)
            while true {
                let count = Darwin.read(capturedFD, &buffer, buffer.count)
                if count < 0 && errno == EINTR { continue }
                if count <= 0 { break }
                self?.appendDiagnostics(Data(buffer.prefix(count)))
            }
            self?.markStreamFinished()
        }
    }

    package static func spawn(
        workerPin: NativeCodePin,
        directory: NativeDirectoryPin,
        originAgentFD: Int32? = nil,
        claim: NativeCoreArbiter.Claim? = nil
    ) throws -> CoreWorkerSession {
        try workerPin.revalidate()
        let instanceID = UUID()
        var sockets: [Int32] = [-1, -1]
        guard Darwin.socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets) == 0 else {
            throw NativeRuntimeFailure("workerSocketPair", "建立控制 socketpair 失敗：errno \(errno)")
        }
        let parentSock = sockets[0]
        let childSock = sockets[1]
        var noSigPipe: Int32 = 1
        _ = Darwin.setsockopt(parentSock, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        _ = Darwin.fcntl(parentSock, F_SETFD, FD_CLOEXEC)

        var outPipe: [Int32] = [-1, -1]
        guard Darwin.pipe(&outPipe) == 0 else {
            Darwin.close(parentSock)
            Darwin.close(childSock)
            throw NativeRuntimeFailure("workerPipe", "建立 worker 日誌 pipe 失敗：errno \(errno)")
        }
        let readOut = outPipe[0]
        let writeOut = outPipe[1]
        _ = Darwin.fcntl(readOut, F_SETFD, FD_CLOEXEC)

        var dupOrigin: Int32 = -1
        if let originAgentFD {
            dupOrigin = Darwin.fcntl(originAgentFD, F_DUPFD_CLOEXEC, 5)
            guard dupOrigin >= 0 else {
                Darwin.close(parentSock)
                Darwin.close(childSock)
                Darwin.close(readOut)
                Darwin.close(writeOut)
                if let claim {
                    try? NativeCoreArbiter.shared.cancelPreparation(claim)
                }
                throw NativeRuntimeFailure("workerOriginAgentFD", "複製 originAgent socket (FD 4) 失敗：errno \(errno)")
            }
        }

        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawnattr_init(&attributes)
        defer {
            posix_spawn_file_actions_destroy(&actions)
            posix_spawnattr_destroy(&attributes)
        }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT))
        posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, writeOut, STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&actions, writeOut, STDERR_FILENO)
        posix_spawn_file_actions_adddup2(&actions, childSock, 3)
        if dupOrigin >= 0 {
            posix_spawn_file_actions_adddup2(&actions, dupOrigin, 4)
        }

        let args = [workerPin.binary.path, "--mode", "worker", "--channel-fd", "3"]
        let cArgs: [UnsafeMutablePointer<CChar>?] = args.map { $0.withCString { strdup($0) } } + [nil]
        defer {
            for ptr in cArgs where ptr != nil { free(ptr) }
        }
        let parentEnv = ProcessInfo.processInfo.environment
        let gogc = parentEnv["GOGC"].flatMap { $0.isEmpty ? nil : $0 } ?? "30"
        let gomemlimit = parentEnv["GOMEMLIMIT"].flatMap { $0.isEmpty ? nil : $0 } ?? "112MiB"
        let env = [
            "PATH=/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME=\(NSHomeDirectory())",
            "GOGC=\(gogc)",
            "GOMEMLIMIT=\(gomemlimit)"
        ]
        let cEnv: [UnsafeMutablePointer<CChar>?] = env.map { $0.withCString { strdup($0) } } + [nil]
        defer {
            for ptr in cEnv where ptr != nil { free(ptr) }
        }

        _ = Darwin.setpriority(PRIO_DARWIN_PROCESS, 0, 0)
        var childPID: pid_t = 0
        let spawnErr = workerPin.binary.path.withCString { pathPtr in
            posix_spawn(&childPID, pathPtr, &actions, &attributes, cArgs, cEnv)
        }
        if spawnErr == 0 && childPID > 0 {
            _ = Darwin.setpriority(PRIO_DARWIN_PROCESS, id_t(childPID), 0)
        }
        Darwin.close(childSock)
        Darwin.close(writeOut)
        if dupOrigin >= 0 {
            Darwin.close(dupOrigin)
        }
        guard spawnErr == 0, childPID > 0 else {
            Darwin.close(parentSock)
            Darwin.close(readOut)
            if let claim {
                try? NativeCoreArbiter.shared.cancelPreparation(claim)
            }
            throw NativeRuntimeFailure("workerSpawn", "啟動 NativeCoreWorker 失敗：errno \(spawnErr)")
        }

        let obs = try? ProcessExecutionObservation.observe(
            pid: childPID,
            expectedUID: geteuid(),
            expectedExecutable: workerPin.binary,
            expectedSHA256: workerPin.sha256,
            expectedCDHash: workerPin.cdhash,
            expectedRequirement: workerPin.requirement
        )
        if let claim {
            try? NativeCoreArbiter.shared.launched(claim)
        }
        return CoreWorkerSession(
            instanceID: instanceID,
            codePin: workerPin,
            directory: directory,
            pid: childPID,
            channelFD: parentSock,
            outputFD: readOut,
            claim: claim,
            observation: obs
        )
    }

    private func appendDiagnostics(_ chunk: Data) {
        lock.withLock {
            outputBuffer.append(chunk)
            if outputBuffer.count > 128 * 1024 {
                outputBuffer.removeFirst(outputBuffer.count - 128 * 1024)
            }
            _diagnosticsRevision &+= 1
        }
    }

    private func markStreamFinished() {
        lock.withLock { streamFinished = true }
    }

    private func recordFirstErrorLocked(_ message: String) {
        if firstErrorMessage == nil && !message.isEmpty {
            firstErrorMessage = message
            _diagnosticsRevision &+= 1
        }
    }

    private func recordFirstError(_ message: String) {
        lock.withLock {
            recordFirstErrorLocked(message)
        }
    }

    package var firstError: String? {
        lock.withLock { firstErrorMessage }
    }

    package var latestStatus: CoreWireStatus? {
        lock.withLock { lastResponse?.status }
    }

    package var running: Bool {
        lock.withLock {
            pollChildNonBlockingLocked()
            return !reaped
        }
    }

    package var cleanupConfirmed: Bool {
        lock.withLock {
            ownWaitConfirmed && reaped && channelFD < 0 && outputFD < 0 && streamFinished && ioCloseFailures.isEmpty && coreClaim == nil
        }
    }

    package func ioCleanupSnapshot() -> (channelClosed: Bool, outputClosed: Bool, readerJoined: Bool, closeFailures: [String]) {
        lock.withLock {
            (channelFD < 0, outputFD < 0, streamFinished, ioCloseFailures)
        }
    }

    package var diagnostics: String {
        lock.withLock {
            let log = String(decoding: outputBuffer, as: UTF8.self)
            if let firstErrorMessage, !log.contains(firstErrorMessage) {
                return "[firstError: \(firstErrorMessage)]\n" + log
            }
            return log
        }
    }

    package var diagnosticsRevision: UInt64 {
        lock.withLock { _diagnosticsRevision }
    }

    package func sendWire(
        method: String,
        configuration: Data? = nil,
        workingDir: String? = nil,
        tunFD: Int32? = nil,
        group: String? = nil,
        member: String? = nil,
        cancelRequestID: String? = nil,
        outboundTags: [String]? = nil,
        testURL: String? = nil,
        timeoutMs: Int? = nil,
        timeoutSeconds: TimeInterval = 30
    ) throws -> CoreWireResponse {
        rpcLock.lock()
        defer { rpcLock.unlock() }

        let fd = lock.withLock { channelFD }
        guard fd >= 0 else {
            throw NativeRuntimeFailure("wireClosed", "NativeCoreWorker 控制通道已關閉")
        }
        let seq: UInt64 = lock.withLock {
            let value = nextSequence
            nextSequence += 1
            return value
        }
        let reqID = UUID().uuidString
        let deadlineNs = Int64(Date().addingTimeInterval(timeoutSeconds).timeIntervalSince1970 * 1_000_000_000)
        let req = CoreWireRequest(
            sequence: seq,
            requestID: reqID,
            method: method,
            deadlineUnixNano: deadlineNs,
            configuration: configuration,
            workingDir: workingDir,
            hasTunFD: tunFD != nil ? true : nil,
            group: group,
            member: member,
            cancelRequestID: cancelRequestID,
            outboundTags: outboundTags,
            testURL: testURL,
            timeoutMs: timeoutMs
        )
        let encoded = try JSONEncoder().encode(req)
        let ioTimeout = max(2.0, timeoutSeconds) + 5.0
        let ioDeadline = DispatchTime.now() + ioTimeout
        do {
            try CoreWireFrameIO.writeFrame(encoded, to: fd, attachingFD: tunFD, deadline: ioDeadline)
            let rawReply = try CoreWireFrameIO.readFrame(from: fd, deadline: ioDeadline)
            let reply = try JSONDecoder().decode(CoreWireResponse.self, from: rawReply)
            guard reply.version == 1, reply.sequence == seq, reply.requestID == reqID else {
                throw NativeRuntimeFailure("wireIdentity", "NativeCoreWorker 回應序號或 ID 不符")
            }
            lock.withLock {
                lastResponse = reply
                if method == "start" || method == "reload", let configuration, reply.ok {
                    inputDigest = NativeWire.digest(configuration)
                    inputLength = UInt64(configuration.count)
                } else if method == "reload", !reply.ok, reply.status.state != "running" {
                    ready = false
                }
            }
            if !reply.ok {
                let code = reply.error ?? "coreWireRejected"
                let detail = reply.errorDetail ?? reply.status.firstError ?? code
                if method != "test_outbound" {
                    recordFirstError("\(code): \(detail)")
                }
                throw NativeRuntimeFailure(code, detail)
            }
            if method == "start" || method == "reload" {
                guard reply.status.hasParentProof,
                      reply.status.ownerPrincipalAuthorized,
                      let pUID = reply.status.principalUID,
                      pUID != 0 else {
                    let reason = reply.status.ownerPrincipalError ?? "principalUnauthorized"
                    let msg = "核心 \(method) 未確認請求者身分（principalUID=\(reply.status.principalUID ?? 0), reason=\(reason)）"
                    recordFirstError(msg)
                    throw NativeRuntimeFailure("ownerPrincipalUnauthorized", msg)
                }
            }
            return reply
        } catch {
            if let rf = error as? NativeRuntimeFailure, rf.code == "wireEOF" {
                Darwin.usleep(20_000)
                let diag = lock.withLock {
                    String(decoding: outputBuffer, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if !diag.isEmpty {
                    let enriched = NativeRuntimeFailure(rf.code, "\(rf.message)\n\(diag)")
                    recordFirstError(String(describing: enriched))
                    throw enriched
                }
            }
            let isWireTransportError = (error as? NativeRuntimeFailure)?.code.hasPrefix("wire") == true
            if method != "test_outbound" || isWireTransportError {
                recordFirstError(String(describing: error))
            }
            throw error
        }
    }

    package static func connectivityRPCTimeoutSeconds(tagCount: Int, timeoutMs: Int) -> Int {
        let normalizedTags = max(1, tagCount)
        let normalizedTimeoutMs = max(1000, timeoutMs)
        let estimated = Int(ceil(Double(normalizedTimeoutMs) / 1000.0 * ceil(Double(normalizedTags) / 6.0))) + 10
        return min(120, max(15, estimated))
    }

    package static func validateConnectivityRequest(_ request: NativeNodeConnectivityRequest) throws {
        guard !request.tags.isEmpty, request.tags.count <= 256 else {
            throw NativeRuntimeFailure("invalidConnectivityRequest", "測試節點數量須為 1 至 256 個")
        }
        var seen = Set<String>()
        seen.reserveCapacity(request.tags.count)
        for tag in request.tags {
            guard !tag.isEmpty,
                  !tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !tag.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }) else {
                throw NativeRuntimeFailure("invalidConnectivityRequest", "節點標籤不可為空或包含控制字元")
            }
            guard seen.insert(tag).inserted else {
                throw NativeRuntimeFailure("invalidConnectivityRequest", "測試節點標籤不可重複：\(tag)")
            }
        }
        guard (1000...30_000).contains(request.timeoutMs) else {
            throw NativeRuntimeFailure("invalidConnectivityRequest", "測試逾時須介於 1000 至 30000 毫秒")
        }
        let urlString = request.testURL
        guard !urlString.isEmpty,
              urlString.utf8.count <= 2048,
              !urlString.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }),
              !urlString.contains(where: { $0.isWhitespace }),
              let components = URLComponents(string: urlString),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty,
              components.port.map({ (1...65535).contains($0) }) ?? true,
              components.user == nil, components.password == nil,
              components.percentEncodedUser == nil, components.percentEncodedPassword == nil else {
            throw NativeRuntimeFailure("invalidConnectivityRequest", "測試網址必須為有效且不含帳號密碼的 http/https URL（≤ 2048 bytes）")
        }
    }

    package func testOutbounds(
        tags: [String],
        testURL: String,
        timeoutMs: Int
    ) async throws -> [NativeNodeConnectivityResult] {
        try Self.validateConnectivityRequest(
            NativeNodeConnectivityRequest(tags: tags, testURL: testURL, timeoutMs: timeoutMs)
        )
        guard !Task.isCancelled else {
            throw NativeRuntimeFailure("cancelled", "節點連通性測試已取消")
        }
        guard running else {
            throw NativeRuntimeFailure("workerExited", "NativeCoreWorker 已退出，無法執行連通性測試")
        }
        let timeoutSeconds = TimeInterval(Self.connectivityRPCTimeoutSeconds(tagCount: tags.count, timeoutMs: timeoutMs))
        let reply = try await Task.detached { [self] in
            try self.sendWire(
                method: "test_outbound",
                outboundTags: tags,
                testURL: testURL,
                timeoutMs: timeoutMs,
                timeoutSeconds: timeoutSeconds
            )
        }.value
        guard !Task.isCancelled else {
            throw NativeRuntimeFailure("cancelled", "節點連通性測試已取消")
        }
        return reply.outboundTests ?? []
    }

    package func isHealthyRunning(digest: String, length: UInt64) -> Bool {
        guard running else { return false }
        let current = receipt()
        guard current.alive, !current.reaped, current.ready,
              current.inputSHA256 == digest, current.inputLength == length else {
            return false
        }
        if let status = latestStatus {
            return status.state == "running" && !status.dirty && status.sourceDigest == digest
        }
        return true
    }

    package func probeEngineRunning(digest: String, length: UInt64) -> Bool {
        guard isHealthyRunning(digest: digest, length: length) else { return false }
        do {
            let statusReply = try sendWire(method: "status", timeoutSeconds: 3)
            return statusReply.status.state == "running"
                && !statusReply.status.dirty
                && statusReply.status.sourceDigest == digest
                && isHealthyRunning(digest: digest, length: length)
        } catch {
            return false
        }
    }

    package func startAndAwaitReady(
        configuration: Data,
        workingDir: String,
        tunFD: Int32? = nil,
        expectedListeners: [NativeListenerExpectation],
        cancellation: NativeRuntimeCancellation
    ) async throws -> NativeProcessReceipt {
        let helloReply = try await Task.detached { [self] in
            try self.sendWire(method: "hello", timeoutSeconds: 10)
        }.value
        try verifyPrincipalAuthorized(helloReply, context: "核心程序未確認請求者身分", suffix: "；拒絕啟動無歸屬工作區")
        let startReply = try await Task.detached { [self] in
            try self.sendWire(
                method: "start",
                configuration: configuration,
                workingDir: workingDir,
                tunFD: tunFD,
                timeoutSeconds: 30
            )
        }.value
        try verifyPrincipalAuthorized(startReply, context: "核心啟動未確認請求者身分")
        return try await awaitListenersReady(
            expectedListeners: expectedListeners,
            cancellation: cancellation,
            failureCode: "startFailed",
            timeoutMessage: "NativeCoreWorker 未於期限內就緒"
        )
    }

    package func reloadAndAwaitReady(
        configuration: Data,
        workingDir: String,
        tunFD: Int32? = nil,
        expectedListeners: [NativeListenerExpectation],
        cancellation: NativeRuntimeCancellation
    ) async throws -> NativeProcessReceipt {
        guard !cancellation.isCancelled else {
            throw NativeRuntimeFailure("cancelled", "NativeCoreWorker 熱重載已取消")
        }
        guard running else {
            throw NativeRuntimeFailure("workerExited", "NativeCoreWorker 已退出，無法熱重載")
        }
        try codePin.revalidate()
        let expectedDigest = NativeWire.digest(configuration)
        let expectedLength = UInt64(configuration.count)

        let reloadReply = try await Task.detached { [self] in
            try self.sendWire(
                method: "reload",
                configuration: configuration,
                workingDir: workingDir,
                tunFD: tunFD,
                timeoutSeconds: 30
            )
        }.value
        try verifyPrincipalAuthorized(reloadReply, context: "核心熱重載未確認請求者身分")
        guard reloadReply.sourceDigest == expectedDigest,
              reloadReply.status.sourceDigest == expectedDigest,
              reloadReply.status.state == "running",
              !reloadReply.status.dirty else {
            lock.withLock { ready = false }
            let msg = "核心 reload 回傳摘要或狀態不符（state=\(reloadReply.status.state)）"
            recordFirstError(msg)
            throw NativeRuntimeFailure("coreInputMismatch", msg)
        }
        let stored = receipt()
        guard stored.inputSHA256 == expectedDigest, stored.inputLength == expectedLength else {
            lock.withLock { ready = false }
            let msg = "reload 後配置摘要或長度驗證失敗"
            recordFirstError(msg)
            throw NativeRuntimeFailure("coreInputMismatch", msg)
        }

        lock.withLock { ready = false }
        return try await awaitListenersReady(
            expectedListeners: expectedListeners,
            cancellation: cancellation,
            failureCode: "reloadFailed",
            timeoutMessage: "NativeCoreWorker 熱重載後未於期限內就緒"
        )
    }

    private func verifyPrincipalAuthorized(_ reply: CoreWireResponse, context: String, suffix: String = "") throws {
        guard reply.status.hasParentProof,
              reply.status.ownerPrincipalAuthorized,
              let principalUID = reply.status.principalUID,
              principalUID != 0 else {
            let reason = reply.status.ownerPrincipalError ?? "principalUnauthorized"
            let msg = "\(context)（principalUID=\(reply.status.principalUID ?? 0), reason=\(reason)）\(suffix)"
            recordFirstError(msg)
            throw NativeRuntimeFailure("ownerPrincipalUnauthorized", msg)
        }
    }

    private func awaitListenersReady(
        expectedListeners: [NativeListenerExpectation],
        cancellation: NativeRuntimeCancellation,
        failureCode: String,
        timeoutMessage: String
    ) async throws -> NativeProcessReceipt {
        let deadline = DispatchTime.now().uptimeNanoseconds + 8_000_000_000
        while !cancellation.isCancelled && DispatchTime.now().uptimeNanoseconds < deadline {
            try? ensureObservationLocked()
            if let observed = lock.withLock({ observation }) {
                try observed.revalidate()
                if expectedListeners.isEmpty {
                    lock.withLock { ready = true }
                    return receipt()
                }
                do {
                    for start in stride(from: 0, to: expectedListeners.count, by: 16) {
                        let slice = expectedListeners[start..<min(start + 16, expectedListeners.count)].map {
                            ProcessExecutionObservation.LoopbackListener(
                                port: $0.port,
                                ipv6: $0.ipv6,
                                transport: $0.udp ? .udp : .tcp
                            )
                        }
                        try observed.verifyLoopbackListeners(slice)
                    }
                    lock.withLock { ready = true }
                    return receipt()
                } catch {
                    if !running { break }
                    try await Task.sleep(for: .milliseconds(25))
                    continue
                }
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        let reason = cancellation.isCancelled ? "cancelled" : failureCode
        let msg = diagnostics.isEmpty ? timeoutMessage : diagnostics
        recordFirstError(msg)
        throw NativeRuntimeFailure(reason, msg)
    }

    package func stop() async -> NativeProcessReceipt {
        await stop(skipGracefulWireStop: false)
    }

    package func stop(skipGracefulWireStop: Bool) async -> NativeProcessReceipt {
        let task: Task<NativeProcessReceipt, Never> = lock.withLock {
            if let existing = stopTask {
                return existing
            }
            let created = Task {
                await self.performStopOnce(skipGracefulWireStop: skipGracefulWireStop)
            }
            stopTask = created
            return created
        }
        return await task.value
    }

    private func performStopOnce(skipGracefulWireStop: Bool) async -> NativeProcessReceipt {
        var stopFailed = skipGracefulWireStop
        if !skipGracefulWireStop {
            do {
                let stopReply = try await Task.detached { [self] in
                    try self.sendWire(method: "stop", timeoutSeconds: 15)
                }.value
                if stopReply.status.stop?.confirmed != true {
                    stopFailed = true
                    recordFirstError("wire stop unconfirmed")
                }
                _ = try? await Task.detached { [self] in
                    try self.sendWire(method: "shutdown", timeoutSeconds: 10)
                }.value
            } catch {
                stopFailed = true
                recordFirstError("stop wire error: \(error)")
            }
        }

        let fdToClose = lock.withLock { () -> Int32 in
            let f = channelFD
            channelFD = -1
            return f
        }
        if fdToClose >= 0 {
            if Darwin.close(fdToClose) != 0 {
                let errNo = errno
                if errNo != EBADF {
                    lock.withLock {
                        ioCloseFailures.append("channelClose:\(errNo)")
                    }
                }
            }
        }

        await Task.detached { [self] in
            reapSingleOwner(gracefulFirst: !stopFailed)
        }.value

        await outputTask?.value
        let outToClose = lock.withLock { () -> Int32 in
            let f = outputFD
            outputFD = -1
            return f
        }
        if outToClose >= 0 {
            if Darwin.close(outToClose) != 0 {
                let errNo = errno
                if errNo != EBADF {
                    lock.withLock {
                        ioCloseFailures.append("outputClose:\(errNo)")
                    }
                }
            }
        }

        lock.withLock {
            if let claim = coreClaim {
                let reapedOK = ownWaitConfirmed && reaped
                let channelOK = channelFD < 0 && outputFD < 0 && streamFinished && ioCloseFailures.isEmpty
                let verified = reapedOK && channelOK && observation != nil
                if verified {
                    do {
                        try NativeCoreArbiter.shared.release(
                            claim,
                            ownedChildReaped: reapedOK,
                            channelJoined: channelOK,
                            effectsReadback: verified
                        )
                        coreClaim = nil
                    } catch {
                        recordFirstErrorLocked("arbiter release failed: \(error)")
                        NativeCoreArbiter.shared.markUnknown(claim)
                    }
                } else {
                    NativeCoreArbiter.shared.markUnknown(claim)
                }
            }
        }
        return receipt()
    }

    private func pollChildNonBlockingLocked() {
        guard !reaped, pid > 0 else { return }
        var st: Int32 = 0
        while true {
            let r = Darwin.waitpid(pid, &st, WNOHANG)
            if r < 0 && errno == EINTR { continue }
            if r == pid {
                waitStatus = st
                reaped = true
                ownWaitConfirmed = true
            }
            return
        }
    }

    private func reapSingleOwner(gracefulFirst: Bool) {
        let alreadyReaped = lock.withLock { () -> Bool in
            pollChildNonBlockingLocked()
            return reaped
        }
        if alreadyReaped { return }

        if !gracefulFirst {
            Darwin.kill(pid, SIGTERM)
        }
        let termDeadline = DispatchTime.now().uptimeNanoseconds + 1_500_000_000
        while DispatchTime.now().uptimeNanoseconds < termDeadline {
            let done = lock.withLock { () -> Bool in
                pollChildNonBlockingLocked()
                return reaped
            }
            if done { return }
            usleep(20_000)
        }
        Darwin.kill(pid, SIGKILL)
        while true {
            var st: Int32 = 0
            let r = Darwin.waitpid(pid, &st, 0)
            if r < 0 && errno == EINTR { continue }
            lock.withLock {
                if r == pid {
                    waitStatus = st
                    reaped = true
                    ownWaitConfirmed = true
                } else if !reaped {
                    recordFirstErrorLocked("waitpid failed: errno \(errno)")
                }
            }
            return
        }
    }

    private func ensureObservationLocked() throws {
        if observation == nil {
            observation = try ProcessExecutionObservation.observe(
                pid: pid,
                expectedUID: geteuid(),
                expectedExecutable: codePin.binary,
                expectedSHA256: codePin.sha256,
                expectedCDHash: codePin.cdhash,
                expectedRequirement: codePin.requirement
            )
        }
    }

    private func withOwnedObservation<T>(codeCheckTTL: TimeInterval = 0, _ body: (Int32) throws -> T) throws -> T {
        try lock.withLock {
            pollChildNonBlockingLocked()
            guard !reaped else {
                throw NativeRuntimeFailure("workerExited", "自有 NativeCoreWorker 已退出")
            }
            try ensureObservationLocked()
            guard let observation else {
                throw NativeRuntimeFailure("workerExited", "自有 kernel execution 尚未確認")
            }
            try observation.revalidate(maxCodeCheckAgeSeconds: codeCheckTTL)
            let value = try body(pid)
            try observation.revalidate(maxCodeCheckAgeSeconds: codeCheckTTL)
            pollChildNonBlockingLocked()
            guard !reaped else {
                throw NativeRuntimeFailure("workerExited", "socket 觀察期間 worker 已退出")
            }
            return value
        }
    }

    package func ownedTCPListeners() async throws -> [NativeOwnedTCPSocket] {
        try withOwnedObservation { pid in
            try NativeOwnedTCPSocket.inventory(pid: pid)
                .filter { $0.raw.state == 1 }
                .sorted { ($0.host, $0.port, $0.identity) < ($1.host, $1.port, $1.identity) }
        }
    }

    package func verifyOwnedListener(_ listener: NativeOwnedTCPSocket) async throws {
        try withOwnedObservation(codeCheckTTL: 8.0) { pid in
            guard listener.raw.state == 1 else {
                throw NativeRuntimeFailure("listenerIdentity", "此 socket 並非原 listening socket")
            }
            try listener.recheck(pid: pid)
        }
    }

    package func acceptedAPIPeer(
        listener: NativeOwnedTCPSocket,
        localHost: String,
        localPort: UInt16,
        remoteHost: String
    ) async throws -> NativeOwnedTCPSocket {
        try withOwnedObservation { pid in
            try listener.recheck(pid: pid)
            let values = try NativeOwnedTCPSocket.inventory(pid: pid)
            guard let peer = values.first(where: {
                $0.raw.state == 4 && $0.port == listener.port && $0.raw.remote_port == localPort &&
                $0.peerHost == localHost && $0.host == remoteHost
            }) else {
                throw NativeRuntimeFailure("apiPeerUnconfirmed", "已建立連線尚未證實由目前自有核心接受；未送出認證")
            }
            try peer.recheck(pid: pid)
            try listener.recheck(pid: pid)
            if !apiConnectionProofs.contains(where: { $0.peerID == peer.identity }) {
                if apiConnectionProofs.count == 64 { apiConnectionProofs.removeFirst() }
                apiConnectionProofs.append(
                    NativeAPIConnectionProof(
                        workerID: instanceID,
                        pid: pid,
                        listenerID: listener.identity,
                        peerID: peer.identity,
                        listenerFD: listener.raw.fd,
                        acceptedFD: peer.raw.fd,
                        listenerGeneration: listener.raw.generation,
                        acceptedGeneration: peer.raw.generation,
                        listenHost: listener.host,
                        listenPort: listener.port,
                        acceptedLocalHost: peer.host,
                        acceptedRemoteHost: peer.peerHost,
                        acceptedRemotePort: peer.raw.remote_port,
                        executionRevalidatedBeforeAndAfter: true,
                        at: Date(),
                        beforeSendRechecks: 0
                    )
                )
            }
            return peer
        }
    }

    package func verifyOwnedAPIPeer(listener: NativeOwnedTCPSocket, peer: NativeOwnedTCPSocket) async throws {
        try withOwnedObservation { pid in
            try listener.recheck(pid: pid)
            try peer.recheck(pid: pid)
            if let index = apiConnectionProofs.firstIndex(where: { $0.peerID == peer.identity }) {
                apiConnectionProofs[index].beforeSendRechecks += 1
            }
        }
    }

    package func apiOwnershipProofs() async throws -> [NativeAPIConnectionProof] {
        try withOwnedObservation { _ in apiConnectionProofs }
    }

    package func receipt() -> NativeProcessReceipt {
        lock.withLock {
            pollChildNonBlockingLocked()
            let exitCode: Int32? = ownWaitConfirmed
                ? ((waitStatus & 0x7f) == 0 ? ((waitStatus >> 8) & 0xff) : 128 + (waitStatus & 0x7f))
                : nil
            return NativeProcessReceipt(
                pid: pid,
                instanceID: instanceID,
                executableSHA256: codePin.sha256,
                cdhash: codePin.cdhash,
                startedAt: observation?.identity.startedAt,
                bootID: observation?.identity.bootID,
                inputLength: inputLength,
                inputSHA256: inputDigest,
                cwd: directory,
                exitStatus: exitCode,
                reaped: ownWaitConfirmed,
                alive: !reaped,
                ready: ready && !reaped && observation != nil
            )
        }
    }

    package func executionBinding() -> NativeExecutionBinding {
        let current = receipt()
        guard let observed = lock.withLock({ observation }) else {
            return .unknown(current, reason: "NativeCoreWorker has no verified kernel observation yet")
        }
        if current.alive {
            do {
                try observed.revalidate()
            } catch {
                return .unknown(current, reason: "NativeCoreWorker kernel revalidation failed")
            }
        }
        return .observed(current, observed)
    }

    deinit {
        if channelFD >= 0 { Darwin.close(channelFD); channelFD = -1 }
        if outputFD >= 0 { Darwin.close(outputFD); outputFD = -1 }
    }
}

// MARK: - CoreLifecycleCoordinator

/// Manages Go NativeCoreWorker pre-flight (`--mode check`), wire v1 session
/// lifecycle, fallback direct sing-box launch when worker binary is absent,
/// single-reap waitpid enforcement, and first-error retention.
package actor CoreLifecycleCoordinator {
    private var checks: [UUID: NativeCoreProcess] = [:]
    private var activeCancellations: [UUID: NativeRuntimeCancellation] = [:]

    package init() {}

    package var hasActiveChecks: Bool {
        !checks.isEmpty || !activeCancellations.isEmpty
    }

    package func checkingChildrenIDs() -> [UUID] {
        checks.values.filter { !$0.ownedCleanupConfirmed }.map(\.instanceID).sorted { $0.uuidString < $1.uuidString }
    }

    package func hasRunningChecks() -> Bool {
        checks.values.contains { !$0.running }
    }

    package func checkReceipt(for operationID: UUID) -> NativeProcessReceipt? {
        checks[operationID]?.receipt()
    }

    package func cancelChecks(for operationID: UUID? = nil) {
        if let operationID {
            activeCancellations[operationID]?.cancel()
        } else {
            for token in activeCancellations.values { token.cancel() }
        }
    }

    package func stopAllChecksConfirmed() async throws {
        cancelChecks()
        for process in checks.values {
            _ = try await NativeWorkerStop.confirmed(process)
        }
        checks.removeAll()
        activeCancellations.removeAll()
    }

    /// Performs pre-flight configuration check. Uses `Helpers/NativeCoreWorker --mode check`
    /// when bundled and verified; otherwise uses `NativeCoreProcess` on `Resources/native-sing-box`.
    package func preflightCheck(
        operationID: UUID,
        bytes: Data,
        descriptor: NativeSnapshotDescriptor,
        corePin: NativeCodePin,
        manifest: NativeRuntimeManifest,
        contents: URL?,
        cancellation: NativeRuntimeCancellation
    ) async throws -> (receipt: NativeProcessReceipt, diagnostics: String) {
        activeCancellations[operationID] = cancellation
        defer { activeCancellations[operationID] = nil }

        if let workerPin = try Self.resolveWorkerPin(manifest: manifest, contents: contents) {
            let output = try await runWorkerCheckCLI(
                workerPin: workerPin,
                bytes: bytes,
                workingDir: descriptor.directory.path,
                cancellation: cancellation
            )
            guard output.ok else {
                throw NativeRuntimeFailure("coreCheckRejected", "NativeCoreWorker --mode check 未通過")
            }
            let receipt = NativeProcessReceipt(
                pid: ProcessInfo.processInfo.processIdentifier,
                instanceID: UUID(),
                executableSHA256: workerPin.sha256,
                cdhash: workerPin.cdhash,
                startedAt: nil,
                bootID: nil,
                inputLength: UInt64(bytes.count),
                inputSHA256: NativeWire.digest(bytes),
                cwd: descriptor.directory,
                exitStatus: 0,
                reaped: true,
                alive: false,
                ready: false
            )
            return (receipt, "NativeCoreWorker check ok (\(output.coreVersion))")
        }

        let process = try NativeCoreProcess(
            codePin: corePin,
            command: "check",
            bytes: bytes,
            directory: descriptor.directory,
            cancellation: cancellation
        )
        checks[operationID] = process
        defer { checks[operationID] = nil }

        do {
            let receipt = try await process.joinCheck()
            guard receipt.exitStatus == 0,
                  receipt.inputLength == descriptor.byteCount,
                  receipt.inputSHA256 == descriptor.coreDigest else {
                throw NativeRuntimeFailure("coreCheckRejected", process.diagnostics)
            }
            return (receipt, process.diagnostics)
        } catch {
            _ = await process.stop()
            throw error
        }
    }

    package func startWorker(
        bytes: Data,
        descriptor: NativeSnapshotDescriptor,
        corePin: NativeCodePin,
        manifest: NativeRuntimeManifest,
        contents: URL?,
        ownerID: UUID,
        tunFD: Int32? = nil,
        cancellation: NativeRuntimeCancellation
    ) async throws -> any NativeWorker {
        if let workerPin = try Self.resolveWorkerPin(manifest: manifest, contents: contents) {
            let claim = try NativeCoreArbiter.shared.reserve(
                session: descriptor.revision.documentID,
                instance: UUID(),
                generation: UUID(),
                backend: "native-core-worker-v1",
                ownerID: ownerID
            )
            let session: CoreWorkerSession
            do {
                session = try CoreWorkerSession.spawn(workerPin: workerPin, directory: descriptor.directory, claim: claim)
            } catch {
                try? NativeCoreArbiter.shared.cancelPreparation(claim)
                throw error
            }
            do {
                _ = try await session.startAndAwaitReady(
                    configuration: bytes,
                    workingDir: descriptor.directory.path,
                    tunFD: tunFD,
                    expectedListeners: descriptor.listeners,
                    cancellation: cancellation
                )
                return session
            } catch {
                let receipt = await session.stop()
                let cause = error as? NativeRuntimeFailure ?? NativeRuntimeFailure("startFailed", String(describing: error))
                let io = session.ioCleanupSnapshot()
                let cleanup = NativeOwnedChildCleanup(
                    spawnState: "spawned",
                    parentOwnWait: receipt.reaped,
                    readerJoined: io.readerJoined,
                    stdinClosed: io.channelClosed,
                    stdoutStderrClosed: io.outputClosed,
                    closeFailures: io.closeFailures,
                    confirmed: session.cleanupConfirmed
                )
                throw NativeWorkerStartFailure(
                    cause: cause,
                    evidence: NativeStartupCleanup(
                        failureCode: cause.code,
                        child: receipt,
                        execution: session.executionBinding(),
                        cleanup: cleanup
                    )
                )
            }
        }

        return try await NativeWorkerStartup.official(
            pin: corePin,
            bytes: bytes,
            descriptor: descriptor,
            cancellation: cancellation,
            ownerID: ownerID
        )
    }

    package func reloadWorker(
        session: CoreWorkerSession,
        bytes: Data,
        descriptor: NativeSnapshotDescriptor,
        manifest: NativeRuntimeManifest,
        contents: URL?,
        tunFD: Int32? = nil,
        cancellation: NativeRuntimeCancellation
    ) async throws -> NativeProcessReceipt {
        guard let workerPin = try Self.resolveWorkerPin(manifest: manifest, contents: contents),
              workerPin.sha256 == session.codePin.sha256,
              workerPin.cdhash == session.codePin.cdhash else {
            throw NativeRuntimeFailure("corePinChanged", "NativeCoreWorker pin 已變更，需完整重啟")
        }
        guard descriptor.directory == session.directory else {
            throw NativeRuntimeFailure("workDirectoryChanged", "工作目錄已變更，需完整重啟")
        }
        return try await session.reloadAndAwaitReady(
            configuration: bytes,
            workingDir: descriptor.directory.path,
            tunFD: tunFD,
            expectedListeners: descriptor.listeners,
            cancellation: cancellation
        )
    }

    private struct WorkerPinCacheKey: Hashable, Sendable {
        let path: String
        let expectedSHA256: String?
    }

    private struct WorkerPinCacheEntry: Sendable {
        let pin: NativeCodePin
        let fingerprint: NativeFileStatFingerprint
    }

    private final class WorkerPinCache: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [WorkerPinCacheKey: WorkerPinCacheEntry] = [:]

        func lookup(_ key: WorkerPinCacheKey) -> WorkerPinCacheEntry? {
            lock.withLock { entries[key] }
        }

        func store(_ key: WorkerPinCacheKey, entry: WorkerPinCacheEntry) {
            lock.withLock {
                if entries.count >= 16 {
                    entries.removeAll(keepingCapacity: true)
                }
                entries[key] = entry
            }
        }

        func invalidate(_ key: WorkerPinCacheKey) {
            lock.withLock { _ = entries.removeValue(forKey: key) }
        }
    }

    private static let workerPinCache = WorkerPinCache()

    package static func resolveWorkerPin(manifest: NativeRuntimeManifest, contents: URL?) throws -> NativeCodePin? {
        guard let contents else { return nil }
        let workerURL = contents.appendingPathComponent("Helpers/NativeCoreWorker")
        let exists = FileManager.default.fileExists(atPath: workerURL.path)
        if !exists {
            if let expected = manifest.workerSHA256, !expected.isEmpty {
                throw NativeRuntimeFailure("workerMissing", "Manifest 指定 workerSHA256 但 Helpers/NativeCoreWorker 不存在")
            }
            return nil
        }
        let key = WorkerPinCacheKey(path: workerURL.standardizedFileURL.path, expectedSHA256: manifest.workerSHA256)
        if let cached = workerPinCache.lookup(key),
           let liveFingerprint = NativeFileStatFingerprint.capture(workerURL),
           liveFingerprint == cached.fingerprint {
            do {
                try cached.pin.revalidate()
                return cached.pin
            } catch {
                workerPinCache.invalidate(key)
            }
        }
        let pin = try NativeCodePin.inspect(workerURL, expectedSHA256: manifest.workerSHA256)
        if let fingerprint = pin.statFingerprint {
            workerPinCache.store(key, entry: WorkerPinCacheEntry(pin: pin, fingerprint: fingerprint))
        }
        return pin
    }

    package func runWorkerCheckCLI(
        workerPin: NativeCodePin,
        bytes: Data,
        workingDir: String,
        cancellation: NativeRuntimeCancellation
    ) async throws -> CoreWireCheckOutput {
        try workerPin.revalidate()
        let task = Task.detached {
            var inPipe: [Int32] = [-1, -1]
            var outPipe: [Int32] = [-1, -1]
            guard Darwin.pipe(&inPipe) == 0, Darwin.pipe(&outPipe) == 0 else {
                if inPipe[0] >= 0 { Darwin.close(inPipe[0]); Darwin.close(inPipe[1]) }
                throw NativeRuntimeFailure("checkPipe", "建立 --mode check pipe 失敗")
            }
            _ = Darwin.fcntl(inPipe[1], F_SETFD, FD_CLOEXEC)
            _ = Darwin.fcntl(inPipe[1], F_SETNOSIGPIPE, 1)
            _ = Darwin.fcntl(outPipe[0], F_SETFD, FD_CLOEXEC)

            var actions: posix_spawn_file_actions_t?
            var attributes: posix_spawnattr_t?
            posix_spawn_file_actions_init(&actions)
            posix_spawnattr_init(&attributes)
            defer {
                posix_spawn_file_actions_destroy(&actions)
                posix_spawnattr_destroy(&attributes)
            }
            posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT))
            posix_spawn_file_actions_adddup2(&actions, inPipe[0], STDIN_FILENO)
            posix_spawn_file_actions_adddup2(&actions, outPipe[1], STDOUT_FILENO)
            posix_spawn_file_actions_adddup2(&actions, outPipe[1], STDERR_FILENO)

            var args = [workerPin.binary.path, "--mode", "check", "--config", "-"]
            if !workingDir.isEmpty {
                args.append(contentsOf: ["--working-dir", workingDir])
            }
            let cArgs: [UnsafeMutablePointer<CChar>?] = args.map { $0.withCString { strdup($0) } } + [nil]
            defer { for ptr in cArgs where ptr != nil { free(ptr) } }
            let parentEnv = ProcessInfo.processInfo.environment
            let gogc = parentEnv["GOGC"].flatMap { $0.isEmpty ? nil : $0 } ?? "30"
            let gomemlimit = parentEnv["GOMEMLIMIT"].flatMap { $0.isEmpty ? nil : $0 } ?? "112MiB"
            let env = [
                "PATH=/usr/bin:/bin:/usr/sbin:/sbin",
                "HOME=\(NSHomeDirectory())",
                "GOGC=\(gogc)",
                "GOMEMLIMIT=\(gomemlimit)"
            ]
            let cEnv: [UnsafeMutablePointer<CChar>?] = env.map { $0.withCString { strdup($0) } } + [nil]
            defer { for ptr in cEnv where ptr != nil { free(ptr) } }

            _ = Darwin.setpriority(PRIO_DARWIN_PROCESS, 0, 0)
            var childPID: pid_t = 0
            let spawnErr = workerPin.binary.path.withCString { pathPtr in
                posix_spawn(&childPID, pathPtr, &actions, &attributes, cArgs, cEnv)
            }
            if spawnErr == 0 && childPID > 0 {
                _ = Darwin.setpriority(PRIO_DARWIN_PROCESS, id_t(childPID), 0)
            }
            Darwin.close(inPipe[0])
            Darwin.close(outPipe[1])
            guard spawnErr == 0, childPID > 0 else {
                Darwin.close(inPipe[1])
                Darwin.close(outPipe[0])
                throw NativeRuntimeFailure("checkSpawn", "啟動 NativeCoreWorker --mode check 失敗：errno \(spawnErr)")
            }

            bytes.withUnsafeBytes { raw in
                var offset = 0
                while offset < raw.count {
                    if cancellation.isCancelled { break }
                    let n = Darwin.write(inPipe[1], raw.baseAddress!.advanced(by: offset), raw.count - offset)
                    if n < 0 && errno == EINTR { continue }
                    guard n > 0 else { break }
                    offset += n
                }
            }
            Darwin.close(inPipe[1])

            var stdoutData = Data()
            var buf = [UInt8](repeating: 0, count: 4096)
            while true {
                if cancellation.isCancelled {
                    Darwin.kill(childPID, SIGTERM)
                    break
                }
                let n = Darwin.read(outPipe[0], &buf, buf.count)
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { break }
                stdoutData.append(contentsOf: buf.prefix(n))
            }
            Darwin.close(outPipe[0])

            var status: Int32 = 0
            while true {
                let r = Darwin.waitpid(childPID, &status, 0)
                if r < 0 && errno == EINTR { continue }
                break
            }
            if cancellation.isCancelled {
                throw NativeRuntimeFailure("cancelled", "NativeCoreWorker check 已取消")
            }
            let exitCode = (status & 0x7f) == 0 ? ((status >> 8) & 0xff) : -1
            guard exitCode == 0 else {
                let text = String(decoding: stdoutData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                throw NativeRuntimeFailure("coreCheckRejected", text.isEmpty ? "NativeCoreWorker --mode check 失敗（exit \(exitCode)）" : text)
            }
            return try JSONDecoder().decode(CoreWireCheckOutput.self, from: stdoutData)
        }
        return try await task.value
    }
}
