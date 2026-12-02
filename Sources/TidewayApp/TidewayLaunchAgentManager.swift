import Darwin
import Foundation

protocol LaunchAgentCommandRunner: Sendable {
    func runLaunchctl(_ arguments: [String]) throws -> (exitCode: Int32, output: String)
}

struct LiveLaunchAgentCommandRunner: LaunchAgentCommandRunner {
    static let launchctlPath = "/bin/launchctl"

    init() {}

    func runLaunchctl(_ arguments: [String]) throws -> (exitCode: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Self.launchctlPath)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let outputData = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let output = String(data: outputData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (process.terminationStatus, output)
    }
}

struct TidewayLaunchAgentStatus: Equatable, Sendable {
    let plistInstalled: Bool
    let runAtLoad: Bool
    let keepAliveOnCrash: Bool
    let executablePath: String
    let isProtectedInstall: Bool
    let message: String

    init(
        plistInstalled: Bool,
        runAtLoad: Bool,
        keepAliveOnCrash: Bool,
        executablePath: String,
        isProtectedInstall: Bool,
        message: String
    ) {
        self.plistInstalled = plistInstalled
        self.runAtLoad = runAtLoad
        self.keepAliveOnCrash = keepAliveOnCrash
        self.executablePath = executablePath
        self.isProtectedInstall = isProtectedInstall
        self.message = message
    }
}

enum TidewayLaunchAgentError: LocalizedError, Equatable, Sendable {
    case notProtectedInstall(currentPath: String, expectedPath: String)
    case plistSerializationFailed(String)
    case fileOperationFailed(String)
    case launchctlFailed(arguments: [String], exitCode: Int32, output: String)

    var errorDescription: String? {
        switch self {
        case .notProtectedInstall(_, let expectedPath):
            return "尚未安裝到受保護的本機路徑（\(expectedPath)）。請先透過 .pkg 安裝包完成安裝，再啟用登入自動啟動或常駐守護。"
        case .plistSerializationFailed(let detail):
            return "無法產生 LaunchAgent 設定檔：\(detail)"
        case .fileOperationFailed(let detail):
            return "無法讀寫 LaunchAgent 設定檔：\(detail)"
        case .launchctlFailed(let arguments, let exitCode, let output):
            let cmd = arguments.joined(separator: " ")
            let suffix = output.isEmpty ? "" : "（\(output)）"
            return "launchctl \(cmd) 執行失敗（exit=\(exitCode)）\(suffix)"
        }
    }
}

/// Manages the user-level LaunchAgent (`local.tideway.app.autostart`) for login auto-start
/// and crash-takeover standby supervision.
final class TidewayLaunchAgentManager: Sendable {
    static let label = "local.tideway.app.autostart"
    static let protectedExecutablePath = "/Library/Application Support/TidewayLocal/versions/current/Tideway.app/Contents/MacOS/TidewayApp"
    static let launchedByAgentArgument = "--launched-by-agent"

    let launchAgentsDirectory: URL
    let currentExecutablePath: String
    let protectedExecutablePath: String
    let uid: uid_t
    let runner: any LaunchAgentCommandRunner

    var plistURL: URL {
        launchAgentsDirectory.appendingPathComponent("\(Self.label).plist")
    }

    var domainTarget: String {
        "gui/\(uid)"
    }

    var serviceTarget: String {
        "gui/\(uid)/\(Self.label)"
    }

    init(
        launchAgentsDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true),
        currentExecutablePath: String = Bundle.main.executablePath ?? CommandLine.arguments.first ?? "",
        protectedExecutablePath: String = TidewayLaunchAgentManager.protectedExecutablePath,
        uid: uid_t = Darwin.getuid(),
        runner: any LaunchAgentCommandRunner = LiveLaunchAgentCommandRunner()
    ) {
        self.launchAgentsDirectory = launchAgentsDirectory
        self.currentExecutablePath = currentExecutablePath
        self.protectedExecutablePath = protectedExecutablePath
        self.uid = uid
        self.runner = runner
    }

    func isProtectedInstallPresent() -> Bool {
        var info = stat()
        let statResult: Int32 = stat(protectedExecutablePath, &info)
        guard statResult == 0,
              (info.st_mode & S_IFMT) == S_IFREG else {
            return false
        }
        return FileManager.default.isExecutableFile(atPath: protectedExecutablePath)
    }

    func desiredPlist(for preferences: TidewayGuardianPreferences) -> [String: Any]? {
        guard preferences.autoStartAtLoginAndEnableTUN || preferences.alwaysOnProxy else {
            return nil
        }
        let keepAliveValue: Any = preferences.alwaysOnProxy ? ["SuccessfulExit": false] : false
        return [
            "Label": Self.label,
            "ProgramArguments": [protectedExecutablePath, Self.launchedByAgentArgument],
            "RunAtLoad": preferences.autoStartAtLoginAndEnableTUN,
            "KeepAlive": keepAliveValue,
            "ThrottleInterval": 5,
            "LimitLoadToSessionType": "Aqua",
            "ProcessType": "Interactive",
        ]
    }

    func currentStatus() -> TidewayLaunchAgentStatus {
        let protectedPresent = isProtectedInstallPresent()
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return TidewayLaunchAgentStatus(
                plistInstalled: false,
                runAtLoad: false,
                keepAliveOnCrash: false,
                executablePath: protectedExecutablePath,
                isProtectedInstall: protectedPresent,
                message: "未啟用登入自動啟動與背景常駐守護。"
            )
        }
        let programArgs = plist["ProgramArguments"] as? [String] ?? []
        let executablePath = programArgs.first ?? protectedExecutablePath
        let runAtLoad = (plist["RunAtLoad"] as? Bool) ?? false
        let keepAliveOnCrash: Bool
        if let keepAliveDict = plist["KeepAlive"] as? [String: Any] {
            keepAliveOnCrash = (keepAliveDict["SuccessfulExit"] as? Bool) == false
        } else {
            keepAliveOnCrash = (plist["KeepAlive"] as? Bool) ?? false
        }
        let message = Self.describeEnabledState(runAtLoad: runAtLoad, keepAliveOnCrash: keepAliveOnCrash)
        return TidewayLaunchAgentStatus(
            plistInstalled: true,
            runAtLoad: runAtLoad,
            keepAliveOnCrash: keepAliveOnCrash,
            executablePath: executablePath,
            isProtectedInstall: protectedPresent,
            message: message
        )
    }

    @discardableResult
    func synchronize(
        preferences: TidewayGuardianPreferences,
        allowUninstalledOverride: Bool = false
    ) throws -> TidewayLaunchAgentStatus {
        let protectedPresent = isProtectedInstallPresent()

        guard let plist = desiredPlist(for: preferences) else {
            // Best-effort bootout; ignore expected codes when service is not currently loaded.
            _ = try? runner.runLaunchctl(["bootout", serviceTarget])
            try removePlistIfExists()
            return TidewayLaunchAgentStatus(
                plistInstalled: false,
                runAtLoad: false,
                keepAliveOnCrash: false,
                executablePath: protectedExecutablePath,
                isProtectedInstall: protectedPresent,
                message: "已停用 LaunchAgent 並移除設定檔。"
            )
        }

        guard allowUninstalledOverride || protectedPresent else {
            throw TidewayLaunchAgentError.notProtectedInstall(
                currentPath: currentExecutablePath,
                expectedPath: protectedExecutablePath
            )
        }

        let plistData: Data
        do {
            plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        } catch {
            throw TidewayLaunchAgentError.plistSerializationFailed(error.localizedDescription)
        }

        try writePlistAtomically(plistData, to: plistURL)

        // Unload any stale definition first; non-zero exit when not loaded is expected.
        _ = try? runner.runLaunchctl(["bootout", serviceTarget])

        let enableResult = try runner.runLaunchctl(["enable", serviceTarget])
        if enableResult.exitCode != 0 && !Self.isBenignEnableError(enableResult) {
            throw TidewayLaunchAgentError.launchctlFailed(
                arguments: ["enable", serviceTarget],
                exitCode: enableResult.exitCode,
                output: enableResult.output
            )
        }

        var bootstrapResult = try runner.runLaunchctl(["bootstrap", domainTarget, plistURL.path])
        if bootstrapResult.exitCode != 0 && Self.isAlreadyBootstrappedError(bootstrapResult) {
            _ = try? runner.runLaunchctl(["bootout", serviceTarget])
            bootstrapResult = try runner.runLaunchctl(["bootstrap", domainTarget, plistURL.path])
        }
        if bootstrapResult.exitCode != 0 {
            throw TidewayLaunchAgentError.launchctlFailed(
                arguments: ["bootstrap", domainTarget, plistURL.path],
                exitCode: bootstrapResult.exitCode,
                output: bootstrapResult.output
            )
        }

        if preferences.alwaysOnProxy {
            // Ensure the standby crash-takeover watcher is active immediately even if RunAtLoad is false.
            let kickstartResult = try runner.runLaunchctl(["kickstart", serviceTarget])
            if kickstartResult.exitCode != 0 && !Self.isBenignKickstartError(kickstartResult) {
                throw TidewayLaunchAgentError.launchctlFailed(
                    arguments: ["kickstart", serviceTarget],
                    exitCode: kickstartResult.exitCode,
                    output: kickstartResult.output
                )
            }
        }

        let message = Self.describeEnabledState(
            runAtLoad: preferences.autoStartAtLoginAndEnableTUN,
            keepAliveOnCrash: preferences.alwaysOnProxy
        )
        return TidewayLaunchAgentStatus(
            plistInstalled: true,
            runAtLoad: preferences.autoStartAtLoginAndEnableTUN,
            keepAliveOnCrash: preferences.alwaysOnProxy,
            executablePath: protectedExecutablePath,
            isProtectedInstall: protectedPresent || allowUninstalledOverride,
            message: message
        )
    }

    // MARK: - Private

    private static func describeEnabledState(runAtLoad: Bool, keepAliveOnCrash: Bool) -> String {
        switch (runAtLoad, keepAliveOnCrash) {
        case (true, true):
            return "已啟用登入自動啟動與崩潰接管常駐守護。"
        case (true, false):
            return "已啟用登入自動啟動（未啟用崩潰接管常駐）。"
        case (false, true):
            return "已啟用崩潰接管常駐守護（未啟用登入自動啟動）。"
        case (false, false):
            return "未啟用登入自動啟動與背景常駐守護。"
        }
    }

    private static func isBenignEnableError(_ result: (exitCode: Int32, output: String)) -> Bool {
        let lowered = result.output.lowercased()
        return lowered.contains("already enabled")
    }

    private static func isAlreadyBootstrappedError(_ result: (exitCode: Int32, output: String)) -> Bool {
        if result.exitCode == 37 { return true }
        let lowered = result.output.lowercased()
        return lowered.contains("already bootstrapped") || lowered.contains("service already loaded")
    }

    private static func isBenignKickstartError(_ result: (exitCode: Int32, output: String)) -> Bool {
        if result.exitCode == 36 || result.exitCode == 37 { return true }
        let lowered = result.output.lowercased()
        return lowered.contains("already running") || lowered.contains("in progress")
    }

    private func removePlistIfExists() throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: plistURL.path) else { return }
        do {
            try fm.removeItem(at: plistURL)
        } catch {
            throw TidewayLaunchAgentError.fileOperationFailed(error.localizedDescription)
        }
    }

    private func writePlistAtomically(_ data: Data, to destination: URL) throws {
        let fm = FileManager.default
        let directory = destination.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw TidewayLaunchAgentError.fileOperationFailed("建立目錄失敗：\(error.localizedDescription)")
        }

        let parentFD = Darwin.open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard parentFD >= 0 else {
            throw TidewayLaunchAgentError.fileOperationFailed("無法開啟目錄（errno=\(errno)）")
        }
        defer { Darwin.close(parentFD) }

        let tempName = ".tmp-\(Self.label)-\(UUID().uuidString).plist"
        let fd = Darwin.openat(
            parentFD,
            tempName,
            O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,
            0o644
        )
        guard fd >= 0 else {
            throw TidewayLaunchAgentError.fileOperationFailed("無法建立暫存 plist（errno=\(errno)）")
        }

        var renamed = false
        defer {
            Darwin.close(fd)
            if !renamed {
                Darwin.unlinkat(parentFD, tempName, 0)
            }
        }

        try data.withUnsafeBytes { buffer in
            guard let baseAddress = buffer.baseAddress else { return }
            var offset = 0
            while offset < buffer.count {
                let written = Darwin.write(fd, baseAddress.advanced(by: offset), buffer.count - offset)
                if written < 0 && errno == EINTR { continue }
                guard written > 0 else {
                    throw TidewayLaunchAgentError.fileOperationFailed("寫入 plist 失敗（errno=\(errno)）")
                }
                offset += written
            }
        }

        guard Darwin.fchmod(fd, 0o644) == 0 else {
            throw TidewayLaunchAgentError.fileOperationFailed("設定 plist 權限 0644 失敗（errno=\(errno)）")
        }
        guard Darwin.fsync(fd) == 0 else {
            throw TidewayLaunchAgentError.fileOperationFailed("同步 plist 至磁碟失敗（errno=\(errno)）")
        }
        guard Darwin.renameat(parentFD, tempName, parentFD, destination.lastPathComponent) == 0 else {
            throw TidewayLaunchAgentError.fileOperationFailed("原子替換 plist 失敗（errno=\(errno)）")
        }
        renamed = true
        _ = Darwin.fsync(parentFD)
    }
}
