import Foundation
import Darwin

public struct ProcessResult: Sendable {
    public let exitCode: Int32
    public let stdout: Data
    public let stderr: Data
    public let timedOut: Bool

    public var stdoutText: String { String(decoding: stdout, as: UTF8.self) }
    public var stderrText: String { String(decoding: stderr, as: UTF8.self) }
}

private final class DataAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ chunk: Data) {
        lock.withLock { data.append(chunk) }
    }

    func snapshot() -> Data {
        lock.withLock { data }
    }
}

public enum ProcessRunner {
    private static let asyncQueue = DispatchQueue(label: "tideway.e2e.process-runner", attributes: .concurrent)

    public static func runAsync(
        executable: String,
        arguments: [String] = [],
        stdin: Data? = nil,
        environment: [String: String]? = nil,
        cwd: URL? = nil,
        timeout: TimeInterval = 15.0
    ) async throws -> ProcessResult {
        try await withCheckedThrowingContinuation { continuation in
            asyncQueue.async {
                do {
                    let result = try run(
                        executable: executable,
                        arguments: arguments,
                        stdin: stdin,
                        environment: environment,
                        cwd: cwd,
                        timeout: timeout
                    )
                    continuation.resume(returning: result)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    public static func run(
        executable: String,
        arguments: [String] = [],
        stdin: Data? = nil,
        environment: [String: String]? = nil,
        cwd: URL? = nil,
        timeout: TimeInterval = 15.0
    ) throws -> ProcessResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment { process.environment = environment }
        if let cwd { process.currentDirectoryURL = cwd }

        let outPipe = Pipe()
        let errPipe = Pipe()
        let inPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = inPipe

        try process.run()
        try? inPipe.fileHandleForReading.close()
        try? outPipe.fileHandleForWriting.close()
        try? errPipe.fileHandleForWriting.close()

        if let stdin, !stdin.isEmpty {
            try? inPipe.fileHandleForWriting.write(contentsOf: stdin)
        }
        try? inPipe.fileHandleForWriting.close()

        let outFD = outPipe.fileHandleForReading.fileDescriptor
        let errFD = errPipe.fileHandleForReading.fileDescriptor
        for fd in [outFD, errFD] {
            let flags = fcntl(fd, F_GETFL)
            if flags >= 0 { _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK) }
        }

        var outData = Data()
        var errData = Data()
        var outEOF = false
        var errEOF = false
        var timedOut = false
        let deadline = Date().addingTimeInterval(timeout)
        var buf = [UInt8](repeating: 0, count: 65536)

        while !outEOF || !errEOF {
            let rem = deadline.timeIntervalSinceNow
            if rem <= 0 {
                timedOut = true
                if process.isRunning {
                    process.terminate()
                    let killDeadline = Date().addingTimeInterval(0.3)
                    while process.isRunning && Date() < killDeadline {
                        usleep(10_000)
                    }
                    if process.isRunning {
                        kill(process.processIdentifier, SIGKILL)
                    }
                }
                break
            }

            var pfds = [
                pollfd(fd: outEOF ? -1 : outFD, events: Int16(POLLIN), revents: 0),
                pollfd(fd: errEOF ? -1 : errFD, events: Int16(POLLIN), revents: 0)
            ]
            let polled = poll(&pfds, 2, max(10, min(100, Int32(rem * 1000))))
            if polled < 0 {
                if errno == EINTR { continue }
                break
            }

            if !outEOF && (pfds[0].revents & Int16(POLLIN | POLLHUP | POLLERR)) != 0 {
                while true {
                    let n = Darwin.read(outFD, &buf, buf.count)
                    if n > 0 {
                        outData.append(contentsOf: buf.prefix(n))
                    } else if n == 0 {
                        outEOF = true
                        break
                    } else {
                        if errno == EAGAIN || errno == EWOULDBLOCK { break }
                        if errno == EINTR { continue }
                        outEOF = true
                        break
                    }
                }
            }

            if !errEOF && (pfds[1].revents & Int16(POLLIN | POLLHUP | POLLERR)) != 0 {
                while true {
                    let n = Darwin.read(errFD, &buf, buf.count)
                    if n > 0 {
                        errData.append(contentsOf: buf.prefix(n))
                    } else if n == 0 {
                        errEOF = true
                        break
                    } else {
                        if errno == EAGAIN || errno == EWOULDBLOCK { break }
                        if errno == EINTR { continue }
                        errEOF = true
                        break
                    }
                }
            }
        }

        try? outPipe.fileHandleForReading.close()
        try? errPipe.fileHandleForReading.close()
        let exitCode = Self.reapProcess(process, killIfStillRunning: timedOut)

        return ProcessResult(
            exitCode: exitCode,
            stdout: outData,
            stderr: errData,
            timedOut: timedOut
        )
    }

    public static func reapProcess(_ process: Process, killIfStillRunning: Bool = false) -> Int32 {
        let pid = process.processIdentifier
        guard pid > 0 else { return -1 }

        if !killIfStillRunning {
            let graceDeadline = Date().addingTimeInterval(1.0)
            while process.isRunning && Date() < graceDeadline {
                usleep(5_000)
            }
        }
        if process.isRunning {
            _ = Darwin.kill(pid, SIGTERM)
            let termDeadline = Date().addingTimeInterval(0.25)
            while process.isRunning && Date() < termDeadline {
                usleep(10_000)
            }
        }
        if process.isRunning {
            _ = Darwin.kill(pid, SIGKILL)
            let killDeadline = Date().addingTimeInterval(0.5)
            while process.isRunning && Date() < killDeadline {
                usleep(10_000)
            }
        }
        if !process.isRunning {
            return process.terminationStatus
        }
        var status: Int32 = 0
        let wp = waitpid(pid, &status, WNOHANG)
        if wp == pid {
            return (status & 0x7F) == 0 ? ((status >> 8) & 0xFF) : (status & 0x7F)
        }
        return -1
    }
}

public final class ManagedProcess: @unchecked Sendable {
    private let process: Process
    private let outPipe = Pipe()
    private let errPipe = Pipe()
    private let outAcc = DataAccumulator()
    private let errAcc = DataAccumulator()
    private let lock = NSLock()
    private var stopped = false

    public var pid: Int32 { process.processIdentifier }
    public var isRunning: Bool { process.isRunning }
    public var stdoutText: String { String(decoding: outAcc.snapshot(), as: UTF8.self) }
    public var stderrText: String { String(decoding: errAcc.snapshot(), as: UTF8.self) }

    public init(executable: URL, arguments: [String], cwd: URL? = nil, environment: [String: String]? = nil) throws {
        process = Process()
        process.executableURL = executable
        process.arguments = arguments
        if let cwd { process.currentDirectoryURL = cwd }
        if let environment { process.environment = environment }
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice

        outPipe.fileHandleForReading.readabilityHandler = { [outAcc] handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
            } else {
                outAcc.append(chunk)
            }
        }
        errPipe.fileHandleForReading.readabilityHandler = { [errAcc] handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
            } else {
                errAcc.append(chunk)
            }
        }

        try process.run()
        try? outPipe.fileHandleForWriting.close()
        try? errPipe.fileHandleForWriting.close()
    }

    public func stop() {
        lock.lock()
        let alreadyStopped = stopped
        stopped = true
        lock.unlock()
        guard !alreadyStopped else { return }

        outPipe.fileHandleForReading.readabilityHandler = nil
        errPipe.fileHandleForReading.readabilityHandler = nil

        _ = ProcessRunner.reapProcess(process, killIfStillRunning: true)
        try? outPipe.fileHandleForReading.close()
        try? errPipe.fileHandleForReading.close()
    }

    deinit {
        stop()
    }
}
