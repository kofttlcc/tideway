import Foundation
import Darwin
import TidewayCore
import TidewayTestSupport

public enum E2EError: Error, CustomStringConvertible, Sendable {
    case message(String)
    public var description: String {
        switch self {
        case .message(let text): return text
        }
    }
}

public struct R5EnvironmentSnapshot: Equatable, Sendable {
    public let hasGitDirectory: Bool
    public let liveTidewayProcesses: [String]
    public let userAppSupportExists: Bool
    public let userAppSupportMTime: TimeInterval?
    public let systemLocalExists: Bool
    public let systemLocalMTime: TimeInterval?
    public let scutilProxy: String
    public let scutilDNS: String
    public let netstatRoutes: String
    public let ifconfigList: String

    public static func capture() throws -> R5EnvironmentSnapshot {
        let fm = FileManager.default
        let gitExists = fm.fileExists(atPath: E2EEnvironment.repoRoot.appendingPathComponent(".git").path)

        let psResult = try ProcessRunner.run(
            executable: "/bin/ps",
            arguments: ["-axo", "pid=,lstart=,comm="],
            timeout: 5.0
        )
        let tidewayLines = psResult.stdoutText
            .components(separatedBy: .newlines)
            .filter { $0.contains("Tideway.app") || $0.contains("NativeRuntimeAgent") || $0.contains("NativeTUNHelper") }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .sorted()

        let userAppSupport = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/TidewayNativeEditor")
        let (userExists, userMTime) = statDirectory(userAppSupport.path)

        let systemLocal = "/Library/Application Support/TidewayLocal"
        let (sysExists, sysMTime) = statDirectory(systemLocal)

        let proxy = (try? ProcessRunner.run(executable: "/usr/sbin/scutil", arguments: ["--proxy"], timeout: 5.0).stdoutText) ?? ""
        let dns = (try? ProcessRunner.run(executable: "/usr/sbin/scutil", arguments: ["--dns"], timeout: 5.0).stdoutText) ?? ""
        let rawRoutes = (try? ProcessRunner.run(executable: "/usr/sbin/netstat", arguments: ["-rn", "-f", "inet"], timeout: 5.0).stdoutText) ?? ""
        // Strip transient per-second ARP/host cache Expire countdown column (column 5) while preserving Destination, Gateway, Flags, Netif.
        let routes = rawRoutes
            .components(separatedBy: .newlines)
            .map { line -> String in
                let cols = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
                guard cols.count >= 5, cols[0] != "Destination", cols[0] != "Routing", cols[0] != "Internet:" else {
                    return line
                }
                return cols.prefix(4).joined(separator: " ")
            }
            .joined(separator: "\n")
        let ifaces = (try? ProcessRunner.run(executable: "/sbin/ifconfig", arguments: ["-l"], timeout: 5.0).stdoutText) ?? ""

        return R5EnvironmentSnapshot(
            hasGitDirectory: gitExists,
            liveTidewayProcesses: tidewayLines,
            userAppSupportExists: userExists,
            userAppSupportMTime: userMTime,
            systemLocalExists: sysExists,
            systemLocalMTime: sysMTime,
            scutilProxy: proxy,
            scutilDNS: dns,
            netstatRoutes: routes,
            ifconfigList: ifaces
        )
    }

    private static func statDirectory(_ path: String) -> (Bool, TimeInterval?) {
        var st = Darwin.stat()
        guard lstat(path, &st) == 0 else { return (false, nil) }
        let ts = TimeInterval(st.st_mtimespec.tv_sec) + TimeInterval(st.st_mtimespec.tv_nsec) / 1_000_000_000.0
        return (true, ts)
    }
}

public enum E2EEnvironment {
    public static var packageRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // E2EHarness
            .deletingLastPathComponent() // Sources
            .deletingLastPathComponent() // TidewayE2ESuite
            .resolvingSymlinksInPath()
    }

    public static var repoRoot: URL {
        packageRoot
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
            .resolvingSymlinksInPath()
    }

    public static var fixturesDir: URL {
        packageRoot.appendingPathComponent("Fixtures", isDirectory: true)
    }

    public static var overhaulFixturesDir: URL {
        repoRoot.appendingPathComponent("Tests/Fixtures/OverhaulE2E", isDirectory: true)
    }

    public static var singBoxBinary: URL {
        repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/sing-box")
    }

    public static var nativeCoreWorkerBinary: URL {
        repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/NativeCoreWorker")
    }

    public static var scriptWorkerEntitlements: URL {
        repoRoot.appendingPathComponent("Packaging/ScriptWorker.entitlements")
    }

    public static func fixtureURL(_ relativePath: String) -> URL {
        fixturesDir.appendingPathComponent(relativePath)
    }

    public static func fixtureData(_ relativePath: String) throws -> Data {
        try Data(contentsOf: fixtureURL(relativePath))
    }

    public static func fixtureString(_ relativePath: String) throws -> String {
        String(decoding: try fixtureData(relativePath), as: UTF8.self)
    }

    public static func overhaulFixtureURL(_ relativePath: String) -> URL {
        overhaulFixturesDir.appendingPathComponent(relativePath)
    }

    public static func overhaulFixtureData(_ relativePath: String) throws -> Data {
        try Data(contentsOf: overhaulFixtureURL(relativePath))
    }

    public static func overhaulFixtureString(_ relativePath: String) throws -> String {
        String(decoding: try overhaulFixtureData(relativePath), as: UTF8.self)
    }

    public static func scriptWorkerBinary() throws -> URL {
        var candidates: [URL] = []
        if let env = ProcessInfo.processInfo.environment["TIDEWAY_SCRIPT_WORKER_PATH"], !env.isEmpty {
            candidates.append(URL(fileURLWithPath: env))
        }
        for bundle in Bundle.allBundles where bundle.bundleURL.pathExtension == "xctest" {
            candidates.append(bundle.bundleURL.deletingLastPathComponent().appendingPathComponent("ScriptWorker"))
        }
        candidates.append(URL(fileURLWithPath: "/tmp/tideway-shared-scratch/scratch/debug/ScriptWorker"))
        candidates.append(repoRoot.appendingPathComponent(".build/e2e-root-scratch/debug/ScriptWorker"))
        candidates.append(repoRoot.appendingPathComponent(".build/test-scratch/debug/ScriptWorker"))
        candidates.append(repoRoot.appendingPathComponent(".build/out/Products/Debug/ScriptWorker"))
        candidates.append(repoRoot.appendingPathComponent(".build/debug/ScriptWorker"))

        if let found = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) {
            return found.resolvingSymlinksInPath()
        }
        throw E2EError.message("ScriptWorker binary not found in candidates: \(candidates.map(\.path).joined(separator: ", "))")
    }

    public static func canonicalURL(_ url: URL) -> URL {
        if let resolved = Darwin.realpath(url.path, nil) {
            defer { free(resolved) }
            return URL(fileURLWithPath: String(cString: resolved), isDirectory: url.hasDirectoryPath)
        }
        return url.resolvingSymlinksInPath()
    }

    /// Creates an isolated 0o700 temp directory on local APFS `/tmp/tideway-shared-scratch/e2e-test-tmp` (compatible with `DurableFile.write` and `renamex_np`).
    public static func makeTempDir(label: String) throws -> URL {
        let base = URL(fileURLWithPath: "/tmp/tideway-shared-scratch/e2e-test-tmp", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: base.path)
        let dir = base.appendingPathComponent("\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        let resolved = dir.resolvingSymlinksInPath()
        APFSCoWTestSupport.registerForExitCleanup(resolved)
        return resolved
    }

    public static func runLoopbackSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        return URLSession(configuration: config)
    }
}
