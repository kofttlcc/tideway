import Darwin
import Foundation
import TidewayCore

enum TidewaySingleInstanceResult: Equatable, Sendable {
    case acquired
    case exitedCleanly
}

/// Enforces single-instance execution via `flock` on `<dataRoot>/app-instance.lock`
/// and provides zero-AppKit standby crash-takeover when launched by LaunchAgent.
final class TidewaySingleInstanceGate: @unchecked Sendable {
    static let shared = TidewaySingleInstanceGate()
    static let lockFilename = "app-instance.lock"
    static let intentionalQuitStampFilename = "intentional-quit.stamp"
    static let reopenWindowNotificationName = Notification.Name("local.tideway.app.reopenWindow")
    static let defaultIntentionalQuitWindow: TimeInterval = 15

    private struct IntentionalQuitStamp: Codable {
        let timestamp: TimeInterval
        let pid: Int32
    }

    private enum ProcessExitWaitOutcome {
        case exited
        case cancelled
    }

    private let lock = NSLock()
    private var lockFD: Int32 = -1
    private let reopenNotifier: @Sendable () -> Void
    private let standbyPollIntervalSeconds: Int
    private let onStandbyWaitStarted: (@Sendable () -> Void)?

    var isHoldingLock: Bool {
        lock.lock()
        defer { lock.unlock() }
        return lockFD >= 0
    }

    init(
        reopenNotifier: (@Sendable () -> Void)? = nil,
        standbyPollIntervalSeconds: Int = 2,
        onStandbyWaitStarted: (@Sendable () -> Void)? = nil
    ) {
        self.reopenNotifier = reopenNotifier ?? {
            DistributedNotificationCenter.default().postNotificationName(
                TidewaySingleInstanceGate.reopenWindowNotificationName,
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
        }
        self.standbyPollIntervalSeconds = max(1, standbyPollIntervalSeconds)
        self.onStandbyWaitStarted = onStandbyWaitStarted
    }

    deinit {
        release()
    }

    static func isLaunchedByAgent(arguments: [String] = CommandLine.arguments) -> Bool {
        arguments.contains(TidewayLaunchAgentManager.launchedByAgentArgument)
    }

    /// Acquires the exclusive single-instance lock or enters standby watching the live holder
    /// via `kqueue` (`EVFILT_PROC` / `NOTE_EXIT`) before any AppKit initialization.
    func acquireOrStandby(
        dataRoot: URL,
        launchedByAgent: Bool,
        preferencesLoader: () -> TidewayGuardianPreferences
    ) -> TidewaySingleInstanceResult {
        ensureDirectoryExists(dataRoot)
        let lockURL = dataRoot.appendingPathComponent(Self.lockFilename)
        var lastExitedPID: pid_t = 0
        var emptyPIDRetries = 0

        while true {
            let fd = Darwin.open(lockURL.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard fd >= 0 else {
                // Fail-open for interactive launch so unusual filesystem issues do not block GUI startup;
                // fail-closed for agent launch to prevent a restart loop.
                return launchedByAgent ? .exitedCleanly : .acquired
            }

            var flockStatus: Int32 = -1
            repeat {
                flockStatus = flock(fd, LOCK_EX | LOCK_NB)
            } while flockStatus != 0 && errno == EINTR

            if flockStatus == 0 {
                Self.clearIntentionalQuit(dataRoot: dataRoot)
                writePID(Darwin.getpid(), to: fd)
                adoptLockFD(fd)
                return .acquired
            }

            let lockErrno = errno
            let holderPID = readPID(from: fd)
            Darwin.close(fd)

            guard lockErrno == EWOULDBLOCK || lockErrno == EAGAIN else {
                return launchedByAgent ? .exitedCleanly : .acquired
            }

            if !launchedByAgent {
                reopenNotifier()
                return .exitedCleanly
            }

            guard preferencesLoader().alwaysOnProxy else {
                return .exitedCleanly
            }

            guard let pid = holderPID, pid > 0, pid != Darwin.getpid() else {
                emptyPIDRetries += 1
                if emptyPIDRetries >= 25 {
                    guard preferencesLoader().alwaysOnProxy else { return .exitedCleanly }
                    emptyPIDRetries = 0
                }
                Darwin.usleep(20_000)
                continue
            }

            emptyPIDRetries = 0

            // Brief pause if we just saw this exact PID exit while the kernel finishes closing its FDs.
            if pid == lastExitedPID {
                Darwin.usleep(10_000)
                continue
            }

            onStandbyWaitStarted?()
            let waitOutcome = waitForProcessExit(pid: pid) {
                preferencesLoader().alwaysOnProxy
            }

            switch waitOutcome {
            case .cancelled:
                return .exitedCleanly
            case .exited:
                lastExitedPID = pid
                if Self.hasRecentIntentionalQuitStamp(in: dataRoot) {
                    Self.clearIntentionalQuit(dataRoot: dataRoot)
                    return .exitedCleanly
                }
                guard preferencesLoader().alwaysOnProxy else {
                    return .exitedCleanly
                }
                // Holder terminated without an intentional-quit stamp (crash / SIGKILL).
                // Loop immediately to acquire the lock and take over TUN protection.
            }
        }
    }

    func release() {
        lock.lock()
        let fd = lockFD
        lockFD = -1
        lock.unlock()
        if fd >= 0 {
            _ = flock(fd, LOCK_UN)
            Darwin.close(fd)
        }
    }

    static func markIntentionalQuit(dataRoot: URL, now: Date = Date()) {
        ensureDirectoryExists(dataRoot)
        let stampURL = dataRoot.appendingPathComponent(intentionalQuitStampFilename)
        let stamp = IntentionalQuitStamp(timestamp: now.timeIntervalSince1970, pid: Darwin.getpid())
        guard let data = try? JSONEncoder().encode(stamp) else { return }
        if (try? DurableFile.write(data, to: stampURL)) == nil {
            try? data.write(to: stampURL, options: .atomic)
        }
    }

    static func clearIntentionalQuit(dataRoot: URL) {
        let stampURL = dataRoot.appendingPathComponent(intentionalQuitStampFilename)
        try? FileManager.default.removeItem(at: stampURL)
    }

    static func hasRecentIntentionalQuitStamp(
        in dataRoot: URL,
        now: Date = Date(),
        maxAge: TimeInterval = defaultIntentionalQuitWindow
    ) -> Bool {
        let stampURL = dataRoot.appendingPathComponent(intentionalQuitStampFilename)
        guard let data = try? Data(contentsOf: stampURL), !data.isEmpty else {
            return false
        }

        let recordedTimestamp: TimeInterval
        if let decoded = try? JSONDecoder().decode(IntentionalQuitStamp.self, from: data) {
            recordedTimestamp = decoded.timestamp
        } else if let text = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
                  let parsed = TimeInterval(text) {
            recordedTimestamp = parsed
        } else {
            return false
        }

        let age = now.timeIntervalSince1970 - recordedTimestamp
        let effectiveMaxAge = max(0, maxAge)
        return age >= -5 && age <= effectiveMaxAge
    }

    // MARK: - Private

    private func adoptLockFD(_ fd: Int32) {
        lock.lock()
        let previous = lockFD
        lockFD = fd
        lock.unlock()
        if previous >= 0 && previous != fd {
            _ = flock(previous, LOCK_UN)
            Darwin.close(previous)
        }
    }

    private func writePID(_ pid: pid_t, to fd: Int32) {
        let payload = Data("\(pid)\n".utf8)
        _ = Darwin.ftruncate(fd, 0)
        _ = Darwin.lseek(fd, 0, SEEK_SET)
        payload.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return }
            var offset = 0
            while offset < buffer.count {
                let n = Darwin.write(fd, base.advanced(by: offset), buffer.count - offset)
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { break }
                offset += n
            }
        }
        _ = Darwin.fsync(fd)
    }

    private func readPID(from fd: Int32) -> pid_t? {
        var buffer = [UInt8](repeating: 0, count: 64)
        let count = Darwin.pread(fd, &buffer, buffer.count, 0)
        guard count > 0 else { return nil }
        let text = String(decoding: buffer.prefix(count), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Int32(text), value > 0 else { return nil }
        return pid_t(value)
    }

    private func waitForProcessExit(pid: pid_t, shouldContinue: () -> Bool) -> ProcessExitWaitOutcome {
        let kq = Darwin.kqueue()
        guard kq >= 0 else {
            return fallbackWaitForProcessExit(pid: pid, shouldContinue: shouldContinue)
        }
        defer { Darwin.close(kq) }

        var change = Darwin.kevent(
            ident: UInt(pid),
            filter: Int16(EVFILT_PROC),
            flags: UInt16(EV_ADD | EV_ENABLE | EV_ONESHOT),
            fflags: UInt32(NOTE_EXIT),
            data: 0,
            udata: nil
        )

        while true {
            let regResult: Int32 = kevent(kq, &change, 1, nil, 0, nil)
            if regResult == 0 {
                break
            }
            if errno == EINTR {
                continue
            }
            if errno == ESRCH {
                return .exited
            }
            return fallbackWaitForProcessExit(pid: pid, shouldContinue: shouldContinue)
        }

        var event = Darwin.kevent()
        while true {
            var timeout = Darwin.timespec(tv_sec: standbyPollIntervalSeconds, tv_nsec: 0)
            let count: Int32 = kevent(kq, nil, 0, &event, 1, &timeout)
            if count > 0 {
                return .exited
            }
            if count < 0 {
                if errno == EINTR { continue }
                if Darwin.kill(pid, 0) != 0 && errno == ESRCH {
                    return .exited
                }
                return .exited
            }
            // Periodic timeout wakeup: verify preferences still request standby takeover.
            if !shouldContinue() {
                return .cancelled
            }
            if Darwin.kill(pid, 0) != 0 && errno == ESRCH {
                return .exited
            }
        }
    }

    private func fallbackWaitForProcessExit(pid: pid_t, shouldContinue: () -> Bool) -> ProcessExitWaitOutcome {
        while true {
            if Darwin.kill(pid, 0) != 0 && errno == ESRCH {
                return .exited
            }
            if !shouldContinue() {
                return .cancelled
            }
            Darwin.usleep(100_000)
        }
    }

    private static func ensureDirectoryExists(_ url: URL) {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        if fm.fileExists(atPath: url.path, isDirectory: &isDirectory) {
            return
        }
        try? fm.createDirectory(
            at: url,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
    }

    private func ensureDirectoryExists(_ url: URL) {
        Self.ensureDirectoryExists(url)
    }
}
