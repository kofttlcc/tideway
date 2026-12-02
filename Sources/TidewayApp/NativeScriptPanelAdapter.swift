import Foundation
import TidewayNativeTransport
import TidewayNativeDocument

struct NativeScriptPanelConfiguration:Equatable,Sendable {
    let scriptID:UUID,activatedVersionID:UUID,dependencyDigest:String
    let presentation:NativeScriptPanelPresentation?
    static func active(_ records:[NativeScriptRecord],runtimeEnabled:Set<UUID>)->[Self] {
        records.compactMap {record in
            guard runtimeEnabled.contains(record.id),let version=record.active,version.options.automation?.panel==true else{return nil}
            return Self(scriptID:record.id,activatedVersionID:version.id,dependencyDigest:version.dependencyDigest,presentation:version.options.automation?.presentation)
        }
    }
}
struct NativeScriptPanelConfigurationScope:Equatable,Sendable {
    let configurations:[NativeScriptPanelConfiguration]
    let binding:NativeScriptBinding?
}
enum NativeScriptPanelSourceID: Hashable, Sendable {
    case script(UUID), moduleStatic(UUID)
}
struct NativeScriptStaticPanelSnapshot: Sendable {
    let configurations: [NativeModuleStaticPanelConfiguration]
    var moduleNames: [UUID: String] = [:]
}

enum NativeScriptPanelLoadReason: Equatable, Sendable {
    case menuOpened
    case explicitRefresh(UUID)
}
enum NativeScriptPanelLoadIssue: Sendable {
    case callbackFailed, missingReceipt, duplicateReceipt, incompleteReceipt, callbackCapacity, superseded, staleReceipt
}
struct NativeScriptPanelLastSuccess: Equatable, Sendable {
    let title: String
    let content: String
    let updatedAt: Date
    let expiresAt: Date?
    var style: String? = nil
    var icon: String? = nil
    var iconColor: String? = nil
}
struct NativeScriptPanelVisibleState: Sendable {
    let scriptID: UUID
    var staticConfiguration: NativeModuleStaticPanelConfiguration? = nil
    var staticModuleName: String? = nil
    var staticReadUnconfirmed = false
    var sourceID: NativeScriptPanelSourceID { staticConfiguration.map { .moduleStatic($0.id) } ?? .script(scriptID) }
    var isStatic: Bool { staticConfiguration != nil }
    var initialPresentation:NativeScriptPanelPresentation? = nil
    var freshness: NativeScriptPanelFreshness = .neverSucceeded
    var lastSuccess: NativeScriptPanelLastSuccess?
    // A source cache is displayed with its reported freshness, never as this refresh's success.
    var retainedSourceCache: NativeScriptPanelLastSuccess? = nil
    var isLoading = false
    var loadIssue: NativeScriptPanelLoadIssue?
    var retainedContent: NativeScriptPanelLastSuccess? {
        if let cached = retainedSourceCache, lastSuccess.map({ cached.updatedAt > $0.updatedAt }) ?? true { return cached }
        return lastSuccess
    }
}

/// Owns only UI callback tasks. No callback task cancellation, worker lookup or worker-join claim.
@MainActor final class NativeScriptPanelAdapter {
    typealias Load = @MainActor @Sendable (NativeScriptPanelLoadReason) async throws -> [NativeScriptPanelReceipt]
    typealias LoadStatic = @MainActor @Sendable () async throws -> NativeScriptStaticPanelSnapshot
    private struct Token {
        let configuration: UUID
        let presentation: UUID
        let request: UUID
    }
    private let load: Load
    private let loadStatic: LoadStatic?
    private let maximumOwnedCallbacks: Int
    private var configuration = UUID()
    private var presentation = UUID()
    private var currentRequest: UUID?
    private var panelIDs: [UUID] = []
    private var staticIDs: [UUID] = []
    private var visible: [NativeScriptPanelSourceID: NativeScriptPanelVisibleState] = [:]
    private var staticScope = UUID()
    private var staticRequest: UUID?
    private var staticReloadPending = false
    private struct OwnedCallback {
        let original: Task<Void, Never>
        let join: Task<Void, Never>
    }
    private var callbacks: [UUID: OwnedCallback] = [:]
    private var observers: [UUID: @MainActor @Sendable () -> Void] = [:]
    private(set) var isMenuOpen = false
    private(set) var isShutdown = false
    private(set) var rejectedReplies: UInt64 = 0
    private(set) var isLoadingStaticSources = false
    private(set) var staticSourceIssue: String?
    var states: [NativeScriptPanelVisibleState] {
        panelIDs.compactMap { visible[.script($0)] } + staticIDs.compactMap { visible[.moduleStatic($0)] }
    }
    var dynamicScriptIDs: Set<UUID> { Set(panelIDs) }
    var ownedCallbackCount: Int { callbacks.count }

    init(maximumOwnedCallbacks: Int = 64, loadStatic: LoadStatic? = nil, load: @escaping Load) {
        precondition((1...256).contains(maximumOwnedCallbacks))
        self.maximumOwnedCallbacks = maximumOwnedCallbacks
        self.load = load
        self.loadStatic = loadStatic
    }
    @discardableResult func observeChanges(_ body: @escaping @MainActor @Sendable () -> Void) -> UUID {
        let id = UUID(); observers[id] = body; return id
    }
    func removeObserver(_ id: UUID) { observers.removeValue(forKey: id) }
    private func changed() { for observer in Array(observers.values) { observer() } }

    /// Parent supplies enabled descriptor.kind == panel IDs; this receipt shape carries no kind.
    /// Every call clears the previous configuration's content, even when IDs are unchanged.
    func replaceConfiguration(panelIDs: [UUID]) {
        replaceConfiguration(panelIDs:panelIDs,presentations:[:])
    }
    func replaceConfiguration(configurations:[NativeScriptPanelConfiguration]) {
        let presentations=Dictionary(configurations.compactMap{item in item.presentation.map{(item.scriptID,$0)}},uniquingKeysWith:{first,_ in first})
        replaceConfiguration(panelIDs:configurations.map(\.scriptID),presentations:presentations)
    }
    private func replaceConfiguration(panelIDs:[UUID],presentations:[UUID:NativeScriptPanelPresentation]) {
        guard !isShutdown else { return }
        configuration = UUID(); presentation = UUID(); currentRequest = nil
        var seen: Set<UUID> = []
        self.panelIDs = panelIDs.filter { seen.insert($0).inserted }
        visible = visible.filter { if case .moduleStatic = $0.key { return true }; return false }
        for id in self.panelIDs { visible[.script(id)] = NativeScriptPanelVisibleState(scriptID: id, initialPresentation: presentations[id]) }
        changed()
    }
    /// Called only for committed module/document transitions. Clear the old scope immediately.
    func staticSourcesChanged() {
        guard !isShutdown else { return }
        staticScope = UUID(); clearStaticSources(); staticSourceIssue = nil
        requestStaticSources()
    }
    private func clearStaticSources() {
        for id in staticIDs { visible.removeValue(forKey: .moduleStatic(id)) }
        staticIDs = []
    }
    private func requestStaticSources() {
        guard !isShutdown, loadStatic != nil else { changed(); return }
        staticReloadPending = true; beginStaticRequestIfPossible()
    }
    private func beginStaticRequestIfPossible() {
        guard !isShutdown, staticReloadPending, staticRequest == nil, let loadStatic else { return }
        guard callbacks.count < maximumOwnedCallbacks else {
            staticSourceIssue = "UNKNOWN；仍在等待先前面板資料讀取"; changed(); return
        }
        let request = UUID(), scope = staticScope
        staticRequest = request; staticReloadPending = false; isLoadingStaticSources = true; staticSourceIssue = nil
        let callback = Task { @MainActor [weak self] in
            do { let snapshot = try await loadStatic(); self?.receivedStatic(snapshot, scope: scope, request: request) }
            catch { self?.failedStatic(scope: scope, request: request) }
        }
        retain(callback, request: request); changed()
    }
    private func acceptsStatic(scope: UUID, request: UUID) -> Bool {
        let accepted = !isShutdown && scope == staticScope && request == staticRequest
        if !accepted { rejectedReplies = rejectedReplies == .max ? .max : rejectedReplies + 1 }
        return accepted
    }
    private func receivedStatic(_ snapshot: NativeScriptStaticPanelSnapshot, scope: UUID, request: UUID) {
        guard acceptsStatic(scope: scope, request: request) else { return }
        guard Set(snapshot.configurations.map(\.id)).count == snapshot.configurations.count,
              snapshot.configurations.allSatisfy({ (try? $0.presentation.verify()) != nil }) else {
            markStaticUnconfirmed("UNKNOWN；靜態面板資料不完整或重複"); return
        }
        clearStaticSources()
        for configuration in snapshot.configurations {
            staticIDs.append(configuration.id)
            visible[.moduleStatic(configuration.id)] = .init(scriptID: configuration.id,
                staticConfiguration: configuration, staticModuleName: snapshot.moduleNames[configuration.moduleID],
                initialPresentation: configuration.presentation)
        }
        staticSourceIssue = nil; changed()
    }
    private func failedStatic(scope: UUID, request: UUID) {
        guard acceptsStatic(scope: scope, request: request) else { return }
        markStaticUnconfirmed("UNKNOWN；靜態面板目前讀取未確認")
    }
    private func markStaticUnconfirmed(_ message: String) {
        // Explicit committed scope changes already clear the old snapshot. A same-scope read
        // can fail because a draft advanced the module epoch; keep the prior adopted tuple.
        for id in staticIDs { visible[.moduleStatic(id)]?.staticReadUnconfirmed = true }
        staticSourceIssue = message + (staticIDs.isEmpty ? "" : "；保留先前內容"); changed()
    }
    func menuOpened() {
        guard !isShutdown, !isMenuOpen else { return }
        isMenuOpen = true; presentation = UUID(); currentRequest = nil
        if !panelIDs.isEmpty { request(.menuOpened, targets: Set(panelIDs)) }
        requestStaticSources()
    }
    /// Only invalidates UI epochs. It never invokes load, refresh, Task.cancel or worker cancel.
    func menuClosed() {
        guard !isShutdown else { return }
        isMenuOpen = false; presentation = UUID(); currentRequest = nil
        for id in panelIDs { visible[.script(id)]?.isLoading = false }
        changed()
    }
    /// Also usable by a parent's explicit button while the menu is closed.
    func refresh(_ scriptID: UUID) {
        guard !isShutdown, visible[.script(scriptID)] != nil else { return }
        request(.explicitRefresh(scriptID), targets: [scriptID])
    }
    func refresh(_ source: NativeScriptPanelSourceID) {
        guard case .script(let id) = source else { return }; refresh(id)
    }
    private func request(_ reason: NativeScriptPanelLoadReason, targets: Set<UUID>) {
        let token = Token(configuration: configuration, presentation: presentation, request: UUID())
        currentRequest = token.request
        for id in panelIDs where visible[.script(id)]?.isLoading == true {
            visible[.script(id)]?.isLoading = false; visible[.script(id)]?.loadIssue = .superseded
        }
        guard callbacks.count < maximumOwnedCallbacks else {
            for id in targets { visible[.script(id)]?.isLoading = false; visible[.script(id)]?.loadIssue = .callbackCapacity }
            changed(); return
        }
        for id in targets { visible[.script(id)]?.isLoading = true; visible[.script(id)]?.loadIssue = nil }
        let load = self.load
        let callback = Task { @MainActor [weak self] in
            do {
                let receipts = try await load(reason)
                self?.received(receipts, token: token, targets: targets)
            } catch {
                self?.failed(token: token, targets: targets)
            }
        }
        retain(callback, request: token.request)
        changed()
    }
    private func retain(_ callback: Task<Void, Never>, request: UUID) {
        // Each original Task is awaited independently. A completed static read releases its own
        // capacity even while an unrelated dynamic callback is pending; no prefix/tail Task chain.
        let join = Task { @MainActor [weak self] in
            await callback.value
            guard let self else { return }
            self.callbacks.removeValue(forKey: request)
            if self.staticRequest == request {
                self.staticRequest = nil; self.isLoadingStaticSources = false; self.changed()
            }
            self.beginStaticRequestIfPossible()
        }
        callbacks[request] = .init(original: callback, join: join)
    }
    private func accepts(_ token: Token) -> Bool {
        let accepted = !isShutdown && token.configuration == configuration
            && token.presentation == presentation && token.request == currentRequest
        if !accepted { rejectedReplies = rejectedReplies == .max ? .max : rejectedReplies + 1 }
        return accepted
    }
    private func received(_ receipts: [NativeScriptPanelReceipt], token: Token, targets: Set<UUID>) {
        guard accepts(token) else { return }
        let candidates = receipts.filter { targets.contains($0.scriptID) && visible[.script($0.scriptID)] != nil }
        let groups = Dictionary(grouping: candidates, by: \.scriptID)
        for id in targets {
            guard var state = visible[.script(id)] else { continue }
            state.isLoading = false
            guard let group = groups[id], group.count == 1 else {
                state.freshness = .unknown; state.loadIssue = groups[id] == nil ? .missingReceipt : .duplicateReceipt
                visible[.script(id)] = state; continue
            }
            let receipt = group[0]
            state.freshness = receipt.freshness; state.loadIssue = nil
            let success = lastSuccess(receipt)
            switch receipt.freshness {
            case .fresh:
                if let success {
                    if let retained = state.retainedContent,
                       success.updatedAt < retained.updatedAt || (success.updatedAt == retained.updatedAt && success != retained) {
                        state.freshness = .unknown; state.loadIssue = .staleReceipt
                    } else { state.lastSuccess = success; state.retainedSourceCache = nil }
                }
                else { state.freshness = .unknown; state.loadIssue = .incompleteReceipt }
            case .expired, .failedRefresh, .clockRollback:
                // A newer complete source tuple may be the last successful stored content. Display
                // that tuple atomically while preserving expired/failed/rollback; do not promote it
                // to this callback's success. An older or conflicting tuple cannot replace it.
                if let success {
                    if let retained = state.retainedContent {
                        if success.updatedAt < retained.updatedAt || (success.updatedAt == retained.updatedAt && success != retained) {
                            state.freshness = .unknown; state.loadIssue = .staleReceipt
                        } else if success.updatedAt > retained.updatedAt { state.retainedSourceCache = success }
                    } else { state.retainedSourceCache = success }
                } else { state.freshness = .unknown; state.loadIssue = .incompleteReceipt }
            case .neverSucceeded, .unknown:
                // UNKNOWN text/time is never promoted to a new successful result.
                break
            }
            visible[.script(id)] = state
        }
        changed()
    }
    private func lastSuccess(_ receipt: NativeScriptPanelReceipt) -> NativeScriptPanelLastSuccess? {
        guard let title = receipt.title, let content = receipt.content, let updatedAt = receipt.updatedAt,
              title.utf8.count <= 4_096, content.utf8.count <= 262_144,
              updatedAt.timeIntervalSince1970.isFinite, (0..<32_503_680_000).contains(updatedAt.timeIntervalSince1970)
        else { return nil }
        if let expiry = receipt.expiresAt {
            guard expiry.timeIntervalSince1970.isFinite, (0..<32_503_680_000).contains(expiry.timeIntervalSince1970) else { return nil }
        }
        return .init(title: title, content: content, updatedAt: updatedAt, expiresAt: receipt.expiresAt,
                     style: receipt.style, icon: receipt.icon, iconColor: receipt.iconColor)
    }
    private func failed(token: Token, targets: Set<UUID>) {
        guard accepts(token) else { return }
        for id in targets {
            visible[.script(id)]?.isLoading = false; visible[.script(id)]?.freshness = .unknown; visible[.script(id)]?.loadIssue = .callbackFailed
        }
        changed()
    }
    /// Drains the bounded original UI callbacks and one coalesced static reload. No worker-join claim.
    func joinOwnCallbacks() async {
        while !callbacks.isEmpty {
            let joins = callbacks.values.map(\.join)
            for join in joins { await join.value }
        }
    }
    /// Immediately invalidates UI; then awaits every owned callback, even if load ignores cancellation.
    /// Call from the parent's lifecycle owner, not from inside the load callback itself.
    func shutdownAndJoin() async {
        if !isShutdown {
            isShutdown = true; isMenuOpen = false; presentation = UUID(); currentRequest = nil
            staticScope = UUID(); staticReloadPending = false
            for id in panelIDs { visible[.script(id)]?.isLoading = false }
            changed()
        }
        await joinOwnCallbacks()
    }
}
