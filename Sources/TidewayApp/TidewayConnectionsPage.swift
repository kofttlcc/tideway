import AppKit
import SwiftUI
import UniformTypeIdentifiers
import TidewayCore
import TidewayNativeTransport
import TidewayNativeUI

@MainActor
struct TidewayConnectionsPage: View {
    @ObservedObject var workspace: NativeAppWorkspace
    @ObservedObject var tideway: TidewayConfigCoordinator

    init(workspace: NativeAppWorkspace, tideway: TidewayConfigCoordinator) {
        self._workspace = ObservedObject(wrappedValue: workspace)
        self._tideway = ObservedObject(wrappedValue: tideway)
    }

    struct ConnectionGroupSection: Identifiable {
        let id: String
        let title: String
        let dimension: TidewayTrafficDimension
        let isSystemBoundary: Bool
        let connections: [NativeAPIConnection]
        let uploadBytes: UInt64
        let downloadBytes: UInt64
        var totalBytes: UInt64 { TidewayConnectionsPage.saturatingAdd(uploadBytes, downloadBytes) }
    }

    nonisolated static func saturatingAdd(_ a: UInt64, _ b: UInt64) -> UInt64 {
        let (sum, overflow) = a.addingReportingOverflow(b)
        return overflow ? UInt64.max : sum
    }

    static func sortConnections(
        _ connections: [NativeAPIConnection],
        isActive: Bool,
        order: TidewayTrafficSortOrder,
        tideway: TidewayConfigCoordinator
    ) -> [NativeAPIConnection] {
        connections.sorted { lhs, rhs in
            switch order {
            case .newest:
                let lt = isActive ? lhs.createdAt : max(lhs.closedAt, lhs.createdAt)
                let rt = isActive ? rhs.createdAt : max(rhs.closedAt, rhs.createdAt)
                if lt != rt { return lt > rt }
            case .totalBytesDesc, .connectionCountDesc:
                let lb = TidewayConnectionsPage.saturatingAdd(lhs.uplink, lhs.downlink)
                let rb = TidewayConnectionsPage.saturatingAdd(rhs.uplink, rhs.downlink)
                if lb != rb { return lb > rb }
            case .uploadBytesDesc:
                if lhs.uplink != rhs.uplink { return lhs.uplink > rhs.uplink }
            case .downloadBytesDesc:
                if lhs.downlink != rhs.downlink { return lhs.downlink > rhs.downlink }
            case .nameAsc:
                let ln = tideway.cachedProcessIdentity(for: lhs).displayName
                let rn = tideway.cachedProcessIdentity(for: rhs).displayName
                let cmp = ln.localizedCaseInsensitiveCompare(rn)
                if cmp != .orderedSame { return cmp == .orderedAscending }
            }
            return lhs.createdAt > rhs.createdAt
        }
    }

    static func groupConnections(
        _ connections: [NativeAPIConnection],
        dimension: TidewayTrafficDimension,
        isActive: Bool,
        tideway: TidewayConfigCoordinator
    ) -> [ConnectionGroupSection] {
        var buckets: [String: (title: String, isSystemBoundary: Bool, items: [NativeAPIConnection], up: UInt64, down: UInt64)] = [:]
        for conn in connections {
            let norm = TidewayTrafficNormalizer.normalize(tideway.cachedTrafficSample(from: conn))
            let key: String
            let title: String
            let sysBoundary: Bool
            switch dimension {
            case .process:
                key = norm.processKey
                title = norm.processDisplayName
                sysBoundary = norm.isSystemBoundary
            case .host:
                key = norm.hostKey
                title = norm.hostKey == "unknown" ? "未知目標" : norm.hostKey
                sysBoundary = false
            case .rule:
                key = norm.ruleKey
                title = norm.ruleKey
                sysBoundary = false
            case .policy:
                key = norm.policyKey
                title = norm.policyKey
                sysBoundary = false
            case .protocol:
                key = norm.protocolKey
                title = norm.protocolKey
                sysBoundary = false
            }
            var entry = buckets[key] ?? (title, sysBoundary, [], 0, 0)
            entry.items.append(conn)
            entry.up = TidewayConnectionsPage.saturatingAdd(entry.up, conn.uplink)
            entry.down = TidewayConnectionsPage.saturatingAdd(entry.down, conn.downlink)
            buckets[key] = entry
        }

        let sections = buckets.map { key, entry in
            ConnectionGroupSection(
                id: key,
                title: entry.title,
                dimension: dimension,
                isSystemBoundary: entry.isSystemBoundary,
                connections: sortConnections(entry.items, isActive: isActive, order: tideway.connectionsFilter.sortOrder, tideway: tideway),
                uploadBytes: entry.up,
                downloadBytes: entry.down
            )
        }
        return sections.sorted { lhs, rhs in
            switch tideway.connectionsFilter.sortOrder {
            case .totalBytesDesc, .newest:
                if lhs.totalBytes != rhs.totalBytes { return lhs.totalBytes > rhs.totalBytes }
            case .uploadBytesDesc:
                if lhs.uploadBytes != rhs.uploadBytes { return lhs.uploadBytes > rhs.uploadBytes }
            case .downloadBytesDesc:
                if lhs.downloadBytes != rhs.downloadBytes { return lhs.downloadBytes > rhs.downloadBytes }
            case .connectionCountDesc:
                if lhs.connections.count != rhs.connections.count { return lhs.connections.count > rhs.connections.count }
                if lhs.totalBytes != rhs.totalBytes { return lhs.totalBytes > rhs.totalBytes }
            case .nameAsc:
                let cmp = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
                if cmp != .orderedSame { return cmp == .orderedAscending }
            }
            return lhs.id < rhs.id
        }
    }

    var body: some View {
        TidewayConnectionsObserverView(
            observation: workspace.runtime.observation,
            tideway: tideway
        )
    }
}

@MainActor
private final class TidewayConnectionsListCache {
    private struct Key: Equatable {
        let revision: UInt64
        let isActive: Bool
        let filter: TidewayTrafficFilterCriteria
    }
    private var activeKey: Key?
    private var activeResult: [NativeAPIConnection] = []
    private var closedKey: Key?
    private var closedResult: [NativeAPIConnection] = []

    func resolved(
        observation: NativeAppObservation,
        tideway: TidewayConfigCoordinator,
        isActive: Bool
    ) -> [NativeAPIConnection] {
        let key = Key(revision: observation.connectionsRevision, isActive: isActive, filter: tideway.connectionsFilter)
        if isActive, activeKey == key { return activeResult }
        if !isActive, closedKey == key { return closedResult }

        let source: [NativeAPIConnection] = observation.connections.values.filter { conn in
            isActive ? (conn.closedAt == 0) : (conn.closedAt > 0)
        }
        let filter = tideway.connectionsFilter
        let filtered = source.filter { conn in
            let sample = tideway.cachedTrafficSample(from: conn)
            let normalized = TidewayTrafficNormalizer.normalize(sample)
            return filter.matchesNormalized(
                normalized,
                extraSearchFields: [
                    conn.id,
                    conn.destination,
                    conn.source,
                    conn.outbound,
                    conn.userName ?? "",
                    conn.processID.map(String.init) ?? ""
                ]
            )
        }
        let sorted = TidewayConnectionsPage.sortConnections(filtered, isActive: isActive, order: filter.sortOrder, tideway: tideway)
        if isActive {
            activeKey = key
            activeResult = sorted
        } else {
            closedKey = key
            closedResult = sorted
        }
        return sorted
    }
}

@MainActor
private struct TidewayConnectionsTelemetryBar: View {
    @ObservedObject var telemetry: TidewayTelemetryStore
    @ObservedObject var tideway: TidewayConfigCoordinator
    @Binding var showResetStatsAlert: Bool

    var body: some View {
        HStack(spacing: 14) {
            Button {
                tideway.openOverview()
            } label: {
                Label("總覽", systemImage: "chevron.left")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityIdentifier("tideway-connections-back-overview")

            HStack(spacing: 10) {
                Label {
                    HStack(spacing: 8) {
                        Text("↑ \(TidewayFormatters.speed(telemetry.currentUpSpeed))")
                            .foregroundColor(.teal)
                        Text("↓ \(TidewayFormatters.speed(telemetry.currentDownSpeed))")
                            .foregroundColor(.blue)
                    }
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                } icon: {
                    Image(systemName: "waveform.path.ecg")
                        .foregroundColor(.secondary)
                }

                Divider()
                    .frame(height: 14)

                Button {
                    tideway.connectionsSubTab = .stats
                } label: {
                    HStack(spacing: 6) {
                        Text("累積（\(tideway.selectedStatsWindow.shortDisplayName)）：")
                            .foregroundColor(.secondary)
                        Text("↑ \(TidewayFormatters.byteCount(telemetry.totalUpBytes))")
                            .foregroundColor(.primary)
                        Text("↓ \(TidewayFormatters.byteCount(telemetry.totalDownBytes))")
                            .foregroundColor(.primary)
                    }
                    .font(.system(.caption, design: .monospaced))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("tideway-connections-cumulative-badge")
            }

            Spacer()

            Button(role: .destructive) {
                showResetStatsAlert = true
            } label: {
                Label("重置統計", systemImage: "arrow.counterclockwise")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityIdentifier("tideway-connections-reset-stats")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
    }
}

@MainActor
private struct TidewayConnectionsObserverView: View {
    @ObservedObject var observation: NativeAppObservation
    @ObservedObject var tideway: TidewayConfigCoordinator

    @SwiftUI.State private var logLevelFilter: LogLevelFilter = .all
    @SwiftUI.State private var selectedConnectionID: String?
    @SwiftUI.State private var quickRuleContext: QuickProcessRuleContext?
    @SwiftUI.State private var showResetStatsAlert: Bool = false
    @SwiftUI.State private var quickRuleTargetPolicy: String = "Proxy"
    @SwiftUI.State private var quickRuleFeedback: (message: String, isWarning: Bool)? = nil
    @SwiftUI.State private var listCache = TidewayConnectionsListCache()

    private enum LogLevelFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case info = "INFO"
        case warn = "WARN"
        case error = "ERROR"

        var id: String { rawValue }
    }

    private typealias ConnectionGroupSection = TidewayConnectionsPage.ConnectionGroupSection

    var body: some View {
        VStack(spacing: 0) {
            telemetryHeaderBar
            Divider()
            toolbar
            if hasActiveFilterBar {
                Divider()
                activeFilterChipsBar
            }
            Divider()
            switch tideway.connectionsSubTab {
            case .active:
                connectionsSplitView(connections: filteredActiveConnections, isActive: true)
            case .closed:
                connectionsSplitView(connections: filteredClosedConnections, isActive: false)
            case .stats:
                statsDashboardView
            case .logs:
                logsView
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .task(id: tideway.isEngineRunning) {
            if tideway.isEngineRunning && (!observation.live || observation.connectionsStreamUnavailableCode != nil) {
                await tideway.ensureObservationConnectedIfNeeded()
            }
        }
        .sheet(item: $quickRuleContext) { context in
            TidewayQuickProcessRuleSheet(
                identity: context.identity,
                initialDraft: context.initialDraft,
                availableTargets: tideway.projection.availablePolicyTargets
            ) { draft in
                let outcome = await tideway.addQuickRuleAndHotReload(draft)
                switch outcome {
                case .applied(let hotReloaded):
                    quickRuleFeedback = (
                        hotReloaded ? "已建立 \(draft.kind.rawValue) 規則並熱重載核心" : "已建立 \(draft.kind.rawValue) 規則並保存",
                        false
                    )
                    return nil
                case .duplicate(let existingIndex):
                    return "規則列表 #\(existingIndex + 1) 已存在完全相同的規則。"
                case .failed(let message):
                    return message
                }
            }
        }
        .onAppear {
            quickRuleTargetPolicy = defaultQuickRuleTarget
        }
        .alert("重置累積流量統計？", isPresented: $showResetStatsAlert) {
            Button("取消", role: .cancel) {}
            Button("確認重置", role: .destructive) {
                tideway.resetTrafficStats()
            }
        } message: {
            Text("將清除所有已保存的累積流量與維度統計資料；進行中的連線僅從重置後重新計算新增流量。")
        }
    }

    private var telemetryHeaderBar: some View {
        TidewayConnectionsTelemetryBar(
            telemetry: tideway.telemetry,
            tideway: tideway,
            showResetStatsAlert: $showResetStatsAlert
        )
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Picker("連線檢視", selection: $tideway.connectionsSubTab) {
                ForEach(TidewayConnectionsSubTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(maxWidth: 360)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.secondary)
                TextField(
                    tideway.connectionsSubTab == .logs ? "搜尋日誌內容…" : "搜尋網域、IP、應用程式、規則或節點…",
                    text: $tideway.connectionsFilter.searchText
                )
                .textFieldStyle(.plain)
                if !tideway.connectionsFilter.searchText.isEmpty {
                    Button {
                        tideway.connectionsFilter.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
            .frame(maxWidth: 280)

            if tideway.connectionsSubTab == .active || tideway.connectionsSubTab == .closed {
                Picker("分組", selection: $tideway.connectionsFilter.groupBy) {
                    Text("無分組").tag(Optional<TidewayTrafficDimension>.none)
                    ForEach(TidewayTrafficDimension.allCases) { dim in
                        Text("依\(dim.displayName)").tag(Optional(dim))
                    }
                }
                .labelsHidden()
                .frame(width: 130)
                .accessibilityIdentifier("tideway-connections-groupby")

                Picker("排序", selection: $tideway.connectionsFilter.sortOrder) {
                    ForEach(TidewayTrafficSortOrder.allCases) { order in
                        Text(order.displayName).tag(order)
                    }
                }
                .labelsHidden()
                .frame(width: 130)
                .accessibilityIdentifier("tideway-connections-sort")
            } else if tideway.connectionsSubTab == .stats {
                Picker(
                    "統計區間",
                    selection: Binding(
                        get: { tideway.selectedStatsWindow },
                        set: { tideway.setStatsWindow($0) }
                    )
                ) {
                    ForEach(TidewayTrafficTimeWindow.allCases) { window in
                        Text(window.shortDisplayName).tag(window)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(maxWidth: 280)

                Picker("排序", selection: $tideway.connectionsFilter.sortOrder) {
                    ForEach(TidewayTrafficSortOrder.allCases) { order in
                        Text(order.displayName).tag(order)
                    }
                }
                .labelsHidden()
                .frame(width: 130)
            } else if tideway.connectionsSubTab == .logs {
                Picker("日誌等級", selection: $logLevelFilter) {
                    ForEach(LogLevelFilter.allCases) { level in
                        Text(level.rawValue).tag(level)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(maxWidth: 220)
            }

            Spacer()

            if tideway.isEngineRunning && (!observation.live || observation.connectionsStreamUnavailableCode != nil) {
                Button {
                    Task { await tideway.ensureObservationConnectedIfNeeded(force: true) }
                } label: {
                    HStack(spacing: 5) {
                        if observation.connecting {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                        }
                        Text(observation.connecting ? "同步中…" : "重新同步")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(observation.connecting || tideway.isCheckingOrApplying)
                .accessibilityIdentifier("tideway-connections-resync")
            }

            switch tideway.connectionsSubTab {
            case .active:
                Text("\(filteredActiveConnections.count) 條連線")
                    .font(.caption)
                    .foregroundColor(.secondary)

                Button(role: .destructive) {
                    Task { await observation.closeAll() }
                } label: {
                    Label("斷開全部", systemImage: "xmark.circle")
                }
                .buttonStyle(.bordered)
                .disabled(!observation.canMutate || observation.activeConnectionCount == 0)

            case .closed:
                Text("\(filteredClosedConnections.count) 筆紀錄")
                    .font(.caption)
                    .foregroundColor(.secondary)

            case .stats:
                let snap = currentStatsSnapshot
                Text("\(snap.connectionCount) 筆 · \(TidewayFormatters.byteCount(snap.totalBytes))")
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.secondary)

            case .logs:
                Button {
                    Task { await observation.clearLogs() }
                } label: {
                    Label("清除日誌", systemImage: "trash")
                }
                .buttonStyle(.bordered)
                .disabled(observation.logs.isEmpty)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var hasActiveFilterBar: Bool {
        tideway.connectionsSubTab != .logs && !tideway.connectionsFilter.isEmpty
    }

    private var activeFilterChipsBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Text("已套用篩選：")
                    .font(.caption)
                    .foregroundColor(.secondary)

                if let proc = tideway.connectionsFilter.processKey, !proc.isEmpty {
                    filterChip(
                        label: "應用程式：\(tideway.connectionsFilter.processDisplayLabel ?? proc)",
                        tint: .indigo
                    ) {
                        tideway.connectionsFilter.processKey = nil
                        tideway.connectionsFilter.processDisplayLabel = nil
                    }
                }
                if let host = tideway.connectionsFilter.host, !host.isEmpty {
                    filterChip(label: "網域／IP：\(host)", tint: .blue) {
                        tideway.connectionsFilter.host = nil
                    }
                }
                if let rule = tideway.connectionsFilter.rule, !rule.isEmpty {
                    filterChip(label: "規則：\(rule)", tint: .purple) {
                        tideway.connectionsFilter.rule = nil
                    }
                }
                if let policy = tideway.connectionsFilter.policy, !policy.isEmpty {
                    filterChip(label: "策略：\(policy)", tint: .teal) {
                        tideway.connectionsFilter.policy = nil
                    }
                }
                if let proto = tideway.connectionsFilter.protocolName, !proto.isEmpty {
                    filterChip(label: "協定：\(proto)", tint: .orange) {
                        tideway.connectionsFilter.protocolName = nil
                    }
                }
                let q = tideway.connectionsFilter.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !q.isEmpty {
                    filterChip(label: "搜尋：\(q)", tint: .secondary) {
                        tideway.connectionsFilter.searchText = ""
                    }
                }

                Button("清除全部") {
                    tideway.connectionsFilter = tideway.connectionsFilter.clearingAll()
                }
                .font(.caption)
                .buttonStyle(.link)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .background(Color.accentColor.opacity(0.05))
    }

    private func filterChip(label: String, tint: Color, onRemove: @escaping () -> Void) -> some View {
        Button(action: onRemove) {
            HStack(spacing: 4) {
                Text(label)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                Image(systemName: "xmark.circle.fill")
                    .font(.caption2)
            }
            .foregroundColor(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(tint.opacity(0.14)))
        }
        .buttonStyle(.plain)
    }

    private var filteredActiveConnections: [NativeAPIConnection] {
        listCache.resolved(observation: observation, tideway: tideway, isActive: true)
    }

    private var filteredClosedConnections: [NativeAPIConnection] {
        listCache.resolved(observation: observation, tideway: tideway, isActive: false)
    }

    private func groupedConnections(
        _ connections: [NativeAPIConnection],
        dimension: TidewayTrafficDimension,
        isActive: Bool
    ) -> [ConnectionGroupSection] {
        TidewayConnectionsPage.groupConnections(connections, dimension: dimension, isActive: isActive, tideway: tideway)
    }

    private var selectedConnection: NativeAPIConnection? {
        guard let id = selectedConnectionID else { return nil }
        return observation.connections[id]
    }

    private func connectionsSplitView(connections: [NativeAPIConnection], isActive: Bool) -> some View {
        HStack(spacing: 0) {
            Group {
                if connections.isEmpty {
                    VStack(spacing: 10) {
                        Spacer()
                        Image(systemName: isActive ? "dot.radiowaves.left.and.right" : "clock.arrow.circlepath")
                            .font(.system(size: 36))
                            .foregroundColor(.secondary)
                        Text(emptyConnectionsTitle(isActive: isActive))
                            .font(.headline)
                        Text(emptyConnectionsSubtitle(isActive: isActive))
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 420)
                        if tideway.isEngineRunning
                            && (!observation.live || observation.connectionsStreamUnavailableCode != nil)
                            && isActive {
                            if observation.connecting {
                                ProgressView()
                                    .controlSize(.small)
                            } else if !(observation.binding != nil && observation.choices.isEmpty) {
                                Button("立即重新同步") {
                                    Task { await tideway.ensureObservationConnectedIfNeeded(force: true) }
                                }
                                .buttonStyle(.bordered)
                                .disabled(tideway.isCheckingOrApplying)
                                .accessibilityIdentifier("tideway-connections-empty-resync")
                            }
                        }
                        if !tideway.connectionsFilter.isEmpty {
                            Button("清除篩選條件") {
                                tideway.connectionsFilter = tideway.connectionsFilter.clearingAll()
                            }
                            .buttonStyle(.bordered)
                        }
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 0) {
                        connectionTableHeader
                        Divider()
                        ScrollView {
                            LazyVStack(spacing: 4) {
                                if let groupDim = tideway.connectionsFilter.groupBy {
                                    let sections = groupedConnections(connections, dimension: groupDim, isActive: isActive)
                                    ForEach(sections) { section in
                                        groupSectionHeader(section)
                                        ForEach(section.connections, id: \.id) { conn in
                                            connectionRow(conn, isActive: isActive)
                                        }
                                    }
                                } else {
                                    ForEach(connections, id: \.id) { conn in
                                        connectionRow(conn, isActive: isActive)
                                    }
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let detail = selectedConnection {
                Divider()
                connectionDetailDrawer(detail)
                    .frame(width: 290)
                    .frame(maxHeight: .infinity)
                    .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))
            }
        }
    }

    private func groupSectionHeader(_ section: ConnectionGroupSection) -> some View {
        HStack(spacing: 8) {
            Text(section.title)
                .font(.caption.weight(.semibold))
            if section.isSystemBoundary {
                Text("UID 0")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(.orange)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.orange.opacity(0.14)))
            }
            Text("\(section.connections.count) 條")
                .font(.caption2)
                .foregroundColor(.secondary)
            Spacer()
            Text("↑ \(TidewayFormatters.byteCount(section.uploadBytes))  ↓ \(TidewayFormatters.byteCount(section.downloadBytes))")
                .font(.system(.caption2, design: .monospaced))
                .foregroundColor(.secondary)
            Button("僅看此項") {
                applyDimensionFilter(dimension: section.dimension, key: section.id, displayLabel: section.title)
            }
            .font(.caption2)
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
        .padding(.top, 4)
    }

    // MARK: - Tideway-Style Multi-Dimensional Stats View

    private var currentStatsSnapshot: TidewayTrafficStatsSnapshot {
        if tideway.connectionsFilter.isEmpty && tideway.statsSnapshot.window == tideway.selectedStatsWindow {
            return tideway.statsSnapshot
        }
        return tideway.statsSnapshot(for: tideway.selectedStatsWindow, filter: tideway.connectionsFilter)
    }

    private var statsDashboardView: some View {
        let snap = currentStatsSnapshot
        let entries = snap.breakdown(for: tideway.selectedStatsDimension)
        let maxEntryTotal = max(UInt64(1), entries.map(\.totalBytes).max() ?? 1)

        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("統計維度", selection: $tideway.selectedStatsDimension) {
                    ForEach(TidewayTrafficDimension.allCases) { dim in
                        Text(dim.displayName).tag(dim)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(maxWidth: 460)
                .accessibilityIdentifier("tideway-stats-dimension-picker")

                Spacer()

                HStack(spacing: 14) {
                    Label("↑ \(TidewayFormatters.byteCount(snap.totalUploadBytes))", systemImage: "arrow.up.circle.fill")
                        .foregroundColor(.teal)
                    Label("↓ \(TidewayFormatters.byteCount(snap.totalDownloadBytes))", systemImage: "arrow.down.circle.fill")
                        .foregroundColor(.blue)
                    Text("合計 \(TidewayFormatters.byteCount(snap.totalBytes))")
                        .fontWeight(.semibold)
                }
                .font(.system(.caption, design: .monospaced))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))

            Divider()

            if entries.isEmpty {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "chart.bar.doc.horizontal")
                        .font(.system(size: 36))
                        .foregroundColor(.secondary)
                    Text("目前區間沒有\(tideway.selectedStatsDimension.displayName)統計資料")
                        .font(.headline)
                    Text(tideway.connectionsFilter.isEmpty
                        ? "當連線產生流量後，系統會自動依應用程式、網域／IP、規則、策略與協定保存累積統計。"
                        : "目前篩選條件下無流量紀錄，請調整或清除篩選。")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                    if !tideway.connectionsFilter.isEmpty {
                        Button("清除篩選條件") {
                            tideway.connectionsFilter = tideway.connectionsFilter.clearingAll()
                        }
                        .buttonStyle(.bordered)
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                statsTableHeader
                Divider()
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(entries) { entry in
                            statsBreakdownRow(entry, maxTotal: maxEntryTotal, windowTotal: max(1, snap.totalBytes))
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
            }
        }
    }

    private var statsTableHeader: some View {
        HStack(spacing: 10) {
            Text(tideway.selectedStatsDimension.displayName)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("佔比")
                .frame(width: 140, alignment: .leading)
            Text("連線數")
                .frame(width: 64, alignment: .trailing)
            Text("上傳")
                .frame(width: 90, alignment: .trailing)
            Text("下載")
                .frame(width: 90, alignment: .trailing)
            Text("合計")
                .frame(width: 96, alignment: .trailing)
        }
        .font(.caption.weight(.semibold))
        .foregroundColor(.secondary)
        .padding(.horizontal, 22)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
    }

    private func statsBreakdownRow(
        _ entry: TidewayTrafficBreakdownEntry,
        maxTotal: UInt64,
        windowTotal: UInt64
    ) -> some View {
        let ratio = min(1.0, max(0.0, Double(entry.totalBytes) / Double(maxTotal)))
        let sharePct = Double(entry.totalBytes) * 100.0 / Double(windowTotal)

        return HStack(spacing: 10) {
            HStack(spacing: 8) {
                statsRowIcon(entry)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(entry.displayName)
                            .font(.callout.weight(.medium))
                            .foregroundColor(entry.isSystemBoundary ? .secondary : .primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if entry.isSystemBoundary {
                            Text("系統 UID 0")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundColor(.orange)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.orange.opacity(0.14)))
                        }
                    }
                    if let subtitle = entry.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                let clampedRatio = min(1.0, max(0.02, ratio))
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(Color.accentColor.opacity(0.8))
                        .scaleEffect(x: clampedRatio, y: 1.0, anchor: .leading)
                }
                .frame(height: 5)
                .clipShape(Capsule())
                Text(String(format: "%.1f%%", sharePct))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.secondary)
            }
            .frame(width: 140, alignment: .leading)

            Text("\(entry.connectionCount)")
                .font(.system(.caption, design: .monospaced))
                .foregroundColor(.secondary)
                .frame(width: 64, alignment: .trailing)

            Text(TidewayFormatters.byteCount(entry.uploadBytes))
                .font(.system(.caption, design: .monospaced))
                .foregroundColor(.teal)
                .frame(width: 90, alignment: .trailing)

            Text(TidewayFormatters.byteCount(entry.downloadBytes))
                .font(.system(.caption, design: .monospaced))
                .foregroundColor(.blue)
                .frame(width: 90, alignment: .trailing)

            Text(TidewayFormatters.byteCount(entry.totalBytes))
                .font(.system(.caption, design: .monospaced).weight(.semibold))
                .frame(width: 96, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.primary.opacity(0.05), lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            drillDownFromStatsRow(entry)
        }
        .contextMenu {
            Button("查看對應即時連線") {
                applyFilterForBreakdown(entry)
                tideway.connectionsSubTab = .active
            }
            Button("查看對應近期已關閉連線") {
                applyFilterForBreakdown(entry)
                tideway.connectionsSubTab = .closed
            }
            Button("以此條件交叉篩選統計") {
                applyFilterForBreakdown(entry)
            }
        }
    }

    @ViewBuilder
    private func statsRowIcon(_ entry: TidewayTrafficBreakdownEntry) -> some View {
        if entry.dimension == .process {
            let resolved = TidewayProcessIconResolver.shared.resolve(
                processPath: entry.processPath,
                userID: entry.isSystemBoundary ? 0 : nil,
                userName: nil,
                packages: []
            )
            Image(nsImage: resolved.icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 22, height: 22)
                .cornerRadius(4)
        } else {
            let symbol: String = {
                switch entry.dimension {
                case .process: return "app.badge"
                case .host: return "globe"
                case .rule: return "line.3.horizontal.decrease.circle"
                case .policy: return "arrow.triangle.branch"
                case .protocol: return "network"
                }
            }()
            Image(systemName: symbol)
                .font(.system(size: 15))
                .foregroundColor(.accentColor)
                .frame(width: 22, height: 22)
        }
    }

    private func applyDimensionFilter(dimension: TidewayTrafficDimension, key: String, displayLabel: String) {
        switch dimension {
        case .process:
            tideway.connectionsFilter.processKey = key
            tideway.connectionsFilter.processDisplayLabel = displayLabel
        case .host:
            tideway.connectionsFilter.host = key
        case .rule:
            tideway.connectionsFilter.rule = key
        case .policy:
            tideway.connectionsFilter.policy = key
        case .protocol:
            tideway.connectionsFilter.protocolName = key
        }
    }

    private func applyFilterForBreakdown(_ entry: TidewayTrafficBreakdownEntry) {
        applyDimensionFilter(dimension: entry.dimension, key: entry.key, displayLabel: entry.displayName)
    }

    private func drillDownFromStatsRow(_ entry: TidewayTrafficBreakdownEntry) {
        applyFilterForBreakdown(entry)
        let hasActive = !filteredActiveConnections.isEmpty
        let hasClosed = !filteredClosedConnections.isEmpty
        if hasActive {
            tideway.connectionsSubTab = .active
        } else if hasClosed {
            tideway.connectionsSubTab = .closed
        }
    }

    private var connectionTableHeader: some View {
        HStack(spacing: 10) {
            Text("應用程式")
                .frame(width: 150, alignment: .leading)
            Text("目標網域 / 位址")
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("協定")
                .frame(width: 72, alignment: .center)
            Text("規則 / 出站")
                .frame(width: 180, alignment: .leading)
            Text("流量")
                .frame(width: 120, alignment: .trailing)
            Spacer()
                .frame(width: 28)
        }
        .font(.caption.weight(.semibold))
        .foregroundColor(.secondary)
        .padding(.horizontal, 22)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
    }

    private func connectionRow(_ conn: NativeAPIConnection, isActive: Bool) -> some View {
        let resolved = TidewayProcessIconResolver.shared.resolve(
            processPath: conn.processPath,
            userID: conn.userID,
            userName: conn.userName,
            packages: conn.packages
        )
        let isSelected = selectedConnectionID == conn.id
        let primaryTarget = conn.domain.isEmpty ? conn.destination : conn.domain
        let normalized = TidewayTrafficNormalizer.normalize(tideway.cachedTrafficSample(from: conn))

        return HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(nsImage: resolved.icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 22, height: 22)
                    .cornerRadius(4)

                VStack(alignment: .leading, spacing: 1) {
                    Text(resolved.displayName)
                        .font(.callout.weight(.medium))
                        .foregroundColor(resolved.identity.isSystemBoundary ? .secondary : .primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if let exe = resolved.identity.executableName, exe != resolved.displayName {
                        Text(exe)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    } else if resolved.identity.isSystemBoundary, let uid = resolved.identity.userID {
                        Text("UID \(uid)")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(width: 150, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                Text(primaryTarget)
                    .font(.system(.callout, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if !conn.domain.isEmpty && !conn.destination.isEmpty {
                    Text(conn.destination)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 2) {
                Text(conn.network.isEmpty ? "-" : conn.network.uppercased())
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(conn.network.lowercased() == "udp" ? .orange : .blue)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule().fill((conn.network.lowercased() == "udp" ? Color.orange : Color.blue).opacity(0.14))
                    )
                if !conn.protocolName.isEmpty {
                    Text(conn.protocolName.uppercased())
                        .font(.system(size: 9, weight: .medium))
                        .foregroundColor(.secondary)
                }
            }
            .frame(width: 72, alignment: .center)

            VStack(alignment: .leading, spacing: 2) {
                Text(conn.rule.isEmpty ? "FINAL" : conn.rule)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text(outboundSummary(conn))
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(width: 180, alignment: .leading)

            VStack(alignment: .trailing, spacing: 2) {
                Text("↑ \(TidewayFormatters.byteCount(conn.uplink))")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundColor(.secondary)
                Text("↓ \(TidewayFormatters.byteCount(conn.downlink))")
                    .font(.system(.caption2, design: .monospaced))
                if isActive, let downRate = conn.downRate, downRate > 0 {
                    Text(TidewayFormatters.speed(downRate))
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(.accentColor)
                }
            }
            .frame(width: 120, alignment: .trailing)

            Group {
                if isActive && observation.canMutate {
                    Button {
                        Task { await observation.closeConnection(conn.id) }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary.opacity(0.8))
                    }
                    .buttonStyle(.plain)
                    .help("斷開此連線")
                } else {
                    Color.clear
                }
            }
            .frame(width: 28, alignment: .center)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.14) : Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(isSelected ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.05), lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            selectedConnectionID = (selectedConnectionID == conn.id) ? nil : conn.id
        }
        .contextMenu {
            Button("查看連線明細") {
                selectedConnectionID = conn.id
            }
            Divider()
            Button("僅顯示「\(resolved.displayName)」連線") {
                tideway.connectionsFilter.processKey = normalized.processKey
                tideway.connectionsFilter.processDisplayLabel = normalized.processDisplayName
            }
            Button("僅顯示網域「\(normalized.hostKey)」") {
                tideway.connectionsFilter.host = normalized.hostKey
            }
            Button("僅顯示規則「\(normalized.ruleKey)」") {
                tideway.connectionsFilter.rule = normalized.ruleKey
            }
            Button("僅顯示策略「\(normalized.policyKey)」") {
                tideway.connectionsFilter.policy = normalized.policyKey
            }
            Button("僅顯示協定「\(normalized.protocolKey)」") {
                tideway.connectionsFilter.protocolName = normalized.protocolKey
            }
            if let l7 = normalized.l7Protocol {
                Button("僅顯示協定「\(l7)」") {
                    tideway.connectionsFilter.protocolName = l7
                }
            }
            if !primaryTarget.isEmpty {
                Divider()
                Button("複製目標位址") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(primaryTarget, forType: .string)
                }
            }
            let quickCandidates = quickRuleCandidates(for: conn, identity: resolved.identity)
            if !quickCandidates.isEmpty {
                Divider()
                Menu("快速建立分流規則") {
                    ForEach(quickCandidates) { candidate in
                        Menu(candidate.menuTitle) {
                            ForEach(quickRuleTargetChoices, id: \.self) { target in
                                Button(target) {
                                    Task {
                                        await applyQuickRule(candidate: candidate, targetPolicy: target)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            if isActive && observation.canMutate {
                Divider()
                Button("斷開此連線", role: .destructive) {
                    Task { await observation.closeConnection(conn.id) }
                }
            }
        }
    }

    private func connectionDetailDrawer(_ conn: NativeAPIConnection) -> some View {
        let resolved = TidewayProcessIconResolver.shared.resolve(
            processPath: conn.processPath,
            userID: conn.userID,
            userName: conn.userName,
            packages: conn.packages
        )
        let identity = resolved.identity
        let isStillActive = observation.connections[conn.id]?.closedAt == 0
        let userDisplay: String = {
            var parts: [String] = []
            if let userName = identity.userName { parts.append(userName) }
            if let uid = identity.userID { parts.append("UID \(uid)") }
            return parts.isEmpty ? "-" : parts.joined(separator: " · ")
        }()

        return VStack(spacing: 0) {
            HStack {
                Text("連線明細")
                    .font(.headline)
                Spacer()
                Button {
                    selectedConnectionID = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help("關閉明細面板")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        Image(nsImage: resolved.icon)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 34, height: 34)
                            .cornerRadius(7)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(resolved.displayName)
                                .font(.subheadline.weight(.semibold))
                            Text(isStillActive ? "連線進行中" : "已關閉")
                                .font(.caption)
                                .foregroundColor(isStillActive ? .green : .secondary)
                        }
                    }

                    detailSection("目標網域", value: conn.domain.isEmpty ? "（直接 IP 連線）" : conn.domain, monospace: true)
                    detailSection("目的 IP：埠", value: conn.destination.isEmpty ? "-" : conn.destination, monospace: true)
                    detailSection("來源位址", value: conn.source.isEmpty ? "-" : conn.source, monospace: true)
                    detailSection(
                        "協定與類型",
                        value: [conn.network.uppercased(), conn.protocolName.uppercased()]
                            .filter { !$0.isEmpty }
                            .joined(separator: " · ")
                    )
                    detailSection(
                        "執行檔名稱 (PROCESS-NAME)",
                        value: identity.executableName ?? "-",
                        monospace: true
                    )
                    if let bundleID = identity.bundleID {
                        detailSection("Bundle ID", value: bundleID, monospace: true)
                    }
                    detailSection(
                        "程序路徑",
                        value: conn.processPath?.isEmpty == false ? conn.processPath! : "未取得",
                        monospace: true
                    )
                    detailSection("PID", value: conn.processID.map(String.init) ?? "-")
                    detailSection("程序使用者", value: userDisplay, monospace: true)
                    if identity.isSystemBoundary {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("系統 / 權限邊界說明", systemImage: "info.circle")
                                .font(.caption2.weight(.semibold))
                                .foregroundColor(.orange)
                            Text("受 macOS 同 UID (PROC_UID_ONLY) 權限邊界限制，UID 0 系統常駐程序（如 mDNSResponder、_nsurlsessiond）、區域網轉發或極短生命週期 socket 不會歸屬為桌面使用者應用程式。")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                        .padding(8)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.orange.opacity(0.08))
                        )
                    }
                    if identity.executableName != nil || identity.appBundlePath != nil {
                        HStack(spacing: 8) {
                            if let exe = identity.executableName {
                                Button("複製執行檔名") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(exe, forType: .string)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            Button("為此應用程式建立 PROCESS-NAME 規則") {
                                let initialMatch: String
                                if let bundlePath = identity.appBundlePath {
                                    initialMatch = bundlePath.hasSuffix("/") ? bundlePath : bundlePath + "/"
                                } else {
                                    initialMatch = identity.executableName ?? ""
                                }
                                let draft = TidewayConnectionQuickRuleBuilder.makeRuleDraft(
                                    kind: .processName,
                                    matchValue: initialMatch,
                                    targetPolicy: defaultQuickRuleTarget
                                )
                                quickRuleContext = QuickProcessRuleContext(identity: identity, initialDraft: draft)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    let quickCandidates = quickRuleCandidates(for: conn, identity: identity)
                    if !quickCandidates.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("快速分流規則（一鍵建立並熱重載）")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundColor(.secondary)
                                Spacer()
                                Picker("目標策略", selection: Binding(
                                    get: {
                                        quickRuleTargetChoices.contains(quickRuleTargetPolicy)
                                            ? quickRuleTargetPolicy
                                            : defaultQuickRuleTarget
                                    },
                                    set: { quickRuleTargetPolicy = $0 }
                                )) {
                                    ForEach(quickRuleTargetChoices, id: \.self) { target in
                                        Text(target).tag(target)
                                    }
                                }
                                .labelsHidden()
                                .pickerStyle(.menu)
                                .frame(width: 120)
                            }

                            ForEach(quickCandidates) { candidate in
                                Button {
                                    let chosenTarget = quickRuleTargetChoices.contains(quickRuleTargetPolicy)
                                        ? quickRuleTargetPolicy
                                        : defaultQuickRuleTarget
                                    Task {
                                        await applyQuickRule(candidate: candidate, targetPolicy: chosenTarget)
                                    }
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "plus.circle.fill")
                                            .font(.caption)
                                        Text(candidate.buttonLabel)
                                            .font(.system(.caption, design: .monospaced))
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Spacer()
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(tideway.isSyncing)
                                .accessibilityIdentifier("tideway-conn-quick-rule-\(candidate.kind.rawValue)")
                            }

                            if let quickRuleFeedback {
                                Text(quickRuleFeedback.message)
                                    .font(.caption2)
                                    .foregroundColor(quickRuleFeedback.isWarning ? .orange : .green)
                            }
                        }
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color(nsColor: .windowBackgroundColor))
                        )
                    }
                    detailSection(
                        "入站標籤",
                        value: conn.inboundType.isEmpty ? conn.inbound : "\(conn.inbound) (\(conn.inboundType))"
                    )
                    detailSection(
                        "完整出站鏈",
                        value: conn.chain.isEmpty ? (conn.outbound.isEmpty ? "-" : conn.outbound) : conn.chain.reversed().joined(separator: " → "),
                        monospace: true
                    )
                    detailSection("命中規則", value: conn.rule.isEmpty ? "FINAL（預設最終規則）" : conn.rule, monospace: true)

                    HStack(spacing: 16) {
                        detailSection("累計上傳", value: TidewayFormatters.byteCount(conn.uplink), monospace: true)
                        detailSection("累計下載", value: TidewayFormatters.byteCount(conn.downlink), monospace: true)
                    }

                    detailSection("建立時間", value: TidewayTimestampFormatter.string(fromMillis: conn.createdAt), monospace: true)
                    if conn.closedAt > 0 {
                        detailSection("結束時間", value: TidewayTimestampFormatter.string(fromMillis: conn.closedAt), monospace: true)
                    }

                    if isStillActive && observation.canMutate {
                        Button(role: .destructive) {
                            Task { await observation.closeConnection(conn.id) }
                        } label: {
                            Label("強制斷開連線", systemImage: "xmark.octagon")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .padding(.top, 4)
                    }
                }
                .padding(14)
            }
        }
    }

    private func detailSection(_ title: String, value: String, monospace: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundColor(.secondary)
            Text(value)
                .font(monospace ? .system(.caption, design: .monospaced) : .caption)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var filteredLogLines: [ParsedLogLine] {
        let query = tideway.connectionsFilter.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = Int(truncatingIfNeeded: observation.logBaseSequence)
        return observation.logs.enumerated().compactMap { offset, rawLine in
            let parsed = ParsedLogLine.parse(index: base &+ offset, rawLine: rawLine)
            switch logLevelFilter {
            case .all:
                break
            case .info:
                guard parsed.level == .info else { return nil }
            case .warn:
                guard parsed.level == .warn else { return nil }
            case .error:
                guard parsed.level == .error else { return nil }
            }
            if !query.isEmpty && !rawLine.localizedCaseInsensitiveContains(query) {
                return nil
            }
            return parsed
        }
    }

    private var logsView: some View {
        Group {
            if observation.logs.isEmpty {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 36))
                        .foregroundColor(.secondary)
                    Text("目前尚無運行日誌")
                        .font(.headline)
                    Text(tideway.isEngineRunning ? "等待核心輸出新的網路與分流事件…" : "啟動代理核心後，這裡會即時呈現分流與連線事件紀錄。")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredLogLines.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Text("沒有符合篩選條件的日誌項目")
                        .font(.headline)
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(filteredLogLines) { entry in
                            HStack(alignment: .top, spacing: 8) {
                                Text(entry.level.label)
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundColor(entry.level.color)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(
                                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                                            .fill(entry.level.color.opacity(0.14))
                                    )
                                    .frame(width: 52, alignment: .center)

                                Text(entry.message)
                                    .font(.system(.caption, design: .monospaced))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.55))
                            )
                        }
                    }
                    .padding(12)
                }
            }
        }
    }

    private var quickRuleTargetChoices: [String] {
        var targets = tideway.projection.availablePolicyTargets
        for fallback in ["DIRECT", "REJECT"] where !targets.contains(fallback) {
            targets.append(fallback)
        }
        return targets
    }

    private var defaultQuickRuleTarget: String {
        if quickRuleTargetChoices.contains("Proxy") {
            return "Proxy"
        }
        return quickRuleTargetChoices.first ?? "DIRECT"
    }

    private func quickRuleCandidates(
        for conn: NativeAPIConnection,
        identity: NativeProcessIdentity
    ) -> [TidewayQuickRuleCandidate] {
        let metadata = TidewayConnectionRuleMetadata(connection: conn, identity: identity)
        return TidewayConnectionQuickRuleBuilder.availableQuickActions(for: metadata)
    }

    private func applyQuickRule(
        candidate: TidewayQuickRuleCandidate,
        targetPolicy: String
    ) async {
        let draft = TidewayConnectionQuickRuleBuilder.makeRuleDraft(
            kind: candidate.kind,
            matchValue: candidate.matchValue,
            targetPolicy: targetPolicy
        )
        let outcome = await tideway.addQuickRuleAndHotReload(draft)
        switch outcome {
        case .applied(let hotReloaded):
            quickRuleFeedback = (
                hotReloaded
                    ? "已新增 \(candidate.kind.rawValue) → \(targetPolicy) 並熱重載"
                    : "已新增 \(candidate.kind.rawValue) → \(targetPolicy) 並保存",
                false
            )
        case .duplicate(let existingIndex):
            quickRuleFeedback = ("規則 #\(existingIndex + 1) 已存在相同條件，未重複建立", true)
        case .failed(let message):
            quickRuleFeedback = (message, true)
        }
    }

    private func outboundSummary(_ conn: NativeAPIConnection) -> String {
        let cleanChain = conn.chain.filter { !$0.isEmpty }
        if !cleanChain.isEmpty {
            return cleanChain.reversed().joined(separator: " → ")
        }
        return conn.outbound.isEmpty ? "-" : conn.outbound
    }

    private func emptyConnectionsTitle(isActive: Bool) -> String {
        let query = tideway.connectionsFilter.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            return "找不到符合「\(query)」的連線"
        }
        if tideway.connectionsFilter.hasDimensionFilter {
            return "找不到符合目前維度篩選的連線"
        }
        return isActive ? "目前沒有進行中的網路連線" : "尚無近期已關閉連線"
    }

    private func emptyConnectionsSubtitle(isActive: Bool) -> String {
        if !tideway.isEngineRunning {
            return "啟動代理核心後，將即時顯示透過汐流代理的 macOS 應用程式連線。"
        }
        if let streamCode = observation.connectionsStreamUnavailableCode, isActive {
            return "即時連線資料串流異常（\(streamCode)），請點擊下方「立即重新同步」。"
        }
        if !observation.live && isActive {
            if observation.binding != nil && observation.choices.isEmpty {
                return "目前執行中的設定未啟用原生 API 服務，無法讀取即時連線明細。"
            }
            if observation.choices.count > 1 {
                return "目前設定包含多個原生 API 服務，請至專家檢視選擇要連接的服務。"
            }
            if observation.choices.count == 1,
               !observation.listeners.isEmpty,
               observation.choices[0].mappingConfirmed != true {
                return "目前原生 API 連接埠對應需手動確認，請至專家檢視確認 listener 後連線。"
            }
            if let code = observation.errors["channel"],
               !NativeAppObservation.isRecoverableChannelDisconnect(code) {
                return "核心即時觀察通道無法自動連線（\(code)），請檢查 API 設定或點擊下方「立即重新同步」。"
            }
            if observation.connecting {
                return "正在連接核心即時觀察通道，請稍候…"
            }
            return "核心正在同步即時連線狀態，請稍候或點擊下方「立即重新同步」。"
        }
        return isActive ? "當有應用程式透過代理連線時，會顯示於此清單。" : "已斷開或結束的連線紀錄會保留於此供事後追蹤。"
    }
}

private struct ParsedLogLine: Identifiable {
    enum Level {
        case info
        case warn
        case error
        case other

        var label: String {
            switch self {
            case .info: return "INFO"
            case .warn: return "WARN"
            case .error: return "ERROR"
            case .other: return "LOG"
            }
        }

        var color: Color {
            switch self {
            case .info: return .blue
            case .warn: return .orange
            case .error: return .red
            case .other: return .secondary
            }
        }
    }

    let id: Int
    let level: Level
    let message: String

    static func parse(index: Int, rawLine: String) -> ParsedLogLine {
        let level: Level
        var message = rawLine

        if rawLine.hasPrefix("[0] ") || rawLine.hasPrefix("[1] ") || rawLine.hasPrefix("[2] ") {
            level = .error
            message = String(rawLine.dropFirst(4))
        } else if rawLine.hasPrefix("[3] ") {
            level = .warn
            message = String(rawLine.dropFirst(4))
        } else if rawLine.hasPrefix("[4] ") {
            level = .info
            message = String(rawLine.dropFirst(4))
        } else if rawLine.hasPrefix("[5] ") || rawLine.hasPrefix("[6] ") {
            level = .other
            message = String(rawLine.dropFirst(4))
        } else if rawLine.localizedCaseInsensitiveContains("error") || rawLine.localizedCaseInsensitiveContains("fatal") {
            level = .error
        } else if rawLine.localizedCaseInsensitiveContains("warn") {
            level = .warn
        } else if rawLine.localizedCaseInsensitiveContains("info") {
            level = .info
        } else {
            level = .other
        }

        return ParsedLogLine(id: index, level: level, message: message)
    }
}

@MainActor
private enum TidewayTimestampFormatter {
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    static func string(fromMillis millis: UInt64) -> String {
        guard millis > 0 else { return "-" }
        let date = Date(timeIntervalSince1970: Double(millis) / 1000.0)
        return formatter.string(from: date)
    }
}

private struct QuickProcessRuleContext: Identifiable {
    let id = UUID()
    let identity: NativeProcessIdentity
    let initialDraft: TidewayRuleDraft
}

@MainActor
private struct TidewayQuickProcessRuleSheet: View {
    @Environment(\.dismiss) private var dismiss

    let identity: NativeProcessIdentity
    let availableTargets: [String]
    let onSave: @MainActor (TidewayRuleDraft) async -> String?

    @SwiftUI.State private var draft: TidewayRuleDraft
    @SwiftUI.State private var isSaving: Bool = false
    @SwiftUI.State private var validationError: String? = nil

    init(
        identity: NativeProcessIdentity,
        initialDraft: TidewayRuleDraft,
        availableTargets: [String],
        onSave: @escaping @MainActor (TidewayRuleDraft) async -> String?
    ) {
        self.identity = identity
        self.availableTargets = availableTargets
        self.onSave = onSave
        self._draft = SwiftUI.State(initialValue: initialDraft)
    }

    private var targetChoices: [String] {
        var targets = availableTargets
        for fallback in ["DIRECT", "REJECT"] where !targets.contains(fallback) {
            targets.append(fallback)
        }
        if !draft.targetPolicy.isEmpty && !targets.contains(draft.targetPolicy) {
            targets.insert(draft.targetPolicy, at: 0)
        }
        return targets
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("建立 PROCESS-NAME 分流規則")
                    .font(.title3.weight(.semibold))
                Spacer()
            }
            .padding(16)

            Divider()

            if let validationError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(validationError)
                        .font(.callout)
                        .foregroundStyle(.primary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.12))
                .padding(.horizontal, 16)
                .padding(.top, 10)
            }

            Form {
                Section("匹配模式") {
                    TextField("應用程式名稱、萬用字元或 .app 路徑前綴", text: $draft.matchValue)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                        .onChange(of: draft.matchValue) { newValue in
                            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                            if let explicit = draft.explicitMatchItems,
                               explicit.joined(separator: ", ") != trimmed {
                                draft.explicitMatchItems = nil
                            }
                        }

                    HStack(spacing: 8) {
                        if let bundlePath = identity.appBundlePath {
                            let prefix = bundlePath.hasSuffix("/") ? bundlePath : bundlePath + "/"
                            Button("整個 .app 套件") {
                                draft.matchValue = prefix
                                draft.explicitMatchItems = [prefix]
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        if let exe = identity.executableName {
                            Button("僅執行檔名 (\(exe))") {
                                draft.matchValue = exe
                                draft.explicitMatchItems = [exe]
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }

                    Text("建議使用 `.app/` 前綴以同時涵蓋主程式與 Helper 背景行程。")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Section("目標策略") {
                    Picker("命中後交由", selection: $draft.targetPolicy) {
                        ForEach(targetChoices, id: \.self) { target in
                            Text(target).tag(target)
                        }
                    }
                    .onChange(of: draft.targetPolicy) { newPolicy in
                        draft.actionKind = newPolicy.uppercased() == "REJECT" ? "reject" : "route"
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isSaving ? "套用中…" : "建立規則") {
                    validationError = nil
                    isSaving = true
                    var sanitized = draft
                    sanitized.matchValue = sanitized.matchValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    Task {
                        let errorMessage = await onSave(sanitized)
                        isSaving = false
                        if let errorMessage {
                            validationError = errorMessage
                        } else {
                            dismiss()
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(draft.matchValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSaving)
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 460, height: 340)
    }
}

@MainActor
final class TidewayProcessIconResolver {
    static let shared = TidewayProcessIconResolver()
    static let defaultMaxCacheEntries = 4096

    struct ResolvedProcess {
        let identity: NativeProcessIdentity
        let icon: NSImage
        var displayName: String { identity.displayName }
    }

    private var cache: [String: ResolvedProcess] = [:]
    private let maxCacheEntries: Int

    var cachedEntryCount: Int { cache.count }

    init(maxCacheEntries: Int = TidewayProcessIconResolver.defaultMaxCacheEntries) {
        self.maxCacheEntries = max(1, maxCacheEntries)
    }

    func resolve(
        processPath: String?,
        userID: UInt64? = nil,
        userName: String? = nil,
        packages: [String]
    ) -> ResolvedProcess {
        let identity = NativeProcessIdentityResolver.resolve(
            processPath: processPath,
            userID: userID,
            userName: userName,
            packages: packages
        )
        let trimmed = (processPath ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cacheKey = [
            identity.kind.rawValue,
            trimmed,
            identity.userID.map(String.init) ?? "nil",
            identity.userName ?? "",
            packages.joined(separator: ",")
        ].joined(separator: "|")

        if let cached = cache[cacheKey] {
            return cached
        }

        let fileManager = FileManager.default
        let icon: NSImage
        if let appBundlePath = identity.appBundlePath {
            if fileManager.fileExists(atPath: appBundlePath) {
                icon = NSWorkspace.shared.icon(forFile: appBundlePath)
            } else {
                icon = NSWorkspace.shared.icon(for: .applicationBundle)
            }
        } else if !trimmed.isEmpty {
            if fileManager.fileExists(atPath: trimmed) {
                icon = NSWorkspace.shared.icon(forFile: trimmed)
            } else {
                icon = NSWorkspace.shared.icon(for: .unixExecutable)
            }
        } else if identity.kind == .systemBoundary {
            icon = NSImage(systemSymbolName: "lock.shield", accessibilityDescription: nil)
                ?? NSWorkspace.shared.icon(for: .unixExecutable)
        } else {
            icon = NSImage(systemSymbolName: "network", accessibilityDescription: nil)
                ?? NSWorkspace.shared.icon(for: .unixExecutable)
        }

        let resolved = ResolvedProcess(identity: identity, icon: icon)
        if cache.count >= maxCacheEntries {
            cache.removeAll(keepingCapacity: true)
        }
        cache[cacheKey] = resolved
        return resolved
    }
}
