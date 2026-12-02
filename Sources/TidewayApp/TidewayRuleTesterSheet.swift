import SwiftUI
import TidewayNativeUI

@MainActor
final class TidewayRuleTesterViewModel: ObservableObject, CustomReflectable, CustomDebugStringConvertible {
    nonisolated var debugDescription: String {
        "TidewayRuleTesterViewModel(\(ObjectIdentifier(self)))"
    }

    nonisolated var customMirror: Mirror {
        Mirror(self, children: EmptyCollection(), displayStyle: .class)
    }

    @Published var targetText: String = "api.openai.com"
    @Published var resolvedIPOverride: String = ""
    @Published var portText: String = "443"
    @Published var network: String = "tcp"
    @Published var l7Protocol: String = "tls"
    @Published var processName: String = ""
    @Published var processPath: String = ""
    @Published var selectedAppDisplayName: String? = nil
    @Published var clashMode: String = "Rule"
    @Published var dnsQueryType: String = "A"
    @Published var allowLiveDNSProbe: Bool = true
    @Published private(set) var isRunning: Bool = false
    @Published private(set) var errorMessage: String? = nil
    @Published private(set) var report: TidewayRuleExplainReport? = nil

    func syncDefaults(from tideway: TidewayConfigCoordinator) {
        let mode = tideway.outboundMode
        if ["Rule", "Direct", "Global"].contains(mode) {
            clashMode = mode
        }
    }

    func applyProcessCandidate(_ candidate: TidewayProcessCandidate) {
        processName = candidate.executableName
        processPath = candidate.executablePath
        selectedAppDisplayName = candidate.displayName
    }

    func clearProcessSelection() {
        processName = ""
        processPath = ""
        selectedAppDisplayName = nil
    }

    func runTest(workspace: NativeAppWorkspace, tideway: TidewayConfigCoordinator) async {
        let trimmedTarget = targetText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTarget.isEmpty else {
            errorMessage = "請輸入要測試的網域名稱、IP 位址或 host:port。"
            return
        }

        let trimmedPort = portText.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsedPort: UInt16?
        if trimmedPort.isEmpty {
            parsedPort = nil
        } else if let p = UInt16(trimmedPort), p > 0 {
            parsedPort = p
        } else {
            errorMessage = "目標埠號須為 1–65535 的整數。"
            return
        }

        guard let configData = resolveEffectiveConfigBytes(workspace: workspace) else {
            errorMessage = "目前尚未開啟設定檔，無法執行分流與 DNS 評估。"
            return
        }

        isRunning = true
        errorMessage = nil
        defer { isRunning = false }

        let workDir = workspace.editor.metadata.flatMap { $0.workDirectory.isEmpty ? nil : URL(fileURLWithPath: $0.workDirectory, isDirectory: true) }
        var liveGroupSelected: [String: String] = [:]
        for group in workspace.runtime.observation.groups where !group.selected.isEmpty {
            liveGroupSelected[group.tag] = group.selected
        }

        let query = TidewayRuleTestQuery(
            target: trimmedTarget,
            resolvedIP: resolvedIPOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : resolvedIPOverride,
            port: parsedPort,
            network: network,
            l7Protocol: l7Protocol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : l7Protocol,
            processName: processName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : processName,
            processPath: processPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : processPath,
            clashMode: clashMode,
            dnsQueryType: dnsQueryType
        )

        do {
            let evaluated = try await TidewayRuleExplainEngine.evaluate(
                query: query,
                configData: configData,
                workDirectory: workDir,
                convertedRuleSets: tideway.convertedRuleSetRecords,
                liveGroupSelected: liveGroupSelected,
                isEngineRunning: tideway.isEngineRunning,
                allowLiveDNSProbe: allowLiveDNSProbe
            )
            report = evaluated
        } catch {
            errorMessage = NativeProductEnvironment.displayError(error)
        }
    }

    private func resolveEffectiveConfigBytes(workspace: NativeAppWorkspace) -> Data? {
        if workspace.overlays.state.enabled,
           let manifest = workspace.activeManifest,
           let composed = try? workspace.overlays.configuration(manifest: manifest).bytes {
            return composed
        }
        return workspace.editor.snapshot?.source.bytes
    }
}

@MainActor
struct TidewayRuleTesterSheet: View {
    @Environment(\.dismiss) private var dismiss

    @ObservedObject var workspace: NativeAppWorkspace
    @ObservedObject var tideway: TidewayConfigCoordinator
    @StateObject private var viewModel = TidewayRuleTesterViewModel()
    @SwiftUI.State private var showProcessPicker: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    inputCard

                    if let errorMessage = viewModel.errorMessage {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text(errorMessage)
                                .font(.callout)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
                    }

                    if let report = viewModel.report {
                        resultSummaryCard(report)
                        if let dns = report.dnsResult {
                            dnsResultCard(dns)
                        }
                        if !report.warnings.isEmpty {
                            warningsCard(report.warnings)
                        }
                        evaluationStepsCard(report.steps)
                    }
                }
                .padding(18)
            }
        }
        .frame(width: 780, height: 640)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            viewModel.syncDefaults(from: tideway)
        }
        .sheet(isPresented: $showProcessPicker) {
            TidewayProcessPickerSheet(
                ruleKind: .processName,
                onSelect: { _ in },
                onSelectCandidate: { candidate in
                    viewModel.applyProcessCandidate(candidate)
                }
            )
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("分流規則與 DNS 測試器")
                    .font(.title3.weight(.semibold))
                Text("輸入網域／IP、埠號與選填來源應用程式，模擬 DNS 解析、逐條規則命中過程與最終節點出站鏈。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("關閉") {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("目標網域 / IP / host:port")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    TextField("例如：api.openai.com 或 8.8.8.8:443", text: $viewModel.targetText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                        .accessibilityIdentifier("tideway-tester-target-field")
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("埠號")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    TextField("443", text: $viewModel.portText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                        .frame(width: 76)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("傳輸層")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Picker("傳輸層", selection: $viewModel.network) {
                        Text("TCP").tag("tcp")
                        Text("UDP").tag("udp")
                    }
                    .labelsHidden()
                    .frame(width: 82)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("應用協定")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Picker("應用協定", selection: $viewModel.l7Protocol) {
                        Text("未指定").tag("")
                        Text("TLS").tag("tls")
                        Text("HTTP").tag("http")
                        Text("QUIC").tag("quic")
                        Text("DNS").tag("dns")
                    }
                    .labelsHidden()
                    .frame(width: 90)
                }
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("出站模式 (clash_mode)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Picker("出站模式", selection: $viewModel.clashMode) {
                        Text("Rule").tag("Rule")
                        Text("Direct").tag("Direct")
                        Text("Global").tag("Global")
                    }
                    .labelsHidden()
                    .frame(width: 110)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("DNS 查詢型別")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Picker("DNS 查詢", selection: $viewModel.dnsQueryType) {
                        Text("A (IPv4)").tag("A")
                        Text("AAAA (IPv6)").tag("AAAA")
                    }
                    .labelsHidden()
                    .frame(width: 116)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("指定解析 IP（選填，覆寫 DNS）")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    TextField("留空則自動由 DNS 推導", text: $viewModel.resolvedIPOverride)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.caption, design: .monospaced))
                }
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("模擬來源程序 (PROCESS-NAME / PATH，選填)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        TextField("執行檔名（如 Safari）", text: $viewModel.processName)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 170)
                        TextField("完整路徑（選填，如 /Applications/Safari.app/Contents/MacOS/Safari）", text: $viewModel.processPath)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.caption, design: .monospaced))
                        Button("選取 App…") {
                            showProcessPicker = true
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        if !viewModel.processName.isEmpty || !viewModel.processPath.isEmpty {
                            Button("清除") {
                                viewModel.clearProcessSelection()
                            }
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                        }
                    }
                }
            }

            HStack {
                Toggle("允許即時 DNS 查詢（若未設定 clash_api external_controller，改以 DoH / 系統解析探測）", isOn: $viewModel.allowLiveDNSProbe)
                    .toggleStyle(.checkbox)
                    .font(.caption)

                Spacer()

                Button {
                    Task {
                        await viewModel.runTest(workspace: workspace, tideway: tideway)
                    }
                } label: {
                    HStack(spacing: 6) {
                        if viewModel.isRunning {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "play.fill")
                        }
                        Text(viewModel.isRunning ? "評估中…" : "執行測試")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.isRunning || viewModel.targetText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("tideway-tester-run-button")
            }
        }
        .padding(14)
        .background(cardBackground)
    }

    private func resultSummaryCard(_ report: TidewayRuleExplainReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("最終分流決策", systemImage: "arrow.triangle.branch")
                    .font(.headline)
                Spacer()
                let isRejectOutcome = report.terminalAction == "reject" || report.leafType == "block"
                Text(report.usedFinalFallback ? "FINAL 預設命中" : "命中規則")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isRejectOutcome ? .red : .accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill((isRejectOutcome ? Color.red : Color.accentColor).opacity(0.14)))
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("命中規則")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(report.matchedRuleSummary)
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    Text("最終落地節點")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        Text(report.resolvedLeafOutbound)
                            .font(.callout.weight(.semibold))
                        Text(report.leafType.uppercased())
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.primary.opacity(0.08)))
                    }
                    if let endpoint = report.leafEndpoint {
                        Text(endpoint)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if report.outboundChain.count > 1 {
                HStack(spacing: 6) {
                    Text("策略組解析鏈：")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(report.outboundChain.joined(separator: "  →  "))
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
        }
        .padding(14)
        .background(cardBackground)
    }

    private func dnsResultCard(_ dns: TidewayDNSEvaluationResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("DNS 解析與上游分派", systemImage: "network.badge.shield.half.filled")
                    .font(.headline)
                Spacer()
                Text(dns.sourceLabel)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill((dns.isFakeIP ? Color.purple : Color.blue).opacity(0.14)))
                    .foregroundStyle(dns.isFakeIP ? .purple : .blue)
            }

            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("選用 DNS 伺服器")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("\(dns.selectedServerTag) (\(dns.selectedServerType))")
                        .font(.system(.callout, design: .monospaced))
                    Text(dns.selectedServerDetail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text("解析結果 IP (\(dns.queryType))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if dns.resolvedIPs.isEmpty {
                        Text("未取得 IP（純離線或無記錄）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(dns.resolvedIPs.joined(separator: ", "))
                            .font(.system(.callout, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
            }

            if let matchedDNS = dns.matchedDNSRuleSummary {
                Text("命中 DNS 規則：\(matchedDNS)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(dns.notes, id: \.self) { note in
                Text(note)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(cardBackground)
    }

    private func warningsCard(_ warnings: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("評估說明與限制", systemImage: "info.circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
            ForEach(warnings, id: \.self) { warning in
                Text("• \(warning)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.10)))
    }

    private func evaluationStepsCard(_ steps: [TidewayRuleEvalStep]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("逐條規則比對軌跡（共檢查 \(steps.count) 步）")
                .font(.headline)

            VStack(spacing: 6) {
                ForEach(steps) { step in
                    HStack(alignment: .top, spacing: 10) {
                        stepIcon(step.outcome)
                            .frame(width: 18, alignment: .center)
                            .padding(.top, 2)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 8) {
                                Text(step.ruleIndex.map { "#\($0 + 1)" } ?? "FINAL")
                                    .font(.system(.caption2, design: .monospaced).weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Text(step.summary)
                                    .font(.system(.caption, design: .monospaced).weight(.medium))
                                Spacer()
                                Text(step.actionDescription)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(step.outcome == .matchedTerminal ? Color.accentColor : Color.secondary)
                            }
                            Text(step.detail)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(stepBackground(step.outcome))
                    )
                }
            }
        }
        .padding(14)
        .background(cardBackground)
    }

    @ViewBuilder
    private func stepIcon(_ outcome: TidewayRuleEvalStepOutcome) -> some View {
        switch outcome {
        case .matchedTerminal:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .matchedNonTerminal:
            Image(systemName: "arrow.turn.down.right")
                .foregroundStyle(.blue)
        case .skipped:
            Image(systemName: "minus.circle")
                .foregroundStyle(.secondary.opacity(0.6))
        case .indeterminate:
            Image(systemName: "questionmark.circle")
                .foregroundStyle(.orange)
        }
    }

    private func stepBackground(_ outcome: TidewayRuleEvalStepOutcome) -> Color {
        switch outcome {
        case .matchedTerminal:
            return Color.green.opacity(0.10)
        case .matchedNonTerminal:
            return Color.blue.opacity(0.08)
        case .skipped:
            return Color(nsColor: .windowBackgroundColor).opacity(0.75)
        case .indeterminate:
            return Color.orange.opacity(0.08)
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
}
