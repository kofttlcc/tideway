import Foundation
import TidewayCore

package enum NativeAPIWire {
    package static let frameLimit = 32 * 1024 * 1024
    package static func request(_ endpoint: NativeAPIEndpoint, method: String, message: Data) throws -> URLRequest {
        guard !method.isEmpty,method.utf8.count<128,method.utf8.allSatisfy({$0>=65 && $0<=90 || $0>=97 && $0<=122}),
              !endpoint.secret.unicodeScalars.contains(where:{$0.value<32 || $0.value==127}) else{throw NativeRuntimeFailure("apiHeaderInvalid","原生 RPC 名稱／認證不可安全編碼為 HTTP header")}
        let host = endpoint.ipv6 ? "[" + endpoint.host.replacingOccurrences(of:"%",with:"%25") + "]" : endpoint.host
        guard let url = URL(string: "\(endpoint.tlsEnabled ? "https":"http")://\(host):\(endpoint.port)/daemon.StartedService/\(method)") else { throw NativeRuntimeFailure("endpointUnsupported", "原生 API 位址無法使用") }
        var request = URLRequest(url: url); request.httpMethod = "POST"
        request.setValue("application/grpc-web+proto", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "X-Grpc-Web")
        if !endpoint.secret.isEmpty { request.setValue("Bearer " + endpoint.secret, forHTTPHeaderField: "Authorization") }
        var bytes = Data([0]); var length = UInt32(message.count).bigEndian
        withUnsafeBytes(of: &length) { bytes.append(contentsOf: $0) }; bytes.append(message); request.httpBody = bytes
        return request
    }
    package static func run(_ endpoint: NativeAPIEndpoint, method: String, message: Data = Data(), streaming: Bool = false,
                            receive: @escaping @Sendable (Data) async throws -> Void) async throws {
        let connection=try NativeOwnedAPIConnection(endpoint:endpoint);defer{connection.cancel()}
        let deadline=Task{try? await Task.sleep(for:streaming ? .seconds(7*86400):.seconds(10));if !Task.isCancelled{connection.cancel()}}
        defer{deadline.cancel()}
        let request = try request(endpoint, method: method, message: message)
        try await connection.start()
        let authority=(endpoint.ipv6 ? "["+endpoint.host+"]":endpoint.host)+":"+String(endpoint.port)
        var header="POST /daemon.StartedService/"+method+" HTTP/1.1\r\nHost: "+authority+"\r\nContent-Length: "+String(request.httpBody?.count ?? 0)+"\r\nConnection: close\r\n"
        for (key,value) in (request.allHTTPHeaderFields ?? [:]).sorted(by:{$0.key<$1.key}) {header+=key+": "+value+"\r\n"}
        header+="\r\n";var packet=Data(header.utf8);packet.append(request.httpBody ?? Data())
        try await connection.send(packet)
        let reader=NativeAPIByteReader(connection),response=try await reader.header()
        guard response.0 == 200,response.1["content-type"]?.hasPrefix("application/grpc-web") == true else {
            throw NativeRuntimeFailure("apiRejected", "原生 API HTTP 回應未成立")
        }
        let headerStatus = response.1["grpc-status"].flatMap(Int.init)
        if let status = headerStatus, status != 0 { throw NativeRuntimeFailure("grpc\(status)", "原生 API 拒絕此操作（\(status)）") }
        let body=try NativeAPIHTTPBody(reader:reader,headers:response.1)
        var acknowledged = headerStatus == 0
        while let flags = try await body.read(1) {
            try Task.checkCancellation()
            let flag=flags[flags.startIndex]
            var length = 0
            guard let lengths=try await body.read(4) else{throw NativeRuntimeFailure("apiDisconnected","原生 API frame 未完整接收")}
            for value in lengths {length=(length<<8)|Int(value)}
            guard length <= frameLimit else { throw NativeRuntimeFailure("resourceUnavailable", "原生 API 單訊息超過 32 MiB；未截斷內容") }
            let data=length==0 ? Data():try await body.read(length)
            guard let data else{throw NativeRuntimeFailure("apiDisconnected","原生 API payload 未完整接收")}
            if flag == 0 { try await receive(data) }
            else if flag == 128 {
                let trailers = String(decoding: data, as: UTF8.self).components(separatedBy: "\r\n")
                guard let status = trailers.first(where: { $0.lowercased().hasPrefix("grpc-status:") }).flatMap({ Int($0.dropFirst(12).trimmingCharacters(in: .whitespaces)) }) else { throw NativeRuntimeFailure("apiUnconfirmed", "API 缺少原生 ACK") }
                guard status == 0 else { throw NativeRuntimeFailure("grpc\(status)", "原生 API 拒絕此操作（\(status)）") }
                acknowledged = true
                try await endpoint.verify();return
            } else { throw NativeRuntimeFailure("apiProtocolUnsupported", "原生 API frame 編碼不支援") }
        }
        if !acknowledged { throw NativeRuntimeFailure("apiDisconnected", "原生 API 斷線，結果未確認；請回讀") }
        try await endpoint.verify()
    }
    package static func probe(_ endpoint: NativeAPIEndpoint) async throws {
        guard let listener=endpoint.listener,let owner=endpoint.owner else{throw NativeRuntimeFailure("apiOwnershipUnavailable","listener 身分未確認")}
        var probeEndpoint=NativeAPIEndpoint(choice:endpoint.choice,secret:"",listener:listener,owner:owner,options:endpoint.options)
        probeEndpoint.expectedCoreVersion = endpoint.expectedCoreVersion
        let expectedVersion = endpoint.expectedCoreVersion
        guard expectedVersion.hasPrefix("1.14.") else { throw NativeRuntimeFailure("apiProtocolUnsupported", "未知核心 API profile") }
        let version=NativeAPIVersionProbe()
        do {try await run(probeEndpoint,method:"GetVersion"){bytes in
            let value=try ProtoMessage(bytes)
            guard value.string(1)==expectedVersion else{throw NativeRuntimeFailure("apiProtocolUnsupported","自有 listener 未確認對應核心版本的 API 協定")}
            version.confirm()
        };guard version.confirmed else{throw NativeRuntimeFailure("apiProtocolUnsupported","無 Bearer 探測沒有原生版本訊息，不能只採用空 ACK")}
        }catch let error as NativeRuntimeFailure where error.code=="grpc16" {return}
    }
}
private final class NativeAPIVersionProbe:@unchecked Sendable {
    private let lock=NSLock();private var value=false
    func confirm(){lock.withLock{value=true}}
    var confirmed:Bool{lock.withLock{value}}
}
