import SwiftUI
import TidewayCore
import TidewayNativeDocument
import TidewayNativeTransport
import TidewayNativeUI

@MainActor
struct TidewayMorePage: View {
    @ObservedObject var workspace: NativeAppWorkspace
    @ObservedObject var tideway: TidewayConfigCoordinator

    init(workspace: NativeAppWorkspace, tideway: TidewayConfigCoordinator) {
        self._workspace = ObservedObject(wrappedValue: workspace)
        self._tideway = ObservedObject(wrappedValue: tideway)
    }

    var body: some View {
        TidewayMoreContentView(
            workspace: workspace,
            tideway: tideway,
            modules: workspace.modules,
            scripts: workspace.scripts,
            scriptBroker: workspace.scriptBroker,
            observation: workspace.runtime.observation,
            specialized: workspace.runtime.observation.specialized
        )
    }
}

@MainActor
private final class PanelAdapterObserver: ObservableObject {
    @Published private(set) var revision: UInt64 = 0
    private var token: UUID?
    private weak var adapter: NativeScriptPanelAdapter?
    private var detailControllers: [NativeScriptPanelSourceID: NativeScriptPanelDetailController] = [:]

    func bind(to adapter: NativeScriptPanelAdapter) {
        guard self.adapter !== adapter else { return }
        unbind()
        self.adapter = adapter
        self.token = adapter.observeChanges { [weak self] in
            self?.revision &+= 1
            self?.refreshOpenDetails()
        }
    }

    func unbind() {
        if let token, let adapter {
            adapter.removeObserver(token)
        }
        token = nil
        adapter = nil
    }

    func presentDetail(
        for state: NativeScriptPanelVisibleState,
        refreshEnabled: Bool,
        onRefresh: @escaping @MainActor () -> Void
    ) {
        let key = state.sourceID
        let controller: NativeScriptPanelDetailController
        if let existing = detailControllers[key] {
            controller = existing
        } else {
            let created = NativeScriptPanelDetailController(
                refresh: onRefresh,
                closed: { [weak self] in
                    self?.detailControllers.removeValue(forKey: key)
                }
            )
            detailControllers[key] = created
            controller = created
        }
        controller.present(NativeScriptPanelDetailSnapshot(state: state, refreshEnabled: refreshEnabled))
    }

    func refreshOpenDetails(isEngineRunning: Bool = true) {
        guard let adapter else { return }
        for (sourceID, controller) in detailControllers {
            if let state = adapter.states.first(where: { $0.sourceID == sourceID }) {
                let enabled = !state.isLoading && !adapter.isShutdown && isEngineRunning
                controller.update(NativeScriptPanelDetailSnapshot(state: state, refreshEnabled: enabled))
            }
        }
    }
}

@MainActor
private struct TidewayMoreContentView: View {
    @ObservedObject var workspace: NativeAppWorkspace
    @ObservedObject var tideway: TidewayConfigCoordinator
    @ObservedObject var modules: NativeAppModules
    @ObservedObject var scripts: NativeAppScripts
    @ObservedObject var scriptBroker: NativeAppScriptBroker
    @ObservedObject var observation: NativeAppObservation
    @ObservedObject var specialized: NativeAppSpecialized
    @StateObject private var panelObserver = PanelAdapterObserver()

    @SwiftUI.State private var subTab: MoreSubTab = .modules

    @SwiftUI.State private var moduleImportInput: String = ""
    @SwiftUI.State private var moduleParameterDrafts: [UUID: [String: String]] = [:]
    @SwiftUI.State private var syncedModuleVersions: [UUID: UUID] = [:]

    @SwiftUI.State private var scriptName: String = ""
    @SwiftUI.State private var scriptType: String = "generic"
    @SwiftUI.State private var scriptCronexp: String = "0 */6 * * *"
    @SwiftUI.State private var scriptEventName: String = "network-changed"
    @SwiftUI.State private var scriptImportInput: String = ""
    @SwiftUI.State private var selectedScriptOutbound: String = "DIRECT"

    @SwiftUI.State private var showBackupSheet: Bool = false
    @SwiftUI.State private var showToolsSheet: Bool = false

    private enum MoreSubTab: String, CaseIterable, Identifiable {
        case modules = "Tideway 模組"
        case scripts = "腳本與面板"
        case toolbox = "設定與工具箱"

        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch subTab {
                    case .modules:
                        modulesSection
                    case .scripts:
                        scriptsSection
                    case .toolbox:
                        toolboxSection
                    }
                }
                .padding(20)
                .frame(maxWidth: 920)
                .frame(maxWidth: .infinity)
            }

            Divider()
            expertModeCard
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            panelObserver.bind(to: scripts.panelAdapter)
            syncModuleParameterDrafts()
            Task {
                await modules.refreshReports()
            }
        }
        .onDisappear {
            panelObserver.unbind()
        }
        .onChange(of: modules.state.modules) { _ in
            syncModuleParameterDrafts()
        }
        .onChange(of: panelObserver.revision) { _ in
            panelObserver.refreshOpenDetails(isEngineRunning: tideway.isEngineRunning)
        }
        .sheet(isPresented: $showBackupSheet) {
            modalSheetWrapper(title: "加密備份與還原") {
                NativeDataBackupView(workspace: workspace, data: workspace.backup)
                    .padding(16)
            }
            .frame(minWidth: 560, minHeight: 420)
        }
        .sheet(isPresented: $showToolsSheet) {
            modalSheetWrapper(title: "網路診斷與工具") {
                NativeToolsView(workspace: workspace, tools: workspace.tools)
                    .padding(16)
            }
            .frame(minWidth: 740, minHeight: 540)
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Picker("功能分頁", selection: $subTab) {
                ForEach(MoreSubTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(maxWidth: 340)

            Spacer()

            if tideway.isSyncing {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("處理中…")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: - 1. Modules

    private var modulesSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                Label("匯入模組 (.sgmodule)", systemImage: "puzzlepiece.extension")
                    .font(.headline)

                Text("輸入遠端模組網址或從 Mac 選取 .sgmodule 檔案，一鍵套用去廣告、腳本增強與分流擴充。")
                    .font(.caption)
                    .foregroundColor(.secondary)

                HStack(spacing: 8) {
                    TextField("https://example.com/module.sgmodule 或本機檔案路徑", text: $moduleImportInput)
                        .textFieldStyle(.roundedBorder)

                    Button {
                        let input = moduleImportInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !input.isEmpty else { return }
                        Task {
                            if await tideway.importModuleOneClick(urlOrPath: input) {
                                moduleImportInput = ""
                            }
                        }
                    } label: {
                        if tideway.isImportingRemoteAsset {
                            HStack(spacing: 6) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("匯入中…")
                            }
                        } else {
                            Text("一鍵匯入")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(
                        tideway.isSyncing
                            || tideway.isImportingRemoteAsset
                            || moduleImportInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )

                    Button("選取本地檔案…") {
                        Task { await tideway.importModuleFromFilePanel() }
                    }
                    .buttonStyle(.bordered)
                    .disabled(tideway.isSyncing || tideway.isImportingRemoteAsset)
                }

                HStack(spacing: 8) {
                    Text("下載方式")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Picker("下載方式", selection: $modules.fetchMode) {
                        ForEach(NativeRemoteFetchMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 340)
                    Spacer()
                }
            }
            .padding(16)
            .background(cardBackground)

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("已安裝模組")
                        .font(.headline)
                    Spacer()
                    Text("\(modules.state.modules.count) 個模組")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                if modules.state.modules.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "puzzlepiece")
                            .font(.system(size: 28))
                            .foregroundColor(.secondary)
                        Text("尚未匯入任何模組")
                            .font(.subheadline.weight(.medium))
                        Text("可在上方貼上 .sgmodule 連結或選取本機檔案加入。")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                } else {
                    VStack(spacing: 10) {
                        ForEach(modules.state.modules, id: \.id) { record in
                            moduleRow(record)
                        }
                    }
                }
            }
            .padding(16)
            .background(cardBackground)
        }
    }

    private func moduleRow(_ record: NativeModuleRecord) -> some View {
        let analysis = modules.analysis(record)
        let title = analysis.metadata["name"].flatMap { $0.isEmpty ? nil : $0 } ?? record.name
        let description = analysis.metadata["desc"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let category = analysis.metadata["category"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let author = analysis.metadata["author"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let argKeys = orderedParameterKeys(record: record, analysis: analysis)
        let linkedScripts = modules.linkedScripts(record.id)
        let panelCount = analysis.panels.count + analysis.staticPanels.count

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                        Text(record.enabled ? "已啟用" : "未啟用")
                            .font(.caption2.weight(.medium))
                            .foregroundColor(record.enabled ? .green : .secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                Capsule().fill((record.enabled ? Color.green : Color.secondary).opacity(0.14))
                            )
                        if !category.isEmpty {
                            Text(category)
                                .font(.caption2.weight(.medium))
                                .foregroundColor(.accentColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                        }
                        if !author.isEmpty {
                            Text("作者：\(author)")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }

                    if !description.isEmpty {
                        Text(description)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if !linkedScripts.isEmpty || panelCount > 0 {
                        HStack(spacing: 10) {
                            if !linkedScripts.isEmpty {
                                let enabledScriptCount = linkedScripts.filter {
                                    $0.activation != nil || scripts.observedRuntimeEnabled.contains($0.id)
                                }.count
                                Text("關聯腳本：\(enabledScriptCount)/\(linkedScripts.count) 已啟用")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            if panelCount > 0 {
                                Text("資訊面板：\(panelCount) 個")
                                    .font(.caption2)
                                    .foregroundColor(.purple)
                            }
                            Button("前往腳本與面板") {
                                subTab = .scripts
                            }
                            .buttonStyle(.link)
                            .font(.caption2)
                        }
                    }

                    if record.enabled && !linkedScripts.isEmpty && !scriptBroker.savedPolicyNames.contains("DIRECT") {
                        HStack(spacing: 8) {
                            Label("關聯腳本需啟用 DIRECT 連線策略才可使用 $httpClient", systemImage: "network.badge.shield.half.filled")
                                .font(.caption2)
                                .foregroundColor(.orange)
                            Button("一鍵啟用 DIRECT") {
                                Task { await tideway.enableDirectScriptBrokerOneClick() }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.mini)
                            .disabled(tideway.isSyncing)
                        }
                    }
                }

                Spacer()

                Toggle(
                    "啟用模組",
                    isOn: Binding(
                        get: { record.enabled },
                        set: { enabled in
                            Task { await tideway.toggleModuleOneClick(record.id, enabled: enabled) }
                        }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .disabled(tideway.isSyncing || (!record.enabled && analysis.hasHardBlockers))
            }

            if !analysis.hardBlockers.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Label("模組阻擋檢查未通過", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.red)
                    ForEach(analysis.hardBlockers, id: \.self) { blocker in
                        Text("• \(blocker)")
                            .font(.caption2)
                            .foregroundColor(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.red.opacity(0.08)))
            } else if !analysis.blockers.isEmpty && !record.nativeDifferencesAccepted {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundColor(.orange)
                    Text("此模組含原生相容差異說明；切換啟用時將自動確認，或先於下方檢視接受。")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("接受原生差異") {
                        Task { await tideway.acceptModuleDifferencesOneClick(record.id) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(tideway.isSyncing)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.orange.opacity(0.08)))
            }

            if !argKeys.isEmpty {
                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("模組參數設定 (arguments)")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                        Spacer()
                        Text("直接輸入原始參數值，無須加上引號")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }

                    ForEach(argKeys, id: \.self) { key in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 10) {
                                Text(key)
                                    .font(.system(.caption, design: .monospaced))
                                    .frame(minWidth: 130, alignment: .leading)
                                TextField(
                                    "輸入參數值",
                                    text: parameterBinding(for: record, analysis: analysis, key: key)
                                )
                                .textFieldStyle(.roundedBorder)
                                .font(.system(.caption, design: .monospaced))
                            }
                            if let hint = analysis.argumentDescriptions[key], !hint.isEmpty {
                                Text(hint)
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.leading, 140)
                            }
                        }
                    }

                    if !analysis.argumentDescriptionNotes.isEmpty {
                        ForEach(analysis.argumentDescriptionNotes, id: \.self) { note in
                            Text(note)
                                .font(.caption2)
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    HStack {
                        Spacer()
                        Button("保存參數") {
                            let merged = mergedParameters(for: record, analysis: analysis, keys: argKeys)
                            Task { await tideway.saveModuleParametersOneClick(record.id, parameters: merged) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(tideway.isSyncing)
                    }
                }
            }

            if !analysis.differences.isEmpty {
                DisclosureGroup("原生相容差異說明（\(analysis.differences.count) 項）") {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(analysis.differences, id: \.self) { diff in
                            Text("• \(diff)")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !record.nativeDifferencesAccepted {
                            HStack {
                                Spacer()
                                Button("接受原生差異") {
                                    Task { await tideway.acceptModuleDifferencesOneClick(record.id) }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(tideway.isSyncing)
                            }
                            .padding(.top, 4)
                        }
                    }
                    .padding(.top, 4)
                }
                .font(.caption)
                .foregroundColor(.secondary)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }

    // MARK: - 2. Scripts & Panels

    private var scriptsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                Label("一鍵匯入 JavaScript 腳本", systemImage: "chevron.left.forwardslash.chevron.right")
                    .font(.headline)

                HStack(spacing: 10) {
                    TextField("腳本名稱（選填，預設使用檔名）", text: $scriptName)
                        .textFieldStyle(.roundedBorder)

                    Picker("類型", selection: $scriptType) {
                        Text("一般 (generic)").tag("generic")
                        Text("定時 (cron)").tag("cron")
                        Text("事件 (event)").tag("event")
                    }
                    .frame(width: 190)
                }

                if scriptType == "cron" {
                    HStack(spacing: 10) {
                        Text("Cron 表達式")
                            .font(.caption.weight(.medium))
                            .foregroundColor(.secondary)
                            .frame(width: 90, alignment: .leading)
                        TextField("0 */6 * * *", text: $scriptCronexp)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.callout, design: .monospaced))
                    }
                } else if scriptType == "event" {
                    HStack(spacing: 10) {
                        Text("事件名稱")
                            .font(.caption.weight(.medium))
                            .foregroundColor(.secondary)
                            .frame(width: 90, alignment: .leading)
                        TextField("network-changed", text: $scriptEventName)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.callout, design: .monospaced))
                    }
                }

                HStack(spacing: 8) {
                    TextField("輸入 .js 腳本網址或本機路徑", text: $scriptImportInput)
                        .textFieldStyle(.roundedBorder)

                    Button {
                        let input = scriptImportInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !input.isEmpty else { return }
                        Task {
                            if await tideway.importScriptOneClick(
                                name: scriptName,
                                type: scriptType,
                                cronexp: scriptCronexp,
                                eventName: scriptEventName,
                                urlOrPath: input
                            ) {
                                scriptImportInput = ""
                            }
                        }
                    } label: {
                        if tideway.isImportingRemoteAsset {
                            HStack(spacing: 6) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("匯入中…")
                            }
                        } else {
                            Text("匯入腳本")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(
                        tideway.isSyncing
                            || tideway.isImportingRemoteAsset
                            || scriptImportInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )

                    Button("選取本地檔案…") {
                        Task {
                            await tideway.importScriptFromFilePanel(
                                name: scriptName,
                                type: scriptType,
                                cronexp: scriptCronexp,
                                eventName: scriptEventName
                            )
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(tideway.isSyncing || tideway.isImportingRemoteAsset)
                }

                HStack(spacing: 8) {
                    Text("下載方式")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Picker("下載方式", selection: $scripts.fetchMode) {
                        ForEach(NativeRemoteFetchMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 340)
                    Spacer()
                }
            }
            .padding(16)
            .background(cardBackground)

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("已設定腳本")
                        .font(.headline)
                    Spacer()
                    Text("\(scripts.state.records.count) 個腳本")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                if scripts.state.records.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "scroll")
                            .font(.system(size: 28))
                            .foregroundColor(.secondary)
                        Text("尚未加入 JavaScript 腳本")
                            .font(.subheadline.weight(.medium))
                        Text("透過上方表單即可一鍵匯入通用、定時或網路事件腳本。")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                } else {
                    VStack(spacing: 8) {
                        ForEach(scripts.state.records, id: \.id) { record in
                            scriptRow(record)
                        }
                    }
                }
            }
            .padding(16)
            .background(cardBackground)

            let _ = panelObserver.revision
            VStack(alignment: .leading, spacing: 10) {
                if !tideway.isEngineRunning {
                    Label("代理核心尚未啟動：定時 (cron)、網路事件 (network-changed) 與動態面板刷新需啟動核心後才會執行。", systemImage: "pause.circle")
                        .font(.caption)
                        .foregroundColor(.orange)
                }

                HStack(spacing: 10) {
                    Label("腳本 $httpClient 出站策略 (DIRECT)", systemImage: "network.badge.shield.half.filled")
                        .font(.caption.weight(.medium))
                        .foregroundColor(.secondary)

                    Spacer()

                    let outboundChoices = scriptOutboundChoices()
                    Picker("出站策略", selection: $selectedScriptOutbound) {
                        ForEach(outboundChoices, id: \.self) { tag in
                            Text(tag).tag(tag)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 170)
                    .disabled(tideway.isSyncing)

                    Button("套用策略") {
                        Task {
                            await tideway.applyScriptBrokerRoute(policy: "DIRECT", outbound: selectedScriptOutbound)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(tideway.isSyncing || selectedScriptOutbound.isEmpty)

                    if !scriptBroker.savedPolicyNames.contains("DIRECT") {
                        Button("一鍵啟用 DIRECT") {
                            Task { await tideway.enableDirectScriptBrokerOneClick() }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(tideway.isSyncing)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(cardBackground)
            .onAppear {
                if let current = scriptBroker.routes.first(where: { $0.policy == "DIRECT" })?.outbound, !current.isEmpty {
                    selectedScriptOutbound = current
                } else if let firstChoice = scriptOutboundChoices().first {
                    selectedScriptOutbound = firstChoice
                }
            }

            let dynamicStates = scripts.panelAdapter.states
            let unactivatedPanelRecords = scripts.state.records.filter {
                $0.current?.options.automation?.panel == true && !scripts.panelAdapter.dynamicScriptIDs.contains($0.id)
            }
            if !dynamicStates.isEmpty || !unactivatedPanelRecords.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Label("資訊面板 ([Panel])", systemImage: "menubar.rectangle")
                        .font(.headline)

                    VStack(spacing: 10) {
                        ForEach(Array(dynamicStates.enumerated()), id: \.offset) { _, state in
                            livePanelCard(state)
                        }
                        ForEach(unactivatedPanelRecords, id: \.id) { record in
                            unactivatedPanelCard(record)
                        }
                    }
                }
                .padding(16)
                .background(cardBackground)
            }
        }
    }

    private func scriptRow(_ record: NativeScriptRecord) -> some View {
        let isEnabled = record.activation != nil || scripts.observedRuntimeEnabled.contains(record.id)
        let options = record.current?.options
        let scriptTypeLabel = options?.type ?? "generic"

        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(record.name)
                        .font(.subheadline.weight(.semibold))

                    Text(scriptTypeLabel.uppercased())
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(.accentColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            Capsule().fill(Color.accentColor.opacity(0.12))
                        )

                    if options?.automation?.panel == true {
                        Text("資訊面板")
                            .font(.caption2.weight(.medium))
                            .foregroundColor(.purple)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                Capsule().fill(Color.purple.opacity(0.12))
                            )
                    }
                }

                if let subtitle = scriptSubtitle(options: options) {
                    Text(subtitle)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            Toggle(
                "啟用腳本",
                isOn: Binding(
                    get: { isEnabled },
                    set: { enabled in
                        Task { await tideway.toggleScriptOneClick(record.id, enabled: enabled) }
                    }
                )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .disabled(tideway.isSyncing)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }

    // MARK: - 3. Profiles & Toolbox

    private var toolboxSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                Label("設定檔匯出", systemImage: "square.and.arrow.up")
                    .font(.headline)

                Text("將目前設定匯出為汐流／Aether-sing-box 原生 JSON、原版 sing-box 相容 JSON，或 Tideway .conf 格式。")
                    .font(.caption)
                    .foregroundColor(.secondary)

                HStack(spacing: 12) {
                    Button {
                        Task { await tideway.exportProfileToPanel(asTidewayConf: false, compatibility: .native) }
                    } label: {
                        Label("匯出 sing-box JSON…", systemImage: "doc.text")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(tideway.isSyncing)

                    if tideway.projection.policyGroups.contains(where: { $0.kind == .fallback }) {
                        Button {
                            Task { await tideway.exportProfileToPanel(asTidewayConf: false, compatibility: .vanillaSingBox) }
                        } label: {
                            Label("匯出原版 sing-box 相容 JSON…", systemImage: "doc.badge.gearshape")
                        }
                        .buttonStyle(.bordered)
                        .disabled(tideway.isSyncing)
                        .help("將「主備容災 (fallback)」策略組降級為 urltest，以供外部原版 sing-box 載入")
                    }

                    Button {
                        Task { await tideway.exportProfileToPanel(asTidewayConf: true) }
                    } label: {
                        Label("匯出 Tideway .conf…", systemImage: "arrow.triangle.2.circlepath.doc.on.clipboard")
                    }
                    .buttonStyle(.bordered)
                    .disabled(tideway.isSyncing)
                }
            }
            .padding(16)
            .background(cardBackground)

            VStack(alignment: .leading, spacing: 12) {
                Label("資料安全與網路診斷工具箱", systemImage: "wrench.and.screwdriver")
                    .font(.headline)

                Text("透過加密封存保護您的節點與規則備份，或使用內建連通性檢查、DNS 查詢與脫敏診斷日誌工具。")
                    .font(.caption)
                    .foregroundColor(.secondary)

                HStack(spacing: 12) {
                    Button {
                        showBackupSheet = true
                    } label: {
                        Label("加密備份與還原…", systemImage: "lock.doc")
                    }
                    .buttonStyle(.bordered)

                    Button {
                        showToolsSheet = true
                    } label: {
                        Label("網路診斷工具…", systemImage: "stethoscope")
                    }
                    .buttonStyle(.bordered)

                    Button {
                        tideway.openRuleTester()
                    } label: {
                        Label("規則與 DNS 測試器…", systemImage: "arrow.triangle.branch")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("tideway-more-open-rule-tester")
                }
            }
            .padding(16)
            .background(cardBackground)

            stunDiagnosticsCard
            networkQualityCard
        }
    }

    private var stunDiagnosticsCard: some View {
        let stunRunning = specialized.operations["StartSTUNTest"]?.joined == false
        let canStart = observation.live && !specialized.busy && !specialized.unknown && !stunRunning
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("STUN / 遊戲 NAT 類型檢測", systemImage: "gamecontroller")
                    .font(.headline)
                Spacer()
                if !observation.live {
                    Text("啟動代理核心後即可測試")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Button("刷新出站清單") {
                        Task { await specialized.subscribe(observation) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(specialized.busy)
                }
            }

            Text("透過原生 STUN 協定探測目前出站出口的外部映射位址、NAT 映射/過濾行為與遊戲 NAT Type (A–D)。")
                .font(.caption)
                .foregroundColor(.secondary)

            HStack(spacing: 10) {
                TextField("STUN 伺服器 (host:port)", text: $specialized.stunServer)
                    .textFieldStyle(.roundedBorder)

                Picker("測試出站", selection: $specialized.outbound) {
                    Text("原生預設出站").tag("")
                    ForEach(specialized.outbounds) { item in
                        Text("\(item.tag) (\(item.type))").tag(item.tag)
                    }
                }
                .labelsHidden()
                .frame(width: 210)
            }

            HStack(spacing: 10) {
                Button(stunRunning ? "測試進行中…" : "開始 STUN 測試") {
                    Task { await specialized.runSTUN(observation) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canStart)

                if stunRunning {
                    Button("取消") {
                        Task { await specialized.cancel(observation, method: "StartSTUNTest") }
                    }
                    .buttonStyle(.bordered)
                }
            }

            if let err = specialized.errors["StartSTUNTest"], !err.isEmpty {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if let p = specialized.progress["StartSTUNTest"] {
                VStack(alignment: .leading, spacing: 6) {
                    let natBadge = gameNATTypeLabel(mapping: p.number(4), filtering: p.number(5))
                    HStack(spacing: 10) {
                        Text(natBadge)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Spacer()
                        Text("延遲 \(p.number(3)) ms")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Text("外部位址：\(p.string(2).isEmpty ? "尚未取得" : p.string(2))")
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                    if p.number(6) != 0 {
                        if !p.string(7).isEmpty {
                            Text("原生測試失敗：\(p.string(7))")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        } else if p.number(8) == 0 {
                            Text("此 STUN 伺服器不支援完整 NAT 類型偵測（僅提供外部位址綁定）。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("NAT Mapping：\(stunMappingName(p.number(4))) · NAT Filtering：\(stunFilteringName(p.number(5)))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
            }
        }
        .padding(16)
        .background(cardBackground)
    }

    private var networkQualityCard: some View {
        let qualityRunning = specialized.operations["StartNetworkQualityTest"]?.joined == false
        let canStart = observation.live && !specialized.busy && !specialized.unknown && !qualityRunning
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("網路品質與緩衝延遲測試 (NetworkQuality)", systemImage: "speedometer")
                    .font(.headline)
                Spacer()
                if !observation.live {
                    Text("啟動代理核心後即可測試")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Text("量測下行／上行吞吐量、負載回應度 (RPM) 與空閒延遲。")
                .font(.caption)
                .foregroundColor(.secondary)

            HStack(spacing: 10) {
                TextField("設定檔 URL（留空使用原生預設）", text: $specialized.configURL)
                    .textFieldStyle(.roundedBorder)
                TextField("秒數", text: $specialized.maxRuntimeSeconds)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 72)
                Toggle("序列測試", isOn: $specialized.serial)
                    .toggleStyle(.checkbox)
                Toggle("HTTP/3", isOn: $specialized.http3)
                    .toggleStyle(.checkbox)
            }

            HStack(spacing: 10) {
                Button(qualityRunning ? "測速中…" : "開始品質測試") {
                    Task { await specialized.runQuality(observation) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canStart)

                if qualityRunning {
                    Button("取消") {
                        Task { await specialized.cancel(observation, method: "StartNetworkQualityTest") }
                    }
                    .buttonStyle(.bordered)
                }
            }

            if let err = specialized.errors["StartNetworkQualityTest"], !err.isEmpty {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if let p = specialized.progress["StartNetworkQualityTest"] {
                let dlMbps = Double(p.number(2)) / 1_000_000.0
                let ulMbps = Double(p.number(3)) / 1_000_000.0
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 16) {
                        Text(String(format: "下載：%.2f Mbps", dlMbps))
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                        Text(String(format: "上傳：%.2f Mbps", ulMbps))
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                        Text("空閒延遲：\(p.number(6)) ms")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Text("下行 RPM：\(p.number(4)) · 上行 RPM：\(p.number(5)) · 耗時：\(p.number(7)) ms")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !p.string(9).isEmpty {
                        Text(p.string(9))
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
            }
        }
        .padding(16)
        .background(cardBackground)
    }

    private func scriptOutboundChoices() -> [String] {
        var result: [String] = []
        func appendUnique(_ value: String) {
            if !value.isEmpty && !result.contains(value) {
                result.append(value)
            }
        }
        for c in scriptBroker.choices { appendUnique(c) }
        appendUnique("DIRECT")
        for g in tideway.projection.policyGroups { appendUnique(g.tag) }
        for n in tideway.projection.nodes { appendUnique(n.tag) }
        return result
    }

    private func gameNATTypeLabel(mapping: UInt64, filtering: UInt64) -> String {
        switch (mapping, filtering) {
        case (2, 1): return "NAT Type A（Full Cone · 完全開放）"
        case (2, 2): return "NAT Type B（Restricted Cone · 較佳）"
        case (2, 3): return "NAT Type B/C（Port Restricted Cone · 適中）"
        case (3, _), (4, _): return "NAT Type D（Symmetric · 嚴格對稱）"
        default: return "NAT 類型：待定"
        }
    }

    private func stunMappingName(_ n: UInt64) -> String {
        [0: "Unknown", 2: "Endpoint Independent", 3: "Address Dependent", 4: "Address & Port Dependent"][n] ?? "Unknown (\(n))"
    }

    private func stunFilteringName(_ n: UInt64) -> String {
        [0: "Unknown", 1: "Endpoint Independent", 2: "Address Dependent", 3: "Address & Port Dependent"][n] ?? "Unknown (\(n))"
    }

    // MARK: - JSONC Text Mode Card

    private var expertModeCard: some View {
        HStack(spacing: 16) {
            Image(systemName: "curlybraces.square")
                .font(.title2)
                .foregroundColor(.accentColor)

            VStack(alignment: .leading, spacing: 2) {
                Text("雙向無損 JSONC 編輯器")
                    .font(.headline)
                Text("需要手動編修冷門協定、端點 (Endpoints)、原生服務 (Services) 或完整 JSONC 設定樹？")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer()

            Button("JSONC 文字模式編輯器（⌘⇧E）") {
                tideway.openDocumentTextEditor()
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(14)
        .background(cardBackground)
    }

    private func modalSheetWrapper<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(title)
                    .font(.headline)
                Spacer()
                Button("關閉") {
                    showBackupSheet = false
                    showToolsSheet = false
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            ScrollView {
                content()
            }
        }
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.primary.opacity(0.06), lineWidth: 1)
            )
    }

    // MARK: - Helpers

    private func syncModuleParameterDrafts() {
        var next: [UUID: [String: String]] = [:]
        var nextVersions: [UUID: UUID] = [:]
        for record in modules.state.modules {
            let analysis = modules.analysis(record)
            let keys = orderedParameterKeys(record: record, analysis: analysis)
            let versionChanged = syncedModuleVersions[record.id] != record.currentID
            var values = versionChanged ? [:] : (moduleParameterDrafts[record.id] ?? [:])
            for key in keys where values[key] == nil {
                values[key] = record.parameters[key] ?? analysis.parameters[key] ?? ""
            }
            next[record.id] = values
            nextVersions[record.id] = record.currentID
        }
        moduleParameterDrafts = next
        syncedModuleVersions = nextVersions
    }

    private func orderedParameterKeys(record: NativeModuleRecord, analysis: NativeModuleAnalysis) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for key in analysis.argumentOrder where seen.insert(key).inserted {
            result.append(key)
        }
        for key in record.parameters.keys.sorted() where seen.insert(key).inserted {
            result.append(key)
        }
        return result
    }

    private func parameterBinding(
        for record: NativeModuleRecord,
        analysis: NativeModuleAnalysis,
        key: String
    ) -> Binding<String> {
        Binding(
            get: {
                moduleParameterDrafts[record.id]?[key]
                    ?? record.parameters[key]
                    ?? analysis.parameters[key]
                    ?? ""
            },
            set: { newValue in
                var current = moduleParameterDrafts[record.id] ?? record.parameters
                current[key] = newValue
                moduleParameterDrafts[record.id] = current
            }
        )
    }

    private func mergedParameters(
        for record: NativeModuleRecord,
        analysis: NativeModuleAnalysis,
        keys: [String]
    ) -> [String: String] {
        var merged = record.parameters
        for key in keys {
            merged[key] = moduleParameterDrafts[record.id]?[key]
                ?? record.parameters[key]
                ?? analysis.parameters[key]
                ?? ""
        }
        return merged
    }

    private func scriptSubtitle(options: NativeScriptOptions?) -> String? {
        guard let options else { return nil }
        if options.type == "cron", let cronexp = options.cronexp, !cronexp.isEmpty {
            return "排程：\(cronexp)"
        }
        if options.type == "event", let eventName = options.eventName, !eventName.isEmpty {
            return "事件：\(eventName)"
        }
        if let argument = options.argument, !argument.isEmpty {
            return "參數：\(argument)"
        }
        return nil
    }

    @ViewBuilder
    private func livePanelCard(_ state: NativeScriptPanelVisibleState) -> some View {
        let refreshEnabled = !state.isLoading && !scripts.panelAdapter.isShutdown && tideway.isEngineRunning
        let snapshot = NativeScriptPanelDetailSnapshot(state: state, refreshEnabled: refreshEnabled)
        let appearance = snapshot.appearance
        let tintColor = Color(nsColor: appearance.color)

        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                if let image = appearance.image {
                    Image(nsImage: image)
                } else {
                    Image(systemName: "menubar.rectangle")
                        .foregroundColor(tintColor)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(snapshot.title.isEmpty ? "資訊面板" : snapshot.title)
                        .font(.subheadline.weight(.semibold))
                    Text(snapshot.sourceDescription)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }

                Spacer()

                if state.isLoading {
                    ProgressView()
                        .controlSize(.small)
                }

                Text(snapshot.status)
                    .font(.caption2.weight(.medium))
                    .foregroundColor(tintColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(tintColor.opacity(0.14)))

                if !state.isStatic {
                    Button("立即刷新") {
                        scripts.panelAdapter.refresh(state.sourceID)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!refreshEnabled)
                }

                Button("檢視完整內容") {
                    panelObserver.presentDetail(for: state, refreshEnabled: refreshEnabled) {
                        scripts.panelAdapter.refresh(state.sourceID)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if !snapshot.content.isEmpty {
                Text(snapshot.content)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundColor(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor).opacity(0.7))
                    )
            }

            if !state.isStatic {
                HStack(spacing: 12) {
                    Text("更新：\(snapshot.updatedAt.map(NativeScriptPanelDetailSnapshot.format) ?? "尚無成功更新")")
                    if let expiresAt = snapshot.expiresAt {
                        Text("到期：\(NativeScriptPanelDetailSnapshot.format(expiresAt))")
                    }
                }
                .font(.caption2)
                .foregroundColor(.secondary)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func unactivatedPanelCard(_ record: NativeScriptRecord) -> some View {
        let presentation = record.current?.options.automation?.presentation
        let title = presentation?.title ?? record.name
        let content = presentation?.content ?? "請先啟用模組並啟動代理核心，再進行刷新。"
        let appearance = NativeScriptPanelAppearance.resolve(
            style: presentation?.style,
            icon: presentation?.icon,
            iconColor: presentation?.iconColor,
            symbolExists: { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil }
        )

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if let image = appearance.image {
                    Image(nsImage: image)
                } else {
                    Image(systemName: "menubar.rectangle")
                        .foregroundColor(.secondary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                    Text(tideway.isEngineRunning ? "腳本尚未於目前核心啟用" : "代理核心未啟動；啟動核心並啟用後可即時刷新")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }

                Spacer()

                Text(record.activation != nil ? "已預先排程（待核心啟動）" : "未啟用")
                    .font(.caption2.weight(.medium))
                    .foregroundColor(record.activation != nil ? .orange : .secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill((record.activation != nil ? Color.orange : Color.secondary).opacity(0.14)))

                if tideway.isEngineRunning {
                    Button("啟用面板腳本") {
                        Task { await tideway.toggleScriptOneClick(record.id, enabled: true) }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(tideway.isSyncing)
                }
            }

            if !content.isEmpty {
                Text(content)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }
}
