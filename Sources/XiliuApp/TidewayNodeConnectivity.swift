import AppKit
import Foundation
import SwiftUI
import XiliuNativeTransport
import XiliuNativeUI

enum TidewayConnectivityTestPreset: String, CaseIterable, Identifiable, Sendable {
    case cloudflare204 = "http://cp.cloudflare.com/generate_204"
    case google204 = "http://www.gstatic.com/generate_204"
    case appleCaptive = "http://captive.apple.com/hotspot-detect.html"
    case bing = "http://bing.com/"
    case githubHTTPS = "https://github.com"

    var id: String { rawValue }
    var url: String { rawValue }

    var title: String {
        switch self {
        case .cloudflare204: return "Cloudflare 204"
        case .google204: return "Google 204"
        case .appleCaptive: return "Apple Captive"
        case .bing: return "Bing"
        case .githubHTTPS: return "GitHub (HTTPS)"
        }
    }
}

struct TidewayNodeTestSettings: Equatable, Codable, Sendable {
    static let defaultTestURL = TidewayConnectivityTestPreset.cloudflare204.url
    static let defaultTimeoutSeconds = 5
    static let timeoutRange = 1...30

    private enum DefaultsKeys {
        static let testURL = "xiliu.tideway.nodeConnectivity.testURL"
        static let timeoutSeconds = "xiliu.tideway.nodeConnectivity.timeoutSeconds"
        static let sortNodesByLatency = "xiliu.tideway.nodeConnectivity.sortNodesByLatency"
    }

    private enum CodingKeys: String, CodingKey {
        case testURL
        case timeoutSeconds
        case sortNodesByLatency
    }

    var testURL: String
    var timeoutSeconds: Int
    var sortNodesByLatency: Bool

    init(
        testURL: String = TidewayNodeTestSettings.defaultTestURL,
        timeoutSeconds: Int = TidewayNodeTestSettings.defaultTimeoutSeconds,
        sortNodesByLatency: Bool = false
    ) {
        self.testURL = Self.validateTestURL(testURL) ?? Self.defaultTestURL
        self.timeoutSeconds = Self.clampTimeoutSeconds(timeoutSeconds)
        self.sortNodesByLatency = sortNodesByLatency
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawURL = try container.decodeIfPresent(String.self, forKey: .testURL) ?? Self.defaultTestURL
        let rawTimeout = try container.decodeIfPresent(Int.self, forKey: .timeoutSeconds) ?? Self.defaultTimeoutSeconds
        let rawSort = try container.decodeIfPresent(Bool.self, forKey: .sortNodesByLatency) ?? false
        self.init(testURL: rawURL, timeoutSeconds: rawTimeout, sortNodesByLatency: rawSort)
    }

    var clampedTimeoutSeconds: Int {
        Self.clampTimeoutSeconds(timeoutSeconds)
    }

    var timeoutMs: Int {
        clampedTimeoutSeconds * 1000
    }

    var effectiveTestURL: String {
        Self.validateTestURL(testURL) ?? Self.defaultTestURL
    }

    static func clampTimeoutSeconds(_ value: Int) -> Int {
        min(timeoutRange.upperBound, max(timeoutRange.lowerBound, value))
    }

    static func validateTestURL(_ raw: String) -> String? {
        guard validationError(forTestURL: raw) == nil else { return nil }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isValidTestURL(_ raw: String) -> Bool {
        validateTestURL(raw) != nil
    }

    static func validationError(forTestURL raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "請輸入測速網址。"
        }
        guard trimmed.utf8.count <= 2048 else {
            return "測速網址長度不可超過 2048 位元組。"
        }
        if trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || CharacterSet.whitespacesAndNewlines.contains($0) }) {
            return "測速網址不可包含空白或控制字元。"
        }
        guard let components = URLComponents(string: trimmed),
              let url = URL(string: trimmed) else {
            return "測速網址格式無效。"
        }
        let scheme = (components.scheme ?? url.scheme ?? "").lowercased()
        guard scheme == "http" || scheme == "https" else {
            return "測速網址僅支援 http:// 或 https:// 協定。"
        }
        if components.user != nil || components.password != nil ||
            components.percentEncodedUser != nil || components.percentEncodedPassword != nil ||
            url.user != nil || url.password != nil || authorityContainsUserinfoDelimiter(trimmed) {
            return "測速網址不可包含帳號或密碼（userinfo）。"
        }
        let host = (components.host ?? url.host ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else {
            return "測速網址缺少有效的主機名稱（host）。"
        }
        return nil
    }

    private static func authorityContainsUserinfoDelimiter(_ trimmed: String) -> Bool {
        guard let schemeRange = trimmed.range(of: "://") else { return false }
        let afterScheme = trimmed[schemeRange.upperBound...]
        let authorityEnd = afterScheme.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? afterScheme.endIndex
        let authority = afterScheme[..<authorityEnd]
        return authority.contains("@")
    }

    static func load(from userDefaults: UserDefaults = .standard) -> TidewayNodeTestSettings {
        let storedURL = userDefaults.string(forKey: DefaultsKeys.testURL)
        let validURL = storedURL.flatMap(validateTestURL(_:)) ?? defaultTestURL

        let storedTimeout: Int
        if let number = userDefaults.object(forKey: DefaultsKeys.timeoutSeconds) as? NSNumber {
            storedTimeout = clampTimeoutSeconds(number.intValue)
        } else {
            storedTimeout = defaultTimeoutSeconds
        }

        let sortByLatency = userDefaults.bool(forKey: DefaultsKeys.sortNodesByLatency)
        return TidewayNodeTestSettings(
            testURL: validURL,
            timeoutSeconds: storedTimeout,
            sortNodesByLatency: sortByLatency
        )
    }

    func save(to userDefaults: UserDefaults = .standard) {
        userDefaults.set(effectiveTestURL, forKey: DefaultsKeys.testURL)
        userDefaults.set(clampedTimeoutSeconds, forKey: DefaultsKeys.timeoutSeconds)
        userDefaults.set(sortNodesByLatency, forKey: DefaultsKeys.sortNodesByLatency)
    }
}

enum TidewayLatencyTier: Equatable, Sendable {
    case untested
    case good
    case moderate
    case slow
    case failed
}

struct TidewayNodeConnectivityBadge: Equatable {
    let tier: TidewayLatencyTier
    let dotColor: Color
    let textColor: Color
    let text: String
    let tooltip: String
    let isTesting: Bool
}

enum TidewayConnectivityDisplay {
    static let builtInNonProxyTags: Set<String> = [
        "direct", "reject", "block", "dns", "reject-drop"
    ]

    static func isBuiltInPolicyTag(_ tag: String) -> Bool {
        builtInNonProxyTags.contains(tag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    static func tier(for result: NativeNodeConnectivityResult?) -> TidewayLatencyTier {
        guard let result else { return .untested }
        guard result.reachable else { return .failed }
        guard let latencyMs = result.latencyMs else { return .good }
        if latencyMs < 150 { return .good }
        if latencyMs < 400 { return .moderate }
        return .slow
    }

    static func tier(for observedItem: NativeAPIGroupItem?) -> TidewayLatencyTier {
        guard let observedItem, observedItem.time > 0 else { return .untested }
        if observedItem.delay == 0 { return .failed }
        if observedItem.delay < 150 { return .good }
        if observedItem.delay < 400 { return .moderate }
        return .slow
    }

    static func color(for tier: TidewayLatencyTier) -> Color {
        switch tier {
        case .untested: return .secondary.opacity(0.45)
        case .good: return .green
        case .moderate: return .orange
        case .slow, .failed: return .red
        }
    }

    static func textColor(for tier: TidewayLatencyTier) -> Color {
        switch tier {
        case .untested: return .secondary
        case .good: return .green
        case .moderate: return .orange
        case .slow, .failed: return .red
        }
    }

    static func failureTitle(for errorCode: String?) -> String {
        switch errorCode {
        case "timeout": return "連線逾時"
        case "dns": return "DNS 解析失敗"
        case "tls": return "TLS 握手／憑證失敗"
        case "refused": return "伺服器拒絕連線"
        case "eof": return "連線遭對端中斷"
        case "proxy": return "代理協定握手失敗"
        case "notFound": return "節點尚未套用至核心"
        case "rejected": return "拒絕策略"
        case "cancelled": return "已取消"
        case "http": return "HTTP 請求失敗"
        default: return "測試失敗"
        }
    }

    static func compactErrorBadge(for errorCode: String?) -> String {
        switch errorCode {
        case "timeout": return "逾時"
        case "dns": return "DNS 失敗"
        case "tls": return "TLS 失敗"
        case "refused": return "連線遭拒"
        case "eof": return "連線中斷"
        case "proxy": return "握手失敗"
        case "notFound": return "未套用"
        case "rejected": return "拒絕策略"
        case "cancelled": return "已取消"
        case "http": return "HTTP 錯誤"
        default: return "失敗"
        }
    }

    static func menuBarDelaySuffix(
        result: NativeNodeConnectivityResult?,
        liveItem: NativeAPIGroupItem?
    ) -> String {
        if let result {
            if result.reachable, let ms = result.latencyMs {
                return "  (\(ms) ms)"
            }
            if result.errorCode == "timeout" {
                return "  (逾時)"
            }
            return "  (失敗)"
        }
        if let liveItem, liveItem.time > 0 {
            return liveItem.delay == 0 ? "  (逾時)" : "  (\(liveItem.delay) ms)"
        }
        return ""
    }

    static func badge(
        result: NativeNodeConnectivityResult?,
        observedItem: NativeAPIGroupItem?,
        isTesting: Bool = false,
        untestedLabel: String = ""
    ) -> TidewayNodeConnectivityBadge {
        if isTesting {
            return TidewayNodeConnectivityBadge(
                tier: .untested,
                dotColor: .secondary,
                textColor: .secondary,
                text: "測試中…",
                tooltip: "正在執行節點雙輪連通性測試…",
                isTesting: true
            )
        }
        if let result {
            let resolvedTier = tier(for: result)
            let dot = color(for: resolvedTier)
            let txtColor = textColor(for: resolvedTier)
            let label: String
            if result.reachable {
                label = result.latencyMs.map { "\($0) ms" } ?? "可連通"
            } else {
                label = compactErrorBadge(for: result.errorCode)
            }
            return TidewayNodeConnectivityBadge(
                tier: resolvedTier,
                dotColor: dot,
                textColor: txtColor,
                text: label,
                tooltip: tooltip(for: result, observedItem: observedItem),
                isTesting: false
            )
        }
        if let observedItem, observedItem.time > 0 {
            let resolvedTier = tier(for: observedItem)
            let label = observedItem.delay == 0 ? "逾時" : "\(observedItem.delay) ms"
            return TidewayNodeConnectivityBadge(
                tier: resolvedTier,
                dotColor: color(for: resolvedTier),
                textColor: textColor(for: resolvedTier),
                text: label,
                tooltip: tooltip(for: nil, observedItem: observedItem),
                isTesting: false
            )
        }
        return TidewayNodeConnectivityBadge(
            tier: .untested,
            dotColor: color(for: .untested),
            textColor: textColor(for: .untested),
            text: untestedLabel,
            tooltip: "尚未測試；點擊查看詳情或使用測速按鈕檢測連通性。",
            isTesting: false
        )
    }

    static func tooltip(
        for result: NativeNodeConnectivityResult?,
        observedItem: NativeAPIGroupItem?
    ) -> String {
        if let result {
            var lines: [String] = []
            if result.reachable {
                let rttText = result.latencyMs.map { "\($0) ms" } ?? "成功"
                let roundNote = result.connectionReused ? "第 2 輪 Keep-Alive" : "單輪耗時（未復用）"
                lines.append("純延遲：\(rttText)（\(roundNote)）")
            } else {
                let title = failureTitle(for: result.errorCode)
                if let msg = result.errorMessage, !msg.isEmpty {
                    lines.append("\(title)：\(msg)")
                } else {
                    lines.append(title)
                }
            }
            var detailParts: [String] = []
            if let handshake = result.handshakeMs {
                detailParts.append("握手 \(handshake) ms")
            }
            if let tcp = result.tcpHandshakeMs {
                detailParts.append("TCP \(tcp) ms")
            }
            if let tls = result.tlsHandshakeMs {
                detailParts.append("TLS \(tls) ms")
            }
            if let status = result.httpStatus {
                detailParts.append("HTTP \(status)")
            }
            if !detailParts.isEmpty {
                lines.append(detailParts.joined(separator: " · "))
            }
            return lines.joined(separator: "\n")
        }
        if let observedItem, observedItem.time > 0 {
            let delayText = observedItem.delay == 0 ? "逾時" : "\(observedItem.delay) ms"
            return "核心策略組探測延遲：\(delayText)\n點擊可檢視或執行雙輪詳細診斷測試。"
        }
        return "尚未測試；點擊可查看詳情或觸發雙輪測速。"
    }

    static func compareResults(
        _ lhs: NativeNodeConnectivityResult?,
        _ rhs: NativeNodeConnectivityResult?,
        lhsTag: String,
        rhsTag: String,
        lhsIndex: Int = 0,
        rhsIndex: Int = 0
    ) -> Bool {
        let lhsKey = sortRankKey(for: lhs)
        let rhsKey = sortRankKey(for: rhs)
        if lhsKey.bucket != rhsKey.bucket {
            return lhsKey.bucket < rhsKey.bucket
        }
        if lhsKey.latency != rhsKey.latency {
            return lhsKey.latency < rhsKey.latency
        }
        if lhsIndex != rhsIndex {
            return lhsIndex < rhsIndex
        }
        let cmp = lhsTag.localizedCaseInsensitiveCompare(rhsTag)
        if cmp != .orderedSame {
            return cmp == .orderedAscending
        }
        return lhsTag < rhsTag
    }

    private static func sortRankKey(for result: NativeNodeConnectivityResult?) -> (bucket: Int, latency: Int) {
        guard let result else {
            return (2, Int.max)
        }
        if result.reachable, let latencyMs = result.latencyMs {
            return (0, latencyMs)
        }
        return (1, Int.max)
    }

    static func sortNodes(
        _ nodes: [TidewayProxyNodeSummary],
        results: [String: NativeNodeConnectivityResult]
    ) -> [TidewayProxyNodeSummary] {
        nodes.enumerated()
            .sorted { lhs, rhs in
                compareResults(
                    results[lhs.element.tag],
                    results[rhs.element.tag],
                    lhsTag: lhs.element.tag,
                    rhsTag: rhs.element.tag,
                    lhsIndex: lhs.offset,
                    rhsIndex: rhs.offset
                )
            }
            .map(\.element)
    }

    static func sortTags(
        _ tags: [String],
        results: [String: NativeNodeConnectivityResult]
    ) -> [String] {
        tags.enumerated()
            .sorted { lhs, rhs in
                compareResults(
                    results[lhs.element],
                    results[rhs.element],
                    lhsTag: lhs.element,
                    rhsTag: rhs.element,
                    lhsIndex: lhs.offset,
                    rhsIndex: rhs.offset
                )
            }
            .map(\.element)
    }

    static func formattedTimestamp(unixMs: Int64) -> String {
        guard unixMs > 0 else { return "-" }
        let date = Date(timeIntervalSince1970: Double(unixMs) / 1000.0)
        return date.formatted(date: .abbreviated, time: .standard)
    }
}

@MainActor
struct TidewayNodeConnectivityDetailPopover: View {
    let nodeTag: String
    let result: NativeNodeConnectivityResult?
    let observedItem: NativeAPIGroupItem?
    let isTesting: Bool
    let isEngineRunning: Bool
    let onRetest: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection
            Divider()
            if let result {
                resultMetricsSection(result)
            } else if let observedItem, observedItem.time > 0 {
                observedFallbackSection(observedItem)
            } else {
                untestedSection
            }
            Divider()
            footerSection
        }
        .padding(14)
        .frame(width: 360)
    }

    private var statusCapsuleInfo: (title: String, color: Color) {
        if isTesting {
            return ("測試中…", .accentColor)
        }
        if let result {
            if result.reachable {
                let tier = TidewayConnectivityDisplay.tier(for: result)
                return ("可連通", TidewayConnectivityDisplay.color(for: tier))
            }
            return (TidewayConnectivityDisplay.compactErrorBadge(for: result.errorCode), .red)
        }
        if let observedItem, observedItem.time > 0 {
            if observedItem.delay == 0 {
                return ("核心探測逾時", .red)
            }
            return ("核心探測 \(observedItem.delay) ms", TidewayConnectivityDisplay.color(for: TidewayConnectivityDisplay.tier(for: observedItem)))
        }
        return ("未測試", .secondary)
    }

    private var headerSection: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(nodeTag)
                    .font(.headline)
                    .lineLimit(2)
                    .textSelection(.enabled)
                Text("雙輪連通性診斷")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            let status = statusCapsuleInfo
            HStack(spacing: 5) {
                if isTesting {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Circle()
                        .fill(status.color)
                        .frame(width: 7, height: 7)
                }
                Text(status.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(status.color)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(status.color.opacity(0.12))
            .clipShape(Capsule())
        }
    }

    @ViewBuilder
    private func resultMetricsSection(_ result: NativeNodeConnectivityResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !result.reachable {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                        Text(TidewayConnectivityDisplay.failureTitle(for: result.errorCode))
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.red)
                        if let code = result.errorCode, !code.isEmpty {
                            Text(code)
                                .font(.system(.caption2, design: .monospaced))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Color.red.opacity(0.12))
                                .foregroundStyle(.red)
                                .clipShape(Capsule())
                        }
                    }
                    if let message = result.errorMessage, !message.isEmpty {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if result.errorCode == "notFound" {
                        Text("提示：此節點尚未生效於運行中的核心，請至「概覽」點擊「熱重載」後再重新測試。")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            let isHTTPS = result.tlsHandshakeMs != nil || result.testURL.lowercased().hasPrefix("https://")
            let rttLabel = result.connectionReused ? "第 2 輪 Keep-Alive" : "單輪完整耗時（未復用）"
            let rttValue = result.latencyMs.map { "\($0) ms（\(rttLabel)）" } ?? "-"

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                metricRow("純延遲 RTT", value: rttValue, emphasize: result.reachable)
                metricRow("第 1 輪總握手", value: result.handshakeMs.map { "\($0) ms" } ?? "-")
                metricRow("TCP 連線耗時", value: result.tcpHandshakeMs.map { "\($0) ms" } ?? "-")
                if isHTTPS {
                    metricRow("TLS 握手耗時", value: result.tlsHandshakeMs.map { "\($0) ms" } ?? "-")
                }
                metricRow("HTTP 回應碼", value: result.httpStatus.map { "HTTP \($0)" } ?? "-")
                metricRow("Keep-Alive 復用", value: result.connectionReused ? "已復用（排除握手開銷）" : "未復用")
                metricRow("測試網址", value: result.testURL, monospaced: true)
                metricRow("測試時間", value: TidewayConnectivityDisplay.formattedTimestamp(unixMs: result.testedAtUnixMs))
            }
        }
    }

    private func observedFallbackSection(_ item: NativeAPIGroupItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                metricRow("核心探測延遲", value: item.delay == 0 ? "逾時" : "\(item.delay) ms", emphasize: item.delay > 0)
                metricRow("資料來源", value: "核心策略組背景 URLTest 探測")
            }
            Text("目前僅有核心背景 URLTest 單一延遲紀錄；點擊下方「重新測試」即可量測第 2 輪 Keep-Alive 純 RTT、TCP/TLS 握手耗時與 HTTP 回應碼。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var untestedSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("尚未執行雙輪連通性測試")
                .font(.callout.weight(.medium))
            Text("透過節點依序發送兩輪 HTTP HEAD 請求：第 1 輪完成代理與 TCP/TLS 握手，第 2 輪復用 Keep-Alive 連線取得接近真實網路往返的純 RTT。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func metricRow(_ label: String, value: String, monospaced: Bool = false, emphasize: Bool = false) -> some View {
        GridRow {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 108, alignment: .leading)
            Text(value)
                .font(monospaced ? .system(.caption, design: .monospaced) : (emphasize ? .caption.weight(.semibold) : .caption))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var footerSection: some View {
        HStack(spacing: 8) {
            if let result, result.reachable {
                Button {
                    let summary = [
                        "節點：\(nodeTag)",
                        "純延遲 RTT：\(result.latencyMs.map { "\($0) ms" } ?? "-")",
                        "第 1 輪握手：\(result.handshakeMs.map { "\($0) ms" } ?? "-")",
                        "TCP：\(result.tcpHandshakeMs.map { "\($0) ms" } ?? "-")",
                        result.tlsHandshakeMs.map { "TLS：\($0) ms" },
                        result.httpStatus.map { "HTTP：\($0)" },
                        "測試網址：\(result.testURL)"
                    ].compactMap { $0 }.joined(separator: " | ")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(summary, forType: .string)
                } label: {
                    Label("複製指標", systemImage: "doc.on.doc")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            Spacer()
            Button {
                onRetest()
            } label: {
                if isTesting {
                    HStack(spacing: 5) {
                        ProgressView()
                            .controlSize(.mini)
                        Text("測試中…")
                    }
                } else {
                    Label("重新測試", systemImage: "bolt.fill")
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(!isEngineRunning || isTesting)
            .help(isEngineRunning ? "重新測試此節點連通性" : "啟動代理核心後即可測試")
        }
    }
}

@MainActor
struct TidewayConnectivitySettingsPopover: View {
    @ObservedObject var tideway: TidewayConfigCoordinator
    let onClose: () -> Void

    @SwiftUI.State private var draftURL: String = ""
    @SwiftUI.State private var draftTimeout: Int = TidewayNodeTestSettings.defaultTimeoutSeconds
    @SwiftUI.State private var urlError: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("節點連通性測試設定")
                        .font(.headline)
                    Text("套用於單節點測速、策略組測速與全部節點批量測速。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("測速網址 (僅支援 http:// 或 https://)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 6) {
                    TextField("http://cp.cloudflare.com/generate_204", text: $draftURL)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            applyDraftURL()
                        }
                        .onChange(of: draftURL) { newValue in
                            if urlError != nil {
                                urlError = TidewayNodeTestSettings.validationError(forTestURL: newValue)
                            }
                        }
                    Button("套用") {
                        applyDraftURL()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                if let urlError {
                    Text(urlError)
                        .font(.caption2)
                        .foregroundStyle(.red)
                }

                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 105), spacing: 6)],
                    alignment: .leading,
                    spacing: 6
                ) {
                    ForEach(TidewayConnectivityTestPreset.allCases) { preset in
                        let isSelected = draftURL.trimmingCharacters(in: .whitespacesAndNewlines) == preset.url
                        Button {
                            draftURL = preset.url
                            urlError = nil
                            tideway.connectivitySettings.testURL = preset.url
                        } label: {
                            Text(preset.title)
                                .font(.caption2.weight(isSelected ? .semibold : .regular))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .frame(maxWidth: .infinity)
                                .background(isSelected ? Color.accentColor.opacity(0.16) : Color(nsColor: .controlBackgroundColor))
                                .foregroundStyle(isSelected ? Color.accentColor : .primary)
                                .overlay(
                                    Capsule()
                                        .stroke(isSelected ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.10), lineWidth: 1)
                                )
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 2)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("單節點逾時時間")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Stepper(
                        "\(draftTimeout) 秒",
                        value: $draftTimeout,
                        in: TidewayNodeTestSettings.timeoutRange
                    )
                    .font(.system(.callout, design: .monospaced))
                    .onChange(of: draftTimeout) { newValue in
                        let clamped = TidewayNodeTestSettings.clampTimeoutSeconds(newValue)
                        if draftTimeout != clamped { draftTimeout = clamped }
                        tideway.connectivitySettings.timeoutSeconds = clamped
                    }
                }
                Text("合法範圍 \(TidewayNodeTestSettings.timeoutRange.lowerBound)...\(TidewayNodeTestSettings.timeoutRange.upperBound) 秒（預設 5 秒）。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 4) {
                Label("雙輪測速機制說明", systemImage: "bolt.circle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                Text("第 1 輪建立連線並記錄總握手耗時（含代理／TCP／TLS）；第 2 輪復用同一 Keep-Alive 連線發送 HTTP HEAD，取得排除首次握手開銷後的純延遲 RTT。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .background(Color.accentColor.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 8))

            HStack {
                Button("恢復預設") {
                    draftURL = TidewayNodeTestSettings.defaultTestURL
                    draftTimeout = TidewayNodeTestSettings.defaultTimeoutSeconds
                    urlError = nil
                    tideway.connectivitySettings.testURL = TidewayNodeTestSettings.defaultTestURL
                    tideway.connectivitySettings.timeoutSeconds = TidewayNodeTestSettings.defaultTimeoutSeconds
                }
                .controlSize(.small)
                Spacer()
                Button("完成") {
                    if applyDraftURL() {
                        onClose()
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(16)
        .frame(width: 390)
        .onAppear {
            draftURL = tideway.connectivitySettings.effectiveTestURL
            draftTimeout = tideway.connectivitySettings.clampedTimeoutSeconds
            urlError = nil
        }
    }

    @discardableResult
    private func applyDraftURL() -> Bool {
        if let err = TidewayNodeTestSettings.validationError(forTestURL: draftURL) {
            urlError = err
            return false
        }
        urlError = nil
        let valid = TidewayNodeTestSettings.validateTestURL(draftURL) ?? TidewayNodeTestSettings.defaultTestURL
        draftURL = valid
        tideway.connectivitySettings.testURL = valid
        return true
    }
}
