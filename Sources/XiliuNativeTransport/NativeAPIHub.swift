import Foundation
import XiliuCore

package actor NativeAPIHub {
    package static let byteBudget = 32 * 1024 * 1024
    package static let pollBatchLimit = 64
    private static let persistentCoreStreams: Set<String> = [
        "SubscribeServiceStatus",
        "SubscribeLog",
        "SubscribeStatus",
        "SubscribeConnections"
    ]
    package let id = UUID(), binding: NativeAPIBinding
    package let endpoint: NativeAPIEndpoint
    private var tasks: [String: Task<Void, Never>] = [:], calls: [UUID: Task<Void, Error>] = [:]
    private var events: [(NativeAPIEvent, Data)] = [], bytes = 0, sequence: UInt64 = 0, closed = false
    private var specialized:NativeSpecializedHub?
    package init(binding: NativeAPIBinding, endpoint: NativeAPIEndpoint) { self.binding = binding; self.endpoint = endpoint }
    package func start() {
        guard tasks.isEmpty, !closed else { return }
        let streams = ["SubscribeServiceStatus", "SubscribeLog", "SubscribeStatus", "SubscribeGroups", "SubscribeClashMode", "SubscribeConnections"]
        for method in streams {
            let request = ["SubscribeStatus", "SubscribeConnections"].contains(method) ? ProtoMessage.field(1, UInt64(1_000_000_000)) : Data()
            tasks[method] = Task { [weak self, endpoint] in
                guard let self else { return }
                do {
                    try await NativeAPIWire.run(endpoint, method: method, message: request, streaming: true) { data in
                        try await self.publish(method, data: data)
                    }
                    if Self.persistentCoreStreams.contains(method), !Task.isCancelled {
                        await self.failed(
                            method,
                            error: NativeRuntimeFailure("apiDisconnected", "原生即時串流已結束，觀察資料已過期"),
                            callerCancelled: Task.isCancelled
                        )
                    }
                } catch {
                    await self.failed(method, error: error, callerCancelled: Task.isCancelled)
                }
                await self.ended(method)
            }
        }
        for method in ["GetVersion", "GetDefaultLogLevel", "GetClashModeStatus", "GetDeprecatedWarnings", "GetStartedAt"] {
            tasks[method] = Task { [weak self, endpoint] in
                guard let self else { return }
                do { try await NativeAPIWire.run(endpoint, method: method) { data in try await self.publish(method, data: data) } }
                catch { await self.failed(method, error: error, callerCancelled: Task.isCancelled) }
                await self.ended(method)
            }
        }
    }
    private func ended(_ method: String) { tasks[method] = nil }
    package func publish(_ method: String, data: Data, code: String? = nil,operationID:UUID?=nil) throws {
        guard !closed else { throw CancellationError() }
        guard bytes + data.count + 512 <= Self.byteBudget, events.count < 4096 else { throw NativeRuntimeFailure("resourceUnavailable", "觀察佇列達 32 MiB／4096 訊息；請明確重連，沒有截斷列表") }
        sequence += 1
        events.append((.init(id: UUID(), method: method, length: data.count, digest: NativeWire.digest(data), at: Date(), sequence: sequence, code: code,operationID:operationID), data)); bytes += data.count + 512
    }
    private func failed(_ method: String, error: Error, callerCancelled: Bool = false) {
        guard !closed else { return }
        if error is CancellationError {
            guard !callerCancelled else { return }
        }
        let failure = error as? NativeRuntimeFailure ?? NativeRuntimeFailure("apiDisconnected", "原生 API 中斷，觀察資料已過期")
        // Resource exhaustion invalidates the channel, never silently drops data.
        if failure.code == "resourceUnavailable" {
            for task in tasks.values { task.cancel() }
            events.removeAll(); bytes = 0
        }
        try? publish(failure.code == "resourceUnavailable" ? "channel" : method, data: Data(failure.message.utf8), code: failure.code)
    }
    package func reportFailureForTesting(_ method: String, error: Error, callerCancelled: Bool) {
        failed(method, error: error, callerCancelled: callerCancelled)
    }
    package func poll() async -> ([NativeAPIEvent], Int, Int) { (Array(events.prefix(Self.pollBatchLimit).map(\.0)), tasks.count + (await specialized?.activeCount() ?? 0), bytes) }
    package func specializedCall(_ request:NativeAPIRequest) async throws ->NativeSpecializedReceipt {
        guard !closed else{throw NativeRuntimeFailure("staleBinding","專門控制通道已關閉")}
        if specialized==nil{specialized=NativeSpecializedHub(endpoint:endpoint,binding:binding){[weak self] method,data,code,id in guard let self else{throw CancellationError()};try await self.publish(method,data:data,code:code,operationID:id)}}
        switch request.command {
        case "specializedStart":return try await specialized!.start(request)
        case "specializedQuery":guard let id=request.originalID else{throw NativeRuntimeFailure("operationIdentity","缺少原專門工作身分")};return try await specialized!.query(id)
        case "specializedCancel":guard let id=request.originalID else{throw NativeRuntimeFailure("operationIdentity","缺少原取消工作身分")};return try await specialized!.cancel(id)
        case "specializedSend":guard let id=request.originalID,let message=request.message else{throw NativeRuntimeFailure("operationIdentity","缺少 USB provider 工作／訊息")};return try await specialized!.send(id,message:message)
        default:throw NativeRuntimeFailure("methodUnsupported","不支援此專門操作")
        }
    }
    package func specializedReceipts() async ->[NativeSpecializedReceipt]{await specialized?.receipts() ?? []}
    package func takeCertificate(_ request:NativeAPIRequest) async throws ->Data {
        guard !closed,let id=request.originalID,let specialized else{throw NativeRuntimeFailure("certificateUnavailable","原憑證作業已關閉")}
        return try await specialized.takeCertificate(id,confirmed:request.userConfirmedSensitive)
    }
    package func page(_ id: UUID, offset: Int) throws -> (Data, Int, Bool) {
        guard !closed, let event = events.first(where: { $0.0.id == id }), offset >= 0, offset <= event.1.count else { throw NativeRuntimeFailure("eventExpired", "觀察訊息已釋放／不存在") }
        let end = min(offset + 32 * 1024, event.1.count)
        return (event.1.subdata(in: offset..<end), end, end == event.1.count)
    }
    package func acknowledge(_ id: UUID) {
        if let index = events.firstIndex(where: { $0.0.id == id }) { bytes -= events[index].1.count + 512; events.remove(at: index) }
    }
    package func mutate(_ method: String, message: Data) async throws {
        guard !closed else { throw NativeRuntimeFailure("staleBinding", "觀察通道已关闭") }
        let call = UUID()
        let task = Task { [endpoint] in try await NativeAPIWire.run(endpoint, method: method, message: message) { _ in } }
        calls[call] = task; defer { calls[call] = nil }
        try await task.value
        guard !closed else { throw NativeRuntimeFailure("outcomeUnknown", "worker 在 ACK 期間更換；不能宣稱變更成功") }
    }
    // A bounded readback subscription; cancel immediately after its first native snapshot.
    package func readback(_ method: String) async throws {
        guard !closed else { throw NativeRuntimeFailure("staleBinding", "回讀通道已關閉") }
        guard ["SubscribeGroups", "GetClashModeStatus"].contains(method) else { throw NativeRuntimeFailure("methodUnsupported", "此回讀不能與既有訂閱合流") }
        let endpoint = self.endpoint, call = UUID()
        let task = Task { [weak self] in
            guard let self else { return }
            do {
                try await NativeAPIWire.run(endpoint, method: method, message: Data(), streaming: method.hasPrefix("Subscribe")) { data in
                    try await self.publish(method, data: data)
                    if method.hasPrefix("Subscribe") { throw NativeAPIReadbackComplete() }
                }
            } catch is NativeAPIReadbackComplete { }
        }
        calls[call] = task; defer { calls[call] = nil }
        try await task.value
        guard !closed else { throw NativeRuntimeFailure("staleBinding", "舊回讀通道已作廢") }
    }
    package func close() async {
        closed = true; let old = Array(tasks.values), pending = Array(calls.values)
        await specialized?.close()
        for task in old { task.cancel() }; for task in pending { task.cancel() }
        tasks.removeAll(); calls.removeAll(); events.removeAll(); bytes = 0
        for task in old { await task.value }; for task in pending { _ = try? await task.value }
    }
}
private struct NativeAPIReadbackComplete: Error { }
