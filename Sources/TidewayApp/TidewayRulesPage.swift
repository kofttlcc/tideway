import AppKit
import SwiftUI
import UniformTypeIdentifiers
import TidewayNativeUI

@MainActor
struct TidewayRulesPage: View {
    @ObservedObject var workspace: NativeAppWorkspace
    @ObservedObject var tideway: TidewayConfigCoordinator

    @SwiftUI.State private var subTab: RulesSubTab = .rules
    @SwiftUI.State private var searchText: String = ""
    @SwiftUI.State private var editingRuleDraft: TidewayRuleEditorContext?
    @SwiftUI.State private var editingRuleSetDraft: TidewayRuleSetDraft?

    init(workspace: NativeAppWorkspace, tideway: TidewayConfigCoordinator) {
        self._workspace = ObservedObject(wrappedValue: workspace)
        self._tideway = ObservedObject(wrappedValue: tideway)
    }

    struct ProcessNameModePreviewResult: Equatable, Sendable {
        let mode: String
        let summary: String
        let isError: Bool
    }

    nonisolated static func processNameModePreview(
        _ rawValue: String,
        explicitItems: [String]? = nil
    ) -> ProcessNameModePreviewResult? {
        let items = TidewayCSTModel.resolvedProcessMatchItems(matchValue: rawValue, explicitItems: explicitItems)
        guard !items.isEmpty else { return nil }
        let modes = items.map { classifyProcessNameMode($0) }
        let distinctModes = Set(modes.map(\.mode))
        if let errorMode = modes.first(where: \.isError) {
            return errorMode
        }
        if distinctModes.count > 1 {
            return ProcessNameModePreviewResult(
                mode: "mixed",
                summary: "不可在同一筆規則混用不同程序比對模式，請拆分為多筆規則。",
                isError: true
            )
        }
        return modes.first
    }

    nonisolated static func classifyProcessNameMode(_ item: String) -> ProcessNameModePreviewResult {
        if !item.hasPrefix("/") {
            if item.contains("/") {
                return ProcessNameModePreviewResult(mode: "invalid", summary: "相對路徑無效：請填入純檔名，或以 / 開頭的完整路徑。", isError: true)
            }
            if item.contains("*") || item.contains("?") {
                return ProcessNameModePreviewResult(mode: "mode1b", summary: "模式 1b（萬用字元檔名）→ 編譯為 process_path_regex（區分大小寫）", isError: false)
            }
            return ProcessNameModePreviewResult(mode: "mode1a", summary: "模式 1a（精確執行檔名）→ 編譯為 process_name（區分大小寫）", isError: false)
        }
        if !item.contains(where: { $0 != "/" }) {
            return ProcessNameModePreviewResult(mode: "invalid", summary: "路徑不可為單純斜線 /。", isError: true)
        }
        if item.hasSuffix("/") {
            return ProcessNameModePreviewResult(mode: "mode3", summary: "模式 3（App 套件／目錄前綴）→ 編譯為 process_path_regex（含內部 Helper）", isError: false)
        }
        return ProcessNameModePreviewResult(mode: "mode2", summary: "模式 2（完整執行檔路徑）→ 編譯為 process_path", isError: false)
    }

    private enum RulesSubTab: String, CaseIterable, Identifiable {
        case rules = "分流規則"
        case ruleSets = "規則集 (Rule-Set)"

        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            switch subTab {
            case .rules:
                rulesContent
            case .ruleSets:
                ruleSetsContent
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(item: $editingRuleDraft) { context in
            TidewayRuleEditorSheet(
                initialDraft: context.draft,
                compoundSummary: context.compoundSummary,
                rulePointer: context.pointer,
                availableTargets: tideway.projection.availablePolicyTargets,
                availableRuleSets: tideway.projection.ruleSets,
                onOpenJSONC: { pointer, title in
                    editingRuleDraft = nil
                    tideway.openFragmentTextEditor(pointer: pointer, title: title)
                }
            ) { updatedDraft in
                await tideway.saveRule(updatedDraft)
            }
        }
        .sheet(item: ruleSetSheetBinding) { item in
            TidewayRuleSetEditorSheet(
                initialDraft: item.draft,
                availableTargets: tideway.projection.availablePolicyTargets
            ) { updatedDraft, autoCreatePolicy in
                await tideway.saveRuleSetWithPreflight(updatedDraft, autoCreateRulePolicy: autoCreatePolicy)
            }
        }
    }

    private var ruleSetSheetBinding: Binding<TidewayRuleSetSheetItem?> {
        Binding(
            get: { editingRuleSetDraft.map { TidewayRuleSetSheetItem(draft: $0) } },
            set: { editingRuleSetDraft = $0?.draft }
        )
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Picker("檢視分頁", selection: $subTab) {
                ForEach(RulesSubTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(maxWidth: 260)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.secondary)
                TextField(
                    subTab == .rules ? "搜尋規則類型、匹配條件或目標策略…" : "搜尋規則集名稱或來源…",
                    text: $searchText
                )
                .textFieldStyle(.plain)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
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
            .frame(maxWidth: 320)

            Spacer()

            Button {
                tideway.openRuleTester()
            } label: {
                Label("測試分流", systemImage: "stethoscope")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("tideway-rules-open-tester")

            Button {
                switch subTab {
                case .rules:
                    var draft = TidewayRuleDraft()
                    draft.targetPolicy = defaultNewRuleTarget
                    editingRuleDraft = TidewayRuleEditorContext(draft: draft, compoundSummary: nil, pointer: nil)
                case .ruleSets:
                    editingRuleSetDraft = TidewayRuleSetDraft()
                }
            } label: {
                Label(
                    subTab == .rules ? "新增規則" : "新增規則集",
                    systemImage: "plus"
                )
            }
            .buttonStyle(.borderedProminent)
            .disabled(tideway.isSyncing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var defaultNewRuleTarget: String {
        if tideway.projection.availablePolicyTargets.contains("Proxy") {
            return "Proxy"
        }
        return tideway.projection.availablePolicyTargets.first ?? "DIRECT"
    }

    private var filteredRules: [TidewayRuleSummary] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return tideway.projection.rules
        }
        return tideway.projection.rules.filter { rule in
            rule.kind.rawValue.localizedCaseInsensitiveContains(query)
                || rule.kind.displayName.localizedCaseInsensitiveContains(query)
                || rule.matchSummary.localizedCaseInsensitiveContains(query)
                || rule.targetDisplay.localizedCaseInsensitiveContains(query)
        }
    }

    private var rulesContent: some View {
        VStack(spacing: 0) {
            if tideway.projection.rules.isEmpty {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .font(.system(size: 36))
                        .foregroundColor(.secondary)
                    Text("尚未建立自訂分流規則")
                        .font(.headline)
                    Text("所有連線將直接套用下方 FINAL 預設規則，可點擊右上角「新增規則」加入網域、IP 或應用程式分流。")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredRules.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 28))
                        .foregroundColor(.secondary)
                    Text("找不到符合「\(searchText)」的規則")
                        .font(.headline)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(filteredRules) { rule in
                            ruleRow(rule)
                        }
                    }
                    .padding(16)
                }
            }

            Divider()
            finalRuleRow
        }
    }

    private func ruleRow(_ rule: TidewayRuleSummary) -> some View {
        let canReorder = searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !tideway.isSyncing
        let totalCount = tideway.projection.rules.count

        return HStack(spacing: 12) {
            VStack(spacing: 2) {
                Button {
                    Task { await tideway.moveRule(fromIndex: rule.index, toIndex: rule.index - 1) }
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 20, height: 14)
                }
                .buttonStyle(.plain)
                .disabled(!canReorder || rule.index <= 0)
                .foregroundColor(canReorder && rule.index > 0 ? .secondary : .secondary.opacity(0.35))

                Text("#\(rule.index + 1)")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundColor(.secondary)

                Button {
                    Task { await tideway.moveRule(fromIndex: rule.index, toIndex: rule.index + 1) }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 20, height: 14)
                }
                .buttonStyle(.plain)
                .disabled(!canReorder || rule.index >= totalCount - 1)
                .foregroundColor(canReorder && rule.index < totalCount - 1 ? .secondary : .secondary.opacity(0.35))
            }
            .frame(width: 34)
            .help(searchText.isEmpty ? "調整規則比對順序（由上至下依序匹配）" : "清除搜尋條件後可調整規則順序")

            ruleKindBadge(rule.kind)

            VStack(alignment: .leading, spacing: 3) {
                Text(rule.matchSummary)
                    .font(.system(.body, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)

                if let subtitle = ruleSubtitle(rule) {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if rule.isSystemAction {
                Text(systemActionBadgeTitle(rule.draft.actionKind, fallback: rule.targetDisplay))
                    .font(.caption.weight(.medium))
                    .foregroundColor(.orange)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        Capsule().fill(Color.orange.opacity(0.14))
                    )
            } else {
                let targetChoices = policyChoices(including: rule.targetDisplay)
                Picker("目標策略", selection: Binding(
                    get: { rule.targetDisplay },
                    set: { newTarget in
                        guard newTarget != rule.targetDisplay else { return }
                        Task { await tideway.changeRuleTarget(index: rule.index, target: newTarget) }
                    }
                )) {
                    ForEach(targetChoices, id: \.self) { target in
                        Text(targetDisplayLabel(target)).tag(target)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 150)
                .disabled(tideway.isSyncing)
            }

            HStack(spacing: 6) {
                Button {
                    editingRuleDraft = TidewayRuleEditorContext(
                        draft: rule.draft,
                        compoundSummary: rule.isCompound ? rule.matchSummary : nil,
                        pointer: rule.pointer
                    )
                } label: {
                    Image(systemName: "pencil")
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .help("編輯規則")
                .disabled(tideway.isSyncing)

                Button {
                    tideway.openFragmentTextEditor(pointer: rule.pointer, title: "規則 #\(rule.index + 1)")
                } label: {
                    Image(systemName: "curlybraces")
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .help("以 JSONC 編輯此規則")

                Button(role: .destructive) {
                    Task { await tideway.deleteRule(index: rule.index) }
                } label: {
                    Image(systemName: "trash")
                        .foregroundColor(.red.opacity(0.85))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .help("刪除規則")
                .disabled(tideway.isSyncing)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        )
        .contextMenu {
            Button("編輯規則") {
                editingRuleDraft = TidewayRuleEditorContext(
                    draft: rule.draft,
                    compoundSummary: rule.isCompound ? rule.matchSummary : nil,
                    pointer: rule.pointer
                )
            }
            .disabled(tideway.isSyncing)

            Button("以 JSONC 編輯此規則…") {
                tideway.openFragmentTextEditor(pointer: rule.pointer, title: "規則 #\(rule.index + 1)")
            }

            Divider()

            Button("刪除規則", role: .destructive) {
                Task { await tideway.deleteRule(index: rule.index) }
            }
            .disabled(tideway.isSyncing)
        }
    }

    private var finalRuleRow: some View {
        let finalChoices = policyChoices(including: tideway.projection.finalOutbound)
        return HStack(spacing: 12) {
            Text("FINAL")
                .font(.caption.weight(.bold))
                .foregroundColor(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule().fill(Color.accentColor)
                )

            VStack(alignment: .leading, spacing: 2) {
                Text("FINAL（預設最終規則）")
                    .font(.subheadline.weight(.semibold))
                Text("當連線未命中上方任何規則時，預設走此出站策略")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer()

            Picker("最終預設策略", selection: Binding(
                get: { tideway.projection.finalOutbound },
                set: { newTarget in
                    guard newTarget != tideway.projection.finalOutbound else { return }
                    Task { await tideway.changeFinalOutbound(newTarget) }
                }
            )) {
                ForEach(finalChoices, id: \.self) { target in
                    Text(targetDisplayLabel(target)).tag(target)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(width: 170)
            .disabled(tideway.isSyncing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color.accentColor.opacity(0.08))
    }

    private var filteredRuleSets: [TidewayRuleSetSummary] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return tideway.projection.ruleSets
        }
        return tideway.projection.ruleSets.filter { item in
            item.tag.localizedCaseInsensitiveContains(query)
                || item.sourceDisplay.localizedCaseInsensitiveContains(query)
                || item.format.localizedCaseInsensitiveContains(query)
        }
    }

    private var ruleSetsContent: some View {
        Group {
            if tideway.projection.ruleSets.isEmpty {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "folder.badge.gearshape")
                        .font(.system(size: 36))
                        .foregroundColor(.secondary)
                    Text("尚未匯入任何規則集 (Rule-Set)")
                        .font(.headline)
                    Text("規則集可從遠端 .srs 二進位檔或本機 .json 檔載入，並在分流規則中直接透過 RULE-SET 引用。")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                    Button("新增規則集") {
                        editingRuleSetDraft = TidewayRuleSetDraft()
                    }
                    .buttonStyle(.borderedProminent)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredRuleSets.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 28))
                        .foregroundColor(.secondary)
                    Text("找不到符合「\(searchText)」的規則集")
                        .font(.headline)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(filteredRuleSets) { item in
                            ruleSetRow(item)
                        }
                    }
                    .padding(16)
                }
            }
        }
    }

    private func ruleSetRow(_ item: TidewayRuleSetSummary) -> some View {
        let convertedRecord = tideway.convertedRuleSetRecords[item.tag]
        let isConvertedRemote = convertedRecord != nil
        return HStack(spacing: 12) {
            Text(isConvertedRemote ? "遠端轉譯" : (item.isRemote ? "遠端" : "本地"))
                .font(.caption.weight(.semibold))
                .foregroundColor(isConvertedRemote ? .purple : (item.isRemote ? .blue : .green))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    Capsule().fill((isConvertedRemote ? Color.purple : (item.isRemote ? Color.blue : Color.green)).opacity(0.14))
                )

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(item.tag)
                        .font(.headline)
                    Text(formatLabel(item.format))
                        .font(.caption2.weight(.medium))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color.primary.opacity(0.06))
                        )
                    if let convertedRecord {
                        Text("\(convertedRecord.ruleCount) 條規則")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    } else if item.isRemote && !item.draft.updateInterval.isEmpty {
                        Text("每 \(item.draft.updateInterval) 更新")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    if item.isRemote && !item.draft.downloadDetour.isEmpty {
                        Text("通道：\(item.draft.downloadDetour)")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }

                Text(convertedRecord?.sourceURL ?? item.sourceDisplay)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 6) {
                if isConvertedRemote {
                    Button("立即更新") {
                        Task {
                            _ = await tideway.refreshConvertedRuleSet(tag: item.tag)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(tideway.isSyncing || tideway.isImportingRemoteAsset)
                }

                Button {
                    var draft = item.draft
                    draft.originalTag = item.tag
                    if let convertedRecord {
                        draft.isRemote = true
                        draft.url = convertedRecord.sourceURL
                        draft.downloadDetour = convertedRecord.downloadDetour
                        draft.updateInterval = convertedRecord.updateInterval
                    }
                    editingRuleSetDraft = draft
                } label: {
                    Image(systemName: "pencil")
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .help("編輯規則集")
                .disabled(tideway.isSyncing || tideway.isImportingRemoteAsset)

                Button(role: .destructive) {
                    Task { await tideway.deleteRuleSet(tag: item.tag) }
                } label: {
                    Image(systemName: "trash")
                        .foregroundColor(.red.opacity(0.85))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .help("刪除規則集")
                .disabled(tideway.isSyncing || tideway.isImportingRemoteAsset)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }

    private func ruleKindBadge(_ kind: TidewayRuleKind) -> some View {
        let color = badgeColor(for: kind)
        return Text(kind.rawValue)
            .font(.system(.caption2, design: .monospaced).weight(.semibold))
            .foregroundColor(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(minWidth: 112)
            .background(
                Capsule().fill(color.opacity(0.14))
            )
    }

    private func badgeColor(for kind: TidewayRuleKind) -> Color {
        switch kind {
        case .domainSuffix: return .blue
        case .domainKeyword: return .cyan
        case .domain: return .indigo
        case .ipCIDR: return .purple
        case .processName, .processPath: return .orange
        case .ruleSet: return .green
        case .ipPrivate: return .gray
        case .dstPort: return .teal
        case .protocolMatch: return .brown
        case .compound: return .pink
        }
    }

    private func ruleSubtitle(_ rule: TidewayRuleSummary) -> String? {
        var parts: [String] = []
        if rule.isCompound {
            parts.append("複合條件規則")
        }
        if rule.draft.invert {
            parts.append("反轉條件 (NOT)")
        }
        if rule.draft.actionKind != "route" && rule.draft.actionKind != "reject" {
            parts.append("動作：\(systemActionBadgeTitle(rule.draft.actionKind, fallback: rule.draft.actionKind))")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func systemActionBadgeTitle(_ actionKind: String, fallback: String) -> String {
        switch actionKind {
        case "sniff": return "協議探測 (Sniff)"
        case "resolve": return "DNS 解析 (Resolve)"
        case "hijack-dns": return "劫持 DNS (Hijack DNS)"
        case "reject": return "拒絕連線 (REJECT)"
        default: return fallback
        }
    }

    private func policyChoices(including current: String) -> [String] {
        var targets = tideway.projection.availablePolicyTargets
        for fallback in ["DIRECT", "REJECT"] where !targets.contains(fallback) {
            targets.append(fallback)
        }
        if !current.isEmpty && !targets.contains(current) {
            targets.insert(current, at: 0)
        }
        return targets
    }

    private func targetDisplayLabel(_ target: String) -> String {
        switch target {
        case "DIRECT": return "DIRECT（直連）"
        case "REJECT": return "REJECT（拒絕）"
        default: return target
        }
    }

    private func formatLabel(_ format: String) -> String {
        switch format {
        case "binary": return ".srs (二進位)"
        case "source": return ".json (文字)"
        default: return format
        }
    }
}

private struct TidewayRuleEditorContext: Identifiable {
    let id = UUID()
    let draft: TidewayRuleDraft
    let compoundSummary: String?
    let pointer: String?
}

private struct TidewayRuleSetSheetItem: Identifiable {
    let id = UUID()
    let draft: TidewayRuleSetDraft
}

@MainActor
private struct TidewayRuleEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    @SwiftUI.State private var draft: TidewayRuleDraft
    @SwiftUI.State private var showAdvanced: Bool
    @SwiftUI.State private var isSaving: Bool = false
    @SwiftUI.State private var validationError: String? = nil
    @SwiftUI.State private var showProcessPicker: Bool = false

    private let compoundSummary: String?
    private let rulePointer: String?
    private let availableTargets: [String]
    private let availableRuleSets: [TidewayRuleSetSummary]
    private let onOpenJSONC: (@MainActor (String, String) -> Void)?
    private let onSave: @MainActor (TidewayRuleDraft) async -> String?

    init(
        initialDraft: TidewayRuleDraft,
        compoundSummary: String?,
        rulePointer: String?,
        availableTargets: [String],
        availableRuleSets: [TidewayRuleSetSummary],
        onOpenJSONC: (@MainActor (String, String) -> Void)? = nil,
        onSave: @escaping @MainActor (TidewayRuleDraft) async -> String?
    ) {
        var prepared = initialDraft
        if prepared.index == nil && prepared.kind == .compound && prepared.logicalSubRules.isEmpty {
            prepared.logicalSubRules = [TidewayRuleDraft()]
        }
        self._draft = SwiftUI.State(initialValue: prepared)
        self._showAdvanced = SwiftUI.State(
            initialValue: initialDraft.invert || (initialDraft.actionKind != "route" && initialDraft.actionKind != "reject")
        )
        self.compoundSummary = compoundSummary
        self.rulePointer = rulePointer
        self.availableTargets = availableTargets
        self.availableRuleSets = availableRuleSets
        self.onOpenJSONC = onOpenJSONC
        self.onSave = onSave
    }

    private var selectableKinds: [TidewayRuleKind] {
        TidewayRuleKind.allCases
    }

    private var subRuleKinds: [TidewayRuleKind] {
        TidewayRuleKind.allCases.filter { $0 != .compound }
    }

    private var isEditableLogicalCompound: Bool {
        draft.kind == .compound && (!draft.logicalSubRules.isEmpty || draft.index == nil)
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

    private var isSystemActionWithoutOutbound: Bool {
        draft.actionKind == "sniff" || draft.actionKind == "resolve" || draft.actionKind == "hijack-dns"
    }

    private var isValid: Bool {
        switch draft.kind {
        case .ipPrivate:
            return true
        case .compound:
            if isEditableLogicalCompound {
                return !draft.logicalSubRules.isEmpty && draft.logicalSubRules.allSatisfy { sub in
                    sub.kind == .ipPrivate || !sub.matchValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }
            }
            return true
        default:
            return !draft.matchValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(draft.index == nil ? "新增分流規則" : "編輯分流規則")
                    .font(.title3.weight(.semibold))
                Spacer()
                if let rulePointer, let index = draft.index, let onOpenJSONC {
                    Button {
                        onOpenJSONC(rulePointer, "規則 #\(index + 1)")
                    } label: {
                        Label("以 JSONC 編輯…", systemImage: "curlybraces")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(18)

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
                Section("1. 規則類型") {
                    Picker("比對方式", selection: $draft.kind) {
                        ForEach(selectableKinds) { kind in
                            Text("\(kind.displayName) (\(kind.rawValue))").tag(kind)
                        }
                    }
                    .disabled(draft.kind == .compound && draft.index != nil && draft.logicalSubRules.isEmpty)
                    .onChange(of: draft.kind) { newKind in
                        if newKind == .compound && draft.logicalSubRules.isEmpty && draft.index == nil {
                            draft.logicalSubRules = [TidewayRuleDraft()]
                        }
                    }
                }

                Section("2. 匹配內容") {
                    if draft.kind == .ipPrivate {
                        Label("私有網路 / 區域網 IP 規則無需填寫匹配內容。", systemImage: "checkmark.circle")
                            .foregroundColor(.secondary)
                    } else if draft.kind == .compound {
                        if isEditableLogicalCompound {
                            Picker("複合條件邏輯", selection: $draft.logicalMode) {
                                Text("全部符合 (AND)").tag("and")
                                Text("任一符合 (OR)").tag("or")
                            }
                            .pickerStyle(.segmented)

                            VStack(spacing: 8) {
                                ForEach(draft.logicalSubRules.indices, id: \.self) { idx in
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack(spacing: 8) {
                                            Picker("條件 #\(idx + 1)", selection: $draft.logicalSubRules[idx].kind) {
                                                ForEach(subRuleKinds) { k in
                                                    Text(k.rawValue).tag(k)
                                                }
                                            }
                                            .labelsHidden()
                                            .frame(width: 145)

                                            if draft.logicalSubRules[idx].kind == .ipPrivate {
                                                Text("私有 / 區域網 IP")
                                                    .font(.caption)
                                                    .foregroundColor(.secondary)
                                                    .frame(maxWidth: .infinity, alignment: .leading)
                                            } else {
                                                TextField(
                                                    matchPlaceholder(for: draft.logicalSubRules[idx].kind),
                                                    text: $draft.logicalSubRules[idx].matchValue
                                                )
                                                .textFieldStyle(.roundedBorder)
                                            }

                                            Toggle("NOT", isOn: $draft.logicalSubRules[idx].invert)
                                                .toggleStyle(.checkbox)

                                            Button(role: .destructive) {
                                                draft.logicalSubRules.remove(at: idx)
                                            } label: {
                                                Image(systemName: "minus.circle")
                                                    .foregroundStyle(.red)
                                            }
                                            .buttonStyle(.borderless)
                                            .disabled(draft.logicalSubRules.count <= 1)
                                        }
                                    }
                                    .padding(8)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.04)))
                                }

                                HStack {
                                    Button {
                                        draft.logicalSubRules.append(TidewayRuleDraft())
                                    } label: {
                                        Label("新增子條件", systemImage: "plus.circle")
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    Spacer()
                                }
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(compoundSummary ?? draft.matchValue)
                                    .font(.system(.callout, design: .monospaced))
                                Text("此複合規則包含巢狀或進階欄位，上方表格將保留原有條件結構，或點擊右上角「以 JSONC 編輯…」直接編修完整物件。")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                    } else {
                        HStack(spacing: 8) {
                            TextField(matchPlaceholder(for: draft.kind), text: $draft.matchValue)
                                .textFieldStyle(.roundedBorder)
                                .onChange(of: draft.matchValue) { newValue in
                                    let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                                    if let explicit = draft.explicitMatchItems {
                                        let cleanedJoined = explicit
                                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                                            .filter { !$0.isEmpty }
                                            .joined(separator: ", ")
                                        if cleanedJoined != trimmed {
                                            draft.explicitMatchItems = nil
                                        }
                                    }
                                }
                            if draft.kind == .processName || draft.kind == .processPath {
                                Button("從 App 或執行中程序選取…") {
                                    showProcessPicker = true
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }

                        if draft.kind == .ruleSet {
                            if availableRuleSets.isEmpty {
                                Text("目前尚未建立規則集，可直接輸入名稱或先於「規則集」分頁新增。")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            } else {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("快速點選現有規則集：")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 6) {
                                            ForEach(availableRuleSets) { item in
                                                let selected = draft.matchValue == item.tag
                                                Button {
                                                    draft.matchValue = item.tag
                                                } label: {
                                                    Text(item.tag)
                                                        .font(.caption.weight(.medium))
                                                        .padding(.horizontal, 10)
                                                        .padding(.vertical, 4)
                                                        .background(
                                                            Capsule().fill(selected ? Color.accentColor : Color.primary.opacity(0.08))
                                                        )
                                                        .foregroundColor(selected ? .white : .primary)
                                                }
                                                .buttonStyle(.plain)
                                            }
                                        }
                                    }
                                }
                            }
                        } else {
                            Text(matchHelperText(for: draft.kind))
                                .font(.caption)
                                .foregroundColor(.secondary)

                            if draft.kind == .processName {
                                processNameModePreview(draft.matchValue, explicitItems: draft.explicitMatchItems)
                            }
                        }
                    }
                }

                Section("3. 目標策略") {
                    if isSystemActionWithoutOutbound {
                        Text("已選擇系統動作（\(draft.actionKind)），不需要指定出站策略。")
                            .font(.callout)
                            .foregroundColor(.secondary)
                    } else {
                        Picker("命中後交由", selection: $draft.targetPolicy) {
                            ForEach(targetChoices, id: \.self) { target in
                                Text(target).tag(target)
                            }
                        }
                    }
                }

                DisclosureGroup("進階選項", isExpanded: $showAdvanced) {
                    Toggle("反轉條件 (符合此條件以外的所有流量)", isOn: $draft.invert)

                    Picker("動作類型", selection: $draft.actionKind) {
                        Text("路由至目標策略 (route)").tag("route")
                        Text("直接拒絕連線 (reject)").tag("reject")
                        Text("協議探測 (sniff)").tag("sniff")
                        Text("DNS 解析 (resolve)").tag("resolve")
                        Text("劫持 DNS (hijack-dns)").tag("hijack-dns")
                    }
                    .onChange(of: draft.actionKind) { newAction in
                        if newAction == "reject" {
                            draft.targetPolicy = "REJECT"
                        } else if newAction == "route" && draft.targetPolicy.isEmpty {
                            draft.targetPolicy = targetChoices.first ?? "Proxy"
                        }
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Spacer()
                Button("取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(isSaving ? "套用中…" : "完成") {
                    validationError = nil
                    isSaving = true
                    var sanitized = draft
                    sanitized.matchValue = sanitized.matchValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    for idx in sanitized.logicalSubRules.indices {
                        sanitized.logicalSubRules[idx].matchValue = sanitized.logicalSubRules[idx].matchValue
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                    }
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
                .disabled(!isValid || isSaving)
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 560, height: 530)
        .sheet(isPresented: $showProcessPicker) {
            TidewayProcessPickerSheet(ruleKind: draft.kind) { chosenValue in
                draft.appendPickedProcessMatchItem(chosenValue)
            }
        }
    }

    private func matchPlaceholder(for kind: TidewayRuleKind) -> String {
        switch kind {
        case .domainSuffix: return "例如：example.com 或 apple.com"
        case .domainKeyword: return "例如：google 或 openai"
        case .domain: return "例如：api.example.com"
        case .ipCIDR: return "例如：192.168.0.0/16 或 8.8.8.8/32"
        case .ipPrivate: return ""
        case .processName: return "例如：Safari、Google Chrome* 或 /Applications/Safari.app/"
        case .processPath: return "完整可執行檔路徑"
        case .dstPort: return "例如：443 或 80,443"
        case .protocolMatch: return "例如：quic 或 bittorrent"
        case .ruleSet: return "輸入或點選規則集名稱"
        case .compound: return ""
        }
    }

    private func matchHelperText(for kind: TidewayRuleKind) -> String {
        switch kind {
        case .domainSuffix: return "支援多個網域後綴時可用逗號分隔。"
        case .domainKeyword: return "網域名稱包含關鍵字即命中，可用逗號分隔多組關鍵字。"
        case .domain: return "僅完全符合指定網域名稱時命中。"
        case .ipCIDR: return "支援 IPv4 與 IPv6 CIDR 網段，可用逗號分隔。"
        case .processName: return "支援三種應用程式比對模式：1) 執行檔名與 * / ? 萬用字元（如 Google Chrome*、c?rl）；2) 以 / 開頭的完整可執行檔路徑（如 /usr/bin/curl）；3) 以 / 開頭並以 / 結尾的 .app 套件前綴（如 /Applications/Safari.app/，同時涵蓋內部 Helper）。"
        case .processPath: return "依程式二進位檔案完整路徑比對（須以 / 開頭）。"
        case .dstPort: return "依目標連線埠號或範圍比對，支援逗號分隔與 port1:port2。"
        case .protocolMatch: return "依協定探測識別出的協定名稱比對（需搭配 Sniff）。"
        case .ipPrivate, .ruleSet, .compound: return ""
        }
    }

    @ViewBuilder
    private func processNameModePreview(_ rawValue: String, explicitItems: [String]? = nil) -> some View {
        if let preview = TidewayRulesPage.processNameModePreview(rawValue, explicitItems: explicitItems) {
            VStack(alignment: .leading, spacing: 4) {
                Label(
                    preview.summary,
                    systemImage: preview.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                )
                .font(.caption2)
                .foregroundColor(preview.isError ? .orange : .secondary)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            )
        }
    }
}

private struct TidewayRuleSetPresetTemplate {
    let title: String
    let tag: String
    let url: String
    let format: String
    let suggestedPolicy: String
}

@MainActor
private struct TidewayRuleSetEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    @SwiftUI.State private var draft: TidewayRuleSetDraft
    @SwiftUI.State private var isSaving: Bool = false
    @SwiftUI.State private var validationError: String? = nil
    @SwiftUI.State private var autoCreateRule: Bool = false
    @SwiftUI.State private var autoRulePolicy: String = "Proxy"

    private let availableTargets: [String]
    private let onSave: @MainActor (TidewayRuleSetDraft, String?) async -> String?

    private static let presetTemplates: [TidewayRuleSetPresetTemplate] = [
        .init(title: "Steam 遊戲平台", tag: "steam", url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/steam.srs", format: "binary", suggestedPolicy: "DIRECT"),
        .init(title: "PlayStation (PSN)", tag: "playstation", url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/playstation.srs", format: "binary", suggestedPolicy: "Proxy"),
        .init(title: "Nintendo (Switch)", tag: "nintendo", url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/nintendo.srs", format: "binary", suggestedPolicy: "Proxy"),
        .init(title: "Apple 服務", tag: "apple", url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/apple.srs", format: "binary", suggestedPolicy: "DIRECT"),
        .init(title: "AI 服務 (OpenAI / Claude / Gemini)", tag: "ai-services", url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/category-ai-!cn.srs", format: "binary", suggestedPolicy: "Proxy"),
        .init(title: "CN 直連 (中國大陸網域)", tag: "cn-direct", url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/cn.srs", format: "binary", suggestedPolicy: "DIRECT"),
        .init(title: "廣告攔截 (Ads)", tag: "ad-block", url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/category-ads-all.srs", format: "binary", suggestedPolicy: "REJECT")
    ]

    init(
        initialDraft: TidewayRuleSetDraft,
        availableTargets: [String],
        onSave: @escaping @MainActor (TidewayRuleSetDraft, String?) async -> String?
    ) {
        self._draft = SwiftUI.State(initialValue: initialDraft)
        self.availableTargets = availableTargets
        self._autoRulePolicy = SwiftUI.State(initialValue: availableTargets.first ?? "Proxy")
        self.onSave = onSave
    }

    private var downloadChannelChoices: [String] {
        var choices: [String] = []
        for target in availableTargets where target != "DIRECT" && target != "REJECT" {
            if !choices.contains(target) {
                choices.append(target)
            }
        }
        return choices
    }

    private var rulePolicyChoices: [String] {
        var list = availableTargets
        for fallback in ["DIRECT", "REJECT"] where !list.contains(fallback) {
            list.append(fallback)
        }
        return list
    }

    private var isValid: Bool {
        let hasTag = !draft.tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasSource = draft.isRemote
            ? !draft.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            : !draft.path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return hasTag && hasSource
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(draft.originalTag == nil ? "新增規則集" : "編輯規則集")
                    .font(.title3.weight(.semibold))
                Spacer()
                if draft.originalTag == nil {
                    Menu("常用遊戲／分流範本…") {
                        ForEach(Self.presetTemplates, id: \.tag) { tpl in
                            Button(tpl.title) {
                                draft.tag = tpl.tag
                                draft.isRemote = true
                                draft.format = tpl.format
                                draft.url = tpl.url
                                autoCreateRule = true
                                if rulePolicyChoices.contains(tpl.suggestedPolicy) {
                                    autoRulePolicy = tpl.suggestedPolicy
                                }
                            }
                        }
                    }
                    .controlSize(.small)
                }
            }
            .padding(18)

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
                Section("基本資訊") {
                    TextField("規則集標籤（例如：geosite-cn）", text: $draft.tag)
                    Picker("來源類型", selection: $draft.isRemote) {
                        Text("遠端下載 (.srs / .json / .txt / .list / YAML)").tag(true)
                        Text("本機檔案").tag(false)
                    }
                    .pickerStyle(.segmented)

                    Picker("目標格式", selection: $draft.format) {
                        Text("二進位規則集 (.srs / binary)").tag("binary")
                        Text("文字規則集 (.json / source，純文字與 YAML 自動轉譯)").tag("source")
                    }
                }

                Section(draft.isRemote ? "遠端位址與下載通道" : "本機檔案路徑") {
                    if draft.isRemote {
                        TextField("https://example.com/ruleset.srs 或 .list / .txt / .yaml", text: $draft.url)
                        Picker("下載通道 (http_client.detour)", selection: $draft.downloadDetour) {
                            Text("預設代理（自動選擇）").tag("")
                            Text("直連 (DIRECT)").tag("DIRECT")
                            ForEach(downloadChannelChoices, id: \.self) { target in
                                Text("經由：\(target)").tag(target)
                            }
                        }
                        Picker("自動更新頻率", selection: $draft.updateInterval) {
                            Text("每 1 小時 (1h)").tag("1h")
                            Text("每 6 小時 (6h)").tag("6h")
                            Text("每 12 小時 (12h)").tag("12h")
                            Text("每 1 天 (1d)").tag("1d")
                            Text("每 7 天 (7d)").tag("7d")
                        }
                        Text("保存前會自動預檢下載內容；若為 .txt / .list / Clash YAML (payload:)，將自動無損轉譯為 sing-box v3 JSON。")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    } else {
                        HStack {
                            TextField("本機規則集檔案路徑 (.srs / .json / .txt / .list / .yaml)", text: $draft.path)
                            Button("瀏覽…") {
                                pickLocalRuleSetFile()
                            }
                        }
                    }
                }

                if draft.originalTag == nil {
                    Section("分流連動") {
                        Toggle("同時建立分流規則並指定策略", isOn: $autoCreateRule)
                        if autoCreateRule {
                            Picker("命中此規則集交由", selection: $autoRulePolicy) {
                                ForEach(rulePolicyChoices, id: \.self) { target in
                                    Text(target).tag(target)
                                }
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                if isSaving {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在預檢並轉譯規則集…")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button("取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(isSaving ? "預檢儲存中…" : "完成") {
                    validationError = nil
                    isSaving = true
                    var sanitized = draft
                    sanitized.tag = sanitized.tag.trimmingCharacters(in: .whitespacesAndNewlines)
                    sanitized.url = sanitized.url.trimmingCharacters(in: .whitespacesAndNewlines)
                    sanitized.path = sanitized.path.trimmingCharacters(in: .whitespacesAndNewlines)
                    let policyToCreate = (draft.originalTag == nil && autoCreateRule) ? autoRulePolicy : nil
                    Task {
                        let errorMessage = await onSave(sanitized, policyToCreate)
                        isSaving = false
                        if let errorMessage {
                            validationError = errorMessage
                        } else {
                            dismiss()
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!isValid || isSaving)
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 540, height: 500)
    }

    private func pickLocalRuleSetFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        var types: [UTType] = [.json, .plainText]
        for ext in ["srs", "list", "yaml", "yml"] {
            if let ut = UTType(filenameExtension: ext) {
                types.append(ut)
            }
        }
        panel.allowedContentTypes = types
        if panel.runModal() == .OK, let url = panel.url {
            draft.path = url.path
            let ext = url.pathExtension.lowercased()
            if ext == "srs" {
                draft.format = "binary"
            } else {
                draft.format = "source"
            }
            if draft.tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                draft.tag = url.deletingPathExtension().lastPathComponent
            }
        }
    }
}
