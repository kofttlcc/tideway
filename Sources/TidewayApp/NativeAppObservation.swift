import Foundation
import Combine
import TidewayNativeTransport
import TidewayCore

@MainActor final class NativeAppObservation: ObservableObject, CustomReflectable, CustomDebugStringConvertible {
    nonisolated var debugDescription: String {
        "NativeAppObservation(\(ObjectIdentifier(self)))"
    }

    nonisolated var customMirror: Mirror {
        Mirror(self, children: EmptyCollection(), displayStyle: .class)
    }

    nonisolated static let nonRecoverableChannelCodes: Set<String> = [
        "grpc16",
        "apiConfigurationUnavailable",
        "apiAmbiguous",
        "apiProtocolUnsupported",
        "apiOwnershipUnavailable",
        "listenerMappingRequired",
        "choiceRequired",
        "listenerChoiceRequired",
        "unavailable"
    ]

    nonisolated static func isRecoverableChannelDisconnect(_ code: String) -> Bool {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        return !nonRecoverableChannelCodes.contains(trimmed)
    }

    nonisolated static func isRecoverableStreamDisconnect(_ code: String) -> Bool {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isRecoverableChannelDisconnect(trimmed) else { return false }
        if trimmed.hasPrefix("grpc") {
            return trimmed == "grpc14"
        }
        return true
    }

    let specialized=NativeAppSpecialized()
    @Published private(set) var status = "核心尚未執行 · 即時資料未知"
    @Published private(set) var choices: [NativeAPIChoice] = []
    @Published private(set) var binding: NativeAPIBinding?
    @Published private(set) var channel: UUID?
    @Published private(set) var groups: [NativeAPIGroup] = []
    @Published private(set) var connections: [String: NativeAPIConnection] = [:]
    @Published private(set) var activeConnectionCount: Int = 0
    @Published private(set) var connectionResetEpoch: UInt64 = 0
    @Published private(set) var connectionsRevision: UInt64 = 0
    @Published private(set) var modes: [String] = []
    @Published private(set) var mode: String?
    @Published private(set) var logs: [String] = []
    @Published private(set) var logBaseSequence: UInt64 = 0
    @Published private(set) var stdout = ""
    @Published private(set) var stdoutAt: Date?
    private var logResetAt: Date?
    @Published private(set) var version: String?
    @Published private(set) var apiVersion: UInt64?
    @Published private(set) var startedAt: Date?
    @Published private(set) var logLevel: UInt64?
    @Published private(set) var service: String?
    @Published private(set) var traffic: ProtoMessage?
    @Published private(set) var trafficAt: Date?
    @Published private(set) var sampleCount = 0
    @Published private(set) var warnings: [String] = []
    @Published private(set) var updates: [String: Date] = [:]
    @Published private(set) var errors: [String: String] = [:]
    @Published private(set) var actionStatus: String?
    @Published private(set) var busy = false
    @Published private(set) var activeStreams = 0
    @Published var section = "diagnostics"
    @Published var connectionSearch = ""
    @Published var logSearch = ""
    @Published var logFilter = ""
    @Published var expandedConnections: Set<String> = []
    var filteredConnections: [NativeAPIConnection] {
        let query = connectionSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        return connections.values.filter { connection in
            query.isEmpty || [connection.id, connection.domain, connection.source, connection.destination, connection.rule, connection.outbound, connection.inbound, connection.processPath ?? "", connection.userName ?? ""].contains { $0.localizedCaseInsensitiveContains(query) }
        }.sorted { ($0.closedAt == 0 ? 0 : 1, $0.createdAt) < ($1.closedAt == 0 ? 0 : 1, $1.createdAt) }
    }
    var filteredLogs: [(offset: Int, element: String)] {
        let query = logSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = Int(truncatingIfNeeded: logBaseSequence)
        return logs.enumerated().compactMap { offset, element in
            guard (query.isEmpty || element.localizedCaseInsensitiveContains(query))
                    && (logFilter.isEmpty || element.hasPrefix("[" + logFilter + "] ")) else {
                return nil
            }
            return (offset: base &+ offset, element: element)
        }
    }
    @Published var selectedChoice = ""
    @Published private(set) var listeners: [NativeAPIListenerChoice] = []
    @Published var selectedListener = ""
    @Published private(set) var activeListener: NativeAPIListenerChoice?
    @Published var connectionOptions = NativeAPIConnectionOptions()
    @Published var endpointSettingsStatus = ""
    @Published private(set) var connecting = false
    private var client: NativeRuntimeClient?, pollTask: Task<Void, Never>?
    @Published private(set) var unknownAction: String?
    private(set) var pendingMutation: NativeAPIRequest?
    private var epoch = UUID(), displayedBytes = 0
    private var lastDiagnosticsRevision: UInt64?
    private(set) var currentStreamProfile: NativeAPIStreamProfile = .full
    var canMutate: Bool { live && !busy && pendingMutation == nil }
    private(set) var events: [NativeAPIEvent] = []
    var observer: ((NativeAPIEvent, Data) -> Void)?
    var onConnectionsUpdated: (([NativeAPIConnection]) -> Void)?
    var onChannelDisconnected: ((String?) -> Void)?
    weak var logbook: NativeAppLogbook?
    var live: Bool { channel != nil && !["apiDisconnected", "noEffectiveWorker", "staleBinding", "resourceUnavailable"].contains(errors["channel"] ?? "") }
    var connectionsStreamUnavailableCode: String? {
        guard live else { return nil }
        return errors["SubscribeConnections"]
    }
    func shouldBlockAutoReconnect(workerID: UUID?, sourceDigest: String? = nil) -> Bool {
        if let errCode = errors["channel"], !Self.isRecoverableChannelDisconnect(errCode) {
            guard let boundWorkerID = binding?.workerID, let workerID else {
                return errCode == "unavailable"
            }
            if boundWorkerID == workerID,
               sourceDigest == nil || binding?.sourceDigest == sourceDigest {
                return true
            }
        }
        guard let binding, let workerID, binding.workerID == workerID else {
            return false
        }
        if let sourceDigest, binding.sourceDigest != sourceDigest {
            return false
        }
        if errors["channel"] == nil {
            if choices.isEmpty || choices.count > 1 {
                return true
            }
            if choices.count == 1, !listeners.isEmpty, choices[0].mappingConfirmed != true {
                return true
            }
        }
        return false
    }
    var isFixture:Bool{false}
    var activeConnections: [NativeAPIConnection] { connections.values.filter { $0.closedAt == 0 }.sorted { $0.createdAt < $1.createdAt } }
    var trafficCurrent: Bool { live && errors["SubscribeStatus"] == nil && trafficAt.map { Date().timeIntervalSince($0) < 4 } == true }
    func close() async {
        specialized.didClose(false)
        specialized.invalidate()
        epoch = UUID(); pollTask?.cancel(); pollTask = nil; lastDiagnosticsRevision = nil
        let current = client, previousChannel = channel; channel = nil; binding = nil; client = nil
        choices=[];listeners=[];selectedChoice="";selectedListener="";activeListener=nil;connectionOptions = .init();connecting=false
        groups = []; connections = [:]; activeConnectionCount = 0; connectionResetEpoch &+= 1; connectionsRevision &+= 1; modes = []; mode = nil; traffic = nil; trafficAt = nil; sampleCount = 0
        logBaseSequence &+= UInt64(max(1, logs.count))
        service = nil; version = nil; apiVersion = nil; startedAt = nil; logLevel = nil; warnings = []; logs = []; updates = [:]; errors = [:]; displayedBytes = 0
        if let current, !current.isInvalidated { var value = NativeAPIRequest("close", sessionID: current.sessionID); value.channel = previousChannel; if let reply=try? await current.observe(value){specialized.didClose(reply.successful && reply.complete)} }
        status = "即時觀察已關閉 · 資料未知"; activeStreams = 0
    }
    func connect(_ client: NativeRuntimeClient) async {
        await close(); self.client = client; let token = epoch
        do {
            var discovered:[NativeAPIChoice]=[],offset=0,firstBinding:NativeAPIBinding?
            var result:NativeAPIReply
            repeat {
                var request=NativeAPIRequest("discover",sessionID:client.sessionID);request.offset=offset
                result=try await client.observe(request)
                guard token==epoch else{return}
                guard result.successful else{throw NativeRuntimeFailure(result.code ?? "apiUnavailable",result.message ?? "API 來源觀察未知")}
                if let firstBinding {guard result.binding==firstBinding else{throw NativeRuntimeFailure("staleBinding","API 來源在分頁期间已切換")}}else{firstBinding=result.binding}
                discovered+=result.choices
                let next=result.nextOffset ?? offset
                guard result.complete || next>offset else{throw NativeRuntimeFailure("pageRange","API 來源分頁沒有前進")}
                offset=next
            } while !result.complete
            guard token == epoch else { return }
            stdout = result.stdout ?? ""; stdoutAt = Date(); choices = discovered; binding = result.binding
            guard result.successful else { status = result.message ?? "觀察未知"; errors["channel"] = result.code; return }
            if pendingMutation != nil { await reconcile(via: client) }
            if choices.count == 1 {
                await selectAPI(choices[0].id)
                if listeners.count==1,choices[0].mappingConfirmed==true{await open()}
            }
            else { selectedChoice = ""; status = choices.isEmpty ? "有效配置沒有原生 API · 可使用核心日誌與啟停" : "請選擇有效配置的 API 服務" }
        } catch { guard token == epoch else { return }; let failure=error as? NativeRuntimeFailure;status = failure?.message ?? "觀察連線未知"; errors["channel"] = failure?.code ?? "apiDisconnected" }
    }
    func selectAPI(_ id:String) async {
        guard let client,let binding,choices.contains(where:{$0.id==id}) else{return}
        epoch=UUID();let token=epoch;pollTask?.cancel();pollTask=nil;connecting=false
        if let channel {var close=NativeAPIRequest("close",sessionID:client.sessionID);close.channel=channel;_ = try? await client.observe(close)}
        guard token==epoch else{return}
        channel=nil;invalidateValues();activeListener=nil;selectedChoice=id;selectedListener="";listeners=[]
        connectionOptions = .init();endpointSettingsStatus=""
        do {
            var values:[NativeAPIListenerChoice]=[],offset=0,digest:String?
            var result:NativeAPIReply
            repeat {
                var request=NativeAPIRequest("discover",sessionID:client.sessionID);request.binding=binding;request.choice=id;request.offset=offset;request.discoveryDigest=digest
                result=try await client.observe(request)
                guard token==epoch else{return}
                guard result.successful,result.binding==binding else{throw NativeRuntimeFailure(result.code ?? "staleBinding",result.message ?? "listener 觀察已失效")}
                digest=result.discoveryDigest;values+=result.listeners
                let next=result.nextOffset ?? offset
                guard result.complete || next>offset else{throw NativeRuntimeFailure("pageRange","listener 分頁沒有前進")};offset=next
            } while !result.complete
            listeners=values
            if let refreshed=result.choices.first,let index=choices.firstIndex(where:{$0.id==id}){choices[index]=refreshed}
            if values.count==1{selectedListener=values[0].id}
            loadAPIConnectionPreference()
            if connectionOptions.serverName.isEmpty {
                connectionOptions.serverName=selectedAPI?.tlsServerName.flatMap({$0.isEmpty ? nil:$0}) ?? values.first?.connectionHost ?? selectedAPI?.nativeListen ?? ""
            }
            status=values.isEmpty ? "此 worker 尚未觀察到相符 listener；可重新觀察，原生配置保留":"請選擇實際 listener 並連線；來源與埠不按 FD 順序推定"
        }catch {guard token==epoch else{return};let failure=error as? NativeRuntimeFailure;status=failure?.message ?? "listener 觀察未知";errors["channel"]=failure?.code ?? "apiDisconnected"}
    }
    var selectedAPI:NativeAPIChoice?{choices.first{$0.id==selectedChoice}}
    private func invalidateValues() {
        specialized.invalidate()
        groups = []; connections = [:]; activeConnectionCount = 0; connectionResetEpoch &+= 1; connectionsRevision &+= 1; modes = []; mode = nil; traffic = nil; trafficAt = nil; sampleCount = 0
        service = nil; version = nil; apiVersion = nil; startedAt = nil; logLevel = nil; warnings = []; activeStreams = 0
        logBaseSequence &+= UInt64(max(1, logs.count))
        logs = []; displayedBytes = 0; updates = [:]
    }
    func open() async {
        guard let client, let binding, !selectedChoice.isEmpty else { return }
        epoch = UUID(); pollTask?.cancel(); pollTask = nil; lastDiagnosticsRevision = nil
        let token = epoch, previousChannel = channel,sourceChoice=selectedChoice,listenerChoice=selectedListener,options=connectionOptions
        channel = nil; invalidateValues(); activeListener=nil;errors["channel"]=nil;status = "正在連接選定的原生 API";connecting=true
        defer{if token==epoch{connecting=false}}
        do {
            if let previousChannel {
                var close = NativeAPIRequest("close", sessionID: client.sessionID); close.channel = previousChannel
                _ = try await client.observe(close)
                guard token == epoch else { return }
            }
            var request = NativeAPIRequest("open", sessionID: client.sessionID); request.binding = binding; request.choice = sourceChoice
            request.listenerID=listenerChoice.isEmpty ? nil:listenerChoice;request.connectionOptions=options
            let result = try await client.observe(request)
            guard token == epoch else {
                if let id = result.channel { var close = NativeAPIRequest("close", sessionID: client.sessionID); close.channel = id; _ = try? await client.observe(close) }
                return
            }
            guard result.successful, result.binding == binding, let channel = result.channel else { status = result.message ?? "API 無法使用"; errors["channel"] = result.code ?? "apiUnavailable"; return }
            logBaseSequence &+= UInt64(max(1, logs.count))
            updates = [:]; errors = [:]; logs = []; displayedBytes = 0
            self.channel = channel; status = "已連接原生 API · 等待各項資料"
            activeListener=result.selectedListener
            if currentStreamProfile != .full {
                await applyStreamProfileToOpenChannel(currentStreamProfile)
            }
            pollTask = Task { [weak self] in
                var consecutiveBurstPolls = 0
                while !Task.isCancelled {
                    let hasMore = await self?.poll(token: token) ?? false
                    guard !Task.isCancelled else { break }
                    if hasMore && consecutiveBurstPolls < 8 {
                        consecutiveBurstPolls += 1
                        await Task.yield()
                    } else {
                        consecutiveBurstPolls = 0
                        let idleSleepMs: Int
                        switch self?.currentStreamProfile ?? .full {
                        case .full: idleSleepMs = 200
                        case .statusOnly: idleSleepMs = 1_000
                        case .paused: idleSleepMs = 2_000
                        }
                        try? await Task.sleep(for: .milliseconds(hasMore ? 20 : idleSleepMs))
                    }
                }
            }
        } catch {
            guard token == epoch else { return }
            channel = nil; invalidateValues(); status = "API 連線未確認"; errors["channel"] = "apiDisconnected"
        }
    }
    private func applyStreamProfileToOpenChannel(_ target: NativeAPIStreamProfile) async {
        guard live, let client else { return }
        let expected = epoch
        do {
            var req = try request("setStreamProfile")
            req.streamProfile = target
            let reply = try await client.observe(req)
            guard expected == epoch, reply.successful else { return }
            if activeStreams != reply.activeStreams {
                activeStreams = reply.activeStreams
            }
        } catch {
            // Channel disconnect is handled by the existing poll recovery path.
        }
    }
    func setStandbyMode(_ standby: Bool, keepStatusStream: Bool) async {
        let target: NativeAPIStreamProfile = standby ? (keepStatusStream ? .statusOnly : .paused) : .full
        currentStreamProfile = target
        await applyStreamProfileToOpenChannel(target)
    }
    private func request(_ command: String) throws -> NativeAPIRequest {
        guard let client, let binding, let channel, !client.isInvalidated else { throw NativeRuntimeFailure("apiDisconnected", "原生 API 尚未連線") }
        var value = NativeAPIRequest(command, sessionID: client.sessionID); value.binding = binding; value.channel = channel; return value
    }
    func specializedRequest(_ command:String) throws ->NativeAPIRequest{try request(command)}
    func specializedSend(_ request:NativeAPIRequest) async throws ->NativeAPIReply {
        guard let client,request.binding==binding,request.channel==channel else{throw NativeRuntimeFailure("staleBinding","專門操作不屬於目前核心通道")}
        return try await client.observe(request)
    }
    func specializedOutcome(_ request:NativeAPIRequest) async throws ->NativeAPIReply {
        guard request.command=="specializedQuery",let client,request.sessionID==client.sessionID,!client.isInvalidated else{throw NativeRuntimeFailure("outcomeUnknown","原認證 session 已釋放；不會向新 session 重送原操作")}
        return try await client.observe(request)
    }
    @discardableResult
    func poll(token: UUID? = nil) async -> Bool {
        let expected = token ?? epoch, resultChannel = channel
        guard expected == epoch, let client, channel != nil else { return false }
        do {
            var pollReq = try request("poll")
            pollReq.lastDiagnosticsRevision = lastDiagnosticsRevision
            let result = try await client.observe(pollReq)
            guard expected == epoch else { return false }
            guard result.successful, result.binding == binding else { throw NativeRuntimeFailure(result.code ?? "staleBinding", result.message ?? "觀察已過期") }
            if let rev = result.diagnosticsRevision {
                lastDiagnosticsRevision = rev
            }
            if let freshStdout = result.stdout, freshStdout != stdout {
                stdout = freshStdout
                stdoutAt = Date()
            }
            if activeStreams != result.activeStreams {
                activeStreams = result.activeStreams
            }
            for event in result.events {
                guard expected == epoch else { return false }
                var bytes = Data(), offset = 0
                repeat {
                    var page = try request("page"); page.eventID = event.id; page.offset = offset
                    let value = try await client.observe(page)
                    guard expected == epoch else { return false }
                    guard value.successful, value.binding == binding, let data = value.data, let next = value.nextOffset, next == offset + data.count, next <= event.length else { throw NativeRuntimeFailure("eventIncomplete", "原生資料分頁未完整回讀") }
                    bytes.append(data); offset = next
                    if value.complete { break }
                } while offset < event.length
                guard offset == event.length, NativeWire.digest(bytes) == event.digest else { throw NativeRuntimeFailure("eventIncomplete", "原生資料長度／SHA-256 不符") }
                logbook?.apiEvent(event,binding:binding,sessionID:client.sessionID)
                try ingest(event, bytes: bytes)
                observer?(event, bytes)
                var ack = try request("ack"); ack.eventID = event.id; _ = try await client.observe(ack)
            }
            await specialized.refresh(self)
            let connectedStatus = "原生 API 已連接 · 各項時間與可用性見下方"
            if live && status != connectedStatus { status = connectedStatus }
            return live && result.events.count >= NativeAPIHub.pollBatchLimit
        } catch {
            guard expected == epoch else { return false }
            let failure = error as? NativeRuntimeFailure
            let disconnectCode = failure?.code ?? "apiDisconnected"
            status = failure?.message ?? "觀察連線中斷 · 資料已過期"; errors["channel"] = disconnectCode
            pollTask?.cancel(); channel = nil; invalidateValues()
            logbook?.failureObserved(sessionID:client.sessionID,operationID:nil)
            if !client.isInvalidated { var value = NativeAPIRequest("close", sessionID: client.sessionID); value.channel = resultChannel; _ = try? await client.observe(value) }
            if expected == epoch, Self.isRecoverableChannelDisconnect(disconnectCode) {
                onChannelDisconnected?(disconnectCode)
            }
            return false
        }
    }
    var retainedDisplayedLogBytes: Int { displayedBytes }
    func ingestForTesting(_ event: NativeAPIEvent, bytes: Data) throws {
        try ingest(event, bytes: bytes)
    }
    func seedStateForTesting(
        binding: NativeAPIBinding? = nil,
        channel: UUID? = nil,
        choices: [NativeAPIChoice] = [],
        listeners: [NativeAPIListenerChoice] = [],
        errors: [String: String] = [:]
    ) {
        self.binding = binding
        self.channel = channel
        self.choices = choices
        self.listeners = listeners
        self.errors = errors
    }
    nonisolated static func stripANSISGR(_ input: String) -> String {
        let utf8 = input.utf8
        guard utf8.contains(0x1B) else { return input }
        var out: [UInt8] = []
        out.reserveCapacity(utf8.count)
        var i = utf8.startIndex
        let end = utf8.endIndex
        while i < end {
            let b = utf8[i]
            if b == 0x1B {
                let next = utf8.index(after: i)
                if next < end, utf8[next] == 0x5B { // '['
                    var scan = utf8.index(after: next)
                    while scan < end {
                        let c = utf8[scan]
                        if (c >= 0x30 && c <= 0x39) || c == 0x3B { // '0'..'9' or ';'
                            scan = utf8.index(after: scan)
                        } else {
                            break
                        }
                    }
                    if scan < end, utf8[scan] == 0x6D { // 'm'
                        i = utf8.index(after: scan)
                        continue
                    }
                }
            }
            out.append(b)
            i = utf8.index(after: i)
        }
        return String(decoding: out, as: UTF8.self)
    }

    private func ingest(_ event: NativeAPIEvent, bytes: Data) throws {
        if NativeSpecializedMethods.all.contains(event.method){try specialized.ingest(event,bytes:bytes);return}
        if let code = event.code {
            if event.method == "channel" || code == "grpc16" { throw NativeRuntimeFailure(code, code == "grpc16" ? "API 認證遭拒，資料未知" : String(decoding: bytes, as: UTF8.self)) }
            if ["SubscribeConnections", "SubscribeStatus"].contains(event.method),
               Self.isRecoverableStreamDisconnect(code) {
                let detail = String(decoding: bytes, as: UTF8.self)
                throw NativeRuntimeFailure(code, detail.isEmpty ? "即時連線／流量觀察串流中斷，正在重新同步" : detail)
            }
            errors[event.method] = code
            switch event.method {
            case "SubscribeGroups": groups = []
            case "SubscribeConnections": connections = [:]; activeConnectionCount = 0; connectionResetEpoch &+= 1; connectionsRevision &+= 1
            case "SubscribeClashMode", "GetClashModeStatus": mode = nil; modes = []
            case "SubscribeStatus": traffic = nil; trafficAt = nil
            case "SubscribeServiceStatus": service = nil
            case "GetVersion": version = nil; apiVersion = nil
            case "GetDefaultLogLevel": logLevel = nil
            case "GetStartedAt": startedAt = nil
            case "GetDeprecatedWarnings": warnings = []
            default: break
            }
            return
        }
        errors[event.method] = nil; updates[event.method] = event.at
        let value = try ProtoMessage(bytes)
        switch event.method {
        case "GetVersion": version = value.string(1); apiVersion = value.number(2)
        case "GetStartedAt": startedAt = Date(timeIntervalSince1970: Double(value.number(1)) / 1000)
        case "GetDefaultLogLevel": logLevel = value.number(1)
        case "SubscribeServiceStatus": service = ["閒置", "啟動中", "執行中", "停止中", "失敗"].indices.contains(Int(value.number(1))) ? ["閒置", "啟動中", "執行中", "停止中", "失敗"][Int(value.number(1))] : "未知"
        case "SubscribeStatus": traffic = value; trafficAt = event.at; sampleCount += 1
        case "SubscribeGroups": groups = try NativeAPIGroup.read(bytes)
        case "GetClashModeStatus": modes = value.bytes(1).map { String(decoding: $0, as: UTF8.self) }; mode = value.string(2)
        case "SubscribeClashMode": mode = value.string(3)
        case "SubscribeLog":
            if value.number(2) != 0 {
                logBaseSequence &+= UInt64(max(1, logs.count))
                logs = []
                displayedBytes = 0
                logResetAt = event.at
            }
            let lines = try value.bytes(1).map {
                let p = try ProtoMessage($0)
                return "[\(p.number(1))] " + Self.stripANSISGR(p.string(2))
            }
            let removed = TidewayLogPruner.appendAndPrune(lines: lines, into: &logs, displayedBytes: &displayedBytes)
            if removed > 0 { logBaseSequence &+= UInt64(removed) }
            let rawLogBytes = logs.count == 1 ? logs[0].utf8.count : displayedBytes
            guard rawLogBytes <= NativeAPIHub.byteBudget else { throw NativeRuntimeFailure("resourceUnavailable", "日誌顯示已達 \(NativeAPIHub.byteBudget / (1024 * 1024)) MiB；請清除日誌或重新連線，未截斷內容") }
        case "SubscribeConnections":
            let isReset = value.number(2) != 0
            var nextConnections = isReset ? [:] : connections
            var nextActiveCount = isReset ? 0 : activeConnectionCount
            if isReset { connectionResetEpoch &+= 1 }
            var touchedIDs: [String] = []
            var touchedSet: Set<String> = []
            let rawItems = value.bytes(1)
            touchedIDs.reserveCapacity(rawItems.count)
            for raw in rawItems {
                let p = try ProtoMessage(raw), id = p.string(2)
                if let body = p.bytes(3).first {
                    let connection = try NativeAPIConnection.read(body, at: event.at)
                    let prevWasActive = nextConnections[connection.id]?.closedAt == 0
                    let nowIsActive = connection.closedAt == 0
                    if !prevWasActive && nowIsActive { nextActiveCount += 1 }
                    else if prevWasActive && !nowIsActive { nextActiveCount = max(0, nextActiveCount - 1) }
                    nextConnections[connection.id] = connection
                    if touchedSet.insert(connection.id).inserted { touchedIDs.append(connection.id) }
                } else if let current = nextConnections[id] {
                    let updated = current.update(up: p.number(4), down: p.number(5), closed: p.number(6), at: event.at)
                    if current.closedAt == 0 && updated.closedAt != 0 {
                        nextActiveCount = max(0, nextActiveCount - 1)
                    } else if current.closedAt != 0 && updated.closedAt == 0 {
                        nextActiveCount += 1
                    }
                    nextConnections[id] = updated
                    if touchedSet.insert(id).inserted { touchedIDs.append(id) }
                }
            }
            // Snapshot deltaBatch before pruning so newly-closed connections still settle into TidewayTrafficStatsStore.
            let deltaBatch = isReset ? Array(nextConnections.values) : touchedIDs.compactMap { nextConnections[$0] }
            TidewayConnectionPruner.pruneClosedIfNeeded(
                connections: &nextConnections,
                softCap: 4_000,
                targetCap: 3_000,
                isClosed: { $0.closedAt > 0 },
                sortTimestamp: { max($0.closedAt, $0.createdAt) },
                id: \.id
            )
            connections = nextConnections
            if activeConnectionCount != nextActiveCount {
                activeConnectionCount = nextActiveCount
            }
            connectionsRevision &+= 1
            onConnectionsUpdated?(deltaBatch)
            guard connections.count * 1024 <= NativeAPIHub.byteBudget else {
                throw NativeRuntimeFailure("resourceUnavailable", "連線顯示預算已滿，未截斷列表；請明確重連")
            }
        case "GetDeprecatedWarnings": warnings = try value.bytes(1).map { let p = try ProtoMessage($0); return p.string(1) + " " + p.string(4) + " " + p.string(3) }
        default: break
        }
    }

    private func pruneClosedConnectionsIfNeeded() {
        TidewayConnectionPruner.pruneClosedIfNeeded(
            connections: &connections,
            softCap: 4_000,
            targetCap: 3_000,
            isClosed: { $0.closedAt > 0 },
            sortTimestamp: { max($0.closedAt, $0.createdAt) },
            id: \.id
        )
    }
    func mutate(_ method: String, message: Data, readback: String, verify: @escaping @MainActor () -> Bool, pending: String? = nil) async {
        guard canMutate, let client else { return }; busy = true; actionStatus = "正在控制並等待原生回讀"; defer { busy = false }
        let expected = epoch, dispatchedAt = Date()
        do {
            var value = try request("mutate"); value.method = method; value.message = message
            pendingMutation = value
            logbook?.apiIntent(value)
            let reply = try await client.observe(value)
            guard expected == epoch else { return }
            guard reply.successful, reply.complete else { throw NativeRuntimeFailure(reply.code ?? "outcomeUnknown", reply.message ?? "控制結果未確認") }
            if let pending { actionStatus = pending }
            let pollLimit = method == "URLTest" ? 65 : 40
            for _ in 0..<pollLimit {
                try await Task.sleep(for: .milliseconds(100))
                guard expected == epoch, live else { throw NativeRuntimeFailure("staleBinding", "控制期間 worker／連線已變更，結果未確認") }
                if updates[readback].map({ $0 > dispatchedAt }) == true && verify() { logbook?.apiReadback(value,reply:reply,effectConfirmed:true);actionStatus = "原生 ACK 與回讀已確認"; pendingMutation = nil; unknownAction = nil; return }
            }
            if method == "SetGroupExpand" || method == "URLTest" { pendingMutation = nil; unknownAction = nil } else { unknownAction = method }
            actionStatus = method == "SetGroupExpand"
                ? "API 已接受，但原生回讀沒有展開效果"
                : (method == "URLTest" ? "API 已接受測速請求，部分節點逾時或尚無回讀紀錄" : "API 已接受，效果尚未確認；請回讀，勿盲目重送")
            logbook?.apiReadback(value,reply:reply,effectConfirmed:false)
        } catch {
            guard expected == epoch else { if method != "URLTest" { unknownAction = method } else { pendingMutation = nil }; return }
            let code = (error as? NativeRuntimeFailure)?.code ?? "outcomeUnknown"
            if code.hasPrefix("grpc") || method == "URLTest" { pendingMutation = nil; if method == "URLTest" { unknownAction = nil } } else { unknownAction = method }
            actionStatus = "操作結果尚未確認；請回讀原操作"
            logbook?.failureObserved(sessionID:client.sessionID,operationID:pendingMutation?.id)
        }
    }
    func refreshStdout() async {
        guard let client else { return }
        let expected = epoch
        do {
            let result = try await client.observe(.init("discover", sessionID: client.sessionID))
            guard expected == epoch else { return }
            if result.successful, result.binding == binding { stdout = result.stdout ?? ""; stdoutAt = Date() }
            else { status = result.message ?? "程序日誌回讀未知" }
        } catch { status = "程序日誌回讀未知" }
    }
    func reconcile(via connected: NativeRuntimeClient? = nil) async {
        guard let client = connected ?? client, let pendingMutation else { return }
        do {
            var value = NativeAPIRequest("outcome", sessionID: client.sessionID); value.originalID = pendingMutation.id; value.binding = pendingMutation.binding
            let original = try await client.observe(value)
            guard self.pendingMutation?.id == pendingMutation.id, self.pendingMutation?.binding == pendingMutation.binding else { return }
            guard original.originalID == pendingMutation.id, original.binding == pendingMutation.binding else { throw NativeRuntimeFailure("outcomeUnknown", "原 API operation 未回讀成立") }
            if original.acknowledged {
                actionStatus = "原操作已獲 native ACK；目前狀態另行回讀"; self.pendingMutation = nil; unknownAction = nil
            } else if let code = original.code, code.hasPrefix("grpc") {
                actionStatus = "原操作被核心拒絕（" + code + "）"; self.pendingMutation = nil; unknownAction = nil
            } else if original.originalWorkerRetired {
                actionStatus = "原控制結果仍未知，已隨舊核心停止及操作收束而過期"; self.pendingMutation = nil; unknownAction = nil
            } else { actionStatus = "原操作結果仍未知 · 尚未允許再次變更"; unknownAction = pendingMutation.method }
        } catch {
            guard self.pendingMutation?.id == pendingMutation.id, self.pendingMutation?.binding == pendingMutation.binding else { return }
            actionStatus = "原操作回讀未確認 · 尚未允許再次變更"
        }
    }
    func select(group: String, item: String) async {
        await mutate("SelectOutbound", message: ProtoMessage.field(1, group) + ProtoMessage.field(2, item), readback: "SubscribeGroups") {
            guard let g = self.groups.first(where: { $0.tag == group }) else { return false }
            return g.pinSupported ? g.pinned == item : g.selected == item
        }
    }
    func clearFallbackPin(group: String) async {
        await mutate(
            "SelectOutbound",
            message: ProtoMessage.field(1, group) + ProtoMessage.field(2, ""),
            readback: "SubscribeGroups",
            verify: {
                guard let g = self.groups.first(where: { $0.tag == group }) else { return false }
                return g.pinSupported ? g.pinned.isEmpty : true
            },
            pending: "已解除主備手動鎖定 · 等待群組狀態回讀"
        )
    }
    func setMode(_ mode: String) async {
        guard modes.contains(mode) else { actionStatus = "此模式不在原生 modeList"; return }
        await mutate("SetClashMode", message: ProtoMessage.field(3, mode), readback: "GetClashModeStatus") { self.mode == mode }
    }
    func test(_ group: NativeAPIGroup) async {
        let before = Dictionary(uniqueKeysWithValues: group.items.map { ($0.tag, (time: $0.time, delay: $0.delay)) })
        let dispatchedUnix = UInt64(max(0, Int64(Date().timeIntervalSince1970)))
        await mutate("URLTest", message: ProtoMessage.field(1, group.tag), readback: "SubscribeGroups", verify: {
            guard let value = self.groups.first(where: { $0.tag == group.tag }) else { return false }
            return value.items.allSatisfy { item in
                if item.type == "block" || item.type == "dns" { return true }
                let prev = before[item.tag] ?? (time: 0, delay: 0)
                if prev.time == 0 {
                    return item.time > 0
                }
                if item.time == 0 { return true }
                if item.time > prev.time { return true }
                if item.time >= dispatchedUnix && (prev.time < dispatchedUnix || item.delay != prev.delay) { return true }
                return false
            }
        }, pending: "原生測試已開始 · 等待新的測試紀錄")
        let currentItems = self.groups.first { $0.tag == group.tag }?.items ?? []
        let updated = currentItems.filter { item in
            let prev = before[item.tag] ?? (time: 0, delay: 0)
            if item.time > prev.time { return true }
            if item.time > 0 && item.time >= dispatchedUnix && (prev.time < dispatchedUnix || item.delay != prev.delay) { return true }
            return false
        }.count
        let offlineCount = currentItems.filter { $0.time == 0 && $0.delay == 0 }.count
        let totalCount = currentItems.isEmpty ? before.count : currentItems.count
        if offlineCount > 0 {
            actionStatus = "探測紀錄已更新 \(updated)／\(totalCount) 個可用成員（\(offlineCount) 個離線或逾時） · 原生回讀已確認"
        } else {
            actionStatus = "探測紀錄已更新 \(updated)／\(totalCount) 個成員" + (updated == totalCount ? " · 原生回讀已確認" : " · 其餘未確認")
        }
    }
    func expand(_ group: NativeAPIGroup) async {
        await mutate("SetGroupExpand", message: ProtoMessage.field(1, group.tag) + ProtoMessage.field(2, group.expanded ? UInt64(0) : UInt64(1)), readback: "SubscribeGroups") { self.groups.first { $0.tag == group.tag }?.expanded == !group.expanded }
    }
    func closeConnection(_ id: String) async {
        guard UUID(uuidString: id) != nil, connections[id]?.closedAt == 0 else { return }
        await mutate("CloseConnection", message: ProtoMessage.field(1, id), readback: "SubscribeConnections") { self.connections[id]?.closedAt != 0 }
    }
    func closeAll() async {
        let ids = Set(activeConnections.map(\.id))
        await mutate("CloseAllConnections", message: Data(), readback: "SubscribeConnections") { ids.allSatisfy { self.connections[$0]?.closedAt != 0 } }
    }
    func clearLogs() async {
        let before = logResetAt
        await mutate("ClearLogs", message: Data(), readback: "SubscribeLog") { self.logResetAt != before }
    }
    func loadAPIConnectionPreference() {
        guard let binding, !selectedChoice.isEmpty else { return }
        do {
            if var options = try NativeEndpointPreference.load(
                root: NativeProductEnvironment.dataRoot,
                binding: binding,
                service: selectedChoice
            ) {
                options.confirmUncertainMapping = false
                connectionOptions = options
                endpointSettingsStatus = "已載入此原生來源的 App 連線設定；動態 listener 仍須當次選擇"
            }
        } catch {
            endpointSettingsStatus = "既有連線設定未採用：" + error.localizedDescription
        }
    }
}
