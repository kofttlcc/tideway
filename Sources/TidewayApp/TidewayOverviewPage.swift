import SwiftUI
import TidewayCore
import TidewayNativeTransport

private typealias OverviewViewState<Value> = SwiftUI.State<Value>

@MainActor
struct TidewayOverviewPage: View {
    @ObservedObject var workspace: NativeAppWorkspace
    @ObservedObject var tideway: TidewayConfigCoordinator
    @OverviewViewState private var showResetStatsAlert: Bool = false

    private let outboundModes: [(title: String, value: String)] = [
        ("直接連線", "Direct"),
        ("規則判定", "Rule"),
        ("全域代理", "Global")
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                topHeaderBar
                if tideway.hasPendingConfigChanges {
                    pendingChangesBanner
                }
                controlCardsRow
                guardianWatchdogCard
                TidewayOverviewTrafficChartCard(telemetry: tideway.telemetry)
                if let warning = tideway.statsRecoveryWarning, !warning.isEmpty {
                    statsWarningBanner(warning)
                }
                TidewayOverviewStatsSection(
                    workspace: workspace,
                    tideway: tideway,
                    telemetry: tideway.telemetry,
                    showResetStatsAlert: $showResetStatsAlert
                )
            }
            .padding(24)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .alert("重置累積流量統計？", isPresented: $showResetStatsAlert) {
            Button("取消", role: .cancel) {}
            Button("確認重置", role: .destructive) {
                tideway.resetTrafficStats()
            }
        } message: {
            Text("將清除所有已保存的累積流量、每日／每月紀錄與各維度統計資料；進行中的連線僅從重置後重新計算新增流量。")
        }
    }

    private var topHeaderBar: some View {
        HStack(spacing: 14) {
            profilePickerMenu
            Spacer(minLength: 12)
            outboundModePicker
        }
    }

    private var profilePickerMenu: some View {
        Menu {
            if !workspace.documents.isEmpty {
                Section {
                    ForEach(workspace.documents) { doc in
                        Button {
                            tideway.switchProfile(doc)
                        } label: {
                            HStack {
                                Text(doc.name)
                                if doc.id == workspace.activeDocument?.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } header: {
                    Text("設定檔")
                }
                Divider()
            }
            Button("新建空白設定") {
                tideway.createNewBlankProfile()
            }
            Button("匯入 sing-box / Tideway 設定檔…") {
                Task {
                    await tideway.importProfileFromPanel()
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "doc.text.fill")
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text("目前設定檔")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(tideway.currentProfileName)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(nsColor: .controlBackgroundColor))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(workspace.busy || tideway.isSyncing)
        .accessibilityIdentifier("tideway-overview-profile-menu")
    }

    private var outboundModePicker: some View {
        HStack(spacing: 3) {
            ForEach(outboundModes, id: \.value) { mode in
                let isSelected = tideway.outboundMode.caseInsensitiveCompare(mode.value) == .orderedSame
                Button {
                    Task {
                        await tideway.setOutboundMode(mode.value)
                    }
                } label: {
                    Text(mode.title)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 7)
                                .fill(isSelected ? Color.accentColor : Color.clear)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .disabled(tideway.isSyncing)
                .accessibilityIdentifier("tideway-mode-\(mode.value.lowercased())")
            }
        }
        .padding(3)
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private var controlCardsRow: some View {
        HStack(alignment: .top, spacing: 14) {
            engineControlCard
            systemProxyCard
            enhancedTUNCard
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var guardianWatchdogCard: some View {
        TidewayGuardianWatchdogCard(
            watchdog: tideway.watchdog,
            isBusy: tideway.isCheckingOrApplying || workspace.busy
        )
    }

    private var engineControlCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                ZStack {
                    Circle()
                        .fill(engineBadgeColor.opacity(0.15))
                        .frame(width: 34, height: 34)
                    Image(systemName: tideway.isEngineRunning ? "power.circle.fill" : "power.circle")
                        .font(.system(size: 18))
                        .foregroundStyle(engineBadgeColor)
                }
                Spacer()
                if tideway.hasPendingConfigChanges {
                    Text("待套用改動")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.orange.opacity(0.16)))
                        .foregroundStyle(.orange)
                }
                if tideway.isCheckingOrApplying {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(engineHeadline)
                    .font(.headline)
                Text(engineSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 4)

            if tideway.isEngineRunning {
                HStack(spacing: 8) {
                    Button {
                        Task {
                            await tideway.hotReloadConfiguration()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption)
                            Text(tideway.hasPendingConfigChanges ? "套用改動" : "熱重載")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(tideway.hasPendingConfigChanges ? .orange : .accentColor)
                    .disabled(tideway.isCheckingOrApplying || workspace.busy)
                    .accessibilityIdentifier("tideway-engine-hot-reload")

                    Button {
                        Task {
                            await tideway.toggleEngine()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "stop.fill")
                                .font(.caption)
                            Text("停止代理")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)
                    .disabled(tideway.isCheckingOrApplying || workspace.busy)
                    .accessibilityIdentifier("tideway-engine-toggle")
                }
            } else if workspace.runtime.requiresCoreRecovery || workspace.runtime.unknownOperation != nil {
                HStack(spacing: 8) {
                    Button {
                        Task {
                            await tideway.recoverRuntimeState()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.caption)
                            Text("恢復並回讀狀態")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .disabled(tideway.isCheckingOrApplying || workspace.busy)
                    .accessibilityIdentifier("tideway-engine-recover")

                    Button {
                        Task {
                            await tideway.toggleEngine()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "play.fill")
                                .font(.caption)
                            Text("啟動代理")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.bordered)
                    .disabled(tideway.isCheckingOrApplying || workspace.busy)
                    .accessibilityIdentifier("tideway-engine-toggle")
                }
            } else {
                Button {
                    Task {
                        await tideway.toggleEngine()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill")
                            .font(.caption)
                        Text("啟動代理")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(.accentColor)
                .disabled(tideway.isCheckingOrApplying || workspace.busy)
                .accessibilityIdentifier("tideway-engine-toggle")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 156, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(tideway.isEngineRunning ? Color.green.opacity(0.35) : Color.primary.opacity(0.08), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var engineBadgeColor: Color {
        if tideway.isCheckingOrApplying { return .orange }
        return tideway.isEngineRunning ? .green : .secondary
    }

    private var engineHeadline: String {
        if tideway.isCheckingOrApplying {
            return "正在檢查與同步…"
        }
        return tideway.isEngineRunning ? "代理運行中" : "核心已停止"
    }

    private var engineSubtitle: String {
        if tideway.isCheckingOrApplying {
            return "正在套用最新配置至核心"
        }
        if tideway.isEngineRunning {
            if tideway.hasPendingConfigChanges {
                return "核心以「\(outboundModeDisplayName)」運行中；有待熱重載的配置改動"
            }
            return "以「\(outboundModeDisplayName)」模式處理網路流量"
        }
        return NativeAppRuntime.available ? "點擊下方按鈕即可啟動代理" : "目前為離線設定模式，可編輯並儲存配置"
    }

    private var pendingChangesBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.clockwise.circle.fill")
                .font(.title3)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("有尚未套用到核心的配置改動")
                    .font(.subheadline.weight(.semibold))
                Text("各項編輯、模組與規則改動已儲存至設定檔；為避免操作中途斷網或重複跳出接管確認，請於編輯完成後點擊「熱重載」。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button {
                Task {
                    await tideway.hotReloadConfiguration()
                }
            } label: {
                Label("立即熱重載", systemImage: "arrow.clockwise")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .disabled(tideway.isCheckingOrApplying || workspace.busy)
            .accessibilityIdentifier("tideway-overview-hot-reload-banner")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.orange.opacity(0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.28), lineWidth: 1)
                )
        )
    }

    private var outboundModeDisplayName: String {
        outboundModes.first { $0.value.caseInsensitiveCompare(tideway.outboundMode) == .orderedSame }?.title ?? tideway.outboundMode
    }

    private var systemProxyCard: some View {
        let enabled = tideway.projection.networkDNS.systemProxyEnabled
        let pureTUNLocked = tideway.watchdog.preferences.enforcesPureTUN
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                ZStack {
                    Circle()
                        .fill(enabled ? Color.blue.opacity(0.15) : Color.secondary.opacity(0.12))
                        .frame(width: 34, height: 34)
                    Image(systemName: "safari")
                        .font(.system(size: 17))
                        .foregroundStyle(enabled ? Color.blue : Color.secondary)
                }
                Spacer()
                Toggle(
                    "",
                    isOn: Binding(
                        get: { tideway.projection.networkDNS.systemProxyEnabled },
                        set: { newValue in
                            Task {
                                await tideway.setSystemProxy(newValue)
                            }
                        }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .disabled(tideway.isCheckingOrApplying || workspace.busy || (pureTUNLocked && !enabled))
                .accessibilityIdentifier("tideway-system-proxy-toggle")
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("系統代理")
                    .font(.headline)
                Text("自動設定 macOS 網頁與系統 HTTP／SOCKS 代理埠。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 4)

            if pureTUNLocked && !enabled {
                Text("已由純 TUN 守護模式關閉")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("tideway-system-proxy-pure-tun-note")
            } else {
                Text(enabled ? "已開啟（連接埠 \(tideway.projection.networkDNS.mixedPort)）" : "未開啟")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(enabled ? Color.blue : Color.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 156, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(enabled ? Color.blue.opacity(0.30) : Color.primary.opacity(0.08), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var enhancedTUNCard: some View {
        let enabled = tideway.projection.networkDNS.enhancedTUNEnabled
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                ZStack {
                    Circle()
                        .fill(enabled ? Color.teal.opacity(0.16) : Color.secondary.opacity(0.12))
                        .frame(width: 34, height: 34)
                    Image(systemName: "bolt.shield")
                        .font(.system(size: 17))
                        .foregroundStyle(enabled ? Color.teal : Color.secondary)
                }
                Spacer()
                Toggle(
                    "",
                    isOn: Binding(
                        get: { tideway.projection.networkDNS.enhancedTUNEnabled },
                        set: { newValue in
                            Task {
                                await tideway.setEnhancedTUN(newValue)
                            }
                        }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .disabled(tideway.isCheckingOrApplying || workspace.busy)
                .accessibilityIdentifier("tideway-enhanced-tun-toggle")
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("增強模式 (TUN)")
                    .font(.headline)
                Text("建立虛擬網卡，接管包含遊戲在內的全機 TCP 與 UDP 流量。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 4)

            HStack {
                Text(enabled ? "已啟用 · MTU \(tideway.projection.networkDNS.tunMTU)" : "未啟用")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(enabled ? Color.teal : Color.secondary)
                Spacer()
                if NativeAppRuntime.available && !workspace.runtime.tunInstallation.managementReady {
                    Button("安裝服務…") {
                        tideway.showTUNInstallSheet = true
                    }
                    .font(.caption)
                    .buttonStyle(.link)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 156, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(enabled ? Color.teal.opacity(0.35) : Color.primary.opacity(0.08), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func statsWarningBanner(_ warning: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(warning)
                .font(.caption)
                .foregroundStyle(.primary)
            Spacer()
            Button("知道了") {
                tideway.dismissStatsRecoveryWarning()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(12)
        .background(Color.orange.opacity(0.10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.orange.opacity(0.30), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

@MainActor
private struct TidewayOverviewTrafficChartCard: View {
    @ObservedObject var telemetry: TidewayTelemetryStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("即時流量速率")
                        .font(.headline)
                    Text("最近 60 秒上下行速度變化")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 18) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color.teal)
                            .frame(width: 8, height: 8)
                        Text("上行")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(TidewayFormatters.speed(telemetry.currentUpSpeed))
                            .font(.system(.callout, design: .monospaced).weight(.semibold))
                            .foregroundStyle(Color.teal)
                    }
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color.blue)
                            .frame(width: 8, height: 8)
                        Text("下行")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(TidewayFormatters.speed(telemetry.currentDownSpeed))
                            .font(.system(.callout, design: .monospaced).weight(.semibold))
                            .foregroundStyle(Color.blue)
                    }
                }
            }

            TidewayTrafficSparklineCanvas(samples: telemetry.trafficHistory)
                .frame(height: 170)
        }
        .padding(18)
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

@MainActor
private struct TidewayOverviewStatsSection: View {
    @ObservedObject var workspace: NativeAppWorkspace
    @ObservedObject var tideway: TidewayConfigCoordinator
    @ObservedObject var telemetry: TidewayTelemetryStore
    @Binding var showResetStatsAlert: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            statsControlsBar
            summaryMetricsGrid
            multiDimensionSummarySection
        }
    }

    private var statsControlsBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("累積流量統計")
                    .font(.headline)
                if tideway.selectedStatsWindow != .session {
                    Text("本次執行：↑ \(TidewayFormatters.byteCount(telemetry.sessionTotalUpBytes))  ↓ \(TidewayFormatters.byteCount(telemetry.sessionTotalDownBytes))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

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
            .frame(maxWidth: 320)
            .accessibilityIdentifier("tideway-overview-stats-window")

            Button {
                tideway.openConnections(subTab: .stats)
            } label: {
                Label("統計面板", systemImage: "chart.bar.xaxis")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("tideway-overview-open-stats")

            Button(role: .destructive) {
                showResetStatsAlert = true
            } label: {
                Label("重置統計", systemImage: "arrow.counterclockwise")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("tideway-overview-reset-stats")
        }
    }

    private var summaryMetricsGrid: some View {
        let net = tideway.projection.networkDNS
        let listenHost = net.allowLAN ? "0.0.0.0" : "127.0.0.1"
        let windowLabel = tideway.selectedStatsWindow.shortDisplayName
        return LazyVGrid(
            columns: [
                GridItem(.flexible(), spacing: 14),
                GridItem(.flexible(), spacing: 14),
                GridItem(.flexible(), spacing: 14),
                GridItem(.flexible(), spacing: 14)
            ],
            spacing: 14
        ) {
            Button {
                tideway.openConnections(subTab: .stats)
            } label: {
                metricCard(
                    title: "累計上傳（\(windowLabel)）",
                    value: TidewayFormatters.byteCount(telemetry.totalUpBytes),
                    symbol: "arrow.up.circle.fill",
                    tint: .teal
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("tideway-overview-total-upload")

            Button {
                tideway.openConnections(subTab: .stats)
            } label: {
                metricCard(
                    title: "累計下載（\(windowLabel)）",
                    value: TidewayFormatters.byteCount(telemetry.totalDownBytes),
                    symbol: "arrow.down.circle.fill",
                    tint: .blue
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("tideway-overview-total-download")

            Button {
                tideway.openConnections(
                    subTab: .active,
                    filter: tideway.connectionsFilter.clearingDimensions()
                )
            } label: {
                metricCard(
                    title: "活躍連線數",
                    value: "\(telemetry.activeConnectionCount)",
                    symbol: "link.circle.fill",
                    tint: .indigo
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("tideway-overview-active-connections")

            metricCard(
                title: "本機混合監聽埠",
                value: "\(listenHost):\(net.mixedPort)",
                symbol: "server.rack",
                tint: .orange
            )
        }
    }

    private var multiDimensionSummarySection: some View {
        let snapshot = telemetry.statsSnapshot
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("多維度流量統計摘要（\(snapshot.window.displayName)）")
                        .font(.headline)
                    Text("點擊任一應用程式、網域、規則、策略或協定項目，即可切換至即時連線並套用對應篩選。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("共 \(TidewayFormatters.byteCount(snapshot.totalBytes)) · \(snapshot.connectionCount) 筆連線")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 14, alignment: .top),
                    GridItem(.flexible(), spacing: 14, alignment: .top)
                ],
                spacing: 14
            ) {
                ForEach(TidewayTrafficDimension.allCases) { dimension in
                    dimensionSummaryCard(
                        dimension: dimension,
                        entries: Array(snapshot.breakdown(for: dimension).prefix(5)),
                        windowTotal: max(1, snapshot.totalBytes)
                    )
                }
            }
        }
    }

    private func dimensionSummaryCard(
        dimension: TidewayTrafficDimension,
        entries: [TidewayTrafficBreakdownEntry],
        windowTotal: UInt64
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(dimension.displayName, systemImage: dimensionSymbol(dimension))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("查看全部") {
                    tideway.openConnections(subTab: .stats, statsDimension: dimension)
                }
                .font(.caption)
                .buttonStyle(.link)
            }

            if entries.isEmpty {
                Text("尚無\(dimension.displayName)流量紀錄")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
            } else {
                VStack(spacing: 6) {
                    ForEach(entries) { entry in
                        Button {
                            drillDownFromOverview(entry)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(entry.displayName)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    if entry.isSystemBoundary {
                                        Text("UID 0")
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundStyle(.orange)
                                            .padding(.horizontal, 4)
                                            .padding(.vertical, 1)
                                            .background(Capsule().fill(Color.orange.opacity(0.14)))
                                    }
                                    Spacer(minLength: 8)
                                    Text(TidewayFormatters.byteCount(entry.totalBytes))
                                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                                        .foregroundStyle(.primary)
                                }

                                let ratio = min(1.0, max(0.02, Double(entry.totalBytes) / Double(windowTotal)))
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Color.primary.opacity(0.07))
                                    Capsule()
                                        .fill(dimensionColor(dimension).opacity(0.75))
                                        .scaleEffect(x: ratio, y: 1.0, anchor: .leading)
                                }
                                .frame(height: 4)
                                .clipShape(Capsule())
                            }
                            .padding(.vertical, 4)
                            .padding(.horizontal, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func drillDownFromOverview(_ entry: TidewayTrafficBreakdownEntry) {
        var filter = TidewayTrafficFilterCriteria(timeWindow: tideway.selectedStatsWindow)
        switch entry.dimension {
        case .process:
            filter.processKey = entry.key
            filter.processDisplayLabel = entry.displayName
        case .host:
            filter.host = entry.key
        case .rule:
            filter.rule = entry.key
        case .policy:
            filter.policy = entry.key
        case .protocol:
            filter.protocolName = entry.key
        }

        let obs = workspace.runtime.observation
        let hasActiveMatch = obs.connections.values.contains { conn in
            conn.closedAt == 0 && filter.matches(sample: tideway.cachedTrafficSample(from: conn))
        }
        let hasClosedMatch = obs.connections.values.contains { conn in
            conn.closedAt > 0 && filter.matches(sample: tideway.cachedTrafficSample(from: conn))
        }
        let targetSubTab: TidewayConnectionsSubTab
        if hasActiveMatch {
            targetSubTab = .active
        } else if hasClosedMatch {
            targetSubTab = .closed
        } else {
            targetSubTab = .stats
        }
        tideway.openConnections(subTab: targetSubTab, filter: filter, statsDimension: entry.dimension)
    }

    private func dimensionSymbol(_ dimension: TidewayTrafficDimension) -> String {
        switch dimension {
        case .process: return "app.badge"
        case .host: return "globe"
        case .rule: return "line.3.horizontal.decrease.circle"
        case .policy: return "arrow.triangle.branch"
        case .protocol: return "network"
        }
    }

    private func dimensionColor(_ dimension: TidewayTrafficDimension) -> Color {
        switch dimension {
        case .process: return .indigo
        case .host: return .blue
        case .rule: return .purple
        case .policy: return .teal
        case .protocol: return .orange
        }
    }

    private func metricCard(title: String, value: String, symbol: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.system(size: 18, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

private struct TidewayTrafficSparklineCanvas: View {
    let samples: [TidewayTrafficSample]

    private let maxPoints = 60

    var body: some View {
        let maxRaw = samples.reduce(UInt64(0)) { partial, sample in
            max(partial, max(sample.upBytesPerSec, sample.downBytesPerSec))
        }
        let scaleCeiling = max(Double(1024), Double(maxRaw) * 1.15)

        ZStack(alignment: .topLeading) {
            Canvas { context, size in
                let labelWidth: CGFloat = 76
                let chartLeft: CGFloat = 0
                let chartRight = max(chartLeft + 20, size.width - labelWidth)
                let chartTop: CGFloat = 10
                let chartBottom = max(chartTop + 20, size.height - 10)
                let chartWidth = chartRight - chartLeft
                let chartHeight = chartBottom - chartTop

                // Horizontal grid lines (0%, 50%, 100%)
                let gridFractions: [CGFloat] = [0.0, 0.5, 1.0]
                for fraction in gridFractions {
                    let y = chartBottom - fraction * chartHeight
                    var gridPath = Path()
                    gridPath.move(to: CGPoint(x: chartLeft, y: y))
                    gridPath.addLine(to: CGPoint(x: chartRight, y: y))
                    context.stroke(
                        gridPath,
                        with: .color(Color.primary.opacity(0.10)),
                        style: StrokeStyle(lineWidth: 1, dash: fraction == 0 ? [] : [4, 4])
                    )

                    let speedValue = UInt64(scaleCeiling * Double(fraction))
                    let label = Text(TidewayFormatters.speed(speedValue))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.secondary)
                    context.draw(
                        label,
                        at: CGPoint(x: chartRight + 8, y: y),
                        anchor: .leading
                    )
                }

                // Pad samples so the latest sample anchors to the right edge
                let recent = Array(samples.suffix(maxPoints))
                let missingCount = max(0, maxPoints - recent.count)
                let paddedUp: [Double] = Array(repeating: 0, count: missingCount) + recent.map { Double($0.upBytesPerSec) }
                let paddedDown: [Double] = Array(repeating: 0, count: missingCount) + recent.map { Double($0.downBytesPerSec) }

                func points(for values: [Double]) -> [CGPoint] {
                    guard values.count > 1 else {
                        return [
                            CGPoint(x: chartLeft, y: chartBottom),
                            CGPoint(x: chartRight, y: chartBottom)
                        ]
                    }
                    let stepX = chartWidth / CGFloat(values.count - 1)
                    return values.enumerated().map { index, value in
                        let normalized = min(1.0, max(0.0, value / scaleCeiling))
                        let x = chartLeft + CGFloat(index) * stepX
                        let y = chartBottom - CGFloat(normalized) * chartHeight
                        return CGPoint(x: x, y: y)
                    }
                }

                let downPoints = points(for: paddedDown)
                let upPoints = points(for: paddedUp)

                drawTrafficSeries(points: downPoints, bottomY: chartBottom, color: .blue, in: &context)
                drawTrafficSeries(points: upPoints, bottomY: chartBottom, color: .teal, in: &context)
            }
        }
    }
}

private func drawTrafficSeries(
    points: [CGPoint],
    bottomY: CGFloat,
    color: Color,
    in context: inout GraphicsContext
) {
    guard let first = points.first, let last = points.last else { return }
    let linePath = smoothTrafficLinePath(points: points)

    var fillPath = linePath
    fillPath.addLine(to: CGPoint(x: last.x, y: bottomY))
    fillPath.addLine(to: CGPoint(x: first.x, y: bottomY))
    fillPath.closeSubpath()

    let gradient = Gradient(colors: [
        color.opacity(0.28),
        color.opacity(0.02)
    ])
    let maxY = points.map(\.y).min() ?? bottomY
    context.fill(
        fillPath,
        with: .linearGradient(
            gradient,
            startPoint: CGPoint(x: 0, y: maxY),
            endPoint: CGPoint(x: 0, y: bottomY)
        )
    )
    context.stroke(
        linePath,
        with: .color(color),
        style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
    )
}

private func smoothTrafficLinePath(points: [CGPoint]) -> Path {
    var path = Path()
    guard let first = points.first else { return path }
    path.move(to: first)
    guard points.count > 1 else { return path }

    for index in 1..<points.count {
        let previous = points[index - 1]
        let current = points[index]
        let midX = (previous.x + current.x) / 2
        path.addCurve(
            to: current,
            control1: CGPoint(x: midX, y: previous.y),
            control2: CGPoint(x: midX, y: current.y)
        )
    }
    return path
}

@MainActor
private struct TidewayGuardianWatchdogCard: View {
    @ObservedObject var watchdog: TidewayTUNWatchdogCoordinator
    let isBusy: Bool
    @OverviewViewState private var showEvents: Bool = false

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    private var phaseColor: Color {
        switch watchdog.phase {
        case .healthy:
            return .green
        case .checking, .repairing, .restarting, .waitingForNetwork:
            return .orange
        case .degraded:
            return .red
        case .standby:
            return .secondary
        }
    }

    private var showRepairButton: Bool {
        watchdog.phase.isDegraded || (watchdog.latestHealth?.isFullyHealthy == false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerRow
            Divider()
            switchesSection
            if let agentError = watchdog.launchAgentError, !agentError.isEmpty {
                launchAgentErrorBanner(agentError)
            }
            Divider()
            healthLayersSection
            DisclosureGroup("近期守護與喚醒記錄（\(watchdog.recentEvents.count)）", isExpanded: $showEvents) {
                eventsListSection
                    .padding(.top, 8)
            }
            .font(.subheadline.weight(.medium))
            .accessibilityIdentifier("tideway-guardian-events-disclosure")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(phaseColor.opacity(watchdog.phase.isDegraded ? 0.45 : 0.16), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityIdentifier("tideway-guardian-watchdog-card")
    }

    private var headerRow: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(phaseColor.opacity(0.15))
                    .frame(width: 34, height: 34)
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 17))
                    .foregroundStyle(phaseColor)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("開機與守護（TUN 看門狗）")
                        .font(.headline)
                    Text(watchdog.phase.shortBadgeTitle)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(phaseColor.opacity(0.16)))
                        .foregroundStyle(phaseColor)
                        .accessibilityIdentifier("tideway-guardian-status-badge")
                }
                Text(watchdog.phase.displayTitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                if watchdog.phase.isDegraded,
                   let latestDetail = watchdog.recentEvents.last(where: { $0.severity == .warning || $0.severity == .critical })?.detail,
                   !latestDetail.isEmpty {
                    Text(latestDetail)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                        .textSelection(.enabled)
                }
            }

            Spacer(minLength: 8)

            Button {
                Task {
                    await watchdog.runManualHealthCheckAndRepair()
                }
            } label: {
                Label("立即健康檢查", systemImage: "stethoscope")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .disabled(isBusy)
            .accessibilityIdentifier("tideway-guardian-check-now")

            if showRepairButton {
                Button {
                    Task {
                        await watchdog.runManualHealthCheckAndRepair()
                    }
                } label: {
                    Label("立即修復 TUN", systemImage: "wrench.and.screwdriver.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .disabled(isBusy)
                .accessibilityIdentifier("tideway-guardian-repair-now")
            }
        }
    }

    private var switchesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            guardianToggleRow(
                title: "開機自啟動並自動開啟 TUN",
                subtitle: "登入 macOS 時靜默啟動汐流至狀態列，並自動切換與啟動純 TUN 模式。",
                isOn: Binding(
                    get: { watchdog.preferences.autoStartAtLoginAndEnableTUN },
                    set: { _ = watchdog.setAutoStartAtLogin($0) }
                ),
                disabled: false,
                accessibilityID: "tideway-guardian-autostart-toggle"
            )

            guardianToggleRow(
                title: "始終開啟代理",
                subtitle: "核心或 App 異常退出時自動接管並重建 TUN；開啟後自動鎖定純 TUN 與看門狗。",
                isOn: Binding(
                    get: { watchdog.preferences.alwaysOnProxy },
                    set: { _ = watchdog.setAlwaysOnProxy($0) }
                ),
                disabled: false,
                accessibilityID: "tideway-guardian-always-on-toggle"
            )

            guardianToggleRow(
                title: "代理狀態看門狗",
                subtitle: watchdog.preferences.alwaysOnProxy
                    ? "已由『始終開啟代理』鎖定開啟 · 每 \(watchdog.preferences.watchdogIntervalSeconds) 秒本機核驗 6 層 TUN 狀態並在喚醒／切網後自動修復。"
                    : "每 \(watchdog.preferences.watchdogIntervalSeconds) 秒純本機核驗 6 層 TUN 狀態（零外網請求），於休眠喚醒與切網後自動原地修復。",
                isOn: Binding(
                    get: { watchdog.preferences.effectiveWatchdogEnabled },
                    set: { _ = watchdog.setWatchdogEnabled($0) }
                ),
                disabled: watchdog.preferences.alwaysOnProxy,
                accessibilityID: "tideway-guardian-watchdog-toggle"
            )
        }
    }

    private func guardianToggleRow(
        title: String,
        subtitle: String,
        isOn: Binding<Bool>,
        disabled: Bool,
        accessibilityID: String
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .disabled(disabled)
                .accessibilityIdentifier(accessibilityID)
        }
    }

    private func launchAgentErrorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.caption)
                .padding(.top, 2)
            Text(message)
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.orange.opacity(0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.orange.opacity(0.30), lineWidth: 1)
                )
        )
        .accessibilityIdentifier("tideway-guardian-launchagent-warning")
    }

    private var healthLayersSection: some View {
        let report = watchdog.latestHealth
        let utunOK: Bool? = report.map { $0.utunFDOwned && $0.utunInterfaceUp && $0.utunAddressMatched }
        let items: [(String, Bool?)] = [
            ("Helper", report?.helperReachable),
            ("核心進程", report?.workerAlive),
            ("utun 網卡", utunOK),
            ("系統路由", report?.routesIntact),
            ("DNS 接管", report?.dnsIntact),
            ("PF 防火牆", report?.pfAnchorIntact),
        ]

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ForEach(items, id: \.0) { label, healthy in
                    healthPill(label: label, healthy: healthy)
                }
                Spacer(minLength: 4)
            }

            HStack(spacing: 14) {
                if let checked = watchdog.lastCheckedAt {
                    Text("上次檢查：\(Self.timeFormatter.string(from: checked))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Text("上次檢查：尚未執行")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Text("喚醒恢復：\(watchdog.wakeRecoveryCount) 次")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if let utunName = report?.utunName, !utunName.isEmpty {
                    Text("網卡：\(utunName)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if !watchdog.isPhysicalNetworkAvailable {
                    Text("實體網路離線")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    private func healthPill(label: String, healthy: Bool?) -> some View {
        let color: Color
        let icon: String
        switch healthy {
        case .some(true):
            color = .green
            icon = "checkmark.circle.fill"
        case .some(false):
            color = .red
            icon = "xmark.circle.fill"
        case .none:
            color = .secondary
            icon = "circle.dashed"
        }
        return HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.caption2)
                .foregroundStyle(color)
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule().fill(color.opacity(0.12)))
    }

    private var eventsListSection: some View {
        Group {
            if watchdog.recentEvents.isEmpty {
                Text("尚無守護或喚醒事件紀錄。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(watchdog.recentEvents.reversed().prefix(20))) { event in
                        HStack(alignment: .top, spacing: 8) {
                            Circle()
                                .fill(eventSeverityColor(event.severity))
                                .frame(width: 7, height: 7)
                                .padding(.top, 5)
                            Text(Self.timeFormatter.string(from: event.timestamp))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(event.summary)
                                    .font(.caption)
                                    .foregroundStyle(.primary)
                                if let detail = event.detail, !detail.isEmpty {
                                    Text(detail)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                            }
                            Spacer(minLength: 4)
                        }
                    }
                }
            }
        }
    }

    private func eventSeverityColor(_ severity: TidewayWatchdogEventSeverity) -> Color {
        switch severity {
        case .info: return .secondary
        case .recovered: return .green
        case .warning: return .orange
        case .critical: return .red
        }
    }
}
