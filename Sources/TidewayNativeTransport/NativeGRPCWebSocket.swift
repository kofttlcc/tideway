import Foundation

// Fixed 1.14.2 native grpc-websockets bridge: metadata first, client body
// prefix 0, half-close 1, and server gRPC-Web frames across message boundaries.
package final class NativeGRPCWebSocket:@unchecked Sendable {
    private var socket:NativeOwnedWebSocket
    private let endpoint:NativeAPIEndpoint
    private let method:String
    private let secret:String
    private var isCancelled=false
    private let lock=NSLock()
    package init(endpoint:NativeAPIEndpoint,method:String) throws {
        guard NativeSpecializedMethods.all.contains(method) else{throw NativeRuntimeFailure("methodUnsupported","不屬於固定版專門控制入口")}
        _=try NativeAPIWire.request(endpoint,method:method,message:Data())
        self.endpoint=endpoint;self.method=method;self.secret=endpoint.secret
        socket=try NativeOwnedWebSocket(endpoint:endpoint,method:method)
    }
    package func cancel(){
        let shouldCancel=lock.withLock {
            if isCancelled { return false }
            isCancelled=true;return true
        }
        if shouldCancel { socket.cancel() }
    }
    package func rebind() throws {
        lock.withLock { isCancelled=false }
        socket.cancel()
        socket=try NativeOwnedWebSocket(endpoint:endpoint,method:method)
    }
    private func sendPacket(_ data:Data) async throws {
        guard data.count<=1<<22 else{throw NativeRuntimeFailure("specializedMessageLimit","原生 WebSocket 請求超過固定核心 4 MiB 界線；未截斷")}
        try await socket.send(data)
    }
    private func receivePacket() async throws ->Data {try await socket.receive()}
    package func send(_ message:Data) async throws {
        guard message.count+6 <= 1<<22 else{throw NativeRuntimeFailure("specializedMessageLimit","原生 WebSocket 請求超過固定核心 4 MiB 界線；未截斷")}
        var payload=Data([0,0]);var length=UInt32(message.count).bigEndian
        withUnsafeBytes(of:&length){payload.append(contentsOf:$0)};payload.append(message)
        try await sendPacket(payload)
    }
    package func run(message:Data,bidirectional:Bool=false,receive:@escaping @Sendable(Data) async throws ->Void) async throws {
        defer{cancel()}
        try await withTaskCancellationHandler {
            try await socket.start()
            var metadata="content-type: application/grpc\r\n"
            if !secret.isEmpty{metadata+="authorization: Bearer "+secret+"\r\n"}
            try await sendPacket(Data(metadata.utf8))
            try await send(message)
            if !bidirectional{try await sendPacket(Data([1]))}
            var buffered=Data()
            while true {
                try Task.checkCancellation()
                let chunk=try await receivePacket()
                guard buffered.count+chunk.count<=NativeAPIWire.frameLimit+5 else{throw NativeRuntimeFailure("resourceUnavailable","完整原生 gRPC frame 超過 32 MiB；未截斷")}
                buffered.append(chunk)
                while buffered.count>=5 {
                    let flag=buffered[buffered.startIndex]
                    var count=0;for i in 1..<5{count=(count<<8)|Int(buffered[buffered.startIndex+i])}
                    guard count<=NativeAPIWire.frameLimit else{throw NativeRuntimeFailure("resourceUnavailable","原生 gRPC 單訊息超過 32 MiB；未截斷")}
                    guard buffered.count>=5+count else{break}
                    let payload=buffered.subdata(in:(buffered.startIndex+5)..<(buffered.startIndex+5+count))
                    buffered=Data(buffered.dropFirst(5+count))
                    if flag==0{try await receive(payload)}
                    else if flag==128 {
                        let rows=String(decoding:payload,as:UTF8.self).components(separatedBy:"\r\n")
                        if let row=rows.first(where:{$0.lowercased().hasPrefix("grpc-status:")}),let status=Int(row.dropFirst(12).trimmingCharacters(in:.whitespaces)) {
                            guard status==0 else {
                                let message=rows.first(where:{$0.lowercased().hasPrefix("grpc-message:")}).map{String($0.dropFirst(13)).trimmingCharacters(in:.whitespaces).removingPercentEncoding ?? ""} ?? ""
                                throw NativeRuntimeFailure("grpc"+String(status),"原生核心拒絕操作（\(status)）"+(message.isEmpty ? "":" · "+message))
                            }
                            guard buffered.isEmpty else{throw NativeRuntimeFailure("apiProtocolUnsupported","ACK 後仍有未完整解析的 frame")}
                            return
                        }
                    }else{throw NativeRuntimeFailure("apiProtocolUnsupported","原生 gRPC frame flags 不支援")}
                }
            }
        } onCancel:{self.cancel()}
    }
}
