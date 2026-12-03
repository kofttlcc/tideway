import Darwin
import Foundation

/// Isolated one-shot non-destructive migration shim from legacy `Xiliu` user state
/// (`~/Library/Application Support/XiliuNativeEditor`, UserDefaults, user LaunchAgent,
/// and legacy backup/tool file markers) to `Tideway`.
///
/// This file is the SOLE Swift source file allowed to reference `Xiliu`/`xiliu`
/// after WP-14 rebrand (enforced by `scripts/remote_static_verify.py --post-rebrand`).
typealias LegacyBrandMigration = LegacyXiliuMigration

enum LegacyXiliuMigration {
    static let legacyAppBundleIdentifier = "local.xiliu.app.native.development"
    static let legacyDataRootName = "XiliuNativeEditor"
    static let legacyAutostartLabel = "local.xiliu.app.autostart"
    static let legacyToolResultExtension = ".xiliu-result"
    static let legacyToolResultFileType = "xiliu-result"
    static let legacyDocumentBackupDomain = Data("XiliuNativeData-v1".utf8)
    static let legacyToolOutputBackupDomain = Data("XiliuNativeSelectedToolOutput-v1".utf8)

    private static let legacyUserDefaultsKeyMap: [(oldKey: String, newKey: String)] = [
        ("xiliu.tideway.nodeConnectivity.testURL", "tideway.nodeConnectivity.testURL"),
        ("xiliu.tideway.nodeConnectivity.timeoutSeconds", "tideway.nodeConnectivity.timeoutSeconds"),
        ("xiliu.tideway.nodeConnectivity.sortNodesByLatency", "tideway.nodeConnectivity.sortNodesByLatency"),
        ("tideway.showSpeedInMenuBar", "tideway.showSpeedInMenuBar"),
    ]

    struct Result: Equatable, Sendable {
        var migratedDataRoot: Bool = false
        var migratedUserDefaultsCount: Int = 0
        var cleanedLegacyLaunchAgent: Bool = false
    }

    @discardableResult
    static func migrateIfNeeded(
        appSupportDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true),
        launchAgentsDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true),
        defaults: UserDefaults = .standard,
        legacyDefaults: UserDefaults? = UserDefaults(suiteName: LegacyXiliuMigration.legacyAppBundleIdentifier),
        runLaunchctl: Bool = true
    ) -> Result {
        var result = Result()
        let fm = FileManager.default
        let legacyRoot = appSupportDirectory.appendingPathComponent(legacyDataRootName, isDirectory: true)
        let targetRoot = appSupportDirectory.appendingPathComponent("TidewayNativeEditor", isDirectory: true)

        // 1. Atomic same-volume rename of user data root ONLY when target does not yet exist.
        //    Refuse symlink sources; never overwrite or delete an existing TidewayNativeEditor.
        var legacyStat = stat()
        var targetStat = stat()
        let hasLegacy = lstat(legacyRoot.path, &legacyStat) == 0 && (legacyStat.st_mode & S_IFMT) == S_IFDIR
        let hasTarget = lstat(targetRoot.path, &targetStat) == 0
        if hasLegacy && !hasTarget {
            do {
                try fm.moveItem(at: legacyRoot, to: targetRoot)
                result.migratedDataRoot = true
            } catch {
                // Non-destructive fallback: leave legacyRoot untouched so no user data is ever lost.
            }
        }

        // 2. Migrate legacy UserDefaults keys from the legacy Xiliu bundle domain
        //    (with same-suite fallback for renamed keys) only if the target key is unset.
        for (oldKey, newKey) in legacyUserDefaultsKeyMap {
            if defaults.object(forKey: newKey) == nil {
                let oldValue = legacyDefaults?.object(forKey: oldKey)
                    ?? (oldKey != newKey ? defaults.object(forKey: oldKey) : nil)
                if let oldValue {
                    defaults.set(oldValue, forKey: newKey)
                    result.migratedUserDefaultsCount += 1
                }
            }
        }

        // 3. Migrate legacy per-user autostart LaunchAgent plist if present.
        let legacyPlist = launchAgentsDirectory.appendingPathComponent("\(legacyAutostartLabel).plist")
        var plistStat = stat()
        if lstat(legacyPlist.path, &plistStat) == 0 && (plistStat.st_mode & S_IFMT) == S_IFREG {
            if runLaunchctl {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/bin/launchctl")
                proc.arguments = ["bootout", "gui/\(getuid())/\(legacyAutostartLabel)"]
                proc.standardOutput = FileHandle.nullDevice
                proc.standardError = FileHandle.nullDevice
                try? proc.run()
                proc.waitUntilExit()
            }
            try? fm.removeItem(at: legacyPlist)
            result.cleanedLegacyLaunchAgent = true
        }

        return result
    }
}
