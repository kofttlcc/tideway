import Foundation
import Darwin

// A separate, fixed native CLI child. Full stdout and stderr are independently
// bounded; both pipe pumps and the owned unreaped PID are joined on every exit.
package final class NativeToolProcess: @unchecked Sendable {
    private let pin: NativeCodePin, manifest: NativeRuntimeManifest, directory: NativeDirectoryPin
    private let argv: [String], lock = NSLock()
    private var pid: Int32 = 0, status: Int32 = 0, reaped = true, cancellation = false
    private var input: Int32 = -1, output: Int32 = -1, errorOutput: Int32 = -1
    private var stdout = Data(), stderr = Data(), failure: NativeRuntimeFailure?
    private var began: Double?, finished: Double?
    private var pump: Task<Void, Never>?
    package init(pin: NativeCodePin, manifest: NativeRuntimeManifest, directory: NativeDirectoryPin, argv: [String]) throws {
        self.pin = pin; self.manifest = manifest; self.directory = directory; self.argv = argv
        try pin.revalidate(); try NativeFiles.verify(directory)
        var incoming = [Int32](repeating: -1, count: 2), outgoing = incoming, errors = incoming
        func closePipes() { for fd in incoming + outgoing + errors where fd >= 0 { close(fd) } }
        guard pipe(&incoming) == 0, pipe(&outgoing) == 0, pipe(&errors) == 0 else { closePipes(); throw NativeRuntimeFailure("toolResources", "CLI pipe 無法建立") }
        let cwd = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard cwd >= 0 else { closePipes(); throw NativeRuntimeFailure("workDirectoryUnavailable", "CLI 工作目錄無法開啟") }
        defer { close(cwd) }
        var held = stat()
        guard fstat(cwd, &held) == 0, UInt64(held.st_dev) == directory.device, UInt64(held.st_ino) == directory.inode else { closePipes(); throw NativeRuntimeFailure("workDirectoryChanged", "CLI 目錄身分改變") }
        var actions: posix_spawn_file_actions_t?, attributes: posix_spawnattr_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { closePipes(); throw NativeRuntimeFailure("toolResources", "CLI spawn actions") }
        defer { posix_spawn_file_actions_destroy(&actions) }
        guard posix_spawnattr_init(&attributes) == 0 else { closePipes(); throw NativeRuntimeFailure("toolResources", "CLI spawn attributes") }
        defer { posix_spawnattr_destroy(&attributes) }
        var code = posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT))
        for fd in incoming + outgoing + errors { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }
        code |= posix_spawn_file_actions_adddup2(&actions, incoming[0], STDIN_FILENO)
        code |= posix_spawn_file_actions_adddup2(&actions, outgoing[1], STDOUT_FILENO)
        code |= posix_spawn_file_actions_adddup2(&actions, errors[1], STDERR_FILENO)
        code |= posix_spawn_file_actions_addfchdir_np(&actions, cwd)
        for fd in incoming + outgoing + errors where fd > STDERR_FILENO { code |= posix_spawn_file_actions_addclose(&actions, fd) }
        code |= posix_spawn_file_actions_addclose(&actions, cwd)
        guard code == 0 else { closePipes(); throw NativeRuntimeFailure("toolResources", "CLI spawn file actions") }
        let binaryPath: String = pin.binary.path
        let argStrings: [String] = [binaryPath] + argv
        var args: [UnsafeMutablePointer<CChar>?] = argStrings.map { $0.withCString { strdup($0) } } + [nil]
        var environment = [strdup("PATH=/usr/bin:/bin"), strdup("HOME=" + directory.path), nil]
        defer { for pointer in args + environment { free(pointer) } }
        let result = posix_spawn(&pid, binaryPath, &actions, &attributes, &args, &environment)
        close(incoming[0]); close(outgoing[1]); close(errors[1])
        guard result == 0 else { close(incoming[1]); close(outgoing[0]); close(errors[0]); throw NativeRuntimeFailure("toolSpawn", "固定 CLI 啟動失敗 \(result)") }
        reaped = false; began = Date().timeIntervalSince1970
        input = incoming[1]; output = outgoing[0]; errorOutput = errors[0]
        for fd in [input, output, errorOutput] { _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK) }
        _ = fcntl(input, F_SETNOSIGPIPE, 1)
        pump = Task.detached { [self] in runPump() }
    }
    private func update() {
        guard !reaped else { return }
        let value = waitpid(pid, &status, WNOHANG)
        if value == pid { reaped = true; finished = Date().timeIntervalSince1970 }
        else if value < 0, errno == ECHILD { reaped = true; status = 127 << 8; finished = Date().timeIntervalSince1970 }
    }
    package var running: Bool { lock.withLock { update(); return !reaped } }
    package func cancel() { lock.withLock { cancellation = true } }
    private func signalOwned(_ signal: Int32) { lock.withLock { update(); if !reaped { _ = kill(pid, signal) } } }
    private func stopAndReap() {
        signalOwned(SIGTERM)
        let end = DispatchTime.now().uptimeNanoseconds + 2_000_000_000
        while running && DispatchTime.now().uptimeNanoseconds < end { _ = poll(nil, 0, 5) }
        if running { signalOwned(SIGKILL) }
        lock.withLock {
            if !reaped { var value: Int32; repeat { value = waitpid(pid, &status, 0) } while value < 0 && errno == EINTR; reaped = true; finished = Date().timeIntervalSince1970 }
        }
    }
    private func readPipe(_ fd: Int32, error: Bool) throws -> Bool {
        guard fd >= 0 else { return false }
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count == 0 { return false }
            if count < 0 {
                if errno == EINTR { continue }; if errno == EAGAIN { return true }
                throw NativeRuntimeFailure("toolRead", "CLI output pipe 失敗")
            }
            try lock.withLock {
                let retained = error ? stderr.count : stdout.count
                guard retained <= NativeToolLimits.output - count else { throw NativeRuntimeFailure("toolOutputLimit", "原生輸出超過 32 MiB 界線；顯示為失敗，不採用截斷結果。") }
                if error { stderr.append(contentsOf: buffer.prefix(count)) } else { stdout.append(contentsOf: buffer.prefix(count)) }
            }
        }
    }
    private func runPump() {
        let deadline = DispatchTime.now().uptimeNanoseconds + 90_000_000_000
        var inputOpen = true, outOpen = true, errOpen = true
        defer {
            for fd in [input, output, errorOutput] where fd >= 0 { close(fd) }
            input = -1; output = -1; errorOutput = -1
        }
        do {
            while running || outOpen || errOpen {
                guard !lock.withLock({ cancellation }) else { throw NativeRuntimeFailure("cancelled", "CLI 已取消") }
                guard DispatchTime.now().uptimeNanoseconds < deadline else { throw NativeRuntimeFailure("toolTimeout", "CLI 超過執行期限") }
                if inputOpen {
                    close(input); input = -1; inputOpen = false
                }
                if outOpen { outOpen = try readPipe(output, error: false) }
                if errOpen { errOpen = try readPipe(errorOutput, error: true) }
                _ = poll(nil, 0, 5)
            }
        } catch {
            lock.withLock { failure = error as? NativeRuntimeFailure ?? .init("toolRead", "CLI 讀取失敗") }
            stopAndReap()
            // Drain whatever the native process emitted before cancellation;
            // a limit failure is marked and never represented as full output.
            _ = try? readPipe(output, error: false); _ = try? readPipe(errorOutput, error: true)
        }
    }
    package func join() async -> (NativeToolProcessReceipt, Data, Data, NativeRuntimeFailure?) {
        await pump?.value
        await Task.detached { [self] in stopAndReap() }.value
        return lock.withLock {
            var receipt = NativeToolProcessReceipt(coreSHA256: pin.sha256, coreCDHash: pin.cdhash, coreVersion: manifest.coreVersion, coreBuild: manifest.coreBuild)
            receipt.pid = pid; receipt.reaped = reaped; receipt.exit = status & 0x7f == 0 ? (status >> 8) & 255 : 128 + (status & 0x7f)
            receipt.signal = status & 0x7f != 0; receipt.argv = argv; receipt.cwd = directory.path
            receipt.started = began; receipt.finished = finished; receipt.stdoutBytes = stdout.count; receipt.stderrBytes = stderr.count; receipt.cancelled = cancellation
            return (receipt, stdout, stderr, failure)
        }
    }
    package func currentReceipt() -> NativeToolProcessReceipt {
        lock.withLock {
            update(); var receipt = NativeToolProcessReceipt(coreSHA256: pin.sha256, coreCDHash: pin.cdhash, coreVersion: manifest.coreVersion, coreBuild: manifest.coreBuild)
            receipt.pid = pid; receipt.reaped = reaped; receipt.argv = argv; receipt.cwd = directory.path; receipt.started = began
            return receipt
        }
    }
    deinit { stopAndReap() }
}
