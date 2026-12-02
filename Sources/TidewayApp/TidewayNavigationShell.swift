import AppKit
import SwiftUI
import TidewayNativeUI

private typealias ShellViewState<Value> = SwiftUI.State<Value>

@MainActor struct NativeProductRoot: View {
    @ObservedObject var workspace: NativeAppWorkspace
    var body: some View { TidewayNavigationShell(workspace: workspace, tideway: workspace.tideway) }
}

@MainActor
struct TidewayNavigationShell: View {
    @ObservedObject var workspace: NativeAppWorkspace
    @ObservedObject var tideway: TidewayConfigCoordinator

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 200)
            Divider()
            VStack(spacing: 0) {
                if let banner = activeBannerMessage {
                    bannerBar(banner)
                    Divider()
                }
                mainContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .sheet(isPresented: $tideway.showTUNInstallSheet) {
            TidewayTUNInstallSheet(workspace: workspace, tideway: tideway)
        }
        .sheet(item: $tideway.textEditorMode) { mode in
            TidewayConfigTextEditorSheet(workspace: workspace, tideway: tideway, mode: mode)
        }
        .sheet(isPresented: $tideway.showRuleTesterSheet) {
            TidewayRuleTesterSheet(workspace: workspace, tideway: tideway)
        }
        .sheet(isPresented: $tideway.showSettingsSheet) {
            TidewaySettingsSheet(workspace: workspace, tideway: tideway)
        }
    }

    private var activeBannerMessage: String? {
        if let msg = tideway.bannerMessage, !msg.isEmpty {
            return msg
        }
        if let failure = workspace.failure, !failure.isEmpty {
            return failure
        }
        return nil
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                TidewayBrandMarkView(size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text("汐流")
                        .font(.headline.weight(.bold))
                    Text(tideway.isEngineRunning ? "代理服務中" : "待機中")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.top, 16)
            .padding(.bottom, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(TidewayMainTab.allCases) { tab in
                        sidebarButton(for: tab)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
            }

            Spacer(minLength: 8)
            Divider()
                .padding(.horizontal, 12)

            sidebarFooter
                .padding(14)
        }
        .background(.ultraThinMaterial)
    }

    private func sidebarButton(for tab: TidewayMainTab) -> some View {
        let isSelected = tideway.selectedTab == tab
        return Button {
            tideway.selectedTab = tab
        } label: {
            HStack(spacing: 10) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 14, weight: isSelected ? .semibold : .regular))
                    .frame(width: 18, alignment: .center)
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                Text(tab.title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.86))
                Spacer(minLength: 0)
                if tab == .overview && tideway.hasPendingConfigChanges {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 7, height: 7)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("tideway-nav-\(tab.rawValue)")
    }

    private var sidebarFooter: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 8, height: 8)
                Text(statusLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                if tideway.isCheckingOrApplying {
                    ProgressView()
                        .controlSize(.mini)
                }
            }
            HStack(spacing: 5) {
                Image(systemName: "doc.text")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(tideway.currentProfileName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if tideway.hasPendingConfigChanges {
                Button {
                    Task {
                        await tideway.hotReloadConfiguration()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 6, height: 6)
                        Text("有待生效改動・熱重載")
                            .font(.caption2.weight(.semibold))
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.clockwise")
                            .font(.caption2)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.orange.opacity(0.14))
                    )
                    .foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
                .disabled(tideway.isCheckingOrApplying || tideway.workspace.busy)
                .accessibilityIdentifier("tideway-sidebar-hot-reload")
            }
        }
    }

    private var statusDotColor: Color {
        if tideway.isCheckingOrApplying {
            return .orange
        }
        return tideway.isEngineRunning ? .green : .secondary.opacity(0.55)
    }

    private var statusLabel: String {
        if tideway.isCheckingOrApplying {
            return "正在同步設定…"
        }
        return tideway.isEngineRunning ? "運行中" : "已停止"
    }

    private func bannerBar(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .padding(.top, 2)
            Text(message)
                .font(.callout)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button {
                tideway.dismissBanner()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .padding(5)
            }
            .buttonStyle(.plain)
            .help("關閉提示")
            .accessibilityIdentifier("tideway-banner-dismiss")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.10))
    }

    @ViewBuilder
    private var mainContent: some View {
        if workspace.busy && workspace.editor.snapshot == nil {
            VStack(spacing: 12) {
                ProgressView()
                Text("正在準備設定工作區…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            switch tideway.selectedTab {
            case .overview:
                TidewayOverviewPage(workspace: workspace, tideway: tideway)
            case .policy:
                TidewayPolicyPage(workspace: workspace, tideway: tideway)
            case .rules:
                TidewayRulesPage(workspace: workspace, tideway: tideway)
            case .connections:
                TidewayConnectionsPage(workspace: workspace, tideway: tideway)
            case .networkDNS:
                TidewayNetworkDNSPage(workspace: workspace, tideway: tideway)
            case .more:
                TidewayMorePage(workspace: workspace, tideway: tideway)
            }
        }
    }
}

@MainActor
private struct TidewayTUNInstallSheet: View {
    @ObservedObject var workspace: NativeAppWorkspace
    @ObservedObject var tideway: TidewayConfigCoordinator

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("增強模式 (TUN) 服務安裝")
                        .font(.title3.bold())
                    Text("安裝並批准本機權限服務後，即可接管全機與遊戲網路流量。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("關閉") {
                    tideway.showTUNInstallSheet = false
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    NativeTUNControls(
                        runtime: workspace.runtime,
                        installation: workspace.runtime.tunInstallation,
                        workspace: workspace
                    )
                }
                .padding(20)
            }

            Divider()

            HStack {
                Button("重新檢查服務狀態") {
                    workspace.runtime.tunInstallation.refresh()
                }
                Spacer()
                Button("完成") {
                    tideway.showTUNInstallSheet = false
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 620, height: 460)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
