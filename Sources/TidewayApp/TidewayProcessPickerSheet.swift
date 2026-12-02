import AppKit
import SwiftUI
import TidewayNativeUI

struct TidewayProcessCandidate: Identifiable, Hashable, Sendable {
    let id: String
    let displayName: String
    let executableName: String
    let executablePath: String
    let bundlePrefixPath: String?
    let isRunning: Bool
}

@MainActor
struct TidewayProcessPickerSheet: View {
    @Environment(\.dismiss) private var dismiss

    let ruleKind: TidewayRuleKind
    let onSelect: (String) -> Void
    let onSelectCandidate: ((TidewayProcessCandidate) -> Void)?

    @SwiftUI.State private var searchText: String = ""
    @SwiftUI.State private var candidates: [TidewayProcessCandidate] = []
    @SwiftUI.State private var isLoading: Bool = true
    @SwiftUI.State private var matchByBundlePrefix: Bool = true

    init(
        ruleKind: TidewayRuleKind,
        onSelect: @escaping (String) -> Void,
        onSelectCandidate: ((TidewayProcessCandidate) -> Void)? = nil
    ) {
        self.ruleKind = ruleKind
        self.onSelect = onSelect
        self.onSelectCandidate = onSelectCandidate
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("從 App 或執行中程序選取")
                        .font(.headline)
                    Text(ruleKind == .processPath ? "選擇程序後將填入完整可執行檔路徑。" : "支援插入 .app 套件前綴（涵蓋內部 Helper）或純執行檔名。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("關閉") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)

            Divider()

            HStack(spacing: 10) {
                TextField("搜尋應用程式或程序名稱…", text: $searchText)
                    .textFieldStyle(.roundedBorder)

                if ruleKind == .processName && onSelectCandidate == nil {
                    Toggle("優先使用 .app 套件前綴（含 Helper）", isOn: $matchByBundlePrefix)
                        .toggleStyle(.checkbox)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider()

            if isLoading {
                VStack(spacing: 8) {
                    Spacer()
                    ProgressView()
                    Text("正在掃描執行中程序與已安裝 .app…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(filteredCandidates) { item in
                    HStack(spacing: 10) {
                        Image(systemName: item.isRunning ? "circle.fill" : "app.badge")
                            .font(.caption)
                            .foregroundStyle(item.isRunning ? .green : .secondary)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(item.displayName)
                                    .font(.subheadline.weight(.medium))
                                if item.isRunning {
                                    Text("執行中")
                                        .font(.caption2)
                                        .foregroundStyle(.green)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Capsule().fill(Color.green.opacity(0.14)))
                                }
                            }
                            Text(resolvedInsertionValue(for: item))
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        Button("選取") {
                            onSelectCandidate?(item)
                            onSelect(resolvedInsertionValue(for: item))
                            dismiss()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .frame(width: 580, height: 460)
        .task {
            await loadCandidates()
        }
    }

    private var filteredCandidates: [TidewayProcessCandidate] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return candidates }
        return candidates.filter {
            $0.displayName.localizedCaseInsensitiveContains(q)
                || $0.executableName.localizedCaseInsensitiveContains(q)
                || $0.executablePath.localizedCaseInsensitiveContains(q)
        }
    }

    private func resolvedInsertionValue(for item: TidewayProcessCandidate) -> String {
        if ruleKind == .processPath {
            return item.executablePath
        }
        if matchByBundlePrefix, let bundlePrefix = item.bundlePrefixPath {
            return bundlePrefix
        }
        return item.executableName
    }

    private func loadCandidates() async {
        var runningItems: [TidewayProcessCandidate] = []
        var seenIDs = Set<String>()

        for app in NSWorkspace.shared.runningApplications {
            guard let exeURL = app.executableURL else { continue }
            let exePath = exeURL.path
            let exeName = exeURL.lastPathComponent
            let bundlePrefix: String?
            if let bundleURL = app.bundleURL, bundleURL.pathExtension.lowercased() == "app" {
                let raw = bundleURL.path
                bundlePrefix = raw.hasSuffix("/") ? raw : raw + "/"
            } else {
                bundlePrefix = nil
            }
            let display = app.localizedName ?? exeName
            let id = "run:\(exePath)"
            if seenIDs.insert(id).inserted {
                runningItems.append(
                    TidewayProcessCandidate(
                        id: id,
                        displayName: display,
                        executableName: exeName,
                        executablePath: exePath,
                        bundlePrefixPath: bundlePrefix,
                        isRunning: true
                    )
                )
            }
        }

        let installedItems = await Task.detached(priority: .utility) {
            Self.scanInstalledAppBundles()
        }.value

        var combined = runningItems.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        let existingExePaths = Set(combined.map(\.executablePath))
        for item in installedItems.sorted(by: { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }) {
            if !existingExePaths.contains(item.executablePath) {
                combined.append(item)
            }
        }
        candidates = combined
        isLoading = false
    }

    nonisolated private static func scanInstalledAppBundles() -> [TidewayProcessCandidate] {
        let fm = FileManager.default
        let roots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        ]
        var results: [TidewayProcessCandidate] = []
        var seen = Set<String>()

        func inspectDir(_ dir: URL, depth: Int) {
            guard depth <= 2,
                  let entries = try? fm.contentsOfDirectory(
                      at: dir,
                      includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                      options: [.skipsHiddenFiles]
                  ) else {
                return
            }
            for entry in entries {
                let isSymlink = (try? entry.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? false
                if isSymlink { continue }
                if entry.pathExtension.lowercased() == "app" {
                    if let bundle = Bundle(url: entry),
                       let exeURL = bundle.executableURL {
                        let exePath = exeURL.path
                        guard seen.insert(exePath).inserted else { continue }
                        let display = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                            ?? entry.deletingPathExtension().lastPathComponent
                        let prefix = entry.path.hasSuffix("/") ? entry.path : entry.path + "/"
                        results.append(
                            TidewayProcessCandidate(
                                id: "app:\(exePath)",
                                displayName: display,
                                executableName: exeURL.lastPathComponent,
                                executablePath: exePath,
                                bundlePrefixPath: prefix,
                                isRunning: false
                            )
                        )
                    }
                } else if depth < 2 {
                    let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                    if isDir {
                        inspectDir(entry, depth: depth + 1)
                    }
                }
            }
        }

        for root in roots {
            inspectDir(root, depth: 1)
        }
        return results
    }
}
