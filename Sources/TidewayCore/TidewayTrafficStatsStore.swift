import Foundation
import Darwin
import CryptoKit
import SQLite3

// MARK: - Public Enums & Value Models (F15, F16, F17)

public enum TidewayTrafficTimeWindow: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case session
    case today
    case thisMonth
    case lastMonth
    case cumulative

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .session: return "本次執行"
        case .today: return "今日"
        case .thisMonth: return "本月"
        case .lastMonth: return "上月"
        case .cumulative: return "累計"
        }
    }

    public var shortDisplayName: String {
        switch self {
        case .session: return "本次"
        case .today: return "今日"
        case .thisMonth: return "本月"
        case .lastMonth: return "上月"
        case .cumulative: return "累計"
        }
    }
}

public enum TidewayTrafficDimension: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case process
    case host
    case rule
    case policy
    case `protocol`

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .process: return "應用程式"
        case .host: return "網域／IP"
        case .rule: return "規則"
        case .policy: return "策略／節點"
        case .protocol: return "協定"
        }
    }
}

public enum TidewayTrafficSortOrder: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case totalBytesDesc
    case uploadBytesDesc
    case downloadBytesDesc
    case connectionCountDesc
    case nameAsc
    case newest

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .totalBytesDesc: return "總流量優先"
        case .uploadBytesDesc: return "上傳流量優先"
        case .downloadBytesDesc: return "下載流量優先"
        case .connectionCountDesc: return "連線數優先"
        case .nameAsc: return "名稱排序"
        case .newest: return "最新連線"
        }
    }
}

public struct TidewayTrafficConnectionSample: Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var uploadBytes: UInt64
    public var downloadBytes: UInt64
    public var processPath: String?
    public var processDisplayName: String?
    public var executableName: String?
    public var bundleID: String?
    public var appBundlePath: String?
    public var userID: UInt32?
    public var userName: String?
    public var isSystemBoundary: Bool
    public var packageNames: [String]
    public var domain: String?
    public var destination: String?
    public var rule: String?
    public var rulePayload: String?
    public var outbound: String?
    public var outboundType: String?
    public var chain: [String]
    public var network: String?
    public var protocolName: String?
    public var inboundType: String?
    public var createdAt: Date?
    public var closedAt: Date?

    public init(
        id: String,
        uploadBytes: UInt64 = 0,
        downloadBytes: UInt64 = 0,
        processPath: String? = nil,
        processDisplayName: String? = nil,
        executableName: String? = nil,
        bundleID: String? = nil,
        appBundlePath: String? = nil,
        userID: UInt32? = nil,
        userName: String? = nil,
        isSystemBoundary: Bool = false,
        packageNames: [String] = [],
        domain: String? = nil,
        destination: String? = nil,
        rule: String? = nil,
        rulePayload: String? = nil,
        outbound: String? = nil,
        outboundType: String? = nil,
        chain: [String] = [],
        network: String? = nil,
        protocolName: String? = nil,
        inboundType: String? = nil,
        createdAt: Date? = nil,
        closedAt: Date? = nil
    ) {
        self.id = id
        self.uploadBytes = uploadBytes
        self.downloadBytes = downloadBytes
        self.processPath = processPath
        self.processDisplayName = processDisplayName
        self.executableName = executableName
        self.bundleID = bundleID
        self.appBundlePath = appBundlePath
        self.userID = userID
        self.userName = userName
        self.isSystemBoundary = isSystemBoundary
        self.packageNames = packageNames
        self.domain = domain
        self.destination = destination
        self.rule = rule
        self.rulePayload = rulePayload
        self.outbound = outbound
        self.outboundType = outboundType
        self.chain = chain
        self.network = network
        self.protocolName = protocolName
        self.inboundType = inboundType
        self.createdAt = createdAt
        self.closedAt = closedAt
    }

    public static func fromClashConnectionJSON(_ dict: [String: Any]) -> TidewayTrafficConnectionSample? {
        guard let rawID = dict["id"] as? String else { return nil }
        let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return nil }

        let upload = uint64Value(dict["upload"]) ?? 0
        let download = uint64Value(dict["download"]) ?? 0
        let chains = (dict["chains"] as? [String]) ?? []
        let rule = dict["rule"] as? String
        let rulePayload = dict["rulePayload"] as? String

        let createdAt: Date? = (dict["start"] as? String).flatMap { parseISO8601Date($0) }
        let metadata = (dict["metadata"] as? [String: Any]) ?? [:]

        let network = metadata["network"] as? String
        let rawType = (metadata["type"] as? String) ?? ""
        let inboundType = rawType.split(separator: "/").first.map(String.init)
        let host = metadata["host"] as? String
        let destIP = (metadata["destinationIP"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let destPort = (metadata["destinationPort"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? (metadata["destinationPort"] as? NSNumber)?.stringValue
            ?? ""
        let destination: String?
        if !destIP.isEmpty && !destPort.isEmpty {
            destination = destIP.contains(":") ? "[\(destIP)]:\(destPort)" : "\(destIP):\(destPort)"
        } else if !destIP.isEmpty {
            destination = destIP
        } else {
            destination = nil
        }

        let rawProcessPath = metadata["processPath"] as? String
        let remoteDestination = metadata["remoteDestination"] as? String
        let finalDomain = (host?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? host
            : nil
        let finalDestination = destination ?? remoteDestination

        return TidewayTrafficConnectionSample(
            id: id,
            uploadBytes: upload,
            downloadBytes: download,
            processPath: rawProcessPath,
            domain: finalDomain,
            destination: finalDestination,
            rule: rule,
            rulePayload: rulePayload,
            outbound: chains.first,
            chain: chains,
            network: network,
            inboundType: inboundType,
            createdAt: createdAt
        )
    }

    private static func uint64Value(_ raw: Any?) -> UInt64? {
        if raw is Bool { return nil }
        if let v = raw as? UInt64 { return v }
        if let v = raw as? Int, v >= 0 { return UInt64(v) }
        if let v = raw as? NSNumber {
            if CFGetTypeID(v) == CFBooleanGetTypeID() {
                return nil
            }
            let signed = v.int64Value
            return signed >= 0 ? UInt64(signed) : nil
        }
        return nil
    }

    private static func parseISO8601Date(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = fractional.date(from: text) { return d }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
    }
}

public struct TidewayTrafficBreakdownEntry: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var dimension: TidewayTrafficDimension
    public var key: String
    public var displayName: String
    public var subtitle: String?
    public var uploadBytes: UInt64
    public var downloadBytes: UInt64
    public var totalBytes: UInt64 {
        let (sum, overflow) = uploadBytes.addingReportingOverflow(downloadBytes)
        return overflow ? UInt64.max : sum
    }
    public var connectionCount: Int
    public var isSystemBoundary: Bool
    public var processPath: String?
    public var executableName: String?
    public var bundleID: String?
    public var policyGroup: String?
    public var l7Protocol: String?

    public init(
        id: String? = nil,
        dimension: TidewayTrafficDimension,
        key: String,
        displayName: String,
        subtitle: String? = nil,
        uploadBytes: UInt64,
        downloadBytes: UInt64,
        connectionCount: Int,
        isSystemBoundary: Bool = false,
        processPath: String? = nil,
        executableName: String? = nil,
        bundleID: String? = nil,
        policyGroup: String? = nil,
        l7Protocol: String? = nil
    ) {
        self.id = id ?? "\(dimension.rawValue):\(key)"
        self.dimension = dimension
        self.key = key
        self.displayName = displayName
        self.subtitle = subtitle
        self.uploadBytes = uploadBytes
        self.downloadBytes = downloadBytes
        self.connectionCount = connectionCount
        self.isSystemBoundary = isSystemBoundary
        self.processPath = processPath
        self.executableName = executableName
        self.bundleID = bundleID
        self.policyGroup = policyGroup
        self.l7Protocol = l7Protocol
    }
}

public struct TidewayTrafficFilterCriteria: Codable, Equatable, Hashable, Sendable {
    public var processKey: String?
    public var processDisplayLabel: String?
    public var host: String?
    public var rule: String?
    public var policy: String?
    public var protocolName: String?
    public var searchText: String
    public var timeWindow: TidewayTrafficTimeWindow
    public var groupBy: TidewayTrafficDimension?
    public var sortOrder: TidewayTrafficSortOrder

    public init(
        processKey: String? = nil,
        processDisplayLabel: String? = nil,
        host: String? = nil,
        rule: String? = nil,
        policy: String? = nil,
        protocolName: String? = nil,
        searchText: String = "",
        timeWindow: TidewayTrafficTimeWindow = .cumulative,
        groupBy: TidewayTrafficDimension? = nil,
        sortOrder: TidewayTrafficSortOrder = .totalBytesDesc
    ) {
        self.processKey = processKey
        self.processDisplayLabel = processDisplayLabel
        self.host = host
        self.rule = rule
        self.policy = policy
        self.protocolName = protocolName
        self.searchText = searchText
        self.timeWindow = timeWindow
        self.groupBy = groupBy
        self.sortOrder = sortOrder
    }

    public var hasDimensionFilter: Bool {
        trimmedNonEmpty(processKey) != nil
            || trimmedNonEmpty(host) != nil
            || trimmedNonEmpty(rule) != nil
            || trimmedNonEmpty(policy) != nil
            || trimmedNonEmpty(protocolName) != nil
    }

    public var isEmpty: Bool {
        !hasDimensionFilter && trimmedNonEmpty(searchText) == nil
    }

    public func clearingDimensions() -> TidewayTrafficFilterCriteria {
        var copy = self
        copy.processKey = nil
        copy.processDisplayLabel = nil
        copy.host = nil
        copy.rule = nil
        copy.policy = nil
        copy.protocolName = nil
        return copy
    }

    public func clearingAll() -> TidewayTrafficFilterCriteria {
        var copy = clearingDimensions()
        copy.searchText = ""
        return copy
    }

    public func matches(sample: TidewayTrafficConnectionSample) -> Bool {
        let normalized = TidewayTrafficNormalizer.normalize(sample)
        return matchesNormalized(normalized, extraSearchFields: [
            sample.id,
            sample.rulePayload ?? "",
            sample.userName ?? "",
            sample.outbound ?? ""
        ])
    }

    public func matchesNormalized(
        _ normalized: TidewayTrafficNormalizedDimensions,
        extraSearchFields: [String] = []
    ) -> Bool {
        if let procFilter = trimmedNonEmpty(processKey) {
            if normalized.processKey != procFilter && normalized.processDisplayName != procFilter {
                return false
            }
        }
        if let rawHostFilter = trimmedNonEmpty(host) {
            let hostFilter = TidewayTrafficNormalizer.normalizeHost(domain: rawHostFilter, destination: nil)
            if normalized.hostKey != hostFilter {
                return false
            }
        }
        if let ruleFilter = trimmedNonEmpty(rule) {
            let canonicalRule = TidewayTrafficNormalizer.normalizeRule(ruleFilter)
            if normalized.ruleKey != canonicalRule {
                return false
            }
        }
        if let policyFilter = trimmedNonEmpty(policy) {
            let matchesPolicy = normalized.policyKey == policyFilter
                || normalized.policyGroup == policyFilter
                || normalized.chain.contains(policyFilter)
            if !matchesPolicy {
                return false
            }
        }
        if let protoFilter = trimmedNonEmpty(protocolName)?.uppercased() {
            let matchesProto = normalized.protocolKey == protoFilter
                || normalized.l7Protocol == protoFilter
            if !matchesProto {
                return false
            }
        }
        if let query = trimmedNonEmpty(searchText) {
            var candidates: [String] = [
                normalized.processKey,
                normalized.processDisplayName,
                normalized.processPath ?? "",
                normalized.executableName ?? "",
                normalized.bundleID ?? "",
                normalized.appBundlePath ?? "",
                normalized.hostKey,
                normalized.ruleKey,
                normalized.policyKey,
                normalized.policyGroup ?? "",
                normalized.protocolKey,
                normalized.l7Protocol ?? "",
                normalized.inboundType ?? ""
            ]
            candidates.append(contentsOf: normalized.chain)
            candidates.append(contentsOf: extraSearchFields)
            if !candidates.contains(where: { $0.localizedCaseInsensitiveContains(query) }) {
                return false
            }
        }
        return true
    }

    private func trimmedNonEmpty(_ text: String?) -> String? {
        guard let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

public struct TidewayTrafficStatsSnapshot: Equatable, Sendable {
    public var window: TidewayTrafficTimeWindow
    public var totalUploadBytes: UInt64
    public var totalDownloadBytes: UInt64
    public var totalBytes: UInt64
    public var connectionCount: Int
    public var byProcess: [TidewayTrafficBreakdownEntry]
    public var byHost: [TidewayTrafficBreakdownEntry]
    public var byRule: [TidewayTrafficBreakdownEntry]
    public var byPolicy: [TidewayTrafficBreakdownEntry]
    public var byProtocol: [TidewayTrafficBreakdownEntry]
    public var isConserved: Bool

    public init(
        window: TidewayTrafficTimeWindow,
        totalUploadBytes: UInt64,
        totalDownloadBytes: UInt64,
        totalBytes: UInt64,
        connectionCount: Int,
        byProcess: [TidewayTrafficBreakdownEntry],
        byHost: [TidewayTrafficBreakdownEntry],
        byRule: [TidewayTrafficBreakdownEntry],
        byPolicy: [TidewayTrafficBreakdownEntry],
        byProtocol: [TidewayTrafficBreakdownEntry],
        isConserved: Bool
    ) {
        self.window = window
        self.totalUploadBytes = totalUploadBytes
        self.totalDownloadBytes = totalDownloadBytes
        self.totalBytes = totalBytes
        self.connectionCount = connectionCount
        self.byProcess = byProcess
        self.byHost = byHost
        self.byRule = byRule
        self.byPolicy = byPolicy
        self.byProtocol = byProtocol
        self.isConserved = isConserved
    }

    public static func empty(window: TidewayTrafficTimeWindow) -> TidewayTrafficStatsSnapshot {
        TidewayTrafficStatsSnapshot(
            window: window,
            totalUploadBytes: 0,
            totalDownloadBytes: 0,
            totalBytes: 0,
            connectionCount: 0,
            byProcess: [],
            byHost: [],
            byRule: [],
            byPolicy: [],
            byProtocol: [],
            isConserved: true
        )
    }

    public func breakdown(for dimension: TidewayTrafficDimension) -> [TidewayTrafficBreakdownEntry] {
        switch dimension {
        case .process: return byProcess
        case .host: return byHost
        case .rule: return byRule
        case .policy: return byPolicy
        case .protocol: return byProtocol
        }
    }
}

public struct TidewayTrafficTotals: Equatable, Sendable {
    public let uploadBytes: UInt64
    public let downloadBytes: UInt64
    public let connectionCount: Int

    public var totalBytes: UInt64 {
        let (sum, overflow) = uploadBytes.addingReportingOverflow(downloadBytes)
        return overflow ? UInt64.max : sum
    }

    public init(uploadBytes: UInt64, downloadBytes: UInt64, connectionCount: Int) {
        self.uploadBytes = uploadBytes
        self.downloadBytes = downloadBytes
        self.connectionCount = connectionCount
    }

    public static let zero = TidewayTrafficTotals(uploadBytes: 0, downloadBytes: 0, connectionCount: 0)
}

// MARK: - Canonical 5-Dimension Normalization

public struct TidewayTrafficNormalizedDimensions: Equatable, Hashable, Sendable {
    public var processKey: String
    public var processDisplayName: String
    public var isSystemBoundary: Bool
    public var processPath: String?
    public var executableName: String?
    public var bundleID: String?
    public var appBundlePath: String?
    public var hostKey: String
    public var ruleKey: String
    public var policyKey: String
    public var policyGroup: String?
    public var chain: [String]
    public var protocolKey: String
    public var l7Protocol: String?
    public var inboundType: String?

    public init(
        processKey: String,
        processDisplayName: String,
        isSystemBoundary: Bool,
        processPath: String?,
        executableName: String?,
        bundleID: String?,
        appBundlePath: String?,
        hostKey: String,
        ruleKey: String,
        policyKey: String,
        policyGroup: String?,
        chain: [String],
        protocolKey: String,
        l7Protocol: String?,
        inboundType: String?
    ) {
        self.processKey = processKey
        self.processDisplayName = processDisplayName
        self.isSystemBoundary = isSystemBoundary
        self.processPath = processPath
        self.executableName = executableName
        self.bundleID = bundleID
        self.appBundlePath = appBundlePath
        self.hostKey = hostKey
        self.ruleKey = ruleKey
        self.policyKey = policyKey
        self.policyGroup = policyGroup
        self.chain = chain
        self.protocolKey = protocolKey
        self.l7Protocol = l7Protocol
        self.inboundType = inboundType
    }
}

public enum TidewayTrafficNormalizer {
    public static let unknownProcessDisplayName = "系統 / 未知行程"
    public static let unattributedNativeDisplayName = "系統 / 未歸屬行程"
    public static let systemRootDisplayName = "系統程序 (root / UID 0)"

    public static func normalize(_ sample: TidewayTrafficConnectionSample) -> TidewayTrafficNormalizedDimensions {
        // 1. Process normalization (including Clash " (<UserName>)" / " (<UserId>)" parity)
        let proc = normalizeProcess(sample)

        // 2. Host/Domain/IP normalization
        let hostKey = normalizeHost(domain: sample.domain, destination: sample.destination)

        // 3. Rule normalization
        let ruleKey = normalizeRule(sample.rule, payload: sample.rulePayload)

        // 4. Policy / Outbound / Chain normalization
        let cleanChain = sample.chain
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let cleanOutbound = trimmedNonEmpty(sample.outbound)
        let policyKey = cleanChain.first ?? cleanOutbound ?? "DIRECT"
        let policyGroup = cleanChain.count >= 2 ? cleanChain.last : nil

        // 5. Protocol normalization
        let cleanNetwork = trimmedNonEmpty(sample.network)
        let protocolKey = cleanNetwork?.uppercased() ?? "UNKNOWN"
        let l7Protocol = trimmedNonEmpty(sample.protocolName)?.uppercased()
        let inboundType = trimmedNonEmpty(sample.inboundType)

        return TidewayTrafficNormalizedDimensions(
            processKey: proc.key,
            processDisplayName: proc.displayName,
            isSystemBoundary: proc.isSystemBoundary,
            processPath: proc.processPath,
            executableName: proc.executableName,
            bundleID: trimmedNonEmpty(sample.bundleID),
            appBundlePath: proc.appBundlePath,
            hostKey: hostKey,
            ruleKey: ruleKey,
            policyKey: policyKey,
            policyGroup: policyGroup,
            chain: cleanChain,
            protocolKey: protocolKey,
            l7Protocol: l7Protocol,
            inboundType: inboundType
        )
    }

    public static func normalizeHost(domain: String?, destination: String?) -> String {
        if let cleanDomain = trimmedNonEmpty(domain) {
            let extracted = extractHost(from: cleanDomain)
            if !extracted.isEmpty {
                return extracted.lowercased()
            }
        }
        if let cleanDest = trimmedNonEmpty(destination) {
            let extracted = extractHost(from: cleanDest)
            if !extracted.isEmpty {
                return extracted.lowercased()
            }
        }
        return "unknown"
    }

    public static func normalizeRule(_ rawRule: String?, payload: String? = nil) -> String {
        let cleanPayload = trimmedNonEmpty(payload)
        guard var trimmed = trimmedNonEmpty(rawRule) else {
            return cleanPayload ?? "FINAL"
        }
        if trimmed.hasPrefix("=>") {
            trimmed = ""
        } else if let arrowRange = trimmed.range(of: " => ") {
            trimmed = String(trimmed[..<arrowRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let arrowRange = trimmed.range(of: "=>") {
            trimmed = String(trimmed[..<arrowRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if trimmed.isEmpty {
            return cleanPayload ?? "FINAL"
        }
        if trimmed.caseInsensitiveCompare("final") == .orderedSame {
            return "FINAL"
        }
        if let cleanPayload {
            let afterComma: String? = trimmed.firstIndex(of: ",").map {
                String(trimmed[trimmed.index(after: $0)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let alreadyHasPayload: Bool
            if let afterComma, !afterComma.isEmpty {
                let tokens = afterComma.split(separator: ",").map {
                    $0.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                alreadyHasPayload = afterComma.caseInsensitiveCompare(cleanPayload) == .orderedSame
                    || tokens.contains { $0.caseInsensitiveCompare(cleanPayload) == .orderedSame }
            } else {
                alreadyHasPayload = false
            }
            if !alreadyHasPayload {
                return "\(trimmed),\(cleanPayload)"
            }
        }
        return trimmed
    }

    private struct NormalizedProcess {
        var key: String
        var displayName: String
        var isSystemBoundary: Bool
        var processPath: String?
        var executableName: String?
        var appBundlePath: String?
    }

    private static func normalizeProcess(_ sample: TidewayTrafficConnectionSample) -> NormalizedProcess {
        var rawPath = trimmedNonEmpty(sample.processPath)
        var userID = sample.userID
        var userName = trimmedNonEmpty(sample.userName)
        let hasStructuredUser = (sample.userID != nil) || (trimmedNonEmpty(sample.userName) != nil)

        // Strip Clash " (<UserName>)" or " (<UserId>)" suffix and handle bare numeric UID strings
        // only when structured user metadata is absent.
        if let path = rawPath, !hasStructuredUser {
            if isAllDigits(path), let parsedUID = UInt32(path) {
                rawPath = nil
                userID = parsedUID
            } else if path.hasSuffix(")"), let openParen = path.range(of: " (", options: .backwards) {
                let prefix = String(path[..<openParen.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                let suffixStart = openParen.upperBound
                let suffixEnd = path.index(before: path.endIndex)
                let suffix = String(path[suffixStart..<suffixEnd]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !prefix.isEmpty && !suffix.isEmpty {
                    rawPath = prefix
                    if isAllDigits(suffix), let parsedUID = UInt32(suffix) {
                        userID = parsedUID
                    } else {
                        userName = suffix
                    }
                }
            }
        }

        let isRoot = (userID == 0) || (userName?.lowercased() == "root")
        let explicitDisplay = trimmedNonEmpty(sample.processDisplayName)
        let isNativeUnattributed = (explicitDisplay == unattributedNativeDisplayName)
        let effectiveSystemBoundary = sample.isSystemBoundary || isRoot

        let appBundlePath = trimmedNonEmpty(sample.appBundlePath) ?? extractAppBundlePath(from: rawPath)
        let executableName: String? = trimmedNonEmpty(sample.executableName) ?? rawPath.flatMap {
            let last = URL(fileURLWithPath: $0).lastPathComponent
            return last.isEmpty ? $0 : last
        }

        // 1. System boundary or UID 0 with no path
        if rawPath == nil && appBundlePath == nil && sample.packageNames.allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            if isRoot || (sample.isSystemBoundary && !isNativeUnattributed) {
                return NormalizedProcess(
                    key: "system:uid0",
                    displayName: explicitDisplay ?? systemRootDisplayName,
                    isSystemBoundary: true,
                    processPath: nil,
                    executableName: executableName,
                    appBundlePath: nil
                )
            }
        }

        // 2. Application bundle (.app) when not system boundary
        if let bundlePath = appBundlePath, !effectiveSystemBoundary {
            let bundleStem = URL(fileURLWithPath: bundlePath).deletingPathExtension().lastPathComponent
            let display = explicitDisplay ?? (bundleStem.isEmpty ? bundlePath : bundleStem)
            return NormalizedProcess(
                key: bundlePath,
                displayName: display,
                isSystemBoundary: false,
                processPath: rawPath,
                executableName: executableName,
                appBundlePath: bundlePath
            )
        }

        // 3. Process path (including system boundary binaries such as mDNSResponder)
        if let path = rawPath {
            let base = explicitDisplay ?? executableName ?? URL(fileURLWithPath: path).lastPathComponent
            let display: String
            if effectiveSystemBoundary && !base.contains("UID 0") {
                display = "\(base) (系統 UID 0)"
            } else {
                display = base
            }
            return NormalizedProcess(
                key: path,
                displayName: display,
                isSystemBoundary: effectiveSystemBoundary,
                processPath: path,
                executableName: executableName,
                appBundlePath: appBundlePath
            )
        }

        // 4. Package name
        if let firstPkg = sample.packageNames.compactMap({ trimmedNonEmpty($0) }).first {
            return NormalizedProcess(
                key: "pkg:\(firstPkg)",
                displayName: explicitDisplay ?? firstPkg,
                isSystemBoundary: effectiveSystemBoundary,
                processPath: nil,
                executableName: executableName,
                appBundlePath: nil
            )
        }

        // 5. Explicit display name (excluding unattributed/unknown sentinel labels)
        if let display = explicitDisplay,
           display != unattributedNativeDisplayName,
           display != unknownProcessDisplayName {
            return NormalizedProcess(
                key: "name:\(display)",
                displayName: display,
                isSystemBoundary: effectiveSystemBoundary,
                processPath: nil,
                executableName: executableName,
                appBundlePath: nil
            )
        }

        // 6. Unattributed fallback (preserving M4 NativeProcessIdentity displayName if supplied)
        return NormalizedProcess(
            key: "unattributed",
            displayName: explicitDisplay ?? unknownProcessDisplayName,
            isSystemBoundary: effectiveSystemBoundary,
            processPath: nil,
            executableName: executableName,
            appBundlePath: nil
        )
    }

    private static func extractAppBundlePath(from path: String?) -> String? {
        guard let raw = trimmedNonEmpty(path) else { return nil }
        if let range = raw.range(of: ".app/") {
            let bundle = String(raw[..<range.upperBound].dropLast())
            if bundle.count > 4, URL(fileURLWithPath: bundle).lastPathComponent != ".app" {
                return bundle
            }
        }
        if raw.hasSuffix(".app"), raw.count > 4, URL(fileURLWithPath: raw).lastPathComponent != ".app" {
            return raw
        }
        return nil
    }

    private static func extractHost(from destination: String) -> String {
        let trimmed = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.hasPrefix("[") {
            if let closeBracket = trimmed.firstIndex(of: "]") {
                return String(trimmed[trimmed.index(after: trimmed.startIndex)..<closeBracket])
            }
            return trimmed
        }
        // Only strip trailing :port if there is a single colon (host:port or ipv4:port).
        // Bare IPv6 addresses without brackets (e.g., "::1" or "2001:db8::1") contain multiple colons.
        let colonCount = trimmed.reduce(into: 0) { count, ch in
            if ch == ":" { count += 1 }
        }
        if colonCount == 1, let colon = trimmed.firstIndex(of: ":") {
            return String(trimmed[..<colon])
        }
        return trimmed
    }

    private static func isAllDigits(_ value: String) -> Bool {
        !value.isEmpty && value.allSatisfy { $0.isASCII && $0.isNumber }
    }

    private static func trimmedNonEmpty(_ text: String?) -> String? {
        guard let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

// MARK: - Session Tracking & Connection Pruning Helpers

public struct TidewayTrafficSessionTracker: Equatable, Sendable {
    public private(set) var activeSessionID: String
    public private(set) var lastNonNilWorkerID: UUID?
    public private(set) var wasEngineRunning: Bool

    public init(initialSessionID: String = UUID().uuidString) {
        self.activeSessionID = initialSessionID
        self.lastNonNilWorkerID = nil
        self.wasEngineRunning = false
    }

    @discardableResult
    public mutating func update(isEngineRunning: Bool, workerID: UUID?) -> Bool {
        var shouldStartNewSession = false
        if let workerID {
            let stableID = "worker-\(workerID.uuidString)"
            if lastNonNilWorkerID != workerID {
                lastNonNilWorkerID = workerID
                activeSessionID = stableID
                shouldStartNewSession = true
            } else if activeSessionID != stableID {
                activeSessionID = stableID
            }
        } else if isEngineRunning && !wasEngineRunning && lastNonNilWorkerID == nil {
            activeSessionID = "pending-\(UUID().uuidString)"
            shouldStartNewSession = true
        }
        wasEngineRunning = isEngineRunning
        return shouldStartNewSession
    }
}

public enum TidewayConnectionPruner {
    @discardableResult
    public static func pruneClosedIfNeeded<C>(
        connections: inout [String: C],
        softCap: Int = 20_000,
        targetCap: Int = 16_000,
        isClosed: (C) -> Bool,
        sortTimestamp: (C) -> UInt64,
        id: (C) -> String
    ) -> Int {
        guard connections.count > softCap else { return 0 }
        let closed = connections.values
            .filter(isClosed)
            .sorted { sortTimestamp($0) < sortTimestamp($1) }
        let toRemove = min(closed.count, connections.count - targetCap)
        guard toRemove > 0 else { return 0 }
        for conn in closed.prefix(toRemove) {
            connections.removeValue(forKey: id(conn))
        }
        return toRemove
    }
}

public enum TidewayLogPruner {
    public static let defaultSoftLineCap = 4_000
    public static let defaultTargetLineCap = 3_000
    public static let defaultSoftByteCap = 4 * 1024 * 1024
    public static let defaultTargetByteCap = 3 * 1024 * 1024

    public static func estimatedByteCost(of line: String) -> Int {
        line.utf8.count + 32
    }

    @discardableResult
    public static func appendAndPrune(
        lines incoming: [String],
        into logs: inout [String],
        displayedBytes: inout Int,
        softLineCap: Int = defaultSoftLineCap,
        targetLineCap: Int = defaultTargetLineCap,
        softByteCap: Int = defaultSoftByteCap,
        targetByteCap: Int = defaultTargetByteCap
    ) -> Int {
        guard !incoming.isEmpty else { return 0 }
        let effectiveTargetLines = max(1, min(targetLineCap, softLineCap))
        let effectiveSoftLines = max(effectiveTargetLines, softLineCap)
        let effectiveTargetBytes = max(1024, min(targetByteCap, softByteCap))
        let effectiveSoftBytes = max(effectiveTargetBytes, softByteCap)

        let incomingBytes = incoming.reduce(0) { $0 + estimatedByteCost(of: $1) }
        logs.append(contentsOf: incoming)
        displayedBytes = max(0, displayedBytes) + incomingBytes

        guard logs.count > effectiveSoftLines || displayedBytes > effectiveSoftBytes else {
            return 0
        }

        var keptLines = 0
        var keptBytes = 0
        for line in logs.reversed() {
            let cost = estimatedByteCost(of: line)
            if keptLines >= effectiveTargetLines {
                break
            }
            if keptLines > 0 && keptBytes + cost > effectiveTargetBytes {
                break
            }
            keptLines += 1
            keptBytes += cost
        }

        let removeCount = logs.count - keptLines
        guard removeCount > 0 else {
            displayedBytes = keptBytes
            return 0
        }
        logs.removeFirst(removeCount)
        displayedBytes = keptBytes
        return removeCount
    }
}

// MARK: - Persistent Store & Tuple-Backed Exact Conservation Engine

public final class TidewayTrafficStatsStore: @unchecked Sendable {
    public static let defaultFileName = "tideway-traffic-stats-v1.json"
    public static let currentSchemaVersion = 1
    public static let maxDailyBucketRetentionDays = 65

    fileprivate struct TupleKey: Codable, Hashable, Sendable {
        var processKey: String
        var hostKey: String
        var ruleKey: String
        var policyKey: String
        var protocolKey: String
        var policyGroup: String
        var l7Protocol: String
        var policyChain: [String]

        init(
            processKey: String,
            hostKey: String,
            ruleKey: String,
            policyKey: String,
            protocolKey: String,
            policyGroup: String,
            l7Protocol: String,
            policyChain: [String]
        ) {
            self.processKey = processKey
            self.hostKey = hostKey
            self.ruleKey = ruleKey
            self.policyKey = policyKey
            self.protocolKey = protocolKey
            self.policyGroup = policyGroup
            self.l7Protocol = l7Protocol
            self.policyChain = policyChain
        }

        private enum CodingKeys: String, CodingKey {
            case processKey
            case hostKey
            case ruleKey
            case policyKey
            case protocolKey
            case policyGroup
            case l7Protocol
            case policyChain
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.processKey = try container.decode(String.self, forKey: .processKey)
            self.hostKey = try container.decode(String.self, forKey: .hostKey)
            self.ruleKey = try container.decode(String.self, forKey: .ruleKey)
            self.policyKey = try container.decode(String.self, forKey: .policyKey)
            self.protocolKey = try container.decode(String.self, forKey: .protocolKey)
            self.policyGroup = try container.decode(String.self, forKey: .policyGroup)
            self.l7Protocol = try container.decode(String.self, forKey: .l7Protocol)
            if let decodedChain = try container.decodeIfPresent([String].self, forKey: .policyChain) {
                self.policyChain = decodedChain
            } else {
                var fallback: [String] = []
                if !policyKey.isEmpty { fallback.append(policyKey) }
                if !policyGroup.isEmpty && policyGroup != policyKey { fallback.append(policyGroup) }
                self.policyChain = fallback
            }
        }
    }

    fileprivate struct TupleAccumulator: Codable, Equatable, Sendable {
        var key: TupleKey
        var uploadBytes: UInt64
        var downloadBytes: UInt64
        var connectionCount: Int
    }

    fileprivate struct ProcessMeta: Codable, Equatable, Sendable {
        var displayName: String
        var isSystemBoundary: Bool
        var processPath: String?
        var executableName: String?
        var bundleID: String?
        var appBundlePath: String?
    }

    fileprivate struct PolicyMeta: Codable, Equatable, Sendable {
        var policyGroup: String?
        var chain: [String]
    }

    fileprivate struct ProtocolMeta: Codable, Equatable, Sendable {
        var l7Protocol: String?
        var inboundType: String?
    }

    fileprivate struct PersistedBucket: Codable, Equatable, Sendable {
        var uploadBytes: UInt64 = 0
        var downloadBytes: UInt64 = 0
        var connectionCount: Int = 0
        var tuples: [TupleAccumulator] = []
        private var indexByKey: [TupleKey: Int] = [:]

        private enum CodingKeys: String, CodingKey {
            case uploadBytes
            case downloadBytes
            case connectionCount
            case tuples
        }

        init() {}

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.uploadBytes = try container.decodeIfPresent(UInt64.self, forKey: .uploadBytes) ?? 0
            self.downloadBytes = try container.decodeIfPresent(UInt64.self, forKey: .downloadBytes) ?? 0
            self.connectionCount = try container.decodeIfPresent(Int.self, forKey: .connectionCount) ?? 0
            self.tuples = try container.decodeIfPresent([TupleAccumulator].self, forKey: .tuples) ?? []
            self.indexByKey = [:]
        }

        static func == (lhs: PersistedBucket, rhs: PersistedBucket) -> Bool {
            lhs.uploadBytes == rhs.uploadBytes
                && lhs.downloadBytes == rhs.downloadBytes
                && lhs.connectionCount == rhs.connectionCount
                && lhs.tuples == rhs.tuples
        }

        private mutating func ensureIndexBuilt() {
            guard indexByKey.count != tuples.count else { return }
            indexByKey = Dictionary(minimumCapacity: tuples.count)
            for (idx, item) in tuples.enumerated() {
                indexByKey[item.key] = idx
            }
        }

        mutating func add(
            key: TupleKey,
            dUp: UInt64,
            dDown: UInt64,
            connectionDelta: Int
        ) {
            uploadBytes = TidewayTrafficStatsStore.saturatingAdd(uploadBytes, dUp)
            downloadBytes = TidewayTrafficStatsStore.saturatingAdd(downloadBytes, dDown)
            connectionCount += connectionDelta
            ensureIndexBuilt()
            if let index = indexByKey[key] {
                tuples[index].uploadBytes = TidewayTrafficStatsStore.saturatingAdd(tuples[index].uploadBytes, dUp)
                tuples[index].downloadBytes = TidewayTrafficStatsStore.saturatingAdd(tuples[index].downloadBytes, dDown)
                tuples[index].connectionCount += connectionDelta
            } else {
                indexByKey[key] = tuples.count
                tuples.append(TupleAccumulator(
                    key: key,
                    uploadBytes: dUp,
                    downloadBytes: dDown,
                    connectionCount: connectionDelta
                ))
            }
        }

        mutating func accumulator(for key: TupleKey) -> TupleAccumulator? {
            ensureIndexBuilt()
            guard let idx = indexByKey[key], idx < tuples.count else { return nil }
            return tuples[idx]
        }

        mutating func merge(_ other: PersistedBucket) {
            uploadBytes = TidewayTrafficStatsStore.saturatingAdd(uploadBytes, other.uploadBytes)
            downloadBytes = TidewayTrafficStatsStore.saturatingAdd(downloadBytes, other.downloadBytes)
            connectionCount += other.connectionCount
            guard !other.tuples.isEmpty else { return }
            ensureIndexBuilt()
            for item in other.tuples {
                if let index = indexByKey[item.key] {
                    tuples[index].uploadBytes = TidewayTrafficStatsStore.saturatingAdd(tuples[index].uploadBytes, item.uploadBytes)
                    tuples[index].downloadBytes = TidewayTrafficStatsStore.saturatingAdd(tuples[index].downloadBytes, item.downloadBytes)
                    tuples[index].connectionCount += item.connectionCount
                } else {
                    indexByKey[item.key] = tuples.count
                    tuples.append(item)
                }
            }
        }
    }

    private struct PersistedEnvelope: Codable, Equatable, Sendable {
        var schemaVersion: Int
        var updatedAt: Date
        var allTime: PersistedBucket
        var dailyBuckets: [String: PersistedBucket]
        var archivedMonthlyBuckets: [String: PersistedBucket]
        var processMetadata: [String: ProcessMeta]
        var policyMetadata: [String: PolicyMeta]
        var protocolMetadata: [String: ProtocolMeta]
        var watermarks: [String: ConnectionWatermark]?
    }

    fileprivate struct ConnectionWatermark: Codable, Equatable, Sendable {
        var up: UInt64
        var down: UInt64
        var isClosed: Bool
        var countedSession: Bool
        var countedAllTime: Bool
        var countedDays: Set<String>
        var countedMonths: Set<String>
        var lastTouchedAt: Date
    }

    fileprivate struct BucketHeaderRecord: Sendable {
        let scope: String
        let periodKey: String
        let uploadBytes: UInt64
        let downloadBytes: UInt64
        let connectionCount: Int
    }

    fileprivate struct BucketTupleRecord: Sendable {
        let scope: String
        let periodKey: String
        let tupleHash: String
        let tupleJSON: Data
        let uploadBytes: UInt64
        let downloadBytes: UInt64
        let connectionCount: Int
    }

    fileprivate struct DimensionMetaRecord: Sendable {
        let kind: String
        let dimKey: String
        let payloadJSON: Data
    }

    fileprivate struct WatermarkRecord: Sendable {
        let seenKey: String
        let payloadJSON: Data
        let isClosed: Bool
        let lastTouched: Double
    }

    fileprivate struct PersistenceBatch: Sendable {
        let isFullRewrite: Bool
        let updatedAt: Date
        let bucketHeaders: [BucketHeaderRecord]
        let upsertedTuples: [BucketTupleRecord]
        let removedDailyKeys: [String]
        let replacedMonthlyScopes: [String]
        let dimensionMeta: [DimensionMetaRecord]
        let replaceWatermarks: Bool
        let watermarks: [WatermarkRecord]
    }

    public let dataRoot: URL
    public let persistenceURL: URL
    public let sqliteURL: URL
    public let flushDebounceInterval: TimeInterval

    private let lock = NSLock()
    private let syncSQLiteLock = NSLock()
    private let calendar: Calendar
    private let persistenceActor: TidewayTrafficStatsPersistenceActor

    private var allTimeBucket = PersistedBucket()
    private var dailyBuckets: [String: PersistedBucket] = [:]
    private var archivedMonthlyBuckets: [String: PersistedBucket] = [:]
    private var sessionBucket = PersistedBucket()
    private var processMetadata: [String: ProcessMeta] = [:]
    private var policyMetadata: [String: PolicyMeta] = [:]
    private var protocolMetadata: [String: ProtocolMeta] = [:]
    private var lastSeen: [String: ConnectionWatermark] = [:]
    private var activeSessionIDs: Set<String> = []
    private var latestIngestedDate: Date?
    private var isDirty = false
    private var needsFullRewrite = false
    private var dirtyAllTimeTuples: Set<TupleKey> = []
    private var dirtyDailyTuples: [String: Set<TupleKey>] = [:]
    private var dirtyArchivedMonthlyKeys: Set<String> = []
    private var removedDailyKeys: Set<String> = []
    private var dirtyProcessMetaKeys: Set<String> = []
    private var dirtyPolicyMetaKeys: Set<String> = []
    private var dirtyProtocolMetaKeys: Set<String> = []
    private var dirtyWatermarks = false
    private var backgroundFlushInFlight = false
    private var lastPersistedAt: Date?
    private var _lastRecoveryWarning: String?
    private var needsDiskHydration = false

    public var lastRecoveryWarning: String? {
        lock.lock()
        defer { lock.unlock() }
        return _lastRecoveryWarning
    }

    public init(
        dataRoot: URL,
        fileName: String = TidewayTrafficStatsStore.defaultFileName,
        flushDebounceInterval: TimeInterval = 60.0,
        calendar: Calendar = .current,
        now: Date = Date(),
        deferDiskLoad: Bool = false
    ) throws {
        self.dataRoot = dataRoot
        let jsonURL = dataRoot.appendingPathComponent(fileName)
        self.persistenceURL = jsonURL
        if fileName == TidewayTrafficStatsStore.defaultFileName {
            self.sqliteURL = dataRoot.appendingPathComponent("tideway-traffic-stats-v2.sqlite")
        } else {
            let stem = jsonURL.deletingPathExtension().lastPathComponent
            self.sqliteURL = dataRoot.appendingPathComponent("\(stem).sqlite")
        }
        self.flushDebounceInterval = max(0, flushDebounceInterval)
        self.calendar = calendar
        self.persistenceActor = TidewayTrafficStatsPersistenceActor(dataRoot: dataRoot, dbURL: self.sqliteURL, ioLock: self.syncSQLiteLock)

        try Self.ensurePrivateDirectory(dataRoot)
        if deferDiskLoad {
            self.needsDiskHydration = true
        } else {
            try loadFromDisk(at: now)
        }
    }

    /// Loads persisted JSON state from disk if initialized with `deferDiskLoad: true`.
    /// Safe to invoke from any background thread; idempotent once hydrated.
    @discardableResult
    public func hydrateFromDiskIfNeeded(at now: Date = Date()) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return try hydrateFromDiskLocked(at: now)
    }

    @discardableResult
    private func hydrateFromDiskLocked(at now: Date) throws -> Bool {
        guard needsDiskHydration else { return false }
        needsDiskHydration = false
        try loadFromDisk(at: now)
        return true
    }

    // MARK: - Ingestion, Session Lifecycle, Flush & Reset

    public func startNewSession() {
        lock.lock()
        defer { lock.unlock() }
        sessionBucket = PersistedBucket()
        for key in lastSeen.keys {
            lastSeen[key]?.countedSession = false
        }
    }

    @discardableResult
    public func ingest(
        sessionID: String,
        connections: [TidewayTrafficConnectionSample],
        at now: Date = Date(),
        flushImmediately: Bool = false
    ) throws -> Bool {
        var syncBatch: PersistenceBatch?
        var asyncBatch: PersistenceBatch?
        let ingestedAnyDelta: Bool

        lock.lock()
        do {
            try hydrateFromDiskLocked(at: now)

            let cleanSessionID = sessionID.trimmingCharacters(in: .whitespacesAndNewlines)
            let effectiveSessionID = cleanSessionID.isEmpty ? "default" : cleanSessionID
            activeSessionIDs.insert(effectiveSessionID)

            if let prevLatest = latestIngestedDate {
                if now > prevLatest {
                    latestIngestedDate = now
                }
            } else {
                latestIngestedDate = now
            }

            let dayKey = dayKeyString(for: now)
            let monthKey = monthKeyString(for: now)
            var didIngest = false
            var currentBatchSeenKeys: Set<String> = []
            currentBatchSeenKeys.reserveCapacity(connections.count)

            for sample in connections {
                let connID = sample.id.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !connID.isEmpty else { continue }

                let seenKey = "\(effectiveSessionID):\(connID)"
                currentBatchSeenKeys.insert(seenKey)
                let sampleClosed = (sample.closedAt != nil)
                var watermark = lastSeen[seenKey] ?? ConnectionWatermark(
                    up: 0,
                    down: 0,
                    isClosed: sampleClosed,
                    countedSession: false,
                    countedAllTime: false,
                    countedDays: [],
                    countedMonths: [],
                    lastTouchedAt: now
                )

                let counterDecreased = sample.uploadBytes < watermark.up || sample.downloadBytes < watermark.down
                let dUp: UInt64
                let dDown: UInt64
                // Handle counter decrease (e.g., core restarted reusing sessionID)
                if counterDecreased {
                    dUp = sample.uploadBytes
                    dDown = sample.downloadBytes
                    watermark.countedSession = false
                    watermark.countedAllTime = false
                    watermark.countedDays.removeAll()
                    watermark.countedMonths.removeAll()
                } else {
                    dUp = sample.uploadBytes - watermark.up
                    dDown = sample.downloadBytes - watermark.down
                }

                watermark.up = sample.uploadBytes
                watermark.down = sample.downloadBytes
                watermark.isClosed = watermark.isClosed || sampleClosed
                watermark.lastTouchedAt = now

                guard dUp > 0 || dDown > 0 else {
                    lastSeen[seenKey] = watermark
                    continue
                }

                didIngest = true
                let normalized = TidewayTrafficNormalizer.normalize(sample)
                recordMetadata(normalized)

                let tupleKey = TupleKey(
                    processKey: normalized.processKey,
                    hostKey: normalized.hostKey,
                    ruleKey: normalized.ruleKey,
                    policyKey: normalized.policyKey,
                    protocolKey: normalized.protocolKey,
                    policyGroup: normalized.policyGroup ?? "",
                    l7Protocol: normalized.l7Protocol ?? "",
                    policyChain: normalized.chain
                )

                let sessionConnDelta = watermark.countedSession ? 0 : 1
                watermark.countedSession = true

                let allTimeConnDelta = watermark.countedAllTime ? 0 : 1
                watermark.countedAllTime = true

                let dayConnDelta = watermark.countedDays.contains(dayKey) ? 0 : 1
                watermark.countedDays.insert(dayKey)

                _ = watermark.countedMonths.insert(monthKey)

                lastSeen[seenKey] = watermark

                sessionBucket.add(key: tupleKey, dUp: dUp, dDown: dDown, connectionDelta: sessionConnDelta)
                allTimeBucket.add(key: tupleKey, dUp: dUp, dDown: dDown, connectionDelta: allTimeConnDelta)
                dailyBuckets[dayKey, default: PersistedBucket()].add(
                    key: tupleKey,
                    dUp: dUp,
                    dDown: dDown,
                    connectionDelta: dayConnDelta
                )
                dirtyAllTimeTuples.insert(tupleKey)
                dirtyDailyTuples[dayKey, default: []].insert(tupleKey)
                dirtyWatermarks = true
            }

            if didIngest {
                isDirty = true
                pruneOldDailyBuckets(referenceDate: latestIngestedDate ?? now)
            }
            if lastSeen.count > Self.maxWatermarkCap {
                pruneWatermarksIfNeeded(currentSessionID: effectiveSessionID, preservingKeys: currentBatchSeenKeys)
                dirtyWatermarks = true
            }

            if flushImmediately {
                let dbMissing = !FileManager.default.fileExists(atPath: sqliteURL.path)
                syncBatch = try takePersistenceBatchLocked(at: now, forceFullRewrite: dbMissing)
            } else if isDirty && shouldAutoFlush(at: now) && !backgroundFlushInFlight {
                let dbMissing = !FileManager.default.fileExists(atPath: sqliteURL.path)
                asyncBatch = try takePersistenceBatchLocked(at: now, forceFullRewrite: dbMissing)
                backgroundFlushInFlight = true
            }
            ingestedAnyDelta = didIngest
            lock.unlock()
        } catch {
            lock.unlock()
            throw error
        }

        if let syncBatch {
            do {
                try applySyncBatch(syncBatch)
            } catch {
                markPersistFailed()
                throw error
            }
        } else if let asyncBatch {
            let actor = persistenceActor
            Task.detached(priority: .utility) { [weak self] in
                do {
                    try await actor.commit(asyncBatch)
                    self?.clearBackgroundFlushFlag(succeeded: true)
                } catch {
                    self?.clearBackgroundFlushFlag(succeeded: false)
                }
            }
        }

        return ingestedAnyDelta
    }

    public func persistedWatermarkKeys() throws -> [String] {
        guard FileManager.default.fileExists(atPath: sqliteURL.path) else { return [] }
        return try TidewayTrafficStatsSQLiteBridge.loadAll(from: sqliteURL).watermarks.keys.sorted()
    }

    public func exportLegacyV1JSON(includeWatermarks: Bool = false) throws -> Data {
        let envelope: PersistedEnvelope = lock.withLock {
            PersistedEnvelope(
                schemaVersion: Self.currentSchemaVersion,
                updatedAt: Date(),
                allTime: allTimeBucket,
                dailyBuckets: dailyBuckets,
                archivedMonthlyBuckets: archivedMonthlyBuckets,
                processMetadata: processMetadata,
                policyMetadata: policyMetadata,
                protocolMetadata: protocolMetadata,
                watermarks: includeWatermarks ? lastSeen : nil
            )
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(envelope)
    }

    public func flush(at now: Date = Date()) throws {
        var batch: PersistenceBatch?
        lock.lock()
        do {
            if needsDiskHydration {
                lock.unlock()
                return
            }
            pruneOldDailyBuckets(referenceDate: latestIngestedDate ?? now)
            let dbMissing = !FileManager.default.fileExists(atPath: sqliteURL.path)
            if isDirty || dbMissing {
                batch = try takePersistenceBatchLocked(at: now, forceFullRewrite: dbMissing)
            }
            lock.unlock()
        } catch {
            lock.unlock()
            throw error
        }

        if let batch {
            do {
                try applySyncBatch(batch)
            } catch {
                markPersistFailed()
                throw error
            }
        }
    }

    public func flushAsync(at now: Date = Date()) async throws {
        let batch: PersistenceBatch? = try lock.withLock {
            if needsDiskHydration {
                return nil
            }
            pruneOldDailyBuckets(referenceDate: latestIngestedDate ?? now)
            let dbMissing = !FileManager.default.fileExists(atPath: sqliteURL.path)
            if isDirty || dbMissing {
                return try takePersistenceBatchLocked(at: now, forceFullRewrite: dbMissing)
            }
            return nil
        }

        if let batch {
            do {
                try await persistenceActor.commit(batch)
            } catch {
                markPersistFailed()
                throw error
            }
        }
    }

    public func reset(
        activeConnections: [TidewayTrafficConnectionSample] = [],
        activeSessionID: String? = nil,
        at now: Date = Date()
    ) throws {
        let batch: PersistenceBatch
        lock.lock()
        do {
            needsDiskHydration = false

            allTimeBucket = PersistedBucket()
            dailyBuckets.removeAll()
            archivedMonthlyBuckets.removeAll()
            sessionBucket = PersistedBucket()
            processMetadata.removeAll()
            policyMetadata.removeAll()
            protocolMetadata.removeAll()
            lastSeen.removeAll()
            activeSessionIDs.removeAll()
            latestIngestedDate = now

            let targetSessionID: String
            if let activeSessionID, !activeSessionID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                targetSessionID = activeSessionID.trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                targetSessionID = "default"
            }

            if !activeConnections.isEmpty {
                activeSessionIDs.insert(targetSessionID)
                for sample in activeConnections {
                    let connID = sample.id.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !connID.isEmpty else { continue }
                    let key = "\(targetSessionID):\(connID)"
                    lastSeen[key] = ConnectionWatermark(
                        up: sample.uploadBytes,
                        down: sample.downloadBytes,
                        isClosed: sample.closedAt != nil,
                        countedSession: false,
                        countedAllTime: false,
                        countedDays: [],
                        countedMonths: [],
                        lastTouchedAt: now
                    )
                }
            }

            isDirty = true
            needsFullRewrite = true
            batch = try takePersistenceBatchLocked(at: now, forceFullRewrite: true)
            lock.unlock()
        } catch {
            lock.unlock()
            throw error
        }

        do {
            try applySyncBatch(batch)
        } catch {
            markPersistFailed()
            throw error
        }
    }

    // MARK: - O(1) Totals & Queries

    public func sessionTotals() -> TidewayTrafficTotals {
        lock.lock()
        defer { lock.unlock() }
        return TidewayTrafficTotals(
            uploadBytes: sessionBucket.uploadBytes,
            downloadBytes: sessionBucket.downloadBytes,
            connectionCount: sessionBucket.connectionCount
        )
    }

    public func quickTotals(window: TidewayTrafficTimeWindow, at now: Date = Date()) -> TidewayTrafficTotals {
        lock.lock()
        defer { lock.unlock() }
        switch window {
        case .session:
            return TidewayTrafficTotals(
                uploadBytes: sessionBucket.uploadBytes,
                downloadBytes: sessionBucket.downloadBytes,
                connectionCount: sessionBucket.connectionCount
            )
        case .today:
            let key = dayKeyString(for: now)
            guard let bucket = dailyBuckets[key] else { return .zero }
            return TidewayTrafficTotals(
                uploadBytes: bucket.uploadBytes,
                downloadBytes: bucket.downloadBytes,
                connectionCount: bucket.connectionCount
            )
        case .thisMonth:
            return monthTotalsLocked(monthKeyString(for: now))
        case .lastMonth:
            let lastMonthDate = calendar.date(byAdding: .month, value: -1, to: startOfMonth(for: now)) ?? now
            return monthTotalsLocked(monthKeyString(for: lastMonthDate))
        case .cumulative:
            return TidewayTrafficTotals(
                uploadBytes: allTimeBucket.uploadBytes,
                downloadBytes: allTimeBucket.downloadBytes,
                connectionCount: allTimeBucket.connectionCount
            )
        }
    }

    private func monthTotalsLocked(_ monthPrefix: String) -> TidewayTrafficTotals {
        var up: UInt64 = 0
        var down: UInt64 = 0
        var conns = 0
        if let archived = archivedMonthlyBuckets[monthPrefix] {
            up = Self.saturatingAdd(up, archived.uploadBytes)
            down = Self.saturatingAdd(down, archived.downloadBytes)
            conns += archived.connectionCount
        }
        let dayPrefix = monthPrefix + "-"
        for (dayKey, bucket) in dailyBuckets where dayKey.hasPrefix(dayPrefix) {
            up = Self.saturatingAdd(up, bucket.uploadBytes)
            down = Self.saturatingAdd(down, bucket.downloadBytes)
            conns += bucket.connectionCount
        }
        return TidewayTrafficTotals(uploadBytes: up, downloadBytes: down, connectionCount: conns)
    }

    public func snapshot(
        window: TidewayTrafficTimeWindow? = nil,
        filter: TidewayTrafficFilterCriteria = TidewayTrafficFilterCriteria(),
        at now: Date = Date()
    ) -> TidewayTrafficStatsSnapshot {
        lock.lock()
        defer { lock.unlock() }

        let targetWindow = window ?? filter.timeWindow
        let tuples = tuplesForWindowLocked(targetWindow, at: now)

        var totalUp: UInt64 = 0
        var totalDown: UInt64 = 0
        var totalConns = 0

        var processAgg: [String: (up: UInt64, down: UInt64, conns: Int, l7: String?)] = [:]
        var hostAgg: [String: (up: UInt64, down: UInt64, conns: Int)] = [:]
        var ruleAgg: [String: (up: UInt64, down: UInt64, conns: Int)] = [:]
        var policyAgg: [String: (up: UInt64, down: UInt64, conns: Int, group: String?)] = [:]
        var protocolAgg: [String: (up: UInt64, down: UInt64, conns: Int, l7Mixed: Bool, l7: String?)] = [:]

        for tuple in tuples {
            let normalized = dimensionsForTuple(tuple.key)
            guard filter.matchesNormalized(normalized) else { continue }

            totalUp = Self.saturatingAdd(totalUp, tuple.uploadBytes)
            totalDown = Self.saturatingAdd(totalDown, tuple.downloadBytes)
            totalConns += tuple.connectionCount

            let pCur = processAgg[tuple.key.processKey] ?? (0, 0, 0, nil)
            processAgg[tuple.key.processKey] = (
                Self.saturatingAdd(pCur.up, tuple.uploadBytes),
                Self.saturatingAdd(pCur.down, tuple.downloadBytes),
                pCur.conns + tuple.connectionCount,
                pCur.l7 ?? (tuple.key.l7Protocol.isEmpty ? nil : tuple.key.l7Protocol)
            )

            let hCur = hostAgg[tuple.key.hostKey] ?? (0, 0, 0)
            hostAgg[tuple.key.hostKey] = (
                Self.saturatingAdd(hCur.up, tuple.uploadBytes),
                Self.saturatingAdd(hCur.down, tuple.downloadBytes),
                hCur.conns + tuple.connectionCount
            )

            let rCur = ruleAgg[tuple.key.ruleKey] ?? (0, 0, 0)
            ruleAgg[tuple.key.ruleKey] = (
                Self.saturatingAdd(rCur.up, tuple.uploadBytes),
                Self.saturatingAdd(rCur.down, tuple.downloadBytes),
                rCur.conns + tuple.connectionCount
            )

            let polCur = policyAgg[tuple.key.policyKey] ?? (0, 0, 0, nil)
            let tupleGroup = tuple.key.policyGroup.isEmpty ? nil : tuple.key.policyGroup
            policyAgg[tuple.key.policyKey] = (
                Self.saturatingAdd(polCur.up, tuple.uploadBytes),
                Self.saturatingAdd(polCur.down, tuple.downloadBytes),
                polCur.conns + tuple.connectionCount,
                polCur.group ?? tupleGroup
            )

            let tupleL7 = tuple.key.l7Protocol.isEmpty ? nil : tuple.key.l7Protocol
            if let prCur = protocolAgg[tuple.key.protocolKey] {
                let isMixed = prCur.l7Mixed || (prCur.l7 != tupleL7)
                protocolAgg[tuple.key.protocolKey] = (
                    Self.saturatingAdd(prCur.up, tuple.uploadBytes),
                    Self.saturatingAdd(prCur.down, tuple.downloadBytes),
                    prCur.conns + tuple.connectionCount,
                    isMixed,
                    isMixed ? nil : prCur.l7
                )
            } else {
                protocolAgg[tuple.key.protocolKey] = (
                    tuple.uploadBytes,
                    tuple.downloadBytes,
                    tuple.connectionCount,
                    false,
                    tupleL7
                )
            }
        }

        let byProcess = sortEntries(processAgg.map { key, agg in
            let meta = processMetadata[key]
            let displayName = meta?.displayName ?? fallbackProcessDisplayName(for: key)
            let subtitle: String?
            if let exe = meta?.executableName, exe != displayName {
                subtitle = exe
            } else if let bundleID = meta?.bundleID {
                subtitle = bundleID
            } else if meta?.isSystemBoundary == true {
                subtitle = "系統程序邊界"
            } else {
                subtitle = nil
            }
            return TidewayTrafficBreakdownEntry(
                dimension: .process,
                key: key,
                displayName: displayName,
                subtitle: subtitle,
                uploadBytes: agg.up,
                downloadBytes: agg.down,
                connectionCount: agg.conns,
                isSystemBoundary: meta?.isSystemBoundary ?? (key == "system:uid0"),
                processPath: meta?.processPath,
                executableName: meta?.executableName,
                bundleID: meta?.bundleID
            )
        }, order: filter.sortOrder)

        let byHost = sortEntries(hostAgg.map { key, agg in
            TidewayTrafficBreakdownEntry(
                dimension: .host,
                key: key,
                displayName: key == "unknown" ? "未知目標" : key,
                subtitle: key == "unknown" ? "unknown" : nil,
                uploadBytes: agg.up,
                downloadBytes: agg.down,
                connectionCount: agg.conns
            )
        }, order: filter.sortOrder)

        let byRule = sortEntries(ruleAgg.map { key, agg in
            TidewayTrafficBreakdownEntry(
                dimension: .rule,
                key: key,
                displayName: key,
                subtitle: key == "FINAL" ? "預設最終規則" : nil,
                uploadBytes: agg.up,
                downloadBytes: agg.down,
                connectionCount: agg.conns
            )
        }, order: filter.sortOrder)

        let byPolicy = sortEntries(policyAgg.map { key, agg in
            TidewayTrafficBreakdownEntry(
                dimension: .policy,
                key: key,
                displayName: key,
                subtitle: agg.group,
                uploadBytes: agg.up,
                downloadBytes: agg.down,
                connectionCount: agg.conns,
                policyGroup: agg.group
            )
        }, order: filter.sortOrder)

        let byProtocol = sortEntries(protocolAgg.map { key, agg in
            TidewayTrafficBreakdownEntry(
                dimension: .protocol,
                key: key,
                displayName: key,
                subtitle: agg.l7,
                uploadBytes: agg.up,
                downloadBytes: agg.down,
                connectionCount: agg.conns,
                l7Protocol: agg.l7
            )
        }, order: filter.sortOrder)

        let totalBytes = Self.saturatingAdd(totalUp, totalDown)
        let conserved = [byProcess, byHost, byRule, byPolicy, byProtocol].allSatisfy { entries in
            let sumUp = entries.reduce(UInt64(0)) { Self.saturatingAdd($0, $1.uploadBytes) }
            let sumDown = entries.reduce(UInt64(0)) { Self.saturatingAdd($0, $1.downloadBytes) }
            return sumUp == totalUp && sumDown == totalDown
        }

        return TidewayTrafficStatsSnapshot(
            window: targetWindow,
            totalUploadBytes: totalUp,
            totalDownloadBytes: totalDown,
            totalBytes: totalBytes,
            connectionCount: totalConns,
            byProcess: byProcess,
            byHost: byHost,
            byRule: byRule,
            byPolicy: byPolicy,
            byProtocol: byProtocol,
            isConserved: conserved
        )
    }

    // MARK: - Internal Helpers

    private static func saturatingAdd(_ lhs: UInt64, _ rhs: UInt64) -> UInt64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? UInt64.max : sum
    }

    fileprivate static func ensurePrivateDirectory(_ dir: URL) throws {
        var st = stat()
        if lstat(dir.path, &st) != 0 {
            try FileManager.default.createDirectory(
                at: dir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }
        _ = try DataRootSelection.directory(dir.path)
    }

    private func loadFromDisk(at now: Date) throws {
        let hasV1JSON = FileManager.default.fileExists(atPath: persistenceURL.path)
        let hasSQLite = FileManager.default.fileExists(atPath: sqliteURL.path)

        if hasV1JSON {
            if let bytes = try DataRootSelection.optionalData(persistenceURL) {
                do {
                    let decoder = JSONDecoder()
                    decoder.dateDecodingStrategy = .iso8601
                    let envelope = try decoder.decode(PersistedEnvelope.self, from: bytes)
                    guard envelope.schemaVersion == Self.currentSchemaVersion else {
                        throw TidewayError.unsupported("不支援的流量統計格式版本：\(envelope.schemaVersion)")
                    }
                    self.allTimeBucket = envelope.allTime
                    self.dailyBuckets = envelope.dailyBuckets
                    self.archivedMonthlyBuckets = envelope.archivedMonthlyBuckets
                    self.processMetadata = envelope.processMetadata
                    self.policyMetadata = envelope.policyMetadata
                    self.protocolMetadata = envelope.protocolMetadata
                    var restoredWatermarks = envelope.watermarks ?? [:]
                    for key in restoredWatermarks.keys {
                        restoredWatermarks[key]?.countedSession = false
                    }
                    self.lastSeen = restoredWatermarks
                    self.lastPersistedAt = envelope.updatedAt
                    self._lastRecoveryWarning = nil

                    let migrationBatch = try takePersistenceBatchLocked(at: envelope.updatedAt, forceFullRewrite: true)
                    try applySyncBatch(migrationBatch)
                    migrateLegacyV1JSONFile()
                    return
                } catch {
                    quarantineCorruptFile(at: now)
                    resetInMemoryState()
                    _lastRecoveryWarning = "偵測到流量統計檔案損毀或格式不符，已備份原檔案並初始化空白統計紀錄。"
                    return
                }
            }
        }

        guard hasSQLite else { return }
        do {
            let loaded = try TidewayTrafficStatsSQLiteBridge.loadAll(from: sqliteURL)
            self.allTimeBucket = loaded.allTime
            self.dailyBuckets = loaded.dailyBuckets
            self.archivedMonthlyBuckets = loaded.archivedMonthlyBuckets
            self.processMetadata = loaded.processMetadata
            self.policyMetadata = loaded.policyMetadata
            self.protocolMetadata = loaded.protocolMetadata
            var restoredWatermarks = loaded.watermarks
            for key in restoredWatermarks.keys {
                restoredWatermarks[key]?.countedSession = false
            }
            self.lastSeen = restoredWatermarks
            self.lastPersistedAt = loaded.updatedAt
            self._lastRecoveryWarning = nil
        } catch {
            quarantineCorruptSQLiteFiles(at: now)
            resetInMemoryState()
            _lastRecoveryWarning = "偵測到流量統計資料庫損毀或格式不符，已備份原檔案並初始化空白統計紀錄。"
        }
    }

    private func migrateLegacyV1JSONFile() {
        let migratedURL = dataRoot.appendingPathComponent(persistenceURL.lastPathComponent + ".migrated")
        do {
            if FileManager.default.fileExists(atPath: migratedURL.path) {
                try FileManager.default.removeItem(at: migratedURL)
            }
            try FileManager.default.moveItem(at: persistenceURL, to: migratedURL)
        } catch {
            // Best-effort rename; migrated SQLite DB already holds authoritative state.
        }
    }

    private func quarantineCorruptSQLiteFiles(at now: Date) {
        let baseName = sqliteURL.deletingPathExtension().lastPathComponent
        let stamp = Int64((now.timeIntervalSince1970 * 1000.0).rounded())
        let suffixes = ["", "-wal", "-shm"]
        for suffix in suffixes {
            let src = URL(fileURLWithPath: sqliteURL.path + suffix)
            guard FileManager.default.fileExists(atPath: src.path) else { continue }
            let dst = dataRoot.appendingPathComponent("\(baseName).corrupt-\(stamp).sqlite\(suffix)")
            do {
                if FileManager.default.fileExists(atPath: dst.path) {
                    try FileManager.default.removeItem(at: dst)
                }
                try FileManager.default.moveItem(at: src, to: dst)
            } catch {
                // Best-effort quarantine
            }
        }
    }

    private func quarantineCorruptFile(at now: Date) {
        let baseName = persistenceURL.deletingPathExtension().lastPathComponent
        let ext = persistenceURL.pathExtension
        let stamp = Int64((now.timeIntervalSince1970 * 1000.0).rounded())
        let quarantineName = ext.isEmpty
            ? "\(baseName).corrupt-\(stamp)"
            : "\(baseName).corrupt-\(stamp).\(ext)"
        let quarantineURL = dataRoot.appendingPathComponent(quarantineName)
        do {
            if FileManager.default.fileExists(atPath: quarantineURL.path) {
                try FileManager.default.removeItem(at: quarantineURL)
            }
            try FileManager.default.moveItem(at: persistenceURL, to: quarantineURL)
        } catch {
            // Best-effort quarantine; subsequent DurableFile.write will still replace the bad file safely.
        }
    }

    private func resetInMemoryState() {
        allTimeBucket = PersistedBucket()
        dailyBuckets.removeAll()
        archivedMonthlyBuckets.removeAll()
        sessionBucket = PersistedBucket()
        processMetadata.removeAll()
        policyMetadata.removeAll()
        protocolMetadata.removeAll()
        lastSeen.removeAll()
        activeSessionIDs.removeAll()
        isDirty = false
        needsFullRewrite = false
        clearDirtySetsLocked()
        lastPersistedAt = nil
    }

    private func clearDirtySetsLocked() {
        dirtyAllTimeTuples.removeAll(keepingCapacity: true)
        dirtyDailyTuples.removeAll(keepingCapacity: true)
        dirtyArchivedMonthlyKeys.removeAll(keepingCapacity: true)
        removedDailyKeys.removeAll(keepingCapacity: true)
        dirtyProcessMetaKeys.removeAll(keepingCapacity: true)
        dirtyPolicyMetaKeys.removeAll(keepingCapacity: true)
        dirtyProtocolMetaKeys.removeAll(keepingCapacity: true)
        dirtyWatermarks = false
    }

    private func markPersistFailed() {
        lock.lock()
        isDirty = true
        needsFullRewrite = true
        lock.unlock()
    }

    private func clearBackgroundFlushFlag(succeeded: Bool) {
        lock.lock()
        backgroundFlushInFlight = false
        if !succeeded {
            isDirty = true
            needsFullRewrite = true
        }
        lock.unlock()
    }

    private func applySyncBatch(_ batch: PersistenceBatch) throws {
        syncSQLiteLock.lock()
        defer { syncSQLiteLock.unlock() }
        try Self.ensurePrivateDirectory(dataRoot)
        let db = try TidewayTrafficStatsSQLiteBridge.openDatabase(at: sqliteURL)
        defer { sqlite3_close_v2(db) }
        try TidewayTrafficStatsSQLiteBridge.applyBatch(batch, db: db)
    }

    private static func makeTupleHash(_ tupleJSON: Data) -> String {
        SHA256.hash(data: tupleJSON).map { String(format: "%02x", $0) }.joined()
    }

    private func takePersistenceBatchLocked(at now: Date, forceFullRewrite: Bool) throws -> PersistenceBatch {
        let full = forceFullRewrite || needsFullRewrite
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601

        var headers: [BucketHeaderRecord] = []
        var tuples: [BucketTupleRecord] = []
        var metaRecords: [DimensionMetaRecord] = []
        var replacedMonthly: [String] = []
        var removedDaily: [String] = []

        func appendTuple(_ acc: TupleAccumulator, scope: String, periodKey: String) throws {
            let json = try encoder.encode(acc.key)
            tuples.append(BucketTupleRecord(
                scope: scope,
                periodKey: periodKey,
                tupleHash: Self.makeTupleHash(json),
                tupleJSON: json,
                uploadBytes: acc.uploadBytes,
                downloadBytes: acc.downloadBytes,
                connectionCount: acc.connectionCount
            ))
        }

        if full {
            headers.append(BucketHeaderRecord(
                scope: "all",
                periodKey: "",
                uploadBytes: allTimeBucket.uploadBytes,
                downloadBytes: allTimeBucket.downloadBytes,
                connectionCount: allTimeBucket.connectionCount
            ))
            for acc in allTimeBucket.tuples {
                try appendTuple(acc, scope: "all", periodKey: "")
            }
            for (dayKey, bucket) in dailyBuckets {
                headers.append(BucketHeaderRecord(
                    scope: "day",
                    periodKey: dayKey,
                    uploadBytes: bucket.uploadBytes,
                    downloadBytes: bucket.downloadBytes,
                    connectionCount: bucket.connectionCount
                ))
                for acc in bucket.tuples {
                    try appendTuple(acc, scope: "day", periodKey: dayKey)
                }
            }
            for (monthKey, bucket) in archivedMonthlyBuckets {
                headers.append(BucketHeaderRecord(
                    scope: "month",
                    periodKey: monthKey,
                    uploadBytes: bucket.uploadBytes,
                    downloadBytes: bucket.downloadBytes,
                    connectionCount: bucket.connectionCount
                ))
                for acc in bucket.tuples {
                    try appendTuple(acc, scope: "month", periodKey: monthKey)
                }
            }
            for (k, v) in processMetadata {
                metaRecords.append(DimensionMetaRecord(kind: "process", dimKey: k, payloadJSON: try encoder.encode(v)))
            }
            for (k, v) in policyMetadata {
                metaRecords.append(DimensionMetaRecord(kind: "policy", dimKey: k, payloadJSON: try encoder.encode(v)))
            }
            for (k, v) in protocolMetadata {
                metaRecords.append(DimensionMetaRecord(kind: "protocol", dimKey: k, payloadJSON: try encoder.encode(v)))
            }
        } else {
            if !dirtyAllTimeTuples.isEmpty {
                headers.append(BucketHeaderRecord(
                    scope: "all",
                    periodKey: "",
                    uploadBytes: allTimeBucket.uploadBytes,
                    downloadBytes: allTimeBucket.downloadBytes,
                    connectionCount: allTimeBucket.connectionCount
                ))
                for key in dirtyAllTimeTuples {
                    if let acc = allTimeBucket.accumulator(for: key) {
                        try appendTuple(acc, scope: "all", periodKey: "")
                    }
                }
            }
            for (dayKey, keys) in dirtyDailyTuples {
                guard var bucket = dailyBuckets[dayKey] else { continue }
                headers.append(BucketHeaderRecord(
                    scope: "day",
                    periodKey: dayKey,
                    uploadBytes: bucket.uploadBytes,
                    downloadBytes: bucket.downloadBytes,
                    connectionCount: bucket.connectionCount
                ))
                for key in keys {
                    if let acc = bucket.accumulator(for: key) {
                        try appendTuple(acc, scope: "day", periodKey: dayKey)
                    }
                }
                dailyBuckets[dayKey] = bucket
            }
            for monthKey in dirtyArchivedMonthlyKeys {
                guard let bucket = archivedMonthlyBuckets[monthKey] else { continue }
                replacedMonthly.append(monthKey)
                headers.append(BucketHeaderRecord(
                    scope: "month",
                    periodKey: monthKey,
                    uploadBytes: bucket.uploadBytes,
                    downloadBytes: bucket.downloadBytes,
                    connectionCount: bucket.connectionCount
                ))
                for acc in bucket.tuples {
                    try appendTuple(acc, scope: "month", periodKey: monthKey)
                }
            }
            removedDaily = Array(removedDailyKeys)
            for k in dirtyProcessMetaKeys {
                if let v = processMetadata[k] {
                    metaRecords.append(DimensionMetaRecord(kind: "process", dimKey: k, payloadJSON: try encoder.encode(v)))
                }
            }
            for k in dirtyPolicyMetaKeys {
                if let v = policyMetadata[k] {
                    metaRecords.append(DimensionMetaRecord(kind: "policy", dimKey: k, payloadJSON: try encoder.encode(v)))
                }
            }
            for k in dirtyProtocolMetaKeys {
                if let v = protocolMetadata[k] {
                    metaRecords.append(DimensionMetaRecord(kind: "protocol", dimKey: k, payloadJSON: try encoder.encode(v)))
                }
            }
        }

        let shouldWriteWatermarks = full || dirtyWatermarks
        var watermarkRecords: [WatermarkRecord] = []
        if shouldWriteWatermarks {
            let bounded = boundedWatermarksForPersistence()
            watermarkRecords.reserveCapacity(bounded.count)
            for (k, v) in bounded {
                watermarkRecords.append(WatermarkRecord(
                    seenKey: k,
                    payloadJSON: try encoder.encode(v),
                    isClosed: v.isClosed,
                    lastTouched: v.lastTouchedAt.timeIntervalSince1970
                ))
            }
        }

        isDirty = false
        needsFullRewrite = false
        clearDirtySetsLocked()
        lastPersistedAt = now

        return PersistenceBatch(
            isFullRewrite: full,
            updatedAt: now,
            bucketHeaders: headers,
            upsertedTuples: tuples,
            removedDailyKeys: removedDaily,
            replacedMonthlyScopes: replacedMonthly,
            dimensionMeta: metaRecords,
            replaceWatermarks: shouldWriteWatermarks,
            watermarks: watermarkRecords
        )
    }

    private func boundedWatermarksForPersistence() -> [String: ConnectionWatermark] {
        let openPersistenceCap = 4_000
        let closedPersistenceCap = 512

        var openEntries: [(String, ConnectionWatermark)] = []
        var closedEntries: [(String, ConnectionWatermark)] = []
        openEntries.reserveCapacity(min(lastSeen.count, openPersistenceCap))
        closedEntries.reserveCapacity(min(lastSeen.count, closedPersistenceCap))

        for (key, value) in lastSeen {
            if value.isClosed {
                closedEntries.append((key, value))
            } else {
                openEntries.append((key, value))
            }
        }

        if openEntries.count > openPersistenceCap {
            openEntries.sort { lhs, rhs in
                if lhs.1.lastTouchedAt != rhs.1.lastTouchedAt {
                    return lhs.1.lastTouchedAt > rhs.1.lastTouchedAt
                }
                return lhs.0 < rhs.0
            }
            openEntries = Array(openEntries.prefix(openPersistenceCap))
        }

        if closedEntries.count > closedPersistenceCap {
            closedEntries.sort { lhs, rhs in
                if lhs.1.lastTouchedAt != rhs.1.lastTouchedAt {
                    return lhs.1.lastTouchedAt > rhs.1.lastTouchedAt
                }
                return lhs.0 < rhs.0
            }
            closedEntries = Array(closedEntries.prefix(closedPersistenceCap))
        }

        var result = Dictionary<String, ConnectionWatermark>(minimumCapacity: openEntries.count + closedEntries.count)
        for (key, value) in openEntries {
            result[key] = value
        }
        for (key, value) in closedEntries {
            result[key] = value
        }
        return result
    }

    private func writeEnvelopeLocked(at now: Date) throws {
        try Self.ensurePrivateDirectory(dataRoot)
        let envelope = PersistedEnvelope(
            schemaVersion: Self.currentSchemaVersion,
            updatedAt: now,
            allTime: allTimeBucket,
            dailyBuckets: dailyBuckets,
            archivedMonthlyBuckets: archivedMonthlyBuckets,
            processMetadata: processMetadata,
            policyMetadata: policyMetadata,
            protocolMetadata: protocolMetadata,
            watermarks: boundedWatermarksForPersistence()
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(envelope)
        try DurableFile.write(data, to: persistenceURL)
        isDirty = false
        lastPersistedAt = now
    }

    private func shouldAutoFlush(at now: Date) -> Bool {
        guard let lastPersistedAt else { return true }
        return now.timeIntervalSince(lastPersistedAt) >= flushDebounceInterval
    }

    private func recordMetadata(_ normalized: TidewayTrafficNormalizedDimensions) {
        let existingProcess = processMetadata[normalized.processKey]
        let nextProcess = ProcessMeta(
            displayName: normalized.processDisplayName,
            isSystemBoundary: normalized.isSystemBoundary || (existingProcess?.isSystemBoundary == true),
            processPath: normalized.processPath ?? existingProcess?.processPath,
            executableName: normalized.executableName ?? existingProcess?.executableName,
            bundleID: normalized.bundleID ?? existingProcess?.bundleID,
            appBundlePath: normalized.appBundlePath ?? existingProcess?.appBundlePath
        )
        if existingProcess != nextProcess {
            processMetadata[normalized.processKey] = nextProcess
            dirtyProcessMetaKeys.insert(normalized.processKey)
        }
        let existingPolicy = policyMetadata[normalized.policyKey]
        let nextPolicy = PolicyMeta(
            policyGroup: normalized.policyGroup ?? existingPolicy?.policyGroup,
            chain: normalized.chain.isEmpty ? (existingPolicy?.chain ?? []) : normalized.chain
        )
        if existingPolicy != nextPolicy {
            policyMetadata[normalized.policyKey] = nextPolicy
            dirtyPolicyMetaKeys.insert(normalized.policyKey)
        }
        let existingProto = protocolMetadata[normalized.protocolKey]
        let nextProto = ProtocolMeta(
            l7Protocol: normalized.l7Protocol ?? existingProto?.l7Protocol,
            inboundType: normalized.inboundType ?? existingProto?.inboundType
        )
        if existingProto != nextProto {
            protocolMetadata[normalized.protocolKey] = nextProto
            dirtyProtocolMetaKeys.insert(normalized.protocolKey)
        }
    }

    private func dimensionsForTuple(_ key: TupleKey) -> TidewayTrafficNormalizedDimensions {
        let pMeta = processMetadata[key.processKey]
        let protoMeta = protocolMetadata[key.protocolKey]
        let group = key.policyGroup.isEmpty ? nil : key.policyGroup
        let l7 = key.l7Protocol.isEmpty ? nil : key.l7Protocol

        return TidewayTrafficNormalizedDimensions(
            processKey: key.processKey,
            processDisplayName: pMeta?.displayName ?? fallbackProcessDisplayName(for: key.processKey),
            isSystemBoundary: pMeta?.isSystemBoundary ?? (key.processKey == "system:uid0"),
            processPath: pMeta?.processPath,
            executableName: pMeta?.executableName,
            bundleID: pMeta?.bundleID,
            appBundlePath: pMeta?.appBundlePath,
            hostKey: key.hostKey,
            ruleKey: key.ruleKey,
            policyKey: key.policyKey,
            policyGroup: group,
            chain: key.policyChain,
            protocolKey: key.protocolKey,
            l7Protocol: l7,
            inboundType: protoMeta?.inboundType
        )
    }

    private func fallbackProcessDisplayName(for key: String) -> String {
        if key == "unattributed" { return TidewayTrafficNormalizer.unknownProcessDisplayName }
        if key == "system:uid0" { return TidewayTrafficNormalizer.systemRootDisplayName }
        if key.hasPrefix("pkg:") { return String(key.dropFirst(4)) }
        if key.hasPrefix("name:") { return String(key.dropFirst(5)) }
        return key
    }

    private func tuplesForWindowLocked(_ window: TidewayTrafficTimeWindow, at now: Date) -> [TupleAccumulator] {
        switch window {
        case .session:
            return sessionBucket.tuples
        case .today:
            let key = dayKeyString(for: now)
            return dailyBuckets[key]?.tuples ?? []
        case .thisMonth:
            let monthPrefix = monthKeyString(for: now)
            return tuplesForMonthLocked(monthPrefix)
        case .lastMonth:
            let lastMonthDate = calendar.date(byAdding: .month, value: -1, to: startOfMonth(for: now)) ?? now
            let monthPrefix = monthKeyString(for: lastMonthDate)
            return tuplesForMonthLocked(monthPrefix)
        case .cumulative:
            return allTimeBucket.tuples
        }
    }

    private func tuplesForMonthLocked(_ monthPrefix: String) -> [TupleAccumulator] {
        var combined = PersistedBucket()
        if let archived = archivedMonthlyBuckets[monthPrefix] {
            combined.merge(archived)
        }
        let dayPrefix = monthPrefix + "-"
        for (dayKey, bucket) in dailyBuckets where dayKey.hasPrefix(dayPrefix) {
            combined.merge(bucket)
        }
        return combined.tuples
    }

    private func pruneOldDailyBuckets(referenceDate: Date) {
        guard dailyBuckets.count > Self.maxDailyBucketRetentionDays else { return }
        let currentMonth = monthKeyString(for: referenceDate)
        let lastMonthDate = calendar.date(byAdding: .month, value: -1, to: startOfMonth(for: referenceDate)) ?? referenceDate
        let previousMonth = monthKeyString(for: lastMonthDate)
        guard let cutoffDate = calendar.date(byAdding: .day, value: -Self.maxDailyBucketRetentionDays, to: referenceDate) else {
            return
        }
        let cutoffKey = dayKeyString(for: cutoffDate)

        let keysToRoll = dailyBuckets.keys.filter { dayKey in
            let monthPrefix = String(dayKey.prefix(7))
            return dayKey < cutoffKey && monthPrefix != currentMonth && monthPrefix != previousMonth
        }
        for dayKey in keysToRoll {
            if let bucket = dailyBuckets.removeValue(forKey: dayKey) {
                let monthPrefix = String(dayKey.prefix(7))
                archivedMonthlyBuckets[monthPrefix, default: PersistedBucket()].merge(bucket)
                dirtyDailyTuples.removeValue(forKey: dayKey)
                removedDailyKeys.insert(dayKey)
                dirtyArchivedMonthlyKeys.insert(monthPrefix)
            }
        }
    }

    private static let maxWatermarkCap = 35_000
    private static let targetWatermarkCount = 24_000

    private func pruneWatermarksIfNeeded(currentSessionID: String, preservingKeys: Set<String>) {
        guard lastSeen.count > Self.maxWatermarkCap else { return }
        let currentPrefix = "\(currentSessionID):"
        // First drop retired session watermarks (unless in current batch)
        for key in lastSeen.keys where !key.hasPrefix(currentPrefix) && !preservingKeys.contains(key) {
            lastSeen.removeValue(forKey: key)
        }
        let effectiveTarget = max(Self.targetWatermarkCount, preservingKeys.count)
        if lastSeen.count > effectiveTarget {
            let excess = lastSeen.count - effectiveTarget
            let candidates = lastSeen.lazy
                .filter { !preservingKeys.contains($0.key) }
                .sorted { lhs, rhs in
                    if lhs.value.isClosed != rhs.value.isClosed { return lhs.value.isClosed }
                    return lhs.value.lastTouchedAt < rhs.value.lastTouchedAt
                }
                .prefix(excess)
            for item in candidates {
                lastSeen.removeValue(forKey: item.key)
            }
        }
        // If still over cap due to >35k entries in a single batch (e.g., 40k zero-byte flood),
        // safely evict uncounted zero-byte watermarks whose absence is completely lossless.
        if lastSeen.count > Self.maxWatermarkCap {
            let zeroExcess = lastSeen.count - Self.targetWatermarkCount
            let zeroCandidates = lastSeen.lazy
                .filter {
                    let wm = $0.value
                    return wm.up == 0 && wm.down == 0 && !wm.countedAllTime && !wm.countedSession && wm.countedDays.isEmpty
                }
                .sorted { $0.value.lastTouchedAt < $1.value.lastTouchedAt }
                .prefix(zeroExcess)
            for item in zeroCandidates {
                lastSeen.removeValue(forKey: item.key)
            }
        }
    }

    private func sortEntries(
        _ entries: [TidewayTrafficBreakdownEntry],
        order: TidewayTrafficSortOrder
    ) -> [TidewayTrafficBreakdownEntry] {
        entries.sorted { lhs, rhs in
            switch order {
            case .totalBytesDesc, .newest:
                if lhs.totalBytes != rhs.totalBytes { return lhs.totalBytes > rhs.totalBytes }
            case .uploadBytesDesc:
                if lhs.uploadBytes != rhs.uploadBytes { return lhs.uploadBytes > rhs.uploadBytes }
            case .downloadBytesDesc:
                if lhs.downloadBytes != rhs.downloadBytes { return lhs.downloadBytes > rhs.downloadBytes }
            case .connectionCountDesc:
                if lhs.connectionCount != rhs.connectionCount { return lhs.connectionCount > rhs.connectionCount }
                if lhs.totalBytes != rhs.totalBytes { return lhs.totalBytes > rhs.totalBytes }
            case .nameAsc:
                let cmp = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
                if cmp != .orderedSame { return cmp == .orderedAscending }
            }
            return lhs.key < rhs.key
        }
    }

    private func startOfMonth(for date: Date) -> Date {
        let comps = calendar.dateComponents([.year, .month], from: date)
        return calendar.date(from: comps) ?? date
    }

    private func dayKeyString(for date: Date) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 1970, comps.month ?? 1, comps.day ?? 1)
    }

    private func monthKeyString(for date: Date) -> String {
        let comps = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", comps.year ?? 1970, comps.month ?? 1)
    }
}

// MARK: - SQLite3 WAL Incremental Persistence Engine (WP-08)

private actor TidewayTrafficStatsPersistenceActor {
    private let dbURL: URL
    private let dataRoot: URL
    private let ioLock: NSLock
    private nonisolated(unsafe) var db: OpaquePointer?

    init(dataRoot: URL, dbURL: URL, ioLock: NSLock) {
        self.dataRoot = dataRoot
        self.dbURL = dbURL
        self.ioLock = ioLock
    }

    deinit {
        if let db { sqlite3_close_v2(db) }
    }

    func commit(_ batch: TidewayTrafficStatsStore.PersistenceBatch) throws {
        try ioLock.withLock {
            try TidewayTrafficStatsStore.ensurePrivateDirectory(dataRoot)
            try openIfNeededLocked()
            guard let handle = db else {
                throw TidewayError.unavailable("SQLite 流量統計資料庫未開啟")
            }
            try TidewayTrafficStatsSQLiteBridge.applyBatch(batch, db: handle)
        }
    }

    private func openIfNeededLocked() throws {
        if db != nil { return }
        db = try TidewayTrafficStatsSQLiteBridge.openDatabase(at: dbURL)
    }
}

private enum TidewayTrafficStatsSQLiteBridge {
    private static let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    struct LoadedSQLiteState {
        var updatedAt: Date?
        var allTime: TidewayTrafficStatsStore.PersistedBucket
        var dailyBuckets: [String: TidewayTrafficStatsStore.PersistedBucket]
        var archivedMonthlyBuckets: [String: TidewayTrafficStatsStore.PersistedBucket]
        var processMetadata: [String: TidewayTrafficStatsStore.ProcessMeta]
        var policyMetadata: [String: TidewayTrafficStatsStore.PolicyMeta]
        var protocolMetadata: [String: TidewayTrafficStatsStore.ProtocolMeta]
        var watermarks: [String: TidewayTrafficStatsStore.ConnectionWatermark]
    }

    static func openDatabase(at url: URL) throws -> OpaquePointer {
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(url.path, &db, flags, nil)
        guard rc == SQLITE_OK, let handle = db else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "open error \(rc)"
            if let db { sqlite3_close_v2(db) }
            throw TidewayError.unavailable("無法開啟流量統計 SQLite 資料庫：\(msg)")
        }
        _ = chmod(url.path, 0o600)
        sqlite3_busy_timeout(handle, 5000)
        do {
            try exec(handle, "PRAGMA journal_mode = WAL;")
            try exec(handle, "PRAGMA synchronous = NORMAL;")
            try exec(handle, """
                CREATE TABLE IF NOT EXISTS store_meta (
                    key TEXT PRIMARY KEY,
                    value TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS bucket_headers (
                    scope TEXT NOT NULL,
                    period_key TEXT NOT NULL,
                    upload_u64 TEXT NOT NULL,
                    download_u64 TEXT NOT NULL,
                    connection_count INTEGER NOT NULL,
                    PRIMARY KEY (scope, period_key)
                );
                CREATE TABLE IF NOT EXISTS bucket_tuples (
                    scope TEXT NOT NULL,
                    period_key TEXT NOT NULL,
                    tuple_hash TEXT NOT NULL,
                    tuple_json BLOB NOT NULL,
                    upload_u64 TEXT NOT NULL,
                    download_u64 TEXT NOT NULL,
                    connection_count INTEGER NOT NULL,
                    PRIMARY KEY (scope, period_key, tuple_hash)
                );
                CREATE TABLE IF NOT EXISTS dimension_meta (
                    kind TEXT NOT NULL,
                    dim_key TEXT NOT NULL,
                    payload_json BLOB NOT NULL,
                    PRIMARY KEY (kind, dim_key)
                );
                CREATE TABLE IF NOT EXISTS watermarks (
                    seen_key TEXT PRIMARY KEY,
                    payload_json BLOB NOT NULL,
                    is_closed INTEGER NOT NULL,
                    last_touched REAL NOT NULL
                );
                """)
        } catch {
            sqlite3_close_v2(handle)
            throw error
        }
        return handle
    }

    static func loadAll(from url: URL) throws -> LoadedSQLiteState {
        var db: OpaquePointer?
        let rc = sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil)
        guard rc == SQLITE_OK, let handle = db else {
            if let db { sqlite3_close_v2(db) }
            throw TidewayError.invalid("無法讀取流量統計 SQLite 資料庫")
        }
        defer { sqlite3_close_v2(handle) }
        sqlite3_busy_timeout(handle, 5000)

        // Verify database integrity via PRAGMA quick_check
        var quickCheckOK = false
        try query(handle, "PRAGMA quick_check;") { stmt in
            if let text = columnText(stmt, 0), text.lowercased() == "ok" {
                quickCheckOK = true
            }
        }
        guard quickCheckOK else {
            throw TidewayError.invalid("SQLite quick_check 失敗")
        }

        var schemaVersion: String?
        var updatedAtStr: String?
        try query(handle, "SELECT key, value FROM store_meta;") { stmt in
            guard let k = columnText(stmt, 0), let v = columnText(stmt, 1) else { return }
            if k == "schema_version" { schemaVersion = v }
            else if k == "updated_at" { updatedAtStr = v }
        }
        if let schemaVersion, schemaVersion != "2" {
            throw TidewayError.unsupported("不支援的流量統計資料庫版本：\(schemaVersion)")
        }

        let iso = ISO8601DateFormatter()
        let updatedAt = updatedAtStr.flatMap { iso.date(from: $0) }

        var allTime = TidewayTrafficStatsStore.PersistedBucket()
        var dailyBuckets: [String: TidewayTrafficStatsStore.PersistedBucket] = [:]
        var archivedMonthlyBuckets: [String: TidewayTrafficStatsStore.PersistedBucket] = [:]

        try query(handle, "SELECT scope, period_key, upload_u64, download_u64, connection_count FROM bucket_headers;") { stmt in
            guard let scope = columnText(stmt, 0),
                  let periodKey = columnText(stmt, 1),
                  let upStr = columnText(stmt, 2),
                  let downStr = columnText(stmt, 3),
                  let up = UInt64(upStr),
                  let down = UInt64(downStr) else {
                throw TidewayError.invalid("bucket_headers 欄位損毀")
            }
            let conns = Int(sqlite3_column_int64(stmt, 4))
            var bucket = TidewayTrafficStatsStore.PersistedBucket()
            bucket.uploadBytes = up
            bucket.downloadBytes = down
            bucket.connectionCount = conns
            switch scope {
            case "all": allTime = bucket
            case "day": dailyBuckets[periodKey] = bucket
            case "month": archivedMonthlyBuckets[periodKey] = bucket
            default: break
            }
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        try query(handle, "SELECT scope, period_key, tuple_json, upload_u64, download_u64, connection_count FROM bucket_tuples;") { stmt in
            guard let scope = columnText(stmt, 0),
                  let periodKey = columnText(stmt, 1),
                  let upStr = columnText(stmt, 3),
                  let downStr = columnText(stmt, 4),
                  let up = UInt64(upStr),
                  let down = UInt64(downStr) else {
                throw TidewayError.invalid("bucket_tuples 欄位損毀")
            }
            let jsonData = columnBlob(stmt, 2)
            let key = try decoder.decode(TidewayTrafficStatsStore.TupleKey.self, from: jsonData)
            let conns = Int(sqlite3_column_int64(stmt, 5))
            let acc = TidewayTrafficStatsStore.TupleAccumulator(
                key: key,
                uploadBytes: up,
                downloadBytes: down,
                connectionCount: conns
            )
            switch scope {
            case "all": allTime.tuples.append(acc)
            case "day": dailyBuckets[periodKey, default: TidewayTrafficStatsStore.PersistedBucket()].tuples.append(acc)
            case "month": archivedMonthlyBuckets[periodKey, default: TidewayTrafficStatsStore.PersistedBucket()].tuples.append(acc)
            default: break
            }
        }

        var processMeta: [String: TidewayTrafficStatsStore.ProcessMeta] = [:]
        var policyMeta: [String: TidewayTrafficStatsStore.PolicyMeta] = [:]
        var protocolMeta: [String: TidewayTrafficStatsStore.ProtocolMeta] = [:]
        try query(handle, "SELECT kind, dim_key, payload_json FROM dimension_meta;") { stmt in
            guard let kind = columnText(stmt, 0), let dimKey = columnText(stmt, 1) else { return }
            let blob = columnBlob(stmt, 2)
            switch kind {
            case "process":
                processMeta[dimKey] = try decoder.decode(TidewayTrafficStatsStore.ProcessMeta.self, from: blob)
            case "policy":
                policyMeta[dimKey] = try decoder.decode(TidewayTrafficStatsStore.PolicyMeta.self, from: blob)
            case "protocol":
                protocolMeta[dimKey] = try decoder.decode(TidewayTrafficStatsStore.ProtocolMeta.self, from: blob)
            default:
                break
            }
        }

        var watermarks: [String: TidewayTrafficStatsStore.ConnectionWatermark] = [:]
        try query(handle, "SELECT seen_key, payload_json FROM watermarks;") { stmt in
            guard let seenKey = columnText(stmt, 0) else { return }
            let blob = columnBlob(stmt, 1)
            watermarks[seenKey] = try decoder.decode(TidewayTrafficStatsStore.ConnectionWatermark.self, from: blob)
        }

        return LoadedSQLiteState(
            updatedAt: updatedAt,
            allTime: allTime,
            dailyBuckets: dailyBuckets,
            archivedMonthlyBuckets: archivedMonthlyBuckets,
            processMetadata: processMeta,
            policyMetadata: policyMeta,
            protocolMetadata: protocolMeta,
            watermarks: watermarks
        )
    }

    static func applyBatch(_ batch: TidewayTrafficStatsStore.PersistenceBatch, db: OpaquePointer) throws {
        try exec(db, "BEGIN IMMEDIATE;")
        do {
            if batch.isFullRewrite {
                try exec(db, """
                    DELETE FROM bucket_headers;
                    DELETE FROM bucket_tuples;
                    DELETE FROM dimension_meta;
                    DELETE FROM watermarks;
                    """)
            } else {
                if !batch.removedDailyKeys.isEmpty {
                    let delHdr = try prepare(db, "DELETE FROM bucket_headers WHERE scope = 'day' AND period_key = ?;")
                    defer { sqlite3_finalize(delHdr) }
                    let delTup = try prepare(db, "DELETE FROM bucket_tuples WHERE scope = 'day' AND period_key = ?;")
                    defer { sqlite3_finalize(delTup) }
                    for dayKey in batch.removedDailyKeys {
                        sqlite3_reset(delHdr); sqlite3_clear_bindings(delHdr)
                        bindText(delHdr, 1, dayKey)
                        try stepDone(db, delHdr)

                        sqlite3_reset(delTup); sqlite3_clear_bindings(delTup)
                        bindText(delTup, 1, dayKey)
                        try stepDone(db, delTup)
                    }
                }
                if !batch.replacedMonthlyScopes.isEmpty {
                    let delMonTup = try prepare(db, "DELETE FROM bucket_tuples WHERE scope = 'month' AND period_key = ?;")
                    defer { sqlite3_finalize(delMonTup) }
                    for monthKey in batch.replacedMonthlyScopes {
                        sqlite3_reset(delMonTup); sqlite3_clear_bindings(delMonTup)
                        bindText(delMonTup, 1, monthKey)
                        try stepDone(db, delMonTup)
                    }
                }
            }

            if !batch.bucketHeaders.isEmpty {
                let stmt = try prepare(db, """
                    INSERT OR REPLACE INTO bucket_headers (scope, period_key, upload_u64, download_u64, connection_count)
                    VALUES (?, ?, ?, ?, ?);
                    """)
                defer { sqlite3_finalize(stmt) }
                for h in batch.bucketHeaders {
                    sqlite3_reset(stmt); sqlite3_clear_bindings(stmt)
                    bindText(stmt, 1, h.scope)
                    bindText(stmt, 2, h.periodKey)
                    bindText(stmt, 3, String(h.uploadBytes))
                    bindText(stmt, 4, String(h.downloadBytes))
                    sqlite3_bind_int64(stmt, 5, Int64(h.connectionCount))
                    try stepDone(db, stmt)
                }
            }

            if !batch.upsertedTuples.isEmpty {
                let stmt = try prepare(db, """
                    INSERT OR REPLACE INTO bucket_tuples (scope, period_key, tuple_hash, tuple_json, upload_u64, download_u64, connection_count)
                    VALUES (?, ?, ?, ?, ?, ?, ?);
                    """)
                defer { sqlite3_finalize(stmt) }
                for t in batch.upsertedTuples {
                    sqlite3_reset(stmt); sqlite3_clear_bindings(stmt)
                    bindText(stmt, 1, t.scope)
                    bindText(stmt, 2, t.periodKey)
                    bindText(stmt, 3, t.tupleHash)
                    bindBlob(stmt, 4, t.tupleJSON)
                    bindText(stmt, 5, String(t.uploadBytes))
                    bindText(stmt, 6, String(t.downloadBytes))
                    sqlite3_bind_int64(stmt, 7, Int64(t.connectionCount))
                    try stepDone(db, stmt)
                }
            }

            if !batch.dimensionMeta.isEmpty {
                let stmt = try prepare(db, """
                    INSERT OR REPLACE INTO dimension_meta (kind, dim_key, payload_json)
                    VALUES (?, ?, ?);
                    """)
                defer { sqlite3_finalize(stmt) }
                for m in batch.dimensionMeta {
                    sqlite3_reset(stmt); sqlite3_clear_bindings(stmt)
                    bindText(stmt, 1, m.kind)
                    bindText(stmt, 2, m.dimKey)
                    bindBlob(stmt, 3, m.payloadJSON)
                    try stepDone(db, stmt)
                }
            }

            if batch.replaceWatermarks {
                if !batch.isFullRewrite {
                    try exec(db, "DELETE FROM watermarks;")
                }
                if !batch.watermarks.isEmpty {
                    let stmt = try prepare(db, """
                        INSERT OR REPLACE INTO watermarks (seen_key, payload_json, is_closed, last_touched)
                        VALUES (?, ?, ?, ?);
                        """)
                    defer { sqlite3_finalize(stmt) }
                    for w in batch.watermarks {
                        sqlite3_reset(stmt); sqlite3_clear_bindings(stmt)
                        bindText(stmt, 1, w.seenKey)
                        bindBlob(stmt, 2, w.payloadJSON)
                        sqlite3_bind_int(stmt, 3, w.isClosed ? 1 : 0)
                        sqlite3_bind_double(stmt, 4, w.lastTouched)
                        try stepDone(db, stmt)
                    }
                }
            }

            let iso = ISO8601DateFormatter()
            let metaStmt = try prepare(db, "INSERT OR REPLACE INTO store_meta (key, value) VALUES (?, ?);")
            defer { sqlite3_finalize(metaStmt) }
            for (k, v) in [("schema_version", "2"), ("updated_at", iso.string(from: batch.updatedAt))] {
                sqlite3_reset(metaStmt); sqlite3_clear_bindings(metaStmt)
                bindText(metaStmt, 1, k)
                bindText(metaStmt, 2, v)
                try stepDone(db, metaStmt)
            }

            try exec(db, "COMMIT;")
        } catch {
            _ = sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
            throw error
        }
    }

    private static func exec(_ db: OpaquePointer, _ sql: String) throws {
        var attempt = 0
        while true {
            var errMsg: UnsafeMutablePointer<CChar>?
            let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
            if rc == SQLITE_OK {
                return
            }
            let msg = errMsg.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
            if let errMsg { sqlite3_free(errMsg) }
            if (rc == SQLITE_BUSY || rc == SQLITE_LOCKED) && attempt < 15 {
                attempt += 1
                Thread.sleep(forTimeInterval: 0.02 * Double(attempt))
                continue
            }
            throw TidewayError.unavailable("SQLite 執行失敗（\(rc)）：\(msg)")
        }
    }

    private static func prepare(_ db: OpaquePointer, _ sql: String) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let prepared = stmt else {
            throw TidewayError.unavailable("SQLite prepare 失敗（\(rc)）：\(String(cString: sqlite3_errmsg(db)))")
        }
        return prepared
    }

    private static func stepDone(_ db: OpaquePointer, _ stmt: OpaquePointer) throws {
        let rc = sqlite3_step(stmt)
        guard rc == SQLITE_DONE else {
            throw TidewayError.unavailable("SQLite step 失敗（\(rc)）：\(String(cString: sqlite3_errmsg(db)))")
        }
    }

    private static func query(_ db: OpaquePointer, _ sql: String, row: (OpaquePointer) throws -> Void) throws {
        let stmt = try prepare(db, sql)
        defer { sqlite3_finalize(stmt) }
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW {
                try row(stmt)
            } else if rc == SQLITE_DONE {
                break
            } else {
                throw TidewayError.unavailable("SQLite query 失敗（\(rc)）：\(String(cString: sqlite3_errmsg(db)))")
            }
        }
    }

    private static func bindText(_ stmt: OpaquePointer, _ index: Int32, _ value: String) {
        value.withCString { ptr in
            _ = sqlite3_bind_text(stmt, index, ptr, -1, sqliteTransient)
        }
    }

    private static func bindBlob(_ stmt: OpaquePointer, _ index: Int32, _ data: Data) {
        if data.isEmpty {
            _ = sqlite3_bind_blob(stmt, index, nil, 0, sqliteTransient)
        } else {
            data.withUnsafeBytes { raw in
                _ = sqlite3_bind_blob(stmt, index, raw.baseAddress, Int32(raw.count), sqliteTransient)
            }
        }
    }

    private static func columnText(_ stmt: OpaquePointer, _ index: Int32) -> String? {
        guard let ptr = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: ptr)
    }

    private static func columnBlob(_ stmt: OpaquePointer, _ index: Int32) -> Data {
        let count = Int(sqlite3_column_bytes(stmt, index))
        guard count > 0, let ptr = sqlite3_column_blob(stmt, index) else { return Data() }
        return Data(bytes: ptr, count: count)
    }
}
