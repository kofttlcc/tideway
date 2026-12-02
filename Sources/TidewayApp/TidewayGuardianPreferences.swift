import Darwin
import Foundation
import TidewayCore

/// Persistent preferences controlling login auto-start, always-on crash takeover,
/// and the periodic TUN watchdog.
struct TidewayGuardianPreferences: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 2
    static let legacyDefaultWatchdogIntervalSeconds = 8
    static let defaultWatchdogIntervalSeconds = 60
    static let minWatchdogIntervalSeconds = 5
    static let maxWatchdogIntervalSeconds = 300

    var autoStartAtLoginAndEnableTUN: Bool = false
    var alwaysOnProxy: Bool = false
    var watchdogEnabled: Bool = true
    var watchdogIntervalSeconds: Int = defaultWatchdogIntervalSeconds {
        didSet {
            let clamped = Self.clampWatchdogInterval(watchdogIntervalSeconds)
            if watchdogIntervalSeconds != clamped {
                watchdogIntervalSeconds = clamped
            }
        }
    }

    var effectiveWatchdogEnabled: Bool {
        alwaysOnProxy || watchdogEnabled
    }

    var enforcesPureTUN: Bool {
        autoStartAtLoginAndEnableTUN || alwaysOnProxy
    }

    static func clampWatchdogInterval(_ value: Int) -> Int {
        min(max(value, minWatchdogIntervalSeconds), maxWatchdogIntervalSeconds)
    }

    init(
        autoStartAtLoginAndEnableTUN: Bool = false,
        alwaysOnProxy: Bool = false,
        watchdogEnabled: Bool = true,
        watchdogIntervalSeconds: Int = defaultWatchdogIntervalSeconds
    ) {
        self.autoStartAtLoginAndEnableTUN = autoStartAtLoginAndEnableTUN
        self.alwaysOnProxy = alwaysOnProxy
        self.watchdogEnabled = watchdogEnabled
        self.watchdogIntervalSeconds = Self.clampWatchdogInterval(watchdogIntervalSeconds)
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case autoStartAtLoginAndEnableTUN
        case alwaysOnProxy
        case watchdogEnabled
        case watchdogIntervalSeconds
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedSchema = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        autoStartAtLoginAndEnableTUN = try container.decodeIfPresent(Bool.self, forKey: .autoStartAtLoginAndEnableTUN) ?? false
        alwaysOnProxy = try container.decodeIfPresent(Bool.self, forKey: .alwaysOnProxy) ?? false
        watchdogEnabled = try container.decodeIfPresent(Bool.self, forKey: .watchdogEnabled) ?? true
        let rawInterval = try container.decodeIfPresent(Int.self, forKey: .watchdogIntervalSeconds)
        if let rawInterval {
            if decodedSchema < Self.currentSchemaVersion && rawInterval == Self.legacyDefaultWatchdogIntervalSeconds {
                watchdogIntervalSeconds = Self.defaultWatchdogIntervalSeconds
            } else {
                watchdogIntervalSeconds = Self.clampWatchdogInterval(rawInterval)
            }
        } else {
            watchdogIntervalSeconds = Self.defaultWatchdogIntervalSeconds
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.currentSchemaVersion, forKey: .schemaVersion)
        try container.encode(autoStartAtLoginAndEnableTUN, forKey: .autoStartAtLoginAndEnableTUN)
        try container.encode(alwaysOnProxy, forKey: .alwaysOnProxy)
        try container.encode(watchdogEnabled, forKey: .watchdogEnabled)
        try container.encode(watchdogIntervalSeconds, forKey: .watchdogIntervalSeconds)
    }
}

enum TidewayWatchdogEventSeverity: String, Codable, Sendable {
    case info
    case recovered
    case warning
    case critical
}

struct TidewayWatchdogEvent: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let timestamp: Date
    let kind: String
    let severity: TidewayWatchdogEventSeverity
    let summary: String
    let detail: String?

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        kind: String,
        severity: TidewayWatchdogEventSeverity,
        summary: String,
        detail: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.kind = kind
        self.severity = severity
        self.summary = summary
        self.detail = detail
    }
}

/// Durable file-backed store for guardian preferences and capped FIFO watchdog events.
/// Writes strictly via `DurableFile.write` under `dataRoot` and never accesses Keychain.
final class TidewayGuardianStore: @unchecked Sendable {
    static let preferencesFilename = "guardian-preferences.json"
    static let eventsFilename = "watchdog-events.json"
    static let defaultMaxEvents = 50
    private static let maximumReadableBytes = 1024 * 1024

    let dataRoot: URL
    let maxEvents: Int
    private let lock = NSLock()

    var preferencesURL: URL {
        dataRoot.appendingPathComponent(Self.preferencesFilename)
    }

    var eventsURL: URL {
        dataRoot.appendingPathComponent(Self.eventsFilename)
    }

    init(dataRoot: URL, maxEvents: Int = TidewayGuardianStore.defaultMaxEvents) {
        self.dataRoot = dataRoot
        self.maxEvents = max(1, maxEvents)
    }

    func loadPreferences() -> TidewayGuardianPreferences {
        lock.lock()
        defer { lock.unlock() }
        return loadPreferencesLocked()
    }

    func savePreferences(_ preferences: TidewayGuardianPreferences) throws {
        lock.lock()
        defer { lock.unlock() }
        try ensureDataRootExists()
        let normalized = TidewayGuardianPreferences(
            autoStartAtLoginAndEnableTUN: preferences.autoStartAtLoginAndEnableTUN,
            alwaysOnProxy: preferences.alwaysOnProxy,
            watchdogEnabled: preferences.watchdogEnabled,
            watchdogIntervalSeconds: preferences.watchdogIntervalSeconds
        )
        let data = try makeEncoder().encode(normalized)
        try DurableFile.write(data, to: preferencesURL)
    }

    func loadEvents() -> [TidewayWatchdogEvent] {
        lock.lock()
        defer { lock.unlock() }
        return loadEventsLocked()
    }

    @discardableResult
    func appendEvent(_ event: TidewayWatchdogEvent) throws -> [TidewayWatchdogEvent] {
        lock.lock()
        defer { lock.unlock() }
        try ensureDataRootExists()
        var events = loadEventsLocked()
        events.append(event)
        events = trimFIFO(events)
        let data = try makeEncoder().encode(events)
        try DurableFile.write(data, to: eventsURL)
        return events
    }

    @discardableResult
    func recordEvent(
        kind: String,
        severity: TidewayWatchdogEventSeverity,
        summary: String,
        detail: String? = nil,
        timestamp: Date = Date()
    ) throws -> [TidewayWatchdogEvent] {
        let event = TidewayWatchdogEvent(
            timestamp: timestamp,
            kind: kind,
            severity: severity,
            summary: summary,
            detail: detail
        )
        return try appendEvent(event)
    }

    func saveEvents(_ events: [TidewayWatchdogEvent]) throws {
        lock.lock()
        defer { lock.unlock() }
        try ensureDataRootExists()
        let trimmed = trimFIFO(events)
        let data = try makeEncoder().encode(trimmed)
        try DurableFile.write(data, to: eventsURL)
    }

    func clearEvents() throws {
        try saveEvents([])
    }

    // MARK: - Private

    private func loadPreferencesLocked() -> TidewayGuardianPreferences {
        guard let data = readBoundedFile(at: preferencesURL), !data.isEmpty else {
            return TidewayGuardianPreferences()
        }
        guard let decoded = try? JSONDecoder().decode(TidewayGuardianPreferences.self, from: data) else {
            return TidewayGuardianPreferences()
        }
        return decoded
    }

    private func loadEventsLocked() -> [TidewayWatchdogEvent] {
        guard let data = readBoundedFile(at: eventsURL), !data.isEmpty else {
            return []
        }
        guard let decoded = try? JSONDecoder().decode([TidewayWatchdogEvent].self, from: data) else {
            return []
        }
        return trimFIFO(decoded)
    }

    private func trimFIFO(_ events: [TidewayWatchdogEvent]) -> [TidewayWatchdogEvent] {
        guard events.count > maxEvents else { return events }
        return Array(events.suffix(maxEvents))
    }

    private func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private func ensureDataRootExists() throws {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        if fm.fileExists(atPath: dataRoot.path, isDirectory: &isDirectory) {
            guard isDirectory.boolValue else {
                throw TidewayError.invalid("guardian data root is not a directory")
            }
            return
        }
        try fm.createDirectory(
            at: dataRoot,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
    }

    private func readBoundedFile(at url: URL) -> Data? {
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }
        var info = stat()
        guard Darwin.fstat(fd, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFREG,
              info.st_size >= 0,
              info.st_size <= Int64(Self.maximumReadableBytes) else {
            return nil
        }
        let expected = Int(info.st_size)
        if expected == 0 { return Data() }
        var buffer = [UInt8](repeating: 0, count: expected)
        var offset = 0
        while offset < expected {
            let count = Darwin.pread(fd, &buffer[offset], expected - offset, off_t(offset))
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return nil }
            offset += count
        }
        return Data(buffer)
    }
}
