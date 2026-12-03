import Foundation
import Darwin
import Security
import TidewayDaemonCore
import NativeRouteBridge
import ProcessIdentityBridge

package struct NativeTUNPeer: Sendable {
    package let id: UUID
    package let uid: UInt32
    package let execution: ProcessExecutionObservation

    package init(id: UUID, uid: UInt32, execution: ProcessExecutionObservation) {
        self.id = id
        self.uid = uid
        self.execution = execution
    }
}

package struct NativeTUNVerifiedCheck: Equatable, Sendable {
    package let digest: String
    package let length: Int
    package let workerSHA256: String
    package let workerCDHash: String
    package let workingDir: String
    package let verifiedAt: Date
}

package struct NativeTUNBoundedDiagnosticLog: Sendable {
    package let url: URL
    package let maxBytes: Int

    private let lock = NSLock()

    package init(url: URL, maxBytes: Int = 1_048_576) {
        self.url = url
        self.maxBytes = max(256, maxBytes)
    }

    package func record(
        event: String,
        outcome: String,
        durationMs: Int? = nil,
        code: String? = nil,
        message: String? = nil,
        details: [(String, String)] = [],
        stderrTail: String? = nil,
        at timestamp: Date = Date()
    ) {
        let line = Self.formatEntry(
            event: event,
            outcome: outcome,
            durationMs: durationMs,
            code: code,
            message: message,
            details: details,
            stderrTail: stderrTail,
            at: timestamp,
            maxBytes: maxBytes
        )
        appendBounded(Data(line.utf8))
    }

    private static func formatEntry(
        event: String,
        outcome: String,
        durationMs: Int?,
        code: String?,
        message: String?,
        details: [(String, String)],
        stderrTail: String?,
        at timestamp: Date,
        maxBytes: Int
    ) -> String {
        var parts: [String] = [
            formatTimestamp(timestamp),
            "event=\(sanitizeToken(event))",
            "outcome=\(sanitizeToken(outcome))"
        ]
        if let durationMs {
            parts.append("duration_ms=\(max(0, durationMs))")
        }
        if let code, !code.isEmpty {
            parts.append("code=\(sanitizeToken(code))")
        }
        for (key, value) in details where !key.isEmpty && !value.isEmpty {
            parts.append("\(sanitizeToken(key))=\(sanitizeInline(value, maxChars: 128))")
        }
        if let message, !message.isEmpty {
            parts.append("message=\"\(sanitizeInline(message, maxChars: 512))\"")
        }
        if let stderrTail {
            let trimmed = stderrTail.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let tailLimit = min(2048, max(128, maxBytes / 2))
                let tail = tailUTF8(trimmed, maxUTF8Bytes: tailLimit)
                parts.append("stderr_tail=\"\(sanitizeInline(tail, maxChars: tailLimit))\"")
            }
        }
        return parts.joined(separator: " ") + "\n"
    }

    private static func formatTimestamp(_ date: Date) -> String {
        let rawSeconds = date.timeIntervalSince1970
        let safeSeconds = rawSeconds.isFinite ? rawSeconds : 0
        let totalMs = Int64((safeSeconds * 1000.0).rounded())
        var sec = time_t(totalMs / 1000)
        var ms = Int(totalMs % 1000)
        if ms < 0 {
            ms += 1000
            sec -= 1
        }
        var tmVal = tm()
        gmtime_r(&sec, &tmVal)
        return String(
            format: "%04d-%02d-%02dT%02d:%02d:%02d.%03dZ",
            Int(tmVal.tm_year) + 1900,
            Int(tmVal.tm_mon) + 1,
            Int(tmVal.tm_mday),
            Int(tmVal.tm_hour),
            Int(tmVal.tm_min),
            Int(tmVal.tm_sec),
            ms
        )
    }

    private static func sanitizeToken(_ raw: String) -> String {
        let cleaned = raw.unicodeScalars.map { scalar -> Character in
            if scalar.value < 0x20 || scalar.value == 0x7f || scalar == " " {
                return "_"
            }
            return Character(scalar)
        }
        let s = String(cleaned)
        return s.count > 64 ? String(s.prefix(64)) : s
    }

    private static func sanitizeInline(_ raw: String, maxChars: Int) -> String {
        var out = String()
        out.reserveCapacity(min(raw.count, maxChars))
        for scalar in raw.unicodeScalars {
            if out.count >= maxChars { break }
            switch scalar.value {
            case 0x0A, 0x0D:
                out.append(" | ")
            case 0x22:
                out.append("'")
            case 0x00..<0x20, 0x7F:
                out.append(" ")
            default:
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    private static func tailUTF8(_ raw: String, maxUTF8Bytes: Int) -> String {
        let utf8 = raw.utf8
        guard utf8.count > maxUTF8Bytes else { return raw }
        var start = utf8.index(utf8.endIndex, offsetBy: -maxUTF8Bytes)
        while start < utf8.endIndex, (utf8[start] & 0xC0) == 0x80 {
            start = utf8.index(after: start)
        }
        return String(decoding: utf8[start...], as: UTF8.self)
    }

    private func appendBounded(_ rawEntry: Data) {
        guard !rawEntry.isEmpty else { return }
        let entry: Data
        if rawEntry.count > maxBytes {
            let keep = max(1, maxBytes - 1)
            let suffix = Data(rawEntry.suffix(keep))
            if suffix.last == 0x0A {
                entry = suffix
            } else {
                entry = Data(rawEntry.suffix(max(1, maxBytes - 1))) + Data("\n".utf8)
            }
        } else {
            entry = rawEntry
        }

        lock.lock()
        defer { lock.unlock() }

        let path = url.path
        var st = stat()
        if lstat(path, &st) == 0 {
            guard (st.st_mode & S_IFMT) == S_IFREG else {
                return
            }
            let currentSize = Int(clamping: st.st_size)
            if currentSize + entry.count > maxBytes {
                let budgetForOld = max(0, min(maxBytes / 2, maxBytes - entry.count))
                var keptOld = Data()
                if budgetForOld > 0 {
                    let rfd = Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
                    if rfd >= 0 {
                        defer { Darwin.close(rfd) }
                        let readLen = min(currentSize, budgetForOld)
                        if readLen > 0, lseek(rfd, off_t(currentSize - readLen), SEEK_SET) >= 0 {
                            var buf = [UInt8](repeating: 0, count: readLen)
                            let n = Darwin.read(rfd, &buf, readLen)
                            if n > 0 {
                                var slice = Data(buf.prefix(n))
                                if let nl = slice.firstIndex(of: 0x0A), slice.index(after: nl) < slice.endIndex {
                                    slice = Data(slice.suffix(from: slice.index(after: nl)))
                                }
                                keptOld = slice
                            }
                        }
                    }
                }
                let combined = keptOld + entry
                let wfd = Darwin.open(path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0o600)
                guard wfd >= 0 else { return }
                defer { Darwin.close(wfd) }
                Self.writeAllBestEffort(combined, to: wfd)
                return
            }
        }

        let fd = Darwin.open(path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return }
        defer { Darwin.close(fd) }
        var openStat = stat()
        guard fstat(fd, &openStat) == 0, (openStat.st_mode & S_IFMT) == S_IFREG else { return }
        Self.writeAllBestEffort(entry, to: fd)
    }

    private static func writeAllBestEffort(_ data: Data, to fd: Int32) {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < raw.count {
                let n = Darwin.write(fd, base.advanced(by: offset), raw.count - offset)
                if n < 0 {
                    if errno == EINTR { continue }
                    return
                }
                if n == 0 { return }
                offset += n
            }
        }
    }
}

package actor NativeTUNService {
    package nonisolated static let verifiedCheckTTLSeconds: TimeInterval = 120
    package nonisolated static let heartbeatTimeoutSeconds: TimeInterval = 45.0
    package nonisolated let instance = UUID()
    let contents: URL
    package nonisolated let root: URL
    let core: NativeCodePin
    let network: NativeTUNNetwork
    package nonisolated let diagnosticLog: NativeTUNBoundedDiagnosticLog

    private let manifest: NativeRuntimeManifest
    private let localTrust: NativeLocalInstallation.Trust?
    private let coreLifecycle = CoreLifecycleCoordinator()

    private var lossMonitors: [UUID: NativeAgentLossRecovery] = [:]
    private var peers: [UUID: NativeTUNPeer] = [:]
    private var disconnectedPeers: Set<UUID> = []
    private var disconnectedPeerOrder: [UUID] = []
    private var journal: NativeTUNJournal?
    private var recoverySnapshot: TUNRecoverySnapshot?
    private var activeWorker: (any NativeWorker)?
    private var activeUTun: OwnedUTunHandle?
    private var retiredCore: NativeCoreProcess?
    private var owner: UUID?
    private var sessions: [UUID: UUID] = [:]
    private var peerAgentSockets: [UUID: Int32] = [:]
    private var upload: (session: UUID, digest: String, length: Int, bytes: Data)?
    private var lastVerifiedCheck: NativeTUNVerifiedCheck?
    private let uptimeClock: @Sendable () -> TimeInterval
    private let wallClock: @Sendable () -> Date
    private var busy = false
    private var recovered = false
    private var stopping = false
    private var lastHeartbeatUptime: TimeInterval
    private var lastTickUptime: TimeInterval
    private var lastTickWallTime: Date
    private var wakeGraceUntilUptime: TimeInterval
    private var lastPeerAlivePreservedLogUptime: TimeInterval?
    package nonisolated static let pfAnchorCacheTTLSeconds: TimeInterval = 300.0
    package nonisolated static let workerObserveFallbackSeconds: TimeInterval = 30.0

    private struct PFAnchorCacheEntry {
        let workerID: UUID
        let utunName: String
        let intact: Bool
        let checkedUptime: TimeInterval
    }

    private var pfAnchorCache: PFAnchorCacheEntry?
    private var lastWorkerObservedUptime: TimeInterval = 0
    private var routeDirty: Bool = true
    private var workerExitSource: DispatchSourceProcess?
    private var routeMonitorSource: DispatchSourceRead?
    private var routeMonitorFD: Int32 = -1
    private var routeDebounceTask: Task<Void, Never>?
    private var admission: NativeTUNAdmission?
    private var stopTask: Task<Void, Never>?

    package init(
        contents: URL,
        root: URL,
        core: NativeCodePin,
        verifiedLocalTrust: NativeLocalInstallation.Trust? = nil,
        diagnosticLogURL: URL? = nil,
        diagnosticLogMaxBytes: Int = 1_048_576,
        uptimeClock: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        wallClock: @escaping @Sendable () -> Date = { Date() }
    ) throws {
        let preparedNetwork = try NativeTUNNetwork(root: root)
        let installed: NativeLocalInstallation.Trust?
        if let verifiedLocalTrust {
            installed = verifiedLocalTrust
        } else {
            installed = NativeLocalInstallation.isLocalContents(contents) ? try NativeLocalInstallation.verify(contents: contents) : nil
        }
        let initialUptime = uptimeClock()
        let initialWall = wallClock()
        self.contents = contents
        self.root = root
        self.core = core
        self.network = preparedNetwork
        self.diagnosticLog = NativeTUNBoundedDiagnosticLog(
            url: diagnosticLogURL ?? root.appendingPathComponent("tun-helper-diagnostics.log"),
            maxBytes: diagnosticLogMaxBytes
        )
        self.manifest = try NativeRuntimeManifest.load(contents: contents)
        self.localTrust = installed
        self.journal = try preparedNetwork.load()
        self.recoverySnapshot = try preparedNetwork.loadRecoverySnapshot()
        self.uptimeClock = uptimeClock
        self.wallClock = wallClock
        self.lastHeartbeatUptime = initialUptime
        self.lastTickUptime = initialUptime
        self.lastTickWallTime = initialWall
        self.wakeGraceUntilUptime = initialUptime
    }

    private static func elapsedMilliseconds(since start: ContinuousClock.Instant) -> Int {
        let duration = ContinuousClock.now - start
        let seconds = Double(duration.components.seconds)
        let attoseconds = Double(duration.components.attoseconds)
        return max(0, Int((seconds * 1000.0 + attoseconds / 1e15).rounded()))
    }

    /// OOM safety invariant: `--mode check` MUST execute in a short-lived isolated child process
    /// rather than instantiating a second `box.New()` inside a live `NativeCoreWorker` holding large
    /// rule-sets. Reuse is only permitted when digest, length, worker SHA256/CDHash, and (unless
    /// strictly remote-only verified) workingDir all match within `verifiedCheckTTLSeconds` (120s).
    package func canReuseVerifiedCheck(
        digest: String,
        length: Int,
        workerSHA256: String,
        workerCDHash: String,
        workingDir: String,
        allowAnyWorkingDirForRemoteOnly: Bool = false,
        now: Date = Date()
    ) -> Bool {
        guard let cached = lastVerifiedCheck else { return false }
        guard cached.workerSHA256 == workerSHA256, cached.workerCDHash == workerCDHash else {
            lastVerifiedCheck = nil
            return false
        }
        guard cached.digest == digest,
              cached.length == length,
              (allowAnyWorkingDirForRemoteOnly || cached.workingDir == workingDir) else {
            return false
        }
        let age = now.timeIntervalSince(cached.verifiedAt)
        return age >= 0 && age <= Self.verifiedCheckTTLSeconds
    }

    package func recordVerifiedCheck(
        digest: String,
        length: Int,
        workerSHA256: String,
        workerCDHash: String,
        workingDir: String,
        verifiedAt: Date = Date()
    ) {
        lastVerifiedCheck = NativeTUNVerifiedCheck(
            digest: digest,
            length: length,
            workerSHA256: workerSHA256,
            workerCDHash: workerCDHash,
            workingDir: workingDir,
            verifiedAt: verifiedAt
        )
    }

    package func clearVerifiedCheck() {
        lastVerifiedCheck = nil
    }

    private static func extractFailure(_ error: Error) -> NativeRuntimeFailure {
        (error as? NativeCorePreparationFailure)?.cause
            ?? (error as? NativeRuntimeFailure)
            ?? .init("tunHelperFailure", String(describing: error))
    }

    // MARK: - Startup & Deterministic Crash Recovery

    package func recover() async {
        guard !recovered else { return }
        let recoverStart = ContinuousClock.now
        var hadRecoveryWork = false
        var recoverOutcome = "ok"
        var recoverCode: String?
        var recoverMessage: String?
        busy = true
        defer {
            busy = false
            recovered = true
            if hadRecoveryWork || recoverOutcome != "ok" {
                diagnosticLog.record(
                    event: "recover",
                    outcome: recoverOutcome,
                    durationMs: Self.elapsedMilliseconds(since: recoverStart),
                    code: recoverCode,
                    message: recoverMessage,
                    details: [
                        ("journal_phase", journal?.phase ?? "none"),
                        ("cleaned", cleanupConfirmed ? "true" : "false")
                    ]
                )
            }
            if let localTrust, cleanupConfirmed {
                try? NativeLocalInstallation.announceRecoveryReady(localTrust, instance: instance)
            }
        }

        if var record = journal,
           !(["restored", "restoredPreservingExternal"].contains(record.phase) && NativeTUNReconcile.workerStopped(record.worker)) {
            hadRecoveryWork = true
            do {
                if let old = record.worker, !NativeTUNReconcile.workerStopped(old) {
                    try await terminateRecordedPID(old.pid, receipt: old)
                }
                if var stopped = record.worker {
                    stopped.alive = false
                    stopped.ready = false
                    stopped.reaped = true
                    record.worker = stopped
                }
                guard NativeTUNReconcile.workerStopped(record.worker) else {
                    throw NativeRuntimeFailure("tunWorkerStopUnknown", "舊核心尚未確認停止；保留 journal")
                }
                record = try network.restore(record)
                journal = record
            } catch {
                record.phase = "recoveryRequired"
                record.failures.append(String(describing: error))
                journal = record
                try? network.save(record)
                recoverOutcome = "failed"
                let failure = Self.extractFailure(error)
                recoverCode = failure.code
                recoverMessage = failure.message
            }
        }

        if let snapshot = recoverySnapshot, !snapshot.cleaned {
            hadRecoveryWork = true
            do {
                if let pid = snapshot.workerPID, pid > 0, (kill(pid, 0) == 0 || errno != ESRCH) {
                    if let old = journal?.worker, old.pid == pid {
                        try await terminateRecordedPID(pid, receipt: old)
                    } else {
                        let pin = try CoreLifecycleCoordinator.resolveWorkerPin(manifest: manifest, contents: contents) ?? core
                        let observed = try ProcessExecutionObservation.observe(
                            pid: pid,
                            expectedUID: 0,
                            expectedExecutable: pin.binary,
                            expectedSHA256: pin.sha256,
                            expectedCDHash: pin.cdhash,
                            expectedRequirement: pin.requirement
                        )
                        try observed.revalidate()
                        guard kill(pid, SIGKILL) == 0 else {
                            throw NativeRuntimeFailure("recoveryKillFailed", "無法終止核定舊核心")
                        }
                        let end = Date().addingTimeInterval(5)
                        while Date() < end, kill(pid, 0) == 0 {
                            try? await Task.sleep(for: .milliseconds(25))
                        }
                        guard kill(pid, 0) != 0, errno == ESRCH else {
                            throw NativeRuntimeFailure("recoveryWorkerAlive", "舊 root 核心 PID 尚未消失；保留回復快照")
                        }
                    }
                }
                try await restoreAndPersistSnapshotAsync(snapshot, reason: "startup recovery")
            } catch {
                var failed = snapshot
                failed.reason = "recoveryRequired: \(error)"
                recoverySnapshot = failed
                try? network.saveRecoverySnapshot(failed)
                recoverOutcome = "failed"
                let failure = Self.extractFailure(error)
                recoverCode = failure.code
                recoverMessage = failure.message
            }
        }
    }

    private func restoreAndPersistSnapshotAsync(_ snapshot: TUNRecoverySnapshot, reason: String) async throws {
        let restoredSnapshot = try await network.restoreRecoverySnapshotAsync(snapshot, reason: reason, persistCleaned: false)
        if !restoredSnapshot.preserved.isEmpty, var record = journal {
            for key in restoredSnapshot.preserved where !record.preserved.contains(key) {
                record.preserved.append(key)
            }
            if record.phase == "restored" && !record.preserved.isEmpty {
                record.phase = "restoredPreservingExternal"
            }
            try network.save(record)
            journal = record
        }
        try network.saveRecoverySnapshot(restoredSnapshot)
        recoverySnapshot = restoredSnapshot
    }

    private func terminateRecordedPID(_ pid: Int32, receipt: NativeProcessReceipt) async throws {
        guard kill(pid, 0) == 0 || errno != ESRCH else { return }
        let pin = receipt.executableSHA256 == core.sha256
            ? core
            : try CoreLifecycleCoordinator.resolveWorkerPin(manifest: manifest, contents: contents) ?? core
        let observed = try ProcessExecutionObservation.observe(
            pid: pid,
            expectedUID: 0,
            expectedExecutable: pin.binary,
            expectedSHA256: pin.sha256,
            expectedCDHash: pin.cdhash,
            expectedRequirement: pin.requirement
        )
        guard observed.identity.startedAt == receipt.startedAt,
              observed.identity.bootID == receipt.bootID else {
            throw NativeRuntimeFailure("recoveryWorkerMismatch", "舊 worker execution 已變更；不向該 PID 發送訊號")
        }
        try observed.revalidate()
        guard kill(pid, SIGKILL) == 0 else {
            throw NativeRuntimeFailure("recoveryKillFailed", "無法終止核定舊核心")
        }
        let end = Date().addingTimeInterval(5)
        while Date() < end, kill(pid, 0) == 0 {
            try? await Task.sleep(for: .milliseconds(25))
        }
        guard kill(pid, 0) != 0, errno == ESRCH else {
            throw NativeRuntimeFailure("recoveryWorkerAlive", "舊 root 核心 PID 尚未消失；保留回復 journal")
        }
    }

    // MARK: - Observation & Heartbeat Maintenance

    private func observeWorker() throws {
        guard let worker = activeWorker, var record = journal, worker.running else { return }
        let pid = worker.receipt().pid
        var raw = XTUtun()
        let lookup = xt_owned_utun(pid, &raw)
        if lookup != 0 {
            if record.ownedInterface != nil {
                throw NativeRuntimeFailure("tunOwnershipUnavailable", "root 核心已失去核定 utun FD（errno \(lookup)）")
            }
            // CoreWorkerSession owns the pre-allocated kernel control FD in child;
            // fall back to recovery snapshot interface verification only before a real FD is observed.
            if let snap = recoverySnapshot, let name = snap.utunName, let index = snap.utunIndex, index > 0 {
                let interface = NativeTUNInterface(
                    name: name,
                    index: index,
                    fd: -1,
                    unit: name.hasPrefix("utun") ? (UInt32(name.dropFirst(4)) ?? 0) + 1 : 0,
                    socketDigest: NativeWire.digest(Data(name.utf8))
                )
                record.ownedInterface = interface
                record.worker = worker.receipt()
                journal = try network.observe(record)
                return
            }
            throw NativeRuntimeFailure("tunOwnershipUnavailable", "root 核心尚未擁有有效 utun FD（errno \(lookup)）")
        }
        let name = withUnsafeBytes(of: raw.name) {
            String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        let interface = NativeTUNInterface(
            name: name,
            index: raw.index,
            fd: raw.fd,
            unit: raw.unit,
            socketDigest: NativeWire.digest(withUnsafeBytes(of: raw.socket) { Data($0) })
        )
        if let previous = record.ownedInterface, !previous.acceptsTransition(to: interface) {
            throw NativeRuntimeFailure("tunFDChanged", "核定核心的 utun FD／unit／socket 身分變更")
        }
        guard record.plan.interfaceName == nil || record.plan.interfaceName == interface.name else {
            throw NativeRuntimeFailure("tunInterfaceChanged", "實際 utun 與原生欄位不同")
        }
        record.ownedInterface = interface
        record.worker = worker.receipt()
        journal = try network.observe(record)

        if var snap = recoverySnapshot, !snap.cleaned {
            snap.utunName = interface.name
            snap.utunIndex = interface.index
            snap.appliedRoutes = journal?.applied ?? []
            snap.workerPID = record.worker?.pid
            snap.workerInstanceID = record.worker?.instanceID
            if snap != recoverySnapshot {
                recoverySnapshot = snap
                try? network.saveRecoverySnapshot(snap)
            }
        }
    }

    private nonisolated static func makeWorkerExitSource(
        pid: Int32,
        workerID: UUID,
        owner: NativeTUNService
    ) -> any DispatchSourceProcess {
        let procSource = DispatchSource.makeProcessSource(
            identifier: pid,
            eventMask: .exit,
            queue: DispatchQueue.global(qos: .utility)
        )
        procSource.setEventHandler { [weak owner] in
            guard let owner else { return }
            Task { await owner.handleObservedWorkerExitEvent(workerID: workerID) }
        }
        return procSource
    }

    private nonisolated static func makeRouteMonitorSource(
        fd: Int32,
        owner: NativeTUNService
    ) -> any DispatchSourceRead {
        let rSource = DispatchSource.makeReadSource(
            fileDescriptor: fd,
            queue: DispatchQueue.global(qos: .utility)
        )
        // Stable BSD/Darwin <net/route.h> rtm_type constants:
        // RTM_ADD(0x01), RTM_DELETE(0x02), RTM_CHANGE(0x03), RTM_NEWADDR(0x0c), RTM_DELADDR(0x0d), RTM_IFINFO(0x0e).
        let relevantTypes: Set<UInt8> = [0x01, 0x02, 0x03, 0x0c, 0x0d, 0x0e]
        rSource.setEventHandler { [weak owner] in
            var buf = [UInt8](repeating: 0, count: 4096)
            var relevant = false
            while true {
                let n = Darwin.read(fd, &buf, buf.count)
                if n <= 0 { break }
                if n >= 4, relevantTypes.contains(buf[3]) {
                    relevant = true
                }
            }
            if relevant, let owner {
                Task { await owner.markRouteChangedFromKernel() }
            }
        }
        rSource.setCancelHandler {
            Darwin.close(fd)
        }
        return rSource
    }

    private func armKernelEventMonitors(for worker: any NativeWorker) {
        disarmKernelEventMonitors()
        let pid = worker.receipt().pid
        let workerID = worker.instanceID

        // 1. kqueue EVFILT_PROC (NOTE_EXIT) — immediate worker exit detection (<10ms).
        if pid > 0 {
            let procSource = Self.makeWorkerExitSource(pid: pid, workerID: workerID, owner: self)
            procSource.resume()
            workerExitSource = procSource
        }

        // 2. Non-blocking PF_ROUTE raw socket — marks routeDirty on OS route/interface/address changes.
        let fd = Darwin.socket(PF_ROUTE, SOCK_RAW, 0)
        if fd >= 0 {
            _ = Darwin.fcntl(fd, F_SETFD, FD_CLOEXEC)
            let flags = Darwin.fcntl(fd, F_GETFL, 0)
            if flags >= 0 {
                _ = Darwin.fcntl(fd, F_SETFL, flags | O_NONBLOCK)
            }
            routeMonitorFD = fd
            let rSource = Self.makeRouteMonitorSource(fd: fd, owner: self)
            rSource.resume()
            routeMonitorSource = rSource
        }
    }

    private func disarmKernelEventMonitors() {
        routeDebounceTask?.cancel()
        routeDebounceTask = nil
        workerExitSource?.cancel()
        workerExitSource = nil
        if let source = routeMonitorSource {
            routeMonitorSource = nil
            routeMonitorFD = -1
            source.cancel()
        } else if routeMonitorFD >= 0 {
            Darwin.close(routeMonitorFD)
            routeMonitorFD = -1
        }
    }

    private func handleObservedWorkerExitEvent(workerID: UUID) async {
        guard recovered, !busy, !stopping else { return }
        guard let worker = activeWorker, worker.instanceID == workerID else { return }
        if !worker.running {
            await tick()
        }
    }

    private func markRouteChangedFromKernel() {
        routeDirty = true
        pfAnchorCache = nil
        guard routeDebounceTask == nil else { return }
        routeDebounceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self else { return }
            await self.handleDebouncedRouteChange()
        }
    }

    private func handleDebouncedRouteChange() async {
        routeDebounceTask = nil
        guard recovered, !busy, !stopping, activeWorker?.running == true else { return }
        await tick()
    }

    package func tick() async {
        guard recovered else { return }
        let nowUptime = uptimeClock()
        let nowWall = wallClock()
        let sleepJump = nowWall.timeIntervalSince(lastTickWallTime) - (nowUptime - lastTickUptime)
        lastTickUptime = nowUptime
        lastTickWallTime = nowWall
        if sleepJump > 5.0 {
            pfAnchorCache = nil
            routeDirty = true
            wakeGraceUntilUptime = max(wakeGraceUntilUptime, nowUptime + 20.0)
            diagnosticLog.record(
                event: "sleep_wake_detected",
                outcome: "grace_extended",
                details: [
                    ("sleep_jump_s", String(format: "%.2f", sleepJump)),
                    ("grace_until_uptime", String(format: "%.2f", wakeGraceUntilUptime)),
                    ("lease_active", activeWorker?.running == true ? "true" : "false")
                ],
                at: nowWall
            )
        }
        guard !busy else { return }
        if let worker = activeWorker, worker.running {
            let shouldObserveRoutes = routeDirty
                || (nowUptime - lastWorkerObservedUptime) >= Self.workerObserveFallbackSeconds
            if shouldObserveRoutes {
                do {
                    try observeWorker()
                    routeDirty = false
                    lastWorkerObservedUptime = nowUptime
                } catch {
                    if !busy {
                        let failure = Self.extractFailure(error)
                        let workerDiag = worker.diagnostics
                        let workerPID = worker.receipt().pid
                        diagnosticLog.record(
                            event: "worker_anomaly",
                            outcome: "utun_observation_failed",
                            code: failure.code,
                            message: failure.message,
                            details: [("worker_pid", String(workerPID))],
                            stderrTail: workerDiag,
                            at: wallClock()
                        )
                        await stopLease(reason: "utun observation failed: \(error)")
                    }
                }
            }
            if !busy, activeWorker != nil, let ownerID = owner {
                let monitorLost = lossMonitors[ownerID]?.isLost == true
                let peerInvalid: Bool
                if let registeredPeer = peers[ownerID] {
                    peerInvalid = (try? registeredPeer.execution.revalidateForBoundConnection()) == nil
                } else {
                    peerInvalid = false
                }
                if monitorLost || peerInvalid {
                    let workerDiag = activeWorker?.diagnostics
                    let workerPID = activeWorker?.receipt().pid
                    diagnosticLog.record(
                        event: "worker_anomaly",
                        outcome: "agent_exited",
                        code: "agentLossDetected",
                        message: "authenticated agent exited",
                        details: workerPID.map { [("worker_pid", String($0))] } ?? [],
                        stderrTail: workerDiag,
                        at: wallClock()
                    )
                    await stopLease(reason: "authenticated agent exited")
                    return
                }
            }
            let checkUptime = uptimeClock()
            if !busy,
               activeWorker != nil,
               checkUptime >= wakeGraceUntilUptime,
               (checkUptime - lastHeartbeatUptime) > Self.heartbeatTimeoutSeconds {
                let ownerID = owner
                let isOwnerPeerLive: Bool
                if let ownerID,
                   lossMonitors[ownerID]?.isLost != true,
                   let registeredPeer = peers[ownerID],
                   (try? registeredPeer.execution.revalidateForBoundConnection()) != nil {
                    isOwnerPeerLive = true
                } else {
                    isOwnerPeerLive = false
                }
                if isOwnerPeerLive {
                    if lastPeerAlivePreservedLogUptime == nil || (checkUptime - lastPeerAlivePreservedLogUptime!) >= 30.0 {
                        lastPeerAlivePreservedLogUptime = checkUptime
                        let workerPID = activeWorker?.receipt().pid
                        var details: [(String, String)] = [
                            ("heartbeat_age_s", String(format: "%.1f", checkUptime - lastHeartbeatUptime))
                        ]
                        if let workerPID {
                            details.append(("worker_pid", String(workerPID)))
                        }
                        if let ownerID, let registeredPeer = peers[ownerID] {
                            details.append(("agent_pid", String(registeredPeer.execution.identity.pid)))
                        }
                        diagnosticLog.record(
                            event: "heartbeat_grace",
                            outcome: "peer_alive_preserved",
                            message: "agent heartbeat delayed but authenticated agent and core are still alive; preserving TUN lease",
                            details: details,
                            at: wallClock()
                        )
                    }
                    return
                }
                let workerDiag = activeWorker?.diagnostics
                let workerPID = activeWorker?.receipt().pid
                diagnosticLog.record(
                    event: "worker_anomaly",
                    outcome: "heartbeat_lost",
                    code: "tunHeartbeatLost",
                    message: "agent heartbeat lost",
                    details: workerPID.map { [("worker_pid", String($0))] } ?? [],
                    stderrTail: workerDiag,
                    at: wallClock()
                )
                await stopLease(reason: "agent heartbeat lost")
            }
        } else if let deadWorker = activeWorker, !busy {
            let receipt = deadWorker.receipt()
            diagnosticLog.record(
                event: "worker_anomaly",
                outcome: "worker_exited",
                code: "rootCoreExited",
                message: "root core exited unexpectedly",
                details: [
                    ("worker_pid", String(receipt.pid)),
                    ("exit_status", receipt.exitStatus.map(String.init) ?? "none")
                ],
                stderrTail: deadWorker.diagnostics,
                at: wallClock()
            )
            await stopLease(reason: "root core exited")
        }
    }

    package func installTestLeaseForTesting(
        worker: any NativeWorker,
        owner: UUID = UUID(),
        session: UUID = UUID(),
        peer: NativeTUNPeer? = nil,
        markRecovered: Bool = true
    ) {
        let nowUptime = uptimeClock()
        let nowWall = wallClock()
        self.activeWorker = worker
        self.owner = owner
        self.sessions[owner] = session
        if let peer {
            self.peers[owner] = peer
        }
        self.lastHeartbeatUptime = nowUptime
        self.lastTickUptime = nowUptime
        self.lastTickWallTime = nowWall
        self.wakeGraceUntilUptime = nowUptime
        self.lastPeerAlivePreservedLogUptime = nil
        if markRecovered {
            self.recovered = true
        }
    }

    package func evaluateHeartbeatTickForTesting() async {
        await tick()
    }

    package func recordWakeNotifyForTesting(graceSeconds: TimeInterval = 20.0) {
        let nowUptime = uptimeClock()
        wakeGraceUntilUptime = max(wakeGraceUntilUptime, nowUptime + graceSeconds)
        if activeWorker?.running == true {
            lastHeartbeatUptime = nowUptime
        }
    }

    package func buildHealthReport(
        nowUptime: TimeInterval,
        pfAnchorIntactOverride: Bool? = nil
    ) -> (report: NativeTUNHealthReport, stage: String) {
        let wakeGraceActive = nowUptime < wakeGraceUntilUptime
        if let record = journal, record.phase == "active" || activeWorker != nil {
            let workerPID: Int32
            if let worker = activeWorker {
                workerPID = worker.running ? worker.receipt().pid : 0
            } else {
                workerPID = 0
            }
            var report = network.auditActiveState(
                journal: record,
                workerPID: workerPID,
                wakeGraceActive: wakeGraceActive,
                pfAnchorIntactOverride: pfAnchorIntactOverride
            )
            report.leaseActive = activeWorker != nil
                && record.phase == "active"
                && recoverySnapshot?.cleaned != true
            return (report, report.isFullyHealthy ? "active" : "degraded")
        } else {
            let idleReport = NativeTUNHealthReport(
                helperReachable: true,
                leaseActive: false,
                workerAlive: activeWorker?.running == true,
                utunFDOwned: false,
                utunInterfaceUp: false,
                utunAddressMatched: false,
                routesIntact: false,
                dnsIntact: false,
                pfAnchorIntact: false,
                networkScopeChanged: false,
                otherVPNConflict: false,
                utunName: nil,
                missingRouteKeys: [],
                repairedComponents: [],
                wakeGraceActive: wakeGraceActive,
                detail: "no active TUN lease"
            )
            return (idleReport, journal?.phase ?? "idle")
        }
    }

    package func evaluateHealthForTesting() -> NativeTUNHealthReport {
        buildHealthReport(nowUptime: uptimeClock()).report
    }

    package var hasActiveWorkerForTesting: Bool {
        activeWorker != nil
    }

    package var isWakeGraceActiveForTesting: Bool {
        uptimeClock() < wakeGraceUntilUptime
    }

    // MARK: - Agent-Loss, Disconnect & Shutdown

    private func recordDisconnectedPeer(_ id: UUID) {
        if disconnectedPeers.insert(id).inserted {
            disconnectedPeerOrder.append(id)
            if disconnectedPeerOrder.count > 256 {
                let evicted = disconnectedPeerOrder.removeFirst()
                disconnectedPeers.remove(evicted)
            }
        }
    }

    package var activePeerCountForTesting: Int { peers.count }
    package var activeLossMonitorCountForTesting: Int { lossMonitors.count }
    package var activeSessionCountForTesting: Int { sessions.count }

    package func registerPeerMonitor(_ peer: NativeTUNPeer, recovery: NativeAgentLossRecovery) {
        guard !stopping, !disconnectedPeers.contains(peer.id) else {
            recovery.disarm()
            return
        }
        peers[peer.id] = peer
        lossMonitors[peer.id] = recovery
    }

    package func rollbackAgentLoss(peerID: UUID, reason: String) async -> (fds: Bool, network: Bool, pf: Bool, binding: NativeExecutionBinding?) {
        await stopLease(reason: "agent loss: " + reason)
        let journalOK = journal.map { ["restored", "restoredPreservingExternal"].contains($0.phase) } ?? true
        let snapshotOK = recoverySnapshot?.cleaned ?? true
        return (fds: activeWorker == nil && upload == nil && activeUTun == nil, network: journalOK && snapshotOK, pf: snapshotOK, binding: nil)
    }

    package func registerOriginAgentSocket(_ fd: Int32, for peerID: UUID, session: UUID) -> Bool {
        guard fd >= 0, !stopping, !disconnectedPeers.contains(peerID), sessions[peerID] == session else { return false }
        var st = stat()
        guard Darwin.fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFSOCK else { return false }
        let dupFD = Darwin.fcntl(fd, F_DUPFD_CLOEXEC, 5)
        guard dupFD >= 0 else { return false }
        if let prior = peerAgentSockets.removeValue(forKey: peerID), prior >= 0 {
            Darwin.close(prior)
        }
        peerAgentSockets[peerID] = dupFD
        return true
    }

    package func hasOriginAgentSocket(for peerID: UUID) -> Bool {
        peerAgentSockets[peerID] != nil
    }

    package var registeredOriginAgentSocketCount: Int {
        peerAgentSockets.count
    }

    package func disconnected(_ id: UUID) async {
        recordDisconnectedPeer(id)
        peers[id] = nil
        if let monitor = lossMonitors.removeValue(forKey: id) {
            if !stopping {
                _ = await monitor.handleLoss(reason: "authenticated agent disconnected")
            } else {
                monitor.disarm()
            }
        }
        sessions[id] = nil
        if let agentFD = peerAgentSockets.removeValue(forKey: id), agentFD >= 0 {
            Darwin.close(agentFD)
        }
        if owner == id {
            await stopLease(reason: "authenticated agent disconnected")
        }
    }

    package func shutdown() async {
        stopping = true
        for monitor in lossMonitors.values { monitor.disarm() }
        lossMonitors.removeAll()
        peers.removeAll()
        for (_, agentFD) in peerAgentSockets where agentFD >= 0 {
            Darwin.close(agentFD)
        }
        peerAgentSockets.removeAll()
        await stopLease(reason: "helper terminating")
    }

    package func shutdownConfirmed() async -> Bool {
        await shutdown()
        return cleanupConfirmed
    }

    private var cleanupConfirmed: Bool {
        retiredCore == nil
            && activeUTun == nil
            && NativeTUNReconcile.cleanupConfirmed(
                recovered: recovered,
                activeWorker: activeWorker != nil,
                upload: upload != nil,
                admissionReady: admission == nil || (admission!.cancellation.isCancelled && admission!.joined),
                journal: journal,
                snapshot: recoverySnapshot
            )
    }

    private func stopLease(reason: String, forceFastWorkerStop: Bool = false) async {
        if let stopTask {
            await stopTask.value
            return
        }
        let task = Task { await self.finishStopLease(reason: reason, forceFastWorkerStop: forceFastWorkerStop) }
        stopTask = task
        await task.value
        stopTask = nil
    }

    private func finishStopLease(reason: String, forceFastWorkerStop: Bool) async {
        // Never allow a racing shutdown to recover an incomplete startup journal.
        guard recovered else { return }
        let stopStart = ContinuousClock.now
        var stopOutcome = "ok"
        var stopCode: String?
        var stopMessage: String?
        var workerPID: pid_t?
        var workerExitStatus: Int32?
        var workerStderrTail: String?

        disarmKernelEventMonitors()
        pfAnchorCache = nil
        routeDirty = true
        clearVerifiedCheck()
        owner = nil
        upload = nil

        defer {
            let postPhase = journal?.phase ?? (recoverySnapshot?.cleaned == false ? "dirty" : "idle")
            var details: [(String, String)] = [
                ("reason", reason),
                ("fast_stop", forceFastWorkerStop ? "true" : "false"),
                ("journal_phase", postPhase),
                ("cleaned", cleanupConfirmed ? "true" : "false")
            ]
            if let workerPID {
                details.append(("worker_pid", String(workerPID)))
            }
            if let workerExitStatus {
                details.append(("exit_status", String(workerExitStatus)))
            }
            diagnosticLog.record(
                event: "stop",
                outcome: stopOutcome,
                durationMs: Self.elapsedMilliseconds(since: stopStart),
                code: stopCode,
                message: stopMessage ?? reason,
                details: details,
                stderrTail: workerStderrTail
            )
        }

        if let worker = activeWorker {
            workerPID = worker.receipt().pid
            if worker.running { try? observeWorker() }
            let joined: NativeProcessReceipt
            if let coreProc = worker as? NativeCoreProcess {
                joined = await coreProc.stopWithoutCoreNetworkClose()
                retiredCore = coreProc
            } else if let sessionWorker = worker as? CoreWorkerSession {
                joined = await sessionWorker.stop(skipGracefulWireStop: forceFastWorkerStop)
            } else {
                joined = await worker.stop()
            }
            workerExitStatus = joined.exitStatus
            workerStderrTail = worker.diagnostics
            if var record = journal {
                record.worker = joined
                record.phase = "workerStopped"
                record.failures.append(reason)
                journal = record
                try? network.save(record)
            }
            activeWorker = nil
        }

        await admission?.cancelAndJoin()
        if let utun = activeUTun, activeWorker == nil, NativeTUNReconcile.workerStopped(journal?.worker) {
            utun.closeFD()
            activeUTun = nil
        }

        if let record = journal {
            guard NativeTUNReconcile.workerStopped(record.worker) else {
                var failed = record
                failed.phase = "recoveryRequired"
                failed.failures.append("核定 journal worker 的停止未確認；不恢復／退出／解除服務")
                journal = failed
                try? network.save(failed)
                stopOutcome = "failed"
                stopCode = "tunWorkerStopUnknown"
                stopMessage = "核定 journal worker 的停止未確認"
                return
            }
            do {
                let restored = try network.restore(record)
                journal = restored
                if let retiredCore {
                    try retiredCore.acceptNetworkReconciliation(restored)
                    self.retiredCore = nil
                }
            } catch {
                var failed = record
                failed.phase = "recoveryRequired"
                failed.failures.append(String(describing: error))
                journal = failed
                try? network.save(failed)
                stopOutcome = "failed"
                let failure = Self.extractFailure(error)
                stopCode = failure.code
                stopMessage = failure.message
            }
        }

        if let snapshot = recoverySnapshot, !snapshot.cleaned {
            do {
                try await restoreAndPersistSnapshotAsync(snapshot, reason: reason)
            } catch {
                var failed = snapshot
                failed.reason = "recoveryRequired: \(error)"
                recoverySnapshot = failed
                try? network.saveRecoverySnapshot(failed)
                stopOutcome = "failed"
                let failure = Self.extractFailure(error)
                stopCode = failure.code
                stopMessage = failure.message
            }
        }
        await network.flushSystemDNSCacheAsync()
    }

    // MARK: - XPC Request Handler

    private func refreshHeartbeatIfOwned(peer: NativeTUNPeer, workerID: UUID) {
        guard !stopping,
              owner == peer.id,
              activeWorker?.instanceID == workerID,
              activeWorker?.running == true,
              (try? verifyPeerBoundConnection(peer)) != nil else {
            return
        }
        lastHeartbeatUptime = uptimeClock()
    }

    private func verifyPeerBoundConnection(_ peer: NativeTUNPeer) throws {
        if let monitor = lossMonitors[peer.id] {
            guard !monitor.isLost else {
                throw NativeRuntimeFailure("agentLossDetected", "Agent process \(monitor.agentPID) has exited or lost connection")
            }
        }
        try peer.execution.revalidateForBoundConnection()
    }

    private func verifyPeerFull(_ peer: NativeTUNPeer) throws {
        if let monitor = lossMonitors[peer.id] {
            try monitor.revalidate()
        } else {
            try peer.execution.revalidate()
        }
    }

    private func dupOwnedUTunFD(_ utun: OwnedUTunHandle) throws -> Int32 {
        let dupFD = Darwin.fcntl(utun.fd, F_DUPFD_CLOEXEC, 3)
        guard dupFD >= 0 else {
            throw NativeRuntimeFailure("tunDescriptorDupFailed", "複製 utun FD 失敗：errno \(errno)")
        }
        return dupFD
    }

    package func handle(_ request: NativeTUNRequest, peer: NativeTUNPeer) async -> NativeTUNResponse {
        let opStart = ContinuousClock.now
        var opDiagLogged = false
        var result = NativeTUNResponse(id: request.id, session: request.session, instance: instance, command: request.command, stage: "rejected")
        do {
            guard !stopping, !disconnectedPeers.contains(peer.id) else {
                throw NativeRuntimeFailure("tunOutcomeUnknown", "agent XPC 連線已中斷；禁止重建 session")
            }
            if peers[peer.id] == nil {
                peers[peer.id] = peer
            }
            try verifyPeerBoundConnection(peer)
            if NativeLocalInstallation.isLocalContents(contents), ["begin", "chunk", "start", "reload", "repair"].contains(request.command) {
                try localTrust?.revalidate()
                if let localTrust { try NativeLocalInstallation.requireCommittedUpdate(localTrust) }
                guard try NativeLocalInstallation.serviceEnabled() else {
                    throw NativeRuntimeFailure("localServiceDisabled", "本機服務已解除或正在停止；不接受新的接管")
                }
            }
            guard request.format == 1, sessions[peer.id] == nil || sessions[peer.id] == request.session else {
                throw NativeRuntimeFailure("tunSessionMismatch", "helper session 不符")
            }

            if request.command == "hello" {
                guard sessions.count < 16 else { throw NativeRuntimeFailure("tunPeerLimit", "helper 連線已滿") }
                sessions[peer.id] = request.session
                result.stage = recovered ? "available" : "reconciling"
            } else {
                guard recovered, request.instance == instance, sessions[peer.id] == request.session else {
                    throw NativeRuntimeFailure("tunHelperGeneration", "helper 重啟／尚未 reconcile；禁止重送變更")
                }

                switch request.command {
                case "status":
                    if owner == peer.id,
                       activeWorker?.running == true,
                       request.worker == nil || request.worker == activeWorker?.instanceID {
                        lastHeartbeatUptime = uptimeClock()
                    }
                    result.stage = journal?.phase ?? (recoverySnapshot?.cleaned == false ? "active" : "idle")

                case "health":
                    let nowUptime = uptimeClock()
                    if owner == peer.id,
                       activeWorker?.running == true,
                       request.worker == nil || request.worker == activeWorker?.instanceID {
                        lastHeartbeatUptime = nowUptime
                    }
                    let utunName = journal?.ownedInterface?.name ?? recoverySnapshot?.utunName
                    let activeWorkerID = activeWorker?.instanceID

                    // Check Layers 1-5 (fast local syscalls) before deciding whether to spawn /sbin/pfctl.
                    let preCheck = buildHealthReport(
                        nowUptime: nowUptime,
                        pfAnchorIntactOverride: true
                    )
                    let layers1To5Drift = preCheck.report.networkScopeChanged
                        || !preCheck.report.routesIntact
                        || !preCheck.report.utunInterfaceUp
                        || !preCheck.report.utunAddressMatched
                        || !preCheck.report.dnsIntact

                    let pfAnchorIntact: Bool
                    if let utunName, !utunName.isEmpty {
                        let canUseCache = request.forcePFCheck != true
                            && !layers1To5Drift
                            && nowUptime >= wakeGraceUntilUptime
                            && pfAnchorCache != nil
                            && pfAnchorCache!.workerID == activeWorkerID
                            && pfAnchorCache!.utunName == utunName
                            && pfAnchorCache!.intact == true
                            && (nowUptime - pfAnchorCache!.checkedUptime) < Self.pfAnchorCacheTTLSeconds
                        if canUseCache {
                            pfAnchorIntact = true
                        } else {
                            let livePF = await network.inspectPFAnchorAsync(utunName: utunName)
                            if let activeWorkerID {
                                pfAnchorCache = PFAnchorCacheEntry(
                                    workerID: activeWorkerID,
                                    utunName: utunName,
                                    intact: livePF,
                                    checkedUptime: uptimeClock()
                                )
                            }
                            pfAnchorIntact = livePF
                        }
                    } else {
                        pfAnchorIntact = false
                    }

                    var finalReport = preCheck.report
                    finalReport.pfAnchorIntact = pfAnchorIntact
                    if !pfAnchorIntact {
                        if let existing = finalReport.detail, !existing.isEmpty {
                            finalReport.detail = existing + "; pfAnchorMissing"
                        } else {
                            finalReport.detail = "pfAnchorMissing"
                        }
                    }
                    result.health = finalReport
                    result.stage = finalReport.isFullyHealthy ? "active" : (journal?.phase == "active" || activeWorker != nil ? "degraded" : (journal?.phase ?? "idle"))

                case "wakeNotify":
                    let nowUptime = uptimeClock()
                    let nowWall = wallClock()
                    pfAnchorCache = nil
                    routeDirty = true
                    wakeGraceUntilUptime = max(wakeGraceUntilUptime, nowUptime + 20.0)
                    if owner == peer.id,
                       activeWorker?.running == true,
                       request.worker == nil || request.worker == activeWorker?.instanceID {
                        lastHeartbeatUptime = nowUptime
                    }
                    diagnosticLog.record(
                        event: "wake_notify",
                        outcome: "ok",
                        details: [
                            ("session", request.session.uuidString),
                            ("grace_until_uptime", String(format: "%.2f", wakeGraceUntilUptime)),
                            ("lease_active", activeWorker?.running == true ? "true" : "false")
                        ],
                        at: nowWall
                    )
                    result.stage = activeWorker?.running == true ? "active" : (journal?.phase ?? "idle")

                case "repair":
                    guard !busy else {
                        throw NativeRuntimeFailure("busy", "helper 正在執行其他變更操作，暫時無法原地修復")
                    }
                    guard owner == peer.id,
                          let worker = activeWorker,
                          worker.running,
                          request.worker == nil || request.worker == worker.instanceID,
                          let currentJournal = journal,
                          currentJournal.sessionID == request.session,
                          currentJournal.phase == "active",
                          var snapshot = recoverySnapshot,
                          !snapshot.cleaned,
                          let utun = activeUTun else {
                        throw NativeRuntimeFailure("tunRepairUnavailable", "目前沒有可原地修復的活躍 TUN 租約")
                    }
                    busy = true
                    defer { busy = false }
                    try verifyPeerFull(peer)

                    let (repairedJournal, repairedSnapshot, repairedComponents) = try await network.repairActiveStateAsync(
                        journal: currentJournal,
                        utun: utun,
                        snapshot: snapshot
                    )
                    snapshot = repairedSnapshot
                    journal = repairedJournal
                    recoverySnapshot = snapshot
                    lastHeartbeatUptime = uptimeClock()

                    let pfOKAfterRepair = await network.inspectPFAnchorAsync(utunName: utun.name)
                    pfAnchorCache = PFAnchorCacheEntry(
                        workerID: worker.instanceID,
                        utunName: utun.name,
                        intact: pfOKAfterRepair,
                        checkedUptime: uptimeClock()
                    )
                    routeDirty = false
                    lastWorkerObservedUptime = uptimeClock()
                    var freshHealth = network.auditActiveState(
                        journal: repairedJournal,
                        workerPID: worker.receipt().pid,
                        wakeGraceActive: uptimeClock() < wakeGraceUntilUptime,
                        pfAnchorIntactOverride: pfOKAfterRepair
                    )
                    freshHealth.leaseActive = true
                    freshHealth.repairedComponents = repairedComponents
                    result.health = freshHealth
                    result.stage = freshHealth.isFullyHealthy ? "active" : "degraded"
                    diagnosticLog.record(
                        event: "repair",
                        outcome: freshHealth.isFullyHealthy ? "ok" : "degraded",
                        durationMs: Self.elapsedMilliseconds(since: opStart),
                        details: [
                            ("session", request.session.uuidString),
                            ("utun", utun.name),
                            ("repaired", repairedComponents.isEmpty ? "none" : repairedComponents.joined(separator: ","))
                        ],
                        at: wallClock()
                    )
                    opDiagLogged = true

                case "begin":
                    guard !busy,
                          upload == nil,
                          let count = request.length, count > 0, count <= 16 * 1024 * 1024,
                          let digest = request.digest,
                          digest.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil else {
                        throw NativeRuntimeFailure("tunAdmissionConflict", "已有接管／未回復狀態，或入場界線不符")
                    }
                    if let targetWorker = request.worker {
                        guard owner == peer.id,
                              let sessionWorker = activeWorker as? CoreWorkerSession,
                              sessionWorker.instanceID == targetWorker,
                              sessionWorker.running,
                              activeUTun != nil,
                              journal?.sessionID == request.session,
                              journal?.phase == "active",
                              recoverySnapshot?.cleaned == false else {
                            throw NativeRuntimeFailure("tunAdmissionConflict", "熱重載上傳與現役 worker／session 狀態不符")
                        }
                    } else {
                        guard activeWorker == nil,
                              owner == nil,
                              activeUTun == nil,
                              NativeTUNReconcile.workerStopped(journal?.worker),
                              journal == nil || ["restored", "restoredPreservingExternal"].contains(journal!.phase),
                              recoverySnapshot == nil || recoverySnapshot!.cleaned else {
                            throw NativeRuntimeFailure("tunAdmissionConflict", "已有接管／未回復狀態，或入場界線不符")
                        }
                        owner = peer.id
                        lossMonitors[peer.id]?.arm()
                    }
                    upload = (request.session, digest, count, Data())
                    result.stage = "uploading"
                    result.nextOffset = 0

                case "chunk":
                    guard owner == peer.id,
                          var current = upload,
                          current.session == request.session,
                          request.digest == current.digest,
                          request.offset == current.bytes.count,
                          let data = request.data,
                          !data.isEmpty,
                          data.count <= NativeTUNWire.page,
                          current.bytes.count + data.count <= current.length else {
                        throw NativeRuntimeFailure("tunUploadIdentity", "root 配置 chunk offset／digest／界線不符")
                    }
                    current.bytes.append(data)
                    upload = current
                    result.nextOffset = current.bytes.count
                    result.stage = "uploading"

                case "start":
                    guard !busy,
                          owner == peer.id,
                          let input = upload,
                          input.session == request.session,
                          input.digest == request.digest,
                          input.bytes.count == input.length,
                          NativeWire.digest(input.bytes) == input.digest else {
                        throw NativeRuntimeFailure("tunSnapshotIdentity", "root check/start 配置身分不符")
                    }
                    busy = true
                    upload = nil
                    let admitted = NativeTUNAdmission()
                    admission = admitted
                    defer {
                        busy = false
                        if admission === admitted { admission = nil }
                    }

                    guard let plan = try NativeTUNPlan.inspect(input.bytes) else {
                        throw NativeRuntimeFailure("tunRequired", "helper 只處理原生 TUN")
                    }
                    try NativeTUNResourceGuard.ensureOnlyRemoteURLs(input.bytes)
                    try core.revalidate()
                    if let monitor = lossMonitors[peer.id] { try monitor.revalidate() } else { try peer.execution.revalidate() }

                    let cwd = root.appendingPathComponent(UUID().uuidString)
                    guard mkdir(cwd.path, 0o700) == 0 else {
                        throw NativeRuntimeFailure("rootSessionConflict", "此 root session 目錄已存在；保留檔案，需要新 session")
                    }
                    let directory = try NativeFiles.directory(cwd)

                    let workerPin = try CoreLifecycleCoordinator.resolveWorkerPin(manifest: manifest, contents: contents)
                    if let workerPin {
                        if canReuseVerifiedCheck(
                            digest: input.digest,
                            length: input.length,
                            workerSHA256: workerPin.sha256,
                            workerCDHash: workerPin.cdhash,
                            workingDir: directory.path,
                            allowAnyWorkingDirForRemoteOnly: true
                        ) {
                            try workerPin.revalidate()
                        } else {
                            clearVerifiedCheck()
                            let checkOutput = try await coreLifecycle.runWorkerCheckCLI(
                                workerPin: workerPin,
                                bytes: input.bytes,
                                workingDir: directory.path,
                                cancellation: admitted.cancellation
                            )
                            guard checkOutput.ok else {
                                throw NativeRuntimeFailure("rootCheckRejected", "NativeCoreWorker --mode check 拒絕配置")
                            }
                            recordVerifiedCheck(
                                digest: input.digest,
                                length: input.length,
                                workerSHA256: workerPin.sha256,
                                workerCDHash: workerPin.cdhash,
                                workingDir: directory.path
                            )
                        }
                    } else {
                        clearVerifiedCheck()
                        let check = try NativeCoreProcess(
                            codePin: core,
                            command: "check",
                            bytes: input.bytes,
                            directory: directory,
                            cancellation: admitted.cancellation
                        )
                        do { try admitted.attach(check) } catch { _ = await check.stop(); throw error }
                        let checked = try await check.joinCheck()
                        guard checked.reaped, checked.exitStatus == 0, checked.inputSHA256 == input.digest, checked.inputLength == input.length else {
                            throw NativeRuntimeFailure("rootCheckRejected", check.diagnostics)
                        }
                    }

                    if let monitor = lossMonitors[peer.id] { try monitor.revalidate() } else { try peer.execution.revalidate() }
                    guard owner == peer.id, admission === admitted, !admitted.cancellation.isCancelled else {
                        throw NativeRuntimeFailure("tunAdmissionCancelled", "agent 入場已取消")
                    }
                    if let localTrust {
                        try NativeLocalInstallation.requireCommittedUpdate(localTrust)
                        guard try NativeLocalInstallation.serviceEnabled() else {
                            throw NativeRuntimeFailure("localServiceDisabled", "本機服務已開始停止；check 完成後不啟動 root 核心")
                        }
                    }

                    // 1. Capture pre-takeover system state and persist atomic dirty snapshot BEFORE mutations.
                    let preparedJournal = try network.prepare(plan: plan, session: request.session, instance: instance, agent: peer.execution.identity)
                    journal = preparedJournal
                    let originalProxies = try network.snapshotSystemProxies()
                    var snapshot = TUNRecoverySnapshot(
                        cleaned: false,
                        sessionID: request.session,
                        helperInstance: instance,
                        dnsKey: preparedJournal.dnsKey,
                        dnsBefore: preparedJournal.dnsBefore,
                        originalProxies: originalProxies,
                        beforeRoutes: preparedJournal.before
                    )
                    try network.saveRecoverySnapshot(snapshot)
                    recoverySnapshot = snapshot

                    do {
                        let startedWorker: any NativeWorker
                        let readyReceipt: NativeProcessReceipt
                        var preparedUTunName: String?
                        var preparedUTunIndex: UInt32?
                        if let workerPin {
                            let originAgentFD = peerAgentSockets[peer.id]
                            if originAgentFD == nil && (NativeLocalInstallation.isLocalContents(contents) || geteuid() == 0) {
                                throw NativeRuntimeFailure("tunOriginAgentSocketMissing", "缺少受信任的 NativeRuntimeAgent originAgent socket (FD 4)")
                            }
                            let utun = try NativeTUNNetwork.allocateOwnedUTun()
                            activeUTun = utun
                            try network.configureOwnedUTun(utun: utun, plan: plan)
                            preparedUTunName = utun.name
                            preparedUTunIndex = utun.index
                            snapshot.utunName = utun.name
                            snapshot.utunIndex = utun.index
                            try network.saveRecoverySnapshot(snapshot)
                            recoverySnapshot = snapshot

                            let sessionWorker = try CoreWorkerSession.spawn(
                                workerPin: workerPin,
                                directory: directory,
                                originAgentFD: originAgentFD
                            )
                            activeWorker = sessionWorker
                            let dupFD = try dupOwnedUTunFD(utun)
                            defer { Darwin.close(dupFD) }
                            readyReceipt = try await sessionWorker.startAndAwaitReady(
                                configuration: input.bytes,
                                workingDir: directory.path,
                                tunFD: dupFD,
                                expectedListeners: request.listeners ?? [],
                                cancellation: admitted.cancellation
                            )
                            guard let workerStatus = sessionWorker.latestStatus,
                                  workerStatus.ownerPrincipalAuthorized,
                                  let pUID = workerStatus.principalUID,
                                  pUID != 0 else {
                                let detail = sessionWorker.latestStatus?.ownerPrincipalError ?? "principalUIDMissing"
                                throw NativeRuntimeFailure(
                                    "tunOwnerPrincipalUnauthorized",
                                    "TUN 核心未確認有效的非 root 請求者身分（\(detail)）；拒絕無歸屬啟動"
                                )
                            }
                            startedWorker = sessionWorker
                        } else {
                            let next = try NativeCoreProcess(codePin: core, command: "run", bytes: input.bytes, directory: directory)
                            activeWorker = next
                            journal!.worker = try next.observedExecutionReceipt()
                            try network.save(journal!)
                            readyReceipt = try await next.awaitReady(request.listeners ?? [])
                            startedWorker = next
                        }

                        journal!.worker = readyReceipt
                        try network.save(journal!)
                        snapshot.workerPID = readyReceipt.pid
                        snapshot.workerInstanceID = readyReceipt.instanceID
                        try network.saveRecoverySnapshot(snapshot)
                        recoverySnapshot = snapshot

                        if let monitor = lossMonitors[peer.id] { try monitor.revalidate() } else { try peer.execution.revalidate() }
                        guard owner == peer.id, admission === admitted, !admitted.cancellation.isCancelled else {
                            throw NativeRuntimeFailure("tunAdmissionCancelled", "agent 在啟動期間斷線")
                        }
                        guard readyReceipt.inputSHA256 == input.digest, readyReceipt.inputLength == input.length else {
                            throw NativeRuntimeFailure("rootStartIdentity", "root check 與 start bytes 不同")
                        }

                        try observeWorker()
                        guard let actual = journal?.ownedInterface else {
                            throw NativeRuntimeFailure("tunOwnershipUnavailable", "未取得 root 核心的實際 utun FD")
                        }
                        if let preparedUTunName, let preparedUTunIndex {
                            guard actual.name == preparedUTunName && actual.index == preparedUTunIndex else {
                                throw NativeRuntimeFailure("tunInterfaceChanged", "實際 utun 與預先分配的介面不符")
                            }
                            journal = try network.applyPlannedRoutes(journal!, interfaceIndex: actual.index)
                        }
                        guard Set(plan.routes.map(\.key)).isSubset(of: Set(journal!.applied.map(\.key))) else {
                            throw NativeRuntimeFailure("tunRoutesUnconfirmed", "預期原生路由尚未全部綁定核定 utun")
                        }

                        snapshot.utunName = actual.name
                        snapshot.utunIndex = actual.index
                        snapshot.appliedRoutes = journal?.applied ?? []
                        try network.saveRecoverySnapshot(snapshot)
                        recoverySnapshot = snapshot

                        journal = try network.applyDNS(journal!, interface: actual.name)
                        journal!.phase = "active"
                        try network.save(journal!)

                        snapshot.dnsApplied = journal?.dnsApplied
                        snapshot.pfAnchorApplied = true
                        try network.saveRecoverySnapshot(snapshot)
                        recoverySnapshot = snapshot

                        try await network.applyPFAnchorAsync(rules: "pass quick on \(actual.name) all\n")

                        if plan.httpPort != nil || plan.socksPort != nil {
                            snapshot.proxyMutationPending = true
                            snapshot.appliedProxies = NativeTUNNetwork.plannedSystemProxies(
                                httpPort: plan.httpPort,
                                socksPort: plan.socksPort,
                                to: originalProxies
                            )
                            try network.saveRecoverySnapshot(snapshot)
                            recoverySnapshot = snapshot

                            let appliedProxies = try network.applySystemProxies(
                                httpPort: plan.httpPort,
                                socksPort: plan.socksPort,
                                to: originalProxies
                            )
                            snapshot.appliedProxies = appliedProxies
                            snapshot.proxyMutationPending = nil
                            try network.saveRecoverySnapshot(snapshot)
                            recoverySnapshot = snapshot
                        }

                        _ = startedWorker
                        await network.flushSystemDNSCacheAsync()
                        let startedUptime = uptimeClock()
                        lastHeartbeatUptime = startedUptime
                        lastWorkerObservedUptime = startedUptime
                        routeDirty = false
                        pfAnchorCache = PFAnchorCacheEntry(
                            workerID: startedWorker.instanceID,
                            utunName: actual.name,
                            intact: true,
                            checkedUptime: startedUptime
                        )
                        armKernelEventMonitors(for: startedWorker)
                        result.stage = "effective"
                        result.executionBinding = startedWorker.executionBinding()
                        diagnosticLog.record(
                            event: "start",
                            outcome: "ok",
                            durationMs: Self.elapsedMilliseconds(since: opStart),
                            details: [
                                ("session", request.session.uuidString),
                                ("digest", String(input.digest.prefix(16))),
                                ("worker_pid", String(readyReceipt.pid)),
                                ("utun", journal?.ownedInterface?.name ?? "none")
                            ]
                        )
                        opDiagLogged = true
                    } catch {
                        let failure = error
                        let workerTail = activeWorker?.diagnostics
                        let failureInfo = Self.extractFailure(failure)
                        clearVerifiedCheck()
                        diagnosticLog.record(
                            event: "start",
                            outcome: "failed",
                            durationMs: Self.elapsedMilliseconds(since: opStart),
                            code: failureInfo.code,
                            message: failureInfo.message,
                            details: [
                                ("session", request.session.uuidString),
                                ("digest", String(input.digest.prefix(16)))
                            ],
                            stderrTail: workerTail
                        )
                        opDiagLogged = true
                        await stopLease(reason: "start failed")
                        throw failure
                    }

                case "reload":
                    guard !busy,
                          owner == peer.id,
                          let input = upload,
                          input.session == request.session,
                          input.digest == request.digest,
                          input.bytes.count == input.length,
                          NativeWire.digest(input.bytes) == input.digest,
                          let sessionWorker = activeWorker as? CoreWorkerSession,
                          request.worker == nil || request.worker == sessionWorker.instanceID,
                          sessionWorker.running,
                          var currentJournal = journal,
                          currentJournal.sessionID == request.session,
                          currentJournal.phase == "active",
                          var snapshot = recoverySnapshot,
                          !snapshot.cleaned,
                          let utun = activeUTun else {
                        throw NativeRuntimeFailure("tunSnapshotIdentity", "root 熱重載配置／worker／utun 狀態不符")
                    }
                    busy = true
                    upload = nil
                    let admitted = NativeTUNAdmission()
                    admission = admitted
                    defer {
                        busy = false
                        if admission === admitted { admission = nil }
                    }

                    guard let newPlan = try NativeTUNPlan.inspect(input.bytes) else {
                        throw NativeRuntimeFailure("tunRequired", "helper 只處理原生 TUN")
                    }
                    guard currentJournal.plan.hasSameTakeoverParameters(as: newPlan) else {
                        throw NativeRuntimeFailure("tunPlanChanged", "TUN 接管參數已變更，需完整重啟")
                    }
                    try NativeTUNResourceGuard.ensureOnlyRemoteURLs(input.bytes)
                    try core.revalidate()
                    try verifyPeerFull(peer)

                    guard let workerPin = try CoreLifecycleCoordinator.resolveWorkerPin(manifest: manifest, contents: contents),
                          workerPin.sha256 == sessionWorker.codePin.sha256,
                          workerPin.cdhash == sessionWorker.codePin.cdhash else {
                        clearVerifiedCheck()
                        throw NativeRuntimeFailure("tunCompositionMismatch", "NativeCoreWorker pin 不一致，需完整重啟")
                    }
                    let checkReused: Bool
                    if canReuseVerifiedCheck(
                        digest: input.digest,
                        length: input.length,
                        workerSHA256: workerPin.sha256,
                        workerCDHash: workerPin.cdhash,
                        workingDir: sessionWorker.directory.path
                    ) {
                        try workerPin.revalidate()
                        checkReused = true
                    } else {
                        clearVerifiedCheck()
                        let checkOutput = try await coreLifecycle.runWorkerCheckCLI(
                            workerPin: workerPin,
                            bytes: input.bytes,
                            workingDir: sessionWorker.directory.path,
                            cancellation: admitted.cancellation
                        )
                        guard checkOutput.ok else {
                            throw NativeRuntimeFailure("rootCheckRejected", "NativeCoreWorker --mode check 拒絕配置")
                        }
                        recordVerifiedCheck(
                            digest: input.digest,
                            length: input.length,
                            workerSHA256: workerPin.sha256,
                            workerCDHash: workerPin.cdhash,
                            workingDir: sessionWorker.directory.path
                        )
                        checkReused = false
                    }

                    try verifyPeerFull(peer)
                    guard owner == peer.id, admission === admitted, !admitted.cancellation.isCancelled else {
                        throw NativeRuntimeFailure("tunAdmissionCancelled", "agent 熱重載入場已取消")
                    }
                    if let localTrust {
                        try NativeLocalInstallation.requireCommittedUpdate(localTrust)
                        guard try NativeLocalInstallation.serviceEnabled() else {
                            throw NativeRuntimeFailure("localServiceDisabled", "本機服務已開始停止；check 完成後不熱重載 root 核心")
                        }
                    }

                    let priorReceipt = sessionWorker.receipt()
                    let priorInterface = currentJournal.ownedInterface
                    let dupFD = try dupOwnedUTunFD(utun)
                    defer { Darwin.close(dupFD) }

                    let readyReceipt: NativeProcessReceipt
                    do {
                        readyReceipt = try await sessionWorker.reloadAndAwaitReady(
                            configuration: input.bytes,
                            workingDir: sessionWorker.directory.path,
                            tunFD: dupFD,
                            expectedListeners: request.listeners ?? [],
                            cancellation: admitted.cancellation
                        )
                    } catch {
                        clearVerifiedCheck()
                        let aliveAfterFail = sessionWorker.probeEngineRunning(digest: priorReceipt.inputSHA256, length: priorReceipt.inputLength)
                        let failureInfo = Self.extractFailure(error)
                        let workerTail = sessionWorker.diagnostics
                        diagnosticLog.record(
                            event: "reload",
                            outcome: "failed",
                            durationMs: Self.elapsedMilliseconds(since: opStart),
                            code: failureInfo.code,
                            message: failureInfo.message,
                            details: [
                                ("session", request.session.uuidString),
                                ("digest", String(input.digest.prefix(16))),
                                ("check_cached", checkReused ? "true" : "false"),
                                ("probe_alive", aliveAfterFail ? "true" : "false"),
                                ("fast_stop", aliveAfterFail ? "false" : "true")
                            ],
                            stderrTail: workerTail
                        )
                        opDiagLogged = true
                        if !aliveAfterFail {
                            await stopLease(reason: "reload failed", forceFastWorkerStop: true)
                        }
                        throw error
                    }

                    do {
                        guard let workerStatus = sessionWorker.latestStatus,
                              workerStatus.ownerPrincipalAuthorized,
                              let pUID = workerStatus.principalUID,
                              pUID != 0 else {
                            let detail = sessionWorker.latestStatus?.ownerPrincipalError ?? "principalUIDMissing"
                            throw NativeRuntimeFailure(
                                "tunOwnerPrincipalUnauthorized",
                                "TUN 熱重載核心未確認有效的非 root 請求者身分（\(detail)）"
                            )
                        }
                        try verifyPeerFull(peer)
                        guard owner == peer.id, admission === admitted, !admitted.cancellation.isCancelled else {
                            throw NativeRuntimeFailure("tunAdmissionCancelled", "agent 在熱重載期間斷線")
                        }
                        guard readyReceipt.inputSHA256 == input.digest, readyReceipt.inputLength == input.length else {
                            throw NativeRuntimeFailure("rootStartIdentity", "root check 與 reload bytes 不同")
                        }

                        var raw = XTUtun()
                        let lookup = xt_owned_utun(readyReceipt.pid, &raw)
                        guard lookup == 0 else {
                            throw NativeRuntimeFailure("tunOwnershipUnavailable", "熱重載後未取得 root 核心的 utun FD（errno \(lookup)）")
                        }
                        let actualName = withUnsafeBytes(of: raw.name) {
                            String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
                        }
                        let reloadedInterface = NativeTUNInterface(
                            name: actualName,
                            index: raw.index,
                            fd: raw.fd,
                            unit: raw.unit,
                            socketDigest: NativeWire.digest(withUnsafeBytes(of: raw.socket) { Data($0) })
                        )
                        guard reloadedInterface.name == utun.name,
                              reloadedInterface.index == utun.index,
                              reloadedInterface.unit == utun.unit else {
                            throw NativeRuntimeFailure("tunInterfaceChanged", "熱重載後 utun 與既有介面不符")
                        }
                        if let priorInterface {
                            guard reloadedInterface.name == priorInterface.name,
                                  reloadedInterface.index == priorInterface.index,
                                  reloadedInterface.unit == priorInterface.unit,
                                  (priorInterface.fd < 0 || reloadedInterface.socketDigest == priorInterface.socketDigest) else {
                                throw NativeRuntimeFailure("tunFDChanged", "熱重載後核心 utun socket／unit 身分變更")
                            }
                        }

                        currentJournal.ownedInterface = reloadedInterface
                        currentJournal.worker = readyReceipt
                        journal = try network.observe(currentJournal)

                        snapshot.utunName = reloadedInterface.name
                        snapshot.utunIndex = reloadedInterface.index
                        snapshot.appliedRoutes = journal?.applied ?? snapshot.appliedRoutes
                        snapshot.workerPID = readyReceipt.pid
                        snapshot.workerInstanceID = readyReceipt.instanceID
                        try network.saveRecoverySnapshot(snapshot)
                        recoverySnapshot = snapshot

                        await network.flushSystemDNSCacheAsync()
                        let reloadedUptime = uptimeClock()
                        lastHeartbeatUptime = reloadedUptime
                        lastWorkerObservedUptime = reloadedUptime
                        routeDirty = false
                        pfAnchorCache = PFAnchorCacheEntry(
                            workerID: sessionWorker.instanceID,
                            utunName: reloadedInterface.name,
                            intact: true,
                            checkedUptime: reloadedUptime
                        )
                        result.stage = "effective"
                        result.executionBinding = sessionWorker.executionBinding()
                        diagnosticLog.record(
                            event: "reload",
                            outcome: "ok",
                            durationMs: Self.elapsedMilliseconds(since: opStart),
                            details: [
                                ("session", request.session.uuidString),
                                ("digest", String(input.digest.prefix(16))),
                                ("check_cached", checkReused ? "true" : "false"),
                                ("worker_pid", String(readyReceipt.pid))
                            ]
                        )
                        opDiagLogged = true
                    } catch {
                        clearVerifiedCheck()
                        let aliveAfterFail = sessionWorker.probeEngineRunning(digest: priorReceipt.inputSHA256, length: priorReceipt.inputLength)
                        let failureInfo = Self.extractFailure(error)
                        let workerTail = sessionWorker.diagnostics
                        diagnosticLog.record(
                            event: "reload",
                            outcome: "post_commit_failed",
                            durationMs: Self.elapsedMilliseconds(since: opStart),
                            code: failureInfo.code,
                            message: failureInfo.message,
                            details: [
                                ("session", request.session.uuidString),
                                ("digest", String(input.digest.prefix(16))),
                                ("check_cached", checkReused ? "true" : "false"),
                                ("probe_alive", aliveAfterFail ? "true" : "false"),
                                ("fast_stop", aliveAfterFail ? "false" : "true")
                            ],
                            stderrTail: workerTail
                        )
                        opDiagLogged = true
                        if !aliveAfterFail {
                            await stopLease(reason: "reload post-commit verification failed", forceFastWorkerStop: true)
                        }
                        throw error
                    }

                case "stop":
                    guard owner == peer.id || owner == nil,
                          (journal?.sessionID == request.session || (journal == nil && owner == peer.id)),
                          request.worker == nil || request.worker == activeWorker?.instanceID || request.worker == journal?.worker?.instanceID else {
                        throw NativeRuntimeFailure("tunOwnershipMismatch", "停止不屬於此 session／worker")
                    }
                    opDiagLogged = true
                    await stopLease(reason: "explicit stop")
                    if cleanupConfirmed {
                        lossMonitors[peer.id]?.disarm()
                    }
                    result.stage = journal?.phase ?? "idle"

                default:
                    guard owner == peer.id,
                          let worker = activeWorker,
                          worker.running,
                          request.worker == worker.instanceID,
                          journal?.sessionID == request.session else {
                        throw NativeRuntimeFailure("tunWorkerMismatch", "root API 觀察不屬於目前核定 worker")
                    }
                    lastHeartbeatUptime = uptimeClock()
                    switch request.command {
                    case "heartbeat":
                        let nowUptime = uptimeClock()
                        if routeDirty || (nowUptime - lastWorkerObservedUptime) >= Self.workerObserveFallbackSeconds {
                            try observeWorker()
                            routeDirty = false
                            lastWorkerObservedUptime = nowUptime
                        }
                        result.stage = "active"
                    case "listeners":
                        result.sockets = try await worker.ownedTCPListeners().map(NativeTUNWire.socket)
                        result.stage = "observed"
                    case "verifyListener":
                        guard let s = request.sockets?.first else { throw NativeRuntimeFailure("tunSocketIdentity", "缺少 listener") }
                        try await worker.verifyOwnedListener(NativeTUNWire.socket(s))
                        result.stage = "verified"
                    case "acceptedPeer":
                        guard let s = request.sockets?.first, let local = request.localHost, let port = request.localPort, let remote = request.remoteHost else {
                            throw NativeRuntimeFailure("tunSocketIdentity", "缺少 accepted-peer 身分")
                        }
                        result.sockets = [NativeTUNWire.socket(try await worker.acceptedAPIPeer(listener: NativeTUNWire.socket(s), localHost: local, localPort: port, remoteHost: remote))]
                        result.stage = "verified"
                    case "verifyPeer":
                        guard let s = request.sockets, s.count == 2 else { throw NativeRuntimeFailure("tunSocketIdentity", "缺少雙端 socket") }
                        try await worker.verifyOwnedAPIPeer(listener: NativeTUNWire.socket(s[0]), peer: NativeTUNWire.socket(s[1]))
                        result.stage = "verified"
                    case "proofs":
                        result.proofs = try await worker.apiOwnershipProofs()
                        result.stage = "verified"
                    case "diagnostics":
                        result.diagnostics = worker.diagnostics
                        result.stage = "observed"
                    case "testOutbound":
                        guard !busy, !stopping else {
                            throw NativeRuntimeFailure("busy", "TUN 核心正在啟動或停止，暫時無法執行節點連通性測試")
                        }
                        guard let sessionWorker = worker as? CoreWorkerSession else {
                            throw NativeRuntimeFailure("unsupportedBackend", "目前核心啟動模式不支援節點雙輪連通性基準測試")
                        }
                        guard let connectivityRequest = request.connectivityRequest else {
                            throw NativeRuntimeFailure("invalidConnectivityRequest", "缺少節點連通性測試請求")
                        }
                        try CoreWorkerSession.validateConnectivityRequest(connectivityRequest)
                        let expectedWorkerID = sessionWorker.instanceID
                        let expectedSession = request.session
                        let keepaliveTask = Task { [weak self, peer] in
                            while !Task.isCancelled {
                                try? await Task.sleep(for: .seconds(5))
                                guard !Task.isCancelled, let self else { break }
                                await self.refreshHeartbeatIfOwned(peer: peer, workerID: expectedWorkerID)
                            }
                        }
                        defer { keepaliveTask.cancel() }
                        let outboundResults = try await sessionWorker.testOutbounds(
                            tags: connectivityRequest.tags,
                            testURL: connectivityRequest.testURL,
                            timeoutMs: connectivityRequest.timeoutMs
                        )
                        try verifyPeerBoundConnection(peer)
                        guard !stopping,
                              !busy,
                              owner == peer.id,
                              let currentWorker = activeWorker,
                              currentWorker.instanceID == expectedWorkerID,
                              currentWorker.running,
                              journal?.sessionID == expectedSession else {
                            throw NativeRuntimeFailure("cancelled", "TUN 測速期間核心或租約已變更，捨棄過時結果")
                        }
                        lastHeartbeatUptime = uptimeClock()
                        result.connectivityResults = outboundResults
                        result.stage = "observed"
                    default:
                        throw NativeRuntimeFailure("tunUnknownCommand", "helper 沒有此命令")
                    }
                }
            }
        } catch {
            let failure = Self.extractFailure(error)
            result.code = failure.code
            result.message = failure.message
            if ["start", "reload", "stop", "repair"].contains(request.command) {
                if request.command != "repair" {
                    clearVerifiedCheck()
                }
                if !opDiagLogged {
                    diagnosticLog.record(
                        event: request.command,
                        outcome: "rejected",
                        durationMs: Self.elapsedMilliseconds(since: opStart),
                        code: failure.code,
                        message: failure.message,
                        details: [("session", request.session.uuidString)],
                        stderrTail: activeWorker?.diagnostics,
                        at: wallClock()
                    )
                }
            }
            if request.command == "chunk", activeWorker != nil { upload = nil }
            if activeWorker == nil, upload == nil { owner = nil }
        }

        result.worker = activeWorker?.receipt() ?? journal?.worker
        result.journalPhase = journal?.phase
        result.preserved = journal?.preserved ?? recoverySnapshot?.preserved
        result.joined = cleanupConfirmed
        if request.command == "stop", !result.joined {
            result.code = "tunRecoveryRequired"
            result.message = "root worker／網路回復未完整確認；journal 保留"
        }
        return result
    }
}

private final class TUNPeerObservationCache: @unchecked Sendable {
    private struct PeerKey: Hashable {
        let pid: Int32
        let startedAt: UInt64
        let execVersion: UInt32
    }

    private let lock = NSLock()
    private var entries: [PeerKey: ProcessExecutionObservation] = [:]
    private var order: [PeerKey] = []
    private var lastAuthRevalidateNsec: UInt64 = 0
    private let authTTLSeconds: TimeInterval = 10.0

    func verifyPeer(
        pid: Int32,
        expectedUID: UInt32,
        agentPath: URL,
        packageInfo: NativeTUNPackage,
        authorization: NativeTUNAuthorization,
        helperObservation: ProcessExecutionObservation,
        agentRequirement: String
    ) throws -> ProcessExecutionObservation {
        let now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
        let shouldRevalidateSelf = lock.withLock {
            lastAuthRevalidateNsec == 0 || now < lastAuthRevalidateNsec || (now &- lastAuthRevalidateNsec) >= UInt64(authTTLSeconds * 1_000_000_000.0)
        }
        if shouldRevalidateSelf {
            try authorization.revalidate()
            try helperObservation.revalidate(maxCodeCheckAgeSeconds: authTTLSeconds)
            lock.withLock {
                lastAuthRevalidateNsec = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
            }
        } else {
            try helperObservation.revalidateForBoundConnection()
        }

        let candidates = lock.withLock {
            entries.filter { $0.key.pid == pid }
        }
        for (key, cached) in candidates {
            if cached.uid == expectedUID,
               cached.euid == expectedUID,
               (try? cached.revalidate(maxCodeCheckAgeSeconds: 8.0)) != nil {
                return cached
            }
            lock.withLock {
                entries.removeValue(forKey: key)
                order.removeAll { $0 == key }
            }
        }

        let fresh = try ProcessExecutionObservation.observe(
            pid: pid,
            expectedUID: expectedUID,
            expectedExecutable: agentPath,
            expectedSHA256: packageInfo.agentSHA256,
            expectedCDHash: packageInfo.agentCDHash,
            expectedRequirement: agentRequirement
        )
        try fresh.revalidate(maxCodeCheckAgeSeconds: 8.0)
        let key = PeerKey(pid: fresh.identity.pid, startedAt: fresh.identity.startedAt, execVersion: fresh.executionVersion)
        lock.withLock {
            if entries[key] == nil {
                if order.count >= 16, let evicted = order.first {
                    order.removeFirst()
                    entries.removeValue(forKey: evicted)
                }
                order.append(key)
            }
            entries[key] = fresh
        }
        return fresh
    }
}

package actor TUNPeerAuthenticator {
    private let root: URL
    private let owner: NativeTUNService
    private let verifyPeerAction: @Sendable () async throws -> NativeTUNPeer
    private var verifiedPeer: NativeTUNPeer?
    private var inFlight: Task<NativeTUNPeer, Error>?

    fileprivate init(
        peerID: UUID,
        pid: Int32,
        uid: UInt32,
        agentPath: URL,
        packageInfo: NativeTUNPackage,
        authorization: NativeTUNAuthorization,
        helperObservation: ProcessExecutionObservation,
        agentRequirement: String,
        root: URL,
        owner: NativeTUNService,
        cache: TUNPeerObservationCache
    ) {
        self.root = root
        self.owner = owner
        self.verifyPeerAction = {
            try await Task.detached(priority: .userInitiated) {
                let execution = try cache.verifyPeer(
                    pid: pid,
                    expectedUID: uid,
                    agentPath: agentPath,
                    packageInfo: packageInfo,
                    authorization: authorization,
                    helperObservation: helperObservation,
                    agentRequirement: agentRequirement
                )
                return NativeTUNPeer(id: peerID, uid: uid, execution: execution)
            }.value
        }
    }

    package init(
        root: URL,
        owner: NativeTUNService,
        verifyPeerAction: @escaping @Sendable () async throws -> NativeTUNPeer
    ) {
        self.root = root
        self.owner = owner
        self.verifyPeerAction = verifyPeerAction
    }

    package func ensureVerified(endpoint: NativeTUNServiceEndpoint) async throws -> NativeTUNPeer {
        guard !endpoint.isInvalidated else {
            throw NativeRuntimeFailure("tunOutcomeUnknown", "agent XPC 連線已在驗證前失效")
        }
        if let verifiedPeer {
            try verifiedPeer.execution.revalidateForBoundConnection()
            guard !endpoint.isInvalidated else {
                throw NativeRuntimeFailure("tunOutcomeUnknown", "agent XPC 連線已在驗證後失效")
            }
            return verifiedPeer
        }
        if let inFlight {
            let peer = try await inFlight.value
            guard !endpoint.isInvalidated else {
                throw NativeRuntimeFailure("tunOutcomeUnknown", "agent XPC 連線已在驗證期間失效")
            }
            return peer
        }
        let task = Task<NativeTUNPeer, Error> { [owner, root, verifyPeerAction] in
            let peer = try await verifyPeerAction()
            guard !endpoint.isInvalidated else {
                throw NativeRuntimeFailure("tunOutcomeUnknown", "agent XPC 連線已在驗證前失效")
            }
            let recovery = NativeAgentLossRecovery(peer: peer, helperInstance: owner.instance, recordsRoot: root) { [owner] _, reason in
                await owner.rollbackAgentLoss(peerID: peer.id, reason: reason)
            }
            await owner.registerPeerMonitor(peer, recovery: recovery)
            guard endpoint.attachRecovery(recovery) else {
                recovery.disarm()
                await owner.disconnected(peer.id)
                throw NativeRuntimeFailure("tunOutcomeUnknown", "agent XPC 連線已在註冊期間失效")
            }
            return peer
        }
        inFlight = task
        do {
            let peer = try await task.value
            guard !endpoint.isInvalidated else {
                inFlight = nil
                throw NativeRuntimeFailure("tunOutcomeUnknown", "agent XPC 連線已在註冊後失效")
            }
            verifiedPeer = peer
            inFlight = nil
            return peer
        } catch {
            inFlight = nil
            throw error
        }
    }
}

package final class NativeTUNServiceListener: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    package let owner: NativeTUNService
    package let contents: URL
    package let root: URL
    package var onAgentLoss: (@Sendable (NativeAgentLossReceipt) -> Void)?

    private let packageInfo: NativeTUNPackage
    private let authorization: NativeTUNAuthorization
    private let agentRequirement: String
    private let helperObservation: ProcessExecutionObservation
    private let listener = NSXPCListener(machServiceName: NativeTUNPackage.service)
    private let peerCache = TUNPeerObservationCache()

    package init(contents: URL, executable: URL) throws {
        guard geteuid() == 0 else {
            throw NativeRuntimeFailure("rootRequired", "helper 必須由已核定的 system daemon 執行；普通啟動已拒絕")
        }
        self.contents = contents
        packageInfo = try NativeTUNPackage.load(contents)
        authorization = try packageInfo.authorization(contents)
        if authorization.local != nil {
            guard try NativeLocalInstallation.serviceEnabled() else {
                throw NativeRuntimeFailure("localServiceDisabled", "本機服務已解除；請在 GUI 重新啟用同版服務")
            }
        }
        let loaded = try NativeCodePin.inspect(executable, expectedSHA256: packageInfo.helperSHA256)
        guard loaded.cdhash == packageInfo.helperCDHash else {
            throw NativeRuntimeFailure("helperChanged", "loaded helper 不符")
        }
        helperObservation = try ProcessExecutionObservation.observe(
            pid: getpid(),
            expectedUID: 0,
            expectedExecutable: executable,
            expectedSHA256: loaded.sha256,
            expectedCDHash: loaded.cdhash,
            expectedRequirement: authorization.requirement("helper", info: packageInfo)
        )
        let root = try authorization.local != nil ? NativeLocalInstallation.state : NativeTUNPackage.rootDirectory()
        let core = try packageInfo.protectedCore(contents: contents, root: root, verifiedLocalTrust: authorization.local)
        self.root = root
        owner = try NativeTUNService(contents: contents, root: root, core: core, verifiedLocalTrust: authorization.local)
        agentRequirement = try authorization.requirement("agent", info: packageInfo)
        super.init()
        listener.delegate = self
        listener.setConnectionCodeSigningRequirement(agentRequirement)
    }

    package func resume() {
        listener.resume()
        Task { await owner.recover() }
        let maintenance = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                await owner.tick()
            }
        }
        signal(SIGTERM, SIG_IGN)
        let signalSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
        signalSource.setEventHandler { [owner] in
            Task {
                if await owner.shutdownConfirmed() {
                    exit(0)
                } else {
                    FileHandle.standardError.write(Data("helper 停止／恢復未知；保留服務及 journal，禁止解除或替代核心\n".utf8))
                }
            }
        }
        signalSource.resume()
        withExtendedLifetime((listener, maintenance, signalSource)) { RunLoop.current.run() }
    }

    package func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let uid = connection.effectiveUserIdentifier
        let pid = connection.processIdentifier
        guard uid != 0, pid > 0 else {
            owner.diagnosticLog.record(
                event: "xpc_accept",
                outcome: "rejected",
                code: "invalidPeerIdentity",
                message: "rejected peer uid=\(uid) pid=\(pid)"
            )
            return false
        }
        let path = contents.appendingPathComponent("XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS/NativeRuntimeAgent")
        connection.setCodeSigningRequirement(agentRequirement)
        do {
            try ProcessExecutionObservation.preflightPeer(
                pid: pid,
                expectedUID: uid,
                expectedExecutable: path
            )
        } catch {
            owner.diagnosticLog.record(
                event: "xpc_accept",
                outcome: "rejected",
                code: "preflightPeerFailed",
                message: "uid=\(uid) pid=\(pid) error=\(error)"
            )
            return false
        }

        let peerID = UUID()
        let authenticator = TUNPeerAuthenticator(
            peerID: peerID,
            pid: pid,
            uid: uid,
            agentPath: path,
            packageInfo: packageInfo,
            authorization: authorization,
            helperObservation: helperObservation,
            agentRequirement: agentRequirement,
            root: root,
            owner: owner,
            cache: peerCache
        )
        let endpoint = NativeTUNServiceEndpoint(
            owner: owner,
            peerID: peerID,
            authenticator: authenticator,
            connection: connection
        )
        Task {
            _ = try? await authenticator.ensureVerified(endpoint: endpoint)
        }
        connection.exportedInterface = NSXPCInterface(with: NativeTUNXPC.self)
        connection.exportedObject = endpoint

        let cleanup: @Sendable () -> Void = { [owner, endpoint, peerID, weak self] in
            let recovery = endpoint.markInvalidated()
            Task {
                if let recovery, let receipt = await recovery.handleLoss(reason: "agent XPC connection invalidated / EOF") {
                    self?.onAgentLoss?(receipt)
                }
                await owner.disconnected(peerID)
            }
        }
        connection.invalidationHandler = cleanup
        connection.interruptionHandler = cleanup
        connection.resume()
        return true
    }
}

package final class NativeTUNServiceEndpoint: NSObject, NativeTUNXPC, @unchecked Sendable {
    let owner: NativeTUNService
    let peerID: UUID
    private let authenticator: TUNPeerAuthenticator
    private weak var connection: NSXPCConnection?
    private let stateLock = NSLock()
    private var invalidated = false
    private var registeredRecovery: NativeAgentLossRecovery?

    package init(
        owner: NativeTUNService,
        peerID: UUID,
        authenticator: TUNPeerAuthenticator,
        connection: NSXPCConnection? = nil
    ) {
        self.owner = owner
        self.peerID = peerID
        self.authenticator = authenticator
        self.connection = connection
    }

    package var isInvalidated: Bool {
        stateLock.withLock { invalidated }
    }

    package var hasAttachedRecoveryForTesting: Bool {
        stateLock.withLock { registeredRecovery != nil }
    }

    func attachRecovery(_ recovery: NativeAgentLossRecovery) -> Bool {
        stateLock.withLock {
            if invalidated { return false }
            registeredRecovery = recovery
            return true
        }
    }

    package func markInvalidated() -> NativeAgentLossRecovery? {
        stateLock.withLock {
            invalidated = true
            let current = registeredRecovery
            registeredRecovery = nil
            return current
        }
    }

    package func execute(_ bytes: Data, reply: @escaping @Sendable (Data) -> Void) {
        guard !isInvalidated else {
            reply(Data())
            return
        }
        guard let request = try? NativeTUNWire.decode(NativeTUNRequest.self, bytes) else {
            reply(Data())
            return
        }
        Task {
            guard !self.isInvalidated else {
                connection?.invalidate()
                reply(Data())
                return
            }
            let peer: NativeTUNPeer
            do {
                peer = try await authenticator.ensureVerified(endpoint: self)
            } catch {
                owner.diagnosticLog.record(
                    event: "xpc_verify_peer",
                    outcome: "rejected",
                    code: "peerAuthFailed",
                    message: "command=\(request.command) error=\(error)"
                )
                connection?.invalidate()
                reply(Data())
                return
            }
            guard !self.isInvalidated else {
                connection?.invalidate()
                reply(Data())
                return
            }
            let result = await owner.handle(request, peer: peer)
            reply((try? NativeTUNWire.encode(result)) ?? Data())
        }
    }

    package func registerOriginAgentSocket(_ session: String, socket: FileHandle, reply: @escaping @Sendable (Bool) -> Void) {
        guard !isInvalidated else {
            reply(false)
            return
        }
        guard let sessionUUID = UUID(uuidString: session) else {
            reply(false)
            return
        }
        let rawFD = socket.fileDescriptor
        guard rawFD >= 0 else {
            reply(false)
            return
        }
        let dupFD = Darwin.fcntl(rawFD, F_DUPFD_CLOEXEC, 5)
        guard dupFD >= 0 else {
            reply(false)
            return
        }
        Task {
            guard !self.isInvalidated else {
                Darwin.close(dupFD)
                connection?.invalidate()
                reply(false)
                return
            }
            let peer: NativeTUNPeer
            do {
                peer = try await authenticator.ensureVerified(endpoint: self)
            } catch {
                owner.diagnosticLog.record(
                    event: "xpc_verify_peer",
                    outcome: "rejected",
                    code: "peerAuthFailed",
                    message: "command=registerOriginAgentSocket error=\(error)"
                )
                Darwin.close(dupFD)
                connection?.invalidate()
                reply(false)
                return
            }
            guard !self.isInvalidated else {
                Darwin.close(dupFD)
                connection?.invalidate()
                reply(false)
                return
            }
            let ok = await owner.registerOriginAgentSocket(dupFD, for: peer.id, session: sessionUUID)
            Darwin.close(dupFD)
            reply(ok)
        }
    }
}
