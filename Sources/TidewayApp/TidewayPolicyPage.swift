import AppKit
import SwiftUI
import UniformTypeIdentifiers
import TidewayCore
import TidewayNativeTransport
import TidewayNativeUI

private typealias PolicyViewState<Value> = SwiftUI.State<Value>

private enum PolicyManagementSection: String, CaseIterable, Identifiable {
    case nodes = "代理節點清單"
    case subscriptions = "訂閱來源"
    var id: String { rawValue }
}

private struct NodeEditorSession: Identifiable {
    let id = UUID()
    let draft: TidewayProxyNodeDraft
    let isNew: Bool
}

private struct PolicyGroupEditorSession: Identifiable {
    let id = UUID()
    let draft: TidewayPolicyGroupDraft
    let isNew: Bool
}

private enum ConnectivityDetailTarget: Equatable {
    case groupMember(groupTag: String, memberTag: String)
    case node(tag: String)
}

@MainActor
struct TidewayPolicyPage: View {
    @ObservedObject var workspace: NativeAppWorkspace
    @ObservedObject var tideway: TidewayConfigCoordinator

    @PolicyViewState private var section: PolicyManagementSection = .nodes
    @PolicyViewState private var searchText: String = ""
    @PolicyViewState private var subName: String = ""
    @PolicyViewState private var subSource: String = ""
    @PolicyViewState private var nodeEditorSession: NodeEditorSession? = nil
    @PolicyViewState private var groupEditorSession: PolicyGroupEditorSession? = nil
    @PolicyViewState private var showTestSettingsPopover: Bool = false
    @PolicyViewState private var detailTarget: ConnectivityDetailTarget? = nil
    @PolicyViewState private var editingExcludeSubID: UUID? = nil
    @PolicyViewState private var editingExcludeText: String = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                policyGroupsSection
                Divider()
                nodesAndSubscriptionsSection
            }
            .padding(24)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(item: $nodeEditorSession) { session in
            TidewayNodeEditorSheet(
                tideway: tideway,
                initialDraft: session.draft,
                isNew: session.isNew
            ) {
                nodeEditorSession = nil
            }
        }
        .sheet(item: $groupEditorSession) { session in
            TidewayPolicyGroupEditorSheet(
                tideway: tideway,
                initialDraft: session.draft,
                isNew: session.isNew
            ) {
                groupEditorSession = nil
            }
        }
    }

    // MARK: - Policy Groups Grid

    private var policyGroupsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("策略組")
                        .font(.title2.bold())
                    Text("即時切換節點或觸發延遲測速，變更將自動保存並套用。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    groupEditorSession = PolicyGroupEditorSession(draft: TidewayPolicyGroupDraft(), isNew: true)
                } label: {
                    Label("新增策略組", systemImage: "plus")
                }
                .disabled(tideway.isSyncing || workspace.busy)
                .accessibilityIdentifier("tideway-add-policy-group")
            }

            if tideway.projection.policyGroups.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("尚未建立任何策略組")
                        .font(.headline)
                    Text("點擊右上方「新增策略組」即可建立手動選擇、自動測速或主備容災分流群組。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 12))
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 360), spacing: 14)],
                    alignment: .leading,
                    spacing: 14
                ) {
                    ForEach(tideway.projection.policyGroups) { group in
                        policyGroupCard(group)
                    }
                }
            }
        }
    }

    private func policyGroupBadgeColor(_ kind: TidewayPolicyGroupKind) -> Color {
        switch kind {
        case .selector: return .blue
        case .urltest: return .purple
        case .fallback: return .orange
        }
    }

    private func policyGroupCard(_ group: TidewayPolicyGroupSummary) -> some View {
        let liveGroup = workspace.runtime.observation.groups.first(where: { $0.tag == group.tag })
        let activeMember: String? = {
            if group.kind == .selector {
                return group.defaultMember ?? liveGroup?.selected ?? group.members.first
            }
            return liveGroup?.selected ?? group.defaultMember ?? group.members.first
        }()
        let isTestingThisGroup = tideway.isTestingGroup(group.tag)
        let kindColor = policyGroupBadgeColor(group.kind)
        let pinnedMember = group.kind == .fallback ? tideway.effectivePinnedMember(for: group.tag) : nil
        let activeMemberIndex = activeMember.flatMap { group.members.firstIndex(of: $0) }

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(group.tag)
                    .font(.headline)
                    .lineLimit(1)
                Text(group.kind.displayName)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(kindColor.opacity(0.14))
                    .foregroundStyle(kindColor)
                    .clipShape(Capsule())

                if let rule = tideway.filterRule(for: group.tag), rule.mode != .manual {
                    Text(rule.mode.badgeText)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.teal.opacity(0.16))
                        .foregroundStyle(Color.teal)
                        .clipShape(Capsule())
                        .help("動態歸組規則：\(rule.includePattern)")
                }

                Spacer(minLength: 4)

                Button {
                    if isTestingThisGroup {
                        tideway.cancelConnectivityTests()
                    } else {
                        Task {
                            await tideway.testPolicyGroup(group.tag)
                        }
                    }
                } label: {
                    if isTestingThisGroup {
                        HStack(spacing: 4) {
                            ProgressView()
                                .controlSize(.mini)
                            Text("取消")
                                .font(.caption.weight(.medium))
                        }
                    } else {
                        Label("測速", systemImage: "bolt.fill")
                            .font(.caption.weight(.medium))
                    }
                }
                .buttonStyle(.bordered)
                .tint(isTestingThisGroup ? .orange : nil)
                .controlSize(.small)
                .disabled(!isTestingThisGroup && (!tideway.isEngineRunning || tideway.isSyncing))
                .help(isTestingThisGroup ? "取消進行中的策略組測速" : (tideway.isEngineRunning ? "測試此策略組內所有節點延遲" : "啟動代理後即可測速"))

                Button {
                    groupEditorSession = PolicyGroupEditorSession(draft: group.draft, isNew: false)
                } label: {
                    Image(systemName: "pencil")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("編輯策略組")

                if group.tag != "Proxy" {
                    Button {
                        Task {
                            await tideway.deletePolicyGroup(tag: group.tag)
                        }
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(tideway.isSyncing)
                    .help("刪除策略組")
                }
            }

            if group.kind == .fallback {
                HStack(spacing: 8) {
                    if let pinned = pinnedMember {
                        HStack(spacing: 4) {
                            Image(systemName: "pin.fill")
                                .font(.caption2)
                            Text("已手動鎖定 · \(pinned)")
                                .font(.caption2.weight(.semibold))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.orange.opacity(0.16))
                        .foregroundStyle(Color.orange)
                        .clipShape(Capsule())

                        Button("恢復自動主備") {
                            Task {
                                await tideway.unpinFallbackGroup(group.tag)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(tideway.isSyncing)
                        .accessibilityIdentifier("tideway-fallback-unpin-\(group.tag)")
                    } else if let activeIdx = activeMemberIndex {
                        let isPrimary = activeIdx == 0
                        HStack(spacing: 4) {
                            Image(systemName: isPrimary ? "checkmark.shield.fill" : "arrow.triangle.branch")
                                .font(.caption2)
                            Text(isPrimary ? "主用中 · #1" : "備援接管 · #\(activeIdx + 1)")
                                .font(.caption2.weight(.semibold))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background((isPrimary ? Color.green : Color.orange).opacity(0.15))
                        .foregroundStyle(isPrimary ? Color.green : Color.orange)
                        .clipShape(Capsule())
                    }

                    Spacer(minLength: 4)

                    if group.draft.maxDelay > 0 {
                        Text("延遲上限 \(group.draft.maxDelay)ms")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if group.members.isEmpty {
                Text("此策略組目前沒有成員節點")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 150), spacing: 8)],
                    alignment: .leading,
                    spacing: 8
                ) {
                    ForEach(Array(group.members.enumerated()), id: \.element) { idx, member in
                        let isSelected = activeMember == member
                        let liveItem = liveGroup?.items.first(where: { $0.tag == member })
                        memberCapsule(
                            groupTag: group.tag,
                            groupKind: group.kind,
                            memberIndex: idx,
                            memberTag: member,
                            isSelected: isSelected,
                            isPinned: pinnedMember == member,
                            liveItem: liveItem
                        )
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func memberCapsule(
        groupTag: String,
        groupKind: TidewayPolicyGroupKind,
        memberIndex: Int,
        memberTag: String,
        isSelected: Bool,
        isPinned: Bool,
        liveItem: NativeAPIGroupItem?
    ) -> some View {
        let nodeResult = tideway.nodeTestResults[memberTag]
        let isTestingMember = tideway.testingNodeTags.contains(memberTag)
        let badge = TidewayConnectivityDisplay.badge(
            result: nodeResult,
            observedItem: liveItem,
            isTesting: isTestingMember
        )

        return Button {
            Task {
                await tideway.selectNodeInGroup(groupTag: groupTag, memberTag: memberTag)
            }
        } label: {
            HStack(spacing: 6) {
                if isPinned {
                    Image(systemName: "pin.fill")
                        .font(.caption)
                        .foregroundStyle(Color.orange)
                } else if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                }
                if groupKind == .fallback {
                    Text(memberIndex == 0 ? "#1 主" : "#\(memberIndex + 1)")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background((memberIndex == 0 ? Color.orange : Color.secondary).opacity(0.16))
                        .foregroundStyle(memberIndex == 0 ? Color.orange : Color.secondary)
                        .clipShape(Capsule())
                }
                Text(memberTag)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                if isTestingMember {
                    ProgressView()
                        .controlSize(.mini)
                        .frame(width: 12, height: 12)
                } else {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(badge.dotColor)
                            .frame(width: 6, height: 6)
                        if !badge.text.isEmpty {
                            Text(badge.text)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(badge.textColor)
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isPinned
                          ? Color.orange.opacity(0.16)
                          : (isSelected ? Color.accentColor.opacity(0.15) : Color(nsColor: .windowBackgroundColor).opacity(0.7)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isPinned
                            ? Color.orange.opacity(0.75)
                            : (isSelected ? Color.accentColor.opacity(0.65) : Color.primary.opacity(0.08)), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .disabled(tideway.isSyncing)
        .help(groupKind == .fallback
              ? (isPinned ? "點擊解除臨時鎖定，恢復自動主備" : "點擊臨時鎖定此節點（僅記憶體生效，不修改主備順序）；\(badge.tooltip)")
              : badge.tooltip)
        .contextMenu {
            Button("測試此節點連通性") {
                Task {
                    await tideway.testNodeConnectivity(memberTag)
                }
            }
            .disabled(!tideway.isEngineRunning || tideway.isSyncing || isTestingMember)

            Button("查看連通性詳情") {
                detailTarget = .groupMember(groupTag: groupTag, memberTag: memberTag)
            }

            Divider()

            if groupKind == .fallback {
                Button("設為 #1 主節點") {
                    Task {
                        await tideway.promoteMemberToPrimary(groupTag: groupTag, memberTag: memberTag)
                    }
                }
                .disabled(memberIndex == 0 || tideway.isSyncing)

                if isPinned {
                    Button("解除臨時鎖定") {
                        Task {
                            await tideway.unpinFallbackGroup(groupTag)
                        }
                    }
                    .disabled(tideway.isSyncing)
                } else {
                    Button("臨時鎖定此節點") {
                        Task {
                            await tideway.selectNodeInGroup(groupTag: groupTag, memberTag: memberTag)
                        }
                    }
                    .disabled(!tideway.isEngineRunning || tideway.isSyncing)
                }
            } else {
                Button("切換到此節點") {
                    Task {
                        await tideway.selectNodeInGroup(groupTag: groupTag, memberTag: memberTag)
                    }
                }
                .disabled(tideway.isSyncing)
            }
        }
        .popover(
            isPresented: Binding(
                get: { detailTarget == .groupMember(groupTag: groupTag, memberTag: memberTag) },
                set: { isPresented in
                    if !isPresented, detailTarget == .groupMember(groupTag: groupTag, memberTag: memberTag) {
                        detailTarget = nil
                    }
                }
            ),
            arrowEdge: .bottom
        ) {
            TidewayNodeConnectivityDetailPopover(
                nodeTag: memberTag,
                result: nodeResult,
                observedItem: liveItem,
                isTesting: isTestingMember,
                isEngineRunning: tideway.isEngineRunning
            ) {
                Task {
                    await tideway.testNodeConnectivity(memberTag)
                }
            }
        }
    }

    // MARK: - Nodes & Subscriptions

    private var nodesAndSubscriptionsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Picker("", selection: $section) {
                    ForEach(PolicyManagementSection.allCases) { item in
                        let count = item == .nodes ? tideway.projection.nodes.count : tideway.managedSubscriptions.count
                        Text("\(item.rawValue) (\(count))").tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 280)

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("搜尋節點、伺服器或訂閱…", text: $searchText)
                        .textFieldStyle(.plain)
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color(nsColor: .controlBackgroundColor))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .frame(maxWidth: 260)

                Spacer()

                Button {
                    Task {
                        await tideway.refreshAllSubscriptions()
                    }
                } label: {
                    Label("更新全部訂閱", systemImage: "arrow.clockwise")
                }
                .disabled(tideway.managedSubscriptions.isEmpty || tideway.isSyncing)

                Button {
                    Task {
                        await tideway.importNodesFromClipboard()
                    }
                } label: {
                    Label("從剪貼簿匯入", systemImage: "doc.on.clipboard")
                }
                .disabled(tideway.isSyncing || workspace.busy)
                .accessibilityIdentifier("tideway-import-clipboard")

                Button {
                    nodeEditorSession = NodeEditorSession(draft: TidewayProxyNodeDraft(), isNew: true)
                } label: {
                    Label("新增節點", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .disabled(tideway.isSyncing || workspace.busy)
                .accessibilityIdentifier("tideway-add-node")
            }

            if section == .nodes {
                nodesConnectivityToolbar
                nodesListView
            } else {
                subscriptionsManagementView
            }
        }
    }

    private var nodesConnectivityToolbar: some View {
        let hostLabel = URL(string: tideway.connectivitySettings.effectiveTestURL)?.host
            ?? tideway.connectivitySettings.effectiveTestURL

        return HStack(spacing: 10) {
            if tideway.isBatchTestingNodes {
                let progress = tideway.batchTestProgress
                let progressText = progress.map { "停止測試 (\($0.completed)/\($0.total))" } ?? "停止測試"
                Button {
                    tideway.cancelConnectivityTests()
                } label: {
                    HStack(spacing: 5) {
                        ProgressView()
                            .controlSize(.mini)
                        Text(progressText)
                    }
                }
                .buttonStyle(.bordered)
                .tint(.orange)
                .controlSize(.small)
                .help("取消進行中的批量連通性測試")
                .accessibilityIdentifier("tideway-nodes-stop-test")
            } else {
                Button {
                    Task {
                        await tideway.testAllNodesConnectivity()
                    }
                } label: {
                    Label("測試全部", systemImage: "bolt.fill")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!tideway.isEngineRunning || tideway.projection.nodes.isEmpty || tideway.isSyncing)
                .help(tideway.isEngineRunning ? "使用雙輪測速測試全部代理節點" : "啟動代理核心後即可測試")
                .accessibilityIdentifier("tideway-nodes-test-all")
            }

            Button {
                showTestSettingsPopover = true
            } label: {
                Label("測試設定", systemImage: "slider.horizontal.3")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("設定測速網址與單節點逾時時間")
            .popover(isPresented: $showTestSettingsPopover, arrowEdge: .bottom) {
                TidewayConnectivitySettingsPopover(tideway: tideway) {
                    showTestSettingsPopover = false
                }
            }
            .accessibilityIdentifier("tideway-nodes-test-settings")

            Toggle(isOn: $tideway.connectivitySettings.sortNodesByLatency) {
                Label("按延遲排序", systemImage: "arrow.up.arrow.down")
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .help("依連通性純延遲升冪排序（失敗／逾時與未測試排在後方）")
            .accessibilityIdentifier("tideway-nodes-sort-latency")

            Spacer()

            Text("\(hostLabel) · 逾時 \(tideway.connectivitySettings.clampedTimeoutSeconds)s")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var filteredNodes: [TidewayProxyNodeSummary] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching: [TidewayProxyNodeSummary]
        if query.isEmpty {
            matching = tideway.projection.nodes
        } else {
            matching = tideway.projection.nodes.filter { node in
                node.tag.localizedCaseInsensitiveContains(query)
                    || node.protocolBadge.localizedCaseInsensitiveContains(query)
                    || node.type.localizedCaseInsensitiveContains(query)
                    || node.endpointSummary.localizedCaseInsensitiveContains(query)
            }
        }
        guard tideway.connectivitySettings.sortNodesByLatency else {
            return matching
        }
        return TidewayConnectivityDisplay.sortNodes(matching, results: tideway.nodeTestResults)
    }

    private var nodesListView: some View {
        let items = filteredNodes
        return Group {
            if items.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(tideway.projection.nodes.isEmpty ? "尚無代理節點" : "找不到符合條件的節點")
                        .font(.headline)
                    Text(tideway.projection.nodes.isEmpty ? "點擊「新增節點」或「從剪貼簿匯入」，或切換至「訂閱來源」匯入全格式訂閱。" : "請嘗試清除或變更搜尋關鍵字。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 12))
            } else {
                VStack(spacing: 8) {
                    ForEach(items) { node in
                        nodeRow(node)
                    }
                }
            }
        }
    }

    private func nodeRow(_ node: TidewayProxyNodeSummary) -> some View {
        let nodeResult = tideway.nodeTestResults[node.tag]
        let observedItem = workspace.runtime.observation.groups
            .flatMap(\.items)
            .first(where: { $0.tag == node.tag && $0.time > 0 })
        let isTesting = tideway.testingNodeTags.contains(node.tag)
        let badge = TidewayConnectivityDisplay.badge(
            result: nodeResult,
            observedItem: observedItem,
            isTesting: isTesting,
            untestedLabel: "未測試"
        )

        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(node.tag)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(node.protocolBadge)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(protocolBadgeColor(node.type).opacity(0.14))
                        .foregroundStyle(protocolBadgeColor(node.type))
                        .clipShape(Capsule())

                    if let tls = node.tlsBadge {
                        Text(tls)
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.14))
                            .foregroundStyle(.green)
                            .clipShape(Capsule())
                    }
                }
                Text(node.endpointSummary)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            Button {
                detailTarget = .node(tag: node.tag)
            } label: {
                HStack(spacing: 5) {
                    if badge.isTesting {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Circle()
                            .fill(badge.dotColor)
                            .frame(width: 7, height: 7)
                    }
                    Text(badge.text)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(badge.textColor)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(badge.dotColor.opacity(0.10))
                .overlay(
                    Capsule()
                        .stroke(badge.dotColor.opacity(0.24), lineWidth: 1)
                )
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(badge.tooltip)
            .popover(
                isPresented: Binding(
                    get: { detailTarget == .node(tag: node.tag) },
                    set: { isPresented in
                        if !isPresented, detailTarget == .node(tag: node.tag) {
                            detailTarget = nil
                        }
                    }
                ),
                arrowEdge: .leading
            ) {
                TidewayNodeConnectivityDetailPopover(
                    nodeTag: node.tag,
                    result: nodeResult,
                    observedItem: observedItem,
                    isTesting: isTesting,
                    isEngineRunning: tideway.isEngineRunning
                ) {
                    Task {
                        await tideway.testNodeConnectivity(node.tag)
                    }
                }
            }

            Button {
                Task {
                    await tideway.testNodeConnectivity(node.tag)
                }
            } label: {
                if isTesting {
                    ProgressView()
                        .controlSize(.mini)
                        .frame(width: 12, height: 12)
                } else {
                    Image(systemName: "bolt.fill")
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!tideway.isEngineRunning || tideway.isSyncing || isTesting)
            .help(tideway.isEngineRunning ? "測試此節點連通性" : "啟動代理後即可測試")

            if let draft = node.draft {
                Button("編輯") {
                    nodeEditorSession = NodeEditorSession(draft: draft, isNew: false)
                }
                .controlSize(.small)
                .disabled(tideway.isSyncing)
            } else {
                Button("以 JSONC 編輯…") {
                    tideway.openFragmentTextEditor(pointer: node.pointer, title: "節點 \(node.tag)")
                }
                .controlSize(.small)
            }

            Button {
                Task {
                    await tideway.deleteProxyNode(tag: node.tag)
                }
            } label: {
                Image(systemName: "trash")
                    .foregroundStyle(.red)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(tideway.isSyncing)
            .help("刪除節點")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .contextMenu {
            Button("測試連通性") {
                Task {
                    await tideway.testNodeConnectivity(node.tag)
                }
            }
            .disabled(!tideway.isEngineRunning || tideway.isSyncing || isTesting)

            Button("查看連通性詳情") {
                detailTarget = .node(tag: node.tag)
            }

            Divider()

            Button("複製節點名稱") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(node.tag, forType: .string)
            }

            Divider()

            if let draft = node.draft {
                Button("編輯") {
                    nodeEditorSession = NodeEditorSession(draft: draft, isNew: false)
                }
                .disabled(tideway.isSyncing)

                Button("以 JSONC 片段編輯…") {
                    tideway.openFragmentTextEditor(pointer: node.pointer, title: "節點 \(node.tag)")
                }
            } else {
                Button("以 JSONC 編輯…") {
                    tideway.openFragmentTextEditor(pointer: node.pointer, title: "節點 \(node.tag)")
                }
            }

            Button("刪除", role: .destructive) {
                Task {
                    await tideway.deleteProxyNode(tag: node.tag)
                }
            }
            .disabled(tideway.isSyncing)
        }
    }

    private func protocolBadgeColor(_ type: String) -> Color {
        switch type {
        case "vless", "vmess": return .blue
        case "trojan", "anytls": return .purple
        case "hysteria2", "tuic": return .orange
        case "wireguard": return .teal
        case "snell": return .indigo
        case "aether": return .mint
        default: return .accentColor
        }
    }

    // MARK: - Subscriptions Tab

    private var filteredSubscriptions: [TidewayManagedSubscription] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return tideway.managedSubscriptions }
        return tideway.managedSubscriptions.filter { sub in
            sub.name.localizedCaseInsensitiveContains(query)
                || sub.source.localizedCaseInsensitiveContains(query)
        }
    }

    private var subscriptionsManagementView: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(Color.accentColor)
                    Text("支援全格式訂閱與分享連結（vless://、vmess://、trojan://、ss://、hy2://、tuic://、anytls://、wireguard://、socks://）、Base64 訂閱、Clash / Mihomo YAML (proxies:)、sing-box JSON / JSONC 與 Tideway (.conf)。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 10) {
                    TextField("訂閱名稱（選填）", text: $subName)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 190)
                    TextField("輸入 https:// 訂閱網址或本地設定檔路徑", text: $subSource)
                        .textFieldStyle(.roundedBorder)
                    Button("選擇本地檔案…") {
                        pickLocalSubscriptionFile()
                    }
                    .disabled(tideway.isSyncing)

                    Button("添加並更新") {
                        let nameInput = subName
                        let sourceInput = subSource
                        tideway.bannerMessage = nil
                        Task {
                            await tideway.addOrUpdateSubscription(name: nameInput, urlOrPath: sourceInput)
                            if tideway.bannerMessage == nil {
                                subName = ""
                                subSource = ""
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(subSource.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || tideway.isSyncing)
                }
            }
            .padding(16)
            .background(Color(nsColor: .controlBackgroundColor))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12))

            let items = filteredSubscriptions
            if items.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(tideway.managedSubscriptions.isEmpty ? "尚未加入訂閱來源" : "沒有符合搜尋的訂閱")
                        .font(.headline)
                    Text("輸入訂閱網址或本地設定檔路徑後按「添加並更新」，系統將自動解析並合併節點至「Proxy」與動態策略組。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 12))
            } else {
                VStack(spacing: 8) {
                    ForEach(items) { sub in
                        subscriptionRow(sub)
                    }
                }
            }
        }
    }

    private func subscriptionRow(_ sub: TidewayManagedSubscription) -> some View {
        let isEditingExclude = editingExcludeSubID == sub.id
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(sub.name)
                            .font(.callout.weight(.semibold))
                        Text("\(sub.nodeCount) 個節點")
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.14))
                            .foregroundStyle(Color.accentColor)
                            .clipShape(Capsule())
                        if let format = sub.detectedFormat {
                            Text(format.displayName)
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.secondary.opacity(0.14))
                                .foregroundStyle(.secondary)
                                .clipShape(Capsule())
                        }
                        if let info = sub.userinfo {
                            subscriptionExpiryBadge(info)
                        }
                        Text("更新於 \(sub.lastUpdatedAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Text(sub.source)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer()

                Picker("", selection: Binding(
                    get: { sub.updateInterval },
                    set: { nextInterval in
                        Task {
                            await tideway.updateSubscriptionSettings(
                                id: sub.id,
                                updateInterval: nextInterval,
                                excludeKeywords: sub.excludeKeywords,
                                reapplyFilterNow: false
                            )
                        }
                    }
                )) {
                    ForEach(TidewaySubscriptionUpdateInterval.allCases) { interval in
                        Text(interval.displayName).tag(interval)
                    }
                }
                .labelsHidden()
                .frame(width: 112)
                .controlSize(.small)
                .disabled(tideway.isSyncing)

                Button {
                    if isEditingExclude {
                        editingExcludeSubID = nil
                    } else {
                        editingExcludeSubID = sub.id
                        editingExcludeText = sub.excludeKeywords
                    }
                } label: {
                    Label(
                        sub.excludeKeywords.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "排除" : "已設排除",
                        systemImage: "line.3.horizontal.decrease.circle"
                    )
                }
                .controlSize(.small)
                .disabled(tideway.isSyncing)

                Button {
                    Task {
                        await tideway.refreshSubscription(sub.id)
                    }
                } label: {
                    Label("更新", systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                .disabled(tideway.isSyncing)

                Button {
                    Task {
                        await tideway.deleteSubscription(sub.id, removeNodes: true)
                    }
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(.red)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(tideway.isSyncing)
                .help("刪除訂閱並移除關聯節點")
            }

            if let info = sub.userinfo {
                subscriptionTrafficRow(info)
            }

            if isEditingExclude {
                HStack(spacing: 8) {
                    TextField("排除關鍵字（逗號分隔，例如：官網, 剩餘, 過期）", text: $editingExcludeText)
                        .textFieldStyle(.roundedBorder)
                    Button("套用並更新") {
                        let keywords = editingExcludeText
                        editingExcludeSubID = nil
                        Task {
                            await tideway.updateSubscriptionSettings(
                                id: sub.id,
                                updateInterval: sub.updateInterval,
                                excludeKeywords: keywords,
                                reapplyFilterNow: true
                            )
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(tideway.isSyncing)
                    Button("取消") {
                        editingExcludeSubID = nil
                    }
                    .controlSize(.small)
                }
                .padding(.top, 2)
            }

            if let error = sub.lastError, !error.isEmpty {
                Text("上次更新失敗：\(error)")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private func subscriptionTrafficRow(_ info: TidewaySubscriptionUserinfo) -> some View {
        let usedText = TidewayFormatters.byteCount(info.usedBytes)
        if info.isUnlimitedTraffic {
            HStack(spacing: 8) {
                Text("已用 \(usedText) · 不限流量")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
            }
        } else {
            let fraction = info.usedFraction ?? 0
            let totalText = TidewayFormatters.byteCount(info.total)
            HStack(spacing: 10) {
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
                    .tint(fraction >= 0.9 ? .red : (fraction >= 0.75 ? .orange : .accentColor))
                    .frame(maxWidth: 260)
                Text("流量 \(usedText) / \(totalText)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
    }

    @ViewBuilder
    private func subscriptionExpiryBadge(_ info: TidewaySubscriptionUserinfo) -> some View {
        if info.expire == nil || (info.expire ?? 0) <= 0 {
            Text("永久有效")
                .font(.caption2.weight(.medium))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.green.opacity(0.14))
                .foregroundStyle(.green)
                .clipShape(Capsule())
        } else if info.isExpired() {
            Text("已過期")
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.red.opacity(0.15))
                .foregroundStyle(.red)
                .clipShape(Capsule())
        } else if let days = info.remainingDays() {
            let label = days == 0 ? "今日到期" : "剩 \(days) 天"
            let tint: Color = days <= 7 ? .orange : .teal
            Text(label)
                .font(.caption2.weight(.medium))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(tint.opacity(0.15))
                .foregroundStyle(tint)
                .clipShape(Capsule())
        }
    }

    private func pickLocalSubscriptionFile() {
        Task { @MainActor in
            let panel = NSOpenPanel()
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
            panel.prompt = "選取訂閱檔"
            panel.message = "選取訂閱檔（.txt / .yaml / .yml / .json / .jsonc / .conf）"
            var types: [UTType] = [.json, .plainText]
            if let yamlType = UTType(filenameExtension: "yaml") { types.append(yamlType) }
            if let ymlType = UTType(filenameExtension: "yml") { types.append(ymlType) }
            if let confType = UTType(filenameExtension: "conf") { types.append(confType) }
            if let jsoncType = UTType(filenameExtension: "jsonc") { types.append(jsoncType) }
            panel.allowedContentTypes = types

            let response: NSApplication.ModalResponse
            if let window = workspace.window {
                response = await withCheckedContinuation { continuation in
                    panel.beginSheetModal(for: window.attachedSheet ?? window) { result in
                        continuation.resume(returning: result)
                    }
                }
            } else {
                response = panel.runModal()
            }

            guard response == .OK, let url = panel.url else { return }
            subSource = url.path
            if subName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                subName = url.deletingPathExtension().lastPathComponent
            }
        }
    }
}
