import AppKit
import SwiftUI

@MainActor
struct TidewaySettingsSheet: View {
    @Environment(\.dismiss) private var dismiss

    @ObservedObject var workspace: NativeAppWorkspace
    @ObservedObject var tideway: TidewayConfigCoordinator

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("汐流設定 (⌘,)")
                        .font(.title3.weight(.semibold))
                    Text("管理狀態列顯示、終端機代理指令複製，以及依 Wi-Fi／子網自動切換環境的感知規則。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("完成") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    menuBarAndTerminalCard
                    TidewayNetworkAwarenessSection(workspace: workspace, tideway: tideway)
                }
                .padding(20)
            }
        }
        .frame(width: 720, height: 600)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var menuBarAndTerminalCard: some View {
        let proxyCommand = tideway.currentTerminalProxyCommand()
        return VStack(alignment: .leading, spacing: 12) {
            Label("選單列與終端機工具", systemImage: "menubar.rectangle")
                .font(.headline)

            Divider()

            Toggle(isOn: $tideway.showSpeedInMenuBar) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("在狀態列顯示即時網速")
                        .font(.subheadline.weight(.medium))
                    Text("執行中於頂部選單列旁同步顯示即時上傳與下載速率")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)

            Divider()

            Toggle(isOn: Binding(
                get: { tideway.projection.networkDNS.findProcess },
                set: { newValue in
                    guard newValue != tideway.projection.networkDNS.findProcess else { return }
                    Task {
                        await tideway.setFindProcess(newValue, applyToRunningCore: tideway.isEngineRunning)
                    }
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("連線來源程序辨識")
                        .font(.subheadline.weight(.medium))
                    Text("辨識每條連線所屬應用程式以供「即時連線」與「流量統計」顯示。未設定程序分流規則時自動使用低開銷快速觀測路徑；存在程序分流規則時自動切換為嚴格防冒用驗證模式。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)
            .disabled(tideway.isSyncing)
            .accessibilityIdentifier("tideway-settings-find-process-toggle")

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("終端機代理環境變數指令")
                            .font(.subheadline.weight(.medium))
                        Text("依目前設定檔內的 mixed / http / socks 入站埠自動產生")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        _ = tideway.copyTerminalProxyCommandToPasteboard()
                    } label: {
                        Label("複製指令", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(proxyCommand == nil)
                    .accessibilityIdentifier("tideway-settings-copy-proxy-command")
                }

                if let proxyCommand {
                    Text(proxyCommand)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .windowBackgroundColor)))
                } else {
                    Text("目前設定檔僅包含 TUN 入站或未設定本機 HTTP/SOCKS 監聽埠。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.primary.opacity(0.06), lineWidth: 1)
                )
        )
    }
}

@MainActor
struct TidewayNetworkAwarenessSection: View {
    @ObservedObject var workspace: NativeAppWorkspace
    @ObservedObject var tideway: TidewayConfigCoordinator

    @SwiftUI.State private var showRuleEditor: Bool = false
    @SwiftUI.State private var editingRule: TidewayNetworkAwarenessRule? = nil
    @SwiftUI.State private var dryRunMessage: String? = nil

    var body: some View {
        let awareness = tideway.networkAwareness
        let snapshot = awareness.currentSnapshot
        let orderedRules = awareness.state.rules.sorted { $0.priority < $1.priority }

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("網路環境感知規則", systemImage: "wifi.router")
                    .font(.headline)
                Spacer()
                Toggle("啟用自動感知", isOn: Binding(
                    get: { awareness.state.enabled },
                    set: { awareness.setEnabled($0) }
                ))
                .toggleStyle(.switch)
            }

            Text("當切換 Wi-Fi 名稱 (SSID) 或所在子網 CIDR 時，自動切換設定檔或暫停／恢復增強模式 (TUN)。")
                .font(.caption)
                .foregroundStyle(.secondary)

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("目前偵測環境")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("重新偵測") {
                        awareness.refreshEnvironmentNow(triggerEvaluation: awareness.state.enabled)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    Button("以目前環境試算") {
                        if let matched = awareness.evaluateCurrentEnvironmentDryRun() {
                            dryRunMessage = "將命中規則「\(matched.name)」→ \(matched.action.displayTitle)"
                        } else {
                            dryRunMessage = "目前環境未命中任何已啟用規則。"
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                HStack(spacing: 12) {
                    Label(snapshot.ssid ?? "未取得 SSID（有線網路或尚未授權定位）", systemImage: "wifi")
                        .font(.caption)
                    Spacer()
                    Text(snapshot.localAddresses.isEmpty ? "無實體區網 IP" : snapshot.localAddresses.joined(separator: ", "))
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                if let dryRunMessage {
                    Text(dryRunMessage)
                        .font(.caption2)
                        .foregroundStyle(.blue)
                }
                if let lastSummary = awareness.lastActionSummary, let ruleName = awareness.lastTriggeredRuleName {
                    Text("最近觸發：\(ruleName) → \(lastSummary)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if tideway.watchdog.isTUNPausedByNetworkAwareness {
                    Label("增強模式 (TUN) 目前依網路感知規則暫停中（始終開啟代理設定仍保留）", systemImage: "pause.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .windowBackgroundColor)))

            if orderedRules.isEmpty {
                HStack {
                    Text("尚未設定網路感知規則。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        editingRule = nil
                        showRuleEditor = true
                    } label: {
                        Label("新增規則", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            } else {
                VStack(spacing: 6) {
                    ForEach(Array(orderedRules.enumerated()), id: \.element.id) { index, rule in
                        HStack(spacing: 10) {
                            Toggle("", isOn: Binding(
                                get: { rule.enabled },
                                set: { awareness.toggleRule(id: rule.id, enabled: $0) }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(rule.name)
                                    .font(.callout.weight(.medium))
                                Text("\(rule.matchType.displayName): \(rule.matchValue)  →  \(rule.action.displayTitle)")
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()

                            Button {
                                awareness.moveRule(id: rule.id, offset: -1)
                            } label: {
                                Image(systemName: "chevron.up")
                            }
                            .buttonStyle(.borderless)
                            .disabled(index == 0)

                            Button {
                                awareness.moveRule(id: rule.id, offset: 1)
                            } label: {
                                Image(systemName: "chevron.down")
                            }
                            .buttonStyle(.borderless)
                            .disabled(index == orderedRules.count - 1)

                            Button {
                                editingRule = rule
                                showRuleEditor = true
                            } label: {
                                Image(systemName: "pencil")
                            }
                            .buttonStyle(.borderless)

                            Button(role: .destructive) {
                                awareness.deleteRule(id: rule.id)
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(.red.opacity(0.85))
                            }
                            .buttonStyle(.borderless)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .windowBackgroundColor)))
                    }
                }

                HStack {
                    Spacer()
                    Button {
                        editingRule = nil
                        showRuleEditor = true
                    } label: {
                        Label("新增規則", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.primary.opacity(0.06), lineWidth: 1)
                )
        )
        .sheet(isPresented: $showRuleEditor) {
            TidewayNetworkAwarenessRuleEditorSheet(
                existingRule: editingRule,
                documents: workspace.documents,
                currentSSID: snapshot.ssid
            ) { savedRule in
                awareness.upsertRule(savedRule)
            }
        }
    }
}

@MainActor
private struct TidewayNetworkAwarenessRuleEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    enum ActionKind: String, CaseIterable, Identifiable {
        case switchProfile
        case pauseTUN
        case resumeTUN

        var id: String { rawValue }
    }

    let existingRule: TidewayNetworkAwarenessRule?
    let documents: [NativeAppDocument]
    let currentSSID: String?
    let onSave: (TidewayNetworkAwarenessRule) -> String?

    @SwiftUI.State private var name: String = ""
    @SwiftUI.State private var matchType: TidewayNetworkAwarenessMatchType = .wifiSSID
    @SwiftUI.State private var matchValue: String = ""
    @SwiftUI.State private var actionKind: ActionKind = .pauseTUN
    @SwiftUI.State private var selectedProfileID: UUID? = nil
    @SwiftUI.State private var errorMessage: String? = nil

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(existingRule == nil ? "新增網路感知規則" : "編輯網路感知規則")
                    .font(.headline)
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)
            Divider()

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
            }

            Form {
                TextField("規則名稱（例如：公司 Wi-Fi 暫停 TUN）", text: $name)
                Picker("比對方式", selection: $matchType) {
                    ForEach(TidewayNetworkAwarenessMatchType.allCases) { type in
                        Text(type.displayName).tag(type)
                    }
                }
                HStack {
                    TextField(matchPlaceholder, text: $matchValue)
                        .font(.system(.body, design: .monospaced))
                    if matchType == .wifiSSID, let currentSSID, !currentSSID.isEmpty {
                        Button("填入目前 SSID") {
                            matchValue = currentSSID
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                Picker("觸發動作", selection: $actionKind) {
                    Text("暫停增強模式 (TUN)").tag(ActionKind.pauseTUN)
                    Text("恢復增強模式 (TUN)").tag(ActionKind.resumeTUN)
                    Text("切換設定檔").tag(ActionKind.switchProfile)
                }

                if actionKind == .switchProfile {
                    if documents.isEmpty {
                        Text("目前沒有可切換的已保存設定檔。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Picker("目標設定檔", selection: Binding(
                            get: { selectedProfileID ?? documents.first?.id ?? UUID() },
                            set: { selectedProfileID = $0 }
                        )) {
                            ForEach(documents) { doc in
                                Text(doc.name).tag(doc.id)
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Spacer()
                Button("保存") {
                    let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let resolvedAction: TidewayNetworkAwarenessAction
                    switch actionKind {
                    case .pauseTUN:
                        resolvedAction = .pauseTUN
                    case .resumeTUN:
                        resolvedAction = .resumeTUN
                    case .switchProfile:
                        guard let doc = documents.first(where: { $0.id == (selectedProfileID ?? documents.first?.id) }) else {
                            errorMessage = "請先保存至少一份目標設定檔。"
                            return
                        }
                        resolvedAction = .switchProfile(profileID: doc.id, profileName: doc.name)
                    }

                    let rule = TidewayNetworkAwarenessRule(
                        id: existingRule?.id ?? UUID(),
                        enabled: existingRule?.enabled ?? true,
                        name: cleanName.isEmpty ? "\(matchType.displayName): \(matchValue)" : cleanName,
                        matchType: matchType,
                        matchValue: matchValue.trimmingCharacters(in: .whitespacesAndNewlines),
                        action: resolvedAction,
                        priority: existingRule?.priority ?? 0
                    )
                    if let err = onSave(rule) {
                        errorMessage = err
                    } else {
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 480, height: 360)
        .onAppear {
            if let existingRule {
                name = existingRule.name
                matchType = existingRule.matchType
                matchValue = existingRule.matchValue
                switch existingRule.action {
                case .pauseTUN:
                    actionKind = .pauseTUN
                case .resumeTUN:
                    actionKind = .resumeTUN
                case .switchProfile(let id, _):
                    actionKind = .switchProfile
                    selectedProfileID = id
                }
            } else {
                selectedProfileID = documents.first?.id
            }
        }
    }

    private var matchPlaceholder: String {
        switch matchType {
        case .wifiSSID: return "例如：Office-5G"
        case .ipv4CIDR: return "例如：10.20.0.0/16"
        case .ipv6CIDR: return "例如：fd00:1234::/48"
        }
    }
}
