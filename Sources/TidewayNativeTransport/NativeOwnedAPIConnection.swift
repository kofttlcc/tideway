import Foundation
import Network

// TCP/TLS goes to the observed numeric local address. TLS SNI/name may differ,
// but never changes the connection destination or introduces DNS/redirects.
package final class NativeOwnedAPIConnection: @unchecked Sendable {
    let endpoint: NativeAPIEndpoint
    private let connection: NWConnection, queue: DispatchQueue
    private let lock=NSLock()
    private var cancelled=false,ended=false,peer:NativeOwnedTCPSocket?
    private var pending:[UUID:@Sendable ()->Void]=[:]
    package init(endpoint: NativeAPIEndpoint) throws {
        guard endpoint.owner != nil, endpoint.listener != nil else {
            throw NativeRuntimeFailure("apiOwnershipUnavailable", "API 連線缺少自有 worker／listener 歸屬")
        }
        self.endpoint=endpoint
        queue=DispatchQueue(label:"Tideway.NativeAPI."+UUID().uuidString)
        let tls=endpoint.tlsEnabled ? try NativeAPITLS.configure(endpoint.options,queue:queue):nil
        let authorization=NativeTLSConnectionReference()
        if let tls {NativeAPITLS.installIdentityChallenge(endpoint.options,on:tls,queue:queue,authorize:{await authorization.confirm()})}
        let parameters=NWParameters(tls:tls,tcp:NWProtocolTCP.Options())
        parameters.allowLocalEndpointReuse=false
        if #available(macOS 14.0,*) {parameters.preferNoProxies=true}
        connection=NWConnection(host:NWEndpoint.Host(endpoint.host),port:NWEndpoint.Port(rawValue:endpoint.port)!,using:parameters)
        authorization.set(self)
    }
    private func register(_ id:UUID,_ cancel:@escaping @Sendable ()->Void)->Bool {
        lock.withLock {guard !cancelled else{return false};pending[id]=cancel;return true}
    }
    private func remove(_ id:UUID){lock.withLock{pending[id]=nil}}
    package func cancel(){
        let values=lock.withLock{cancelled=true;let values=Array(pending.values);pending.removeAll();return values}
        connection.cancel();for finish in values{finish()}
    }
    private func address(_ endpoint:NWEndpoint?) throws ->(String,UInt16) {
        guard case .hostPort(let host,let port)=endpoint else{throw NativeRuntimeFailure("apiPeerUnconfirmed","實際 TCP 端點未知；未送出認證")}
        let value:String
        switch host {
        case .ipv4(let ip):value=ip.debugDescription
        case .ipv6(let ip):
            var text=ip.debugDescription
            if ip.isLinkLocal,!text.contains("%"),let interface=ip.interface,interface.index>0{text += "%"+String(interface.index)}
            value=text
        case .name(let name,_):value=name
        @unknown default:throw NativeRuntimeFailure("apiPeerUnconfirmed","TCP 位址格式未知")
        }
        return (NativeAPIEndpoints.canonicalIP(value),port.rawValue)
    }
    fileprivate func confirmAcceptedPeer() async throws {
        guard !lock.withLock({cancelled}),let path=connection.currentPath,let owner=endpoint.owner,let listener=endpoint.listener else{throw NativeRuntimeFailure("apiPeerUnconfirmed","自有 listener／連線路徑未知")}
        let local=try address(path.localEndpoint),remote=try address(path.remoteEndpoint)
        guard remote.1==endpoint.port,remote.0==NativeAPIEndpoints.canonicalIP(endpoint.host) else{throw NativeRuntimeFailure("apiPeerUnconfirmed","實際 TCP 目的地不屬於已選 listener")}
        try await endpoint.verify()
        let value=try await owner.acceptedAPIPeer(listener:listener,localHost:local.0,localPort:local.1,remoteHost:remote.0)
        lock.withLock{peer=value}
    }
    package func start() async throws {
        try await endpoint.verify()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {(continuation:CheckedContinuation<Void,Error>) in
                let id=UUID(),gate=NativeNetworkGate(continuation)
                guard register(id,{gate.finish(.failure(CancellationError()))}) else{gate.finish(.failure(CancellationError()));return}
                connection.stateUpdateHandler={[weak self] state in
                    switch state {
                    case .ready:self?.remove(id);gate.finish(.success(()))
                    case .failed:self?.remove(id);gate.finish(.failure(NativeRuntimeFailure("apiDisconnected","原生 TCP／TLS 連線失敗；信任／名稱错误不會降級明文")))
                    case .cancelled:self?.remove(id);gate.finish(.failure(CancellationError()))
                    default:break
                    }
                }
                queue.asyncAfter(deadline:.now()+8){[weak self] in self?.remove(id);gate.finish(.failure(NativeRuntimeFailure("apiConnectionTimeout","原生 TCP／TLS 連線逾時；未送出認證")))}
                connection.start(queue:queue)
            }
            let deadline=ContinuousClock.now.advanced(by:.seconds(2))
            while true {
                try Task.checkCancellation()
                do {
                    try await confirmAcceptedPeer();return
                }catch let error as NativeRuntimeFailure where error.code=="apiPeerUnconfirmed" && ContinuousClock.now<deadline {try await Task.sleep(for:.milliseconds(20))}
            }
        } onCancel:{self.cancel()}
    }
    package func send(_ data:Data) async throws {
        try Task.checkCancellation()
        guard let owner=endpoint.owner,let listener=endpoint.listener,let peer=lock.withLock({self.peer}),!lock.withLock({cancelled}) else{throw NativeRuntimeFailure("apiPeerUnconfirmed","送出前的自有已接受連線未知")}
        try await owner.verifyOwnedAPIPeer(listener:listener,peer:peer)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {(continuation:CheckedContinuation<Void,Error>) in
                let id=UUID(),gate=NativeNetworkGate(continuation)
                guard register(id,{gate.finish(.failure(CancellationError()))}) else{gate.finish(.failure(CancellationError()));return}
                connection.send(content:data,completion:.contentProcessed{[self] error in
                    remove(id);if error != nil{gate.finish(.failure(NativeRuntimeFailure("apiDisconnected","原生連線送出未確認；需回讀原操作")))}else{gate.finish(.success(()))}
                })
            }
            try await endpoint.verify()
        } onCancel:{self.cancel()}
    }
    package func receive() async throws ->Data? {
        if lock.withLock({ended}) {return nil}
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {(continuation:CheckedContinuation<Data?,Error>) in
                let id=UUID(),gate=NativeNetworkGate(continuation)
                guard register(id,{gate.finish(.failure(CancellationError()))}) else{gate.finish(.failure(CancellationError()));return}
                connection.receive(minimumIncompleteLength:1,maximumLength:65536){[self] data,_,complete,error in
                    remove(id)
                    if complete{lock.withLock{ended=true}}
                    if error != nil{gate.finish(.failure(NativeRuntimeFailure("apiDisconnected","原生連線回應中斷")))}else{gate.finish(.success(data))}
                }
            }
        } onCancel:{self.cancel()}
    }
}

private final class NativeTLSConnectionReference:@unchecked Sendable {
    private let lock=NSLock()
    private weak var owner:NativeOwnedAPIConnection?
    func set(_ value:NativeOwnedAPIConnection){lock.withLock{owner=value}}
    func confirm() async -> Bool {
        guard let value=lock.withLock({owner}) else{return false}
        return (try? await value.confirmAcceptedPeer()) != nil
    }
}
private final class NativeNetworkGate<Value:Sendable>: @unchecked Sendable {
    private let lock=NSLock();private var continuation:CheckedContinuation<Value,Error>?
    init(_ continuation:CheckedContinuation<Value,Error>){self.continuation=continuation}
    func finish(_ result:Result<Value,Error>){let value=lock.withLock{let value=continuation;continuation=nil;return value};value?.resume(with:result)}
}

package final class NativeAPIByteReader: @unchecked Sendable {
    let connection:NativeOwnedAPIConnection
    private var buffer=Data(),eof=false
    init(_ connection:NativeOwnedAPIConnection){self.connection=connection}
    func read(_ count:Int) async throws ->Data {
        guard count>=0,count<=NativeAPIWire.frameLimit+65536 else{throw NativeRuntimeFailure("resourceUnavailable","原生資料讀取超出有界大小；未截斷")}
        while buffer.count<count {
            guard !eof else{throw NativeRuntimeFailure("apiDisconnected","原生 frame／HTTP 資料未完整接收")}
            if let bytes=try await connection.receive(),!bytes.isEmpty{buffer.append(bytes)}else{eof=true}
        }
        let bytes=Data(buffer.prefix(count));buffer=Data(buffer.dropFirst(count));return bytes
    }
    func line(limit:Int=8192) async throws ->String {
        var bytes=Data()
        while bytes.count<limit {
            let value=try await read(1);bytes.append(value)
            if bytes.count>=2,bytes.suffix(2)==Data([13,10]){return String(decoding:bytes.dropLast(2),as:UTF8.self)}
        }
        throw NativeRuntimeFailure("resourceUnavailable","原生 HTTP header／chunk 行超過有界大小")
    }
    func header() async throws ->(Int,[String:String]) {
        let status=try await line().split(separator:" ")
        guard status.count>=2,status[0]=="HTTP/1.1" || status[0]=="HTTP/1.0",let code=Int(status[1]) else{throw NativeRuntimeFailure("apiProtocolUnsupported","原生 API 未回應 HTTP/1.x")}
        var headers:[String:String]=[:],total=0
        while true {
            let row=try await line();total+=row.utf8.count+2
            guard total<=65536 else{throw NativeRuntimeFailure("resourceUnavailable","原生 HTTP headers 超過 64 KiB")}
            if row.isEmpty{return(code,headers)}
            guard let separator=row.firstIndex(of:":"),row.first != " ",row.first != "\t" else{throw NativeRuntimeFailure("apiProtocolUnsupported","原生 HTTP header 不完整")}
            let key=row[..<separator].lowercased(),value=row[row.index(after:separator)...].trimmingCharacters(in:.whitespaces)
            if let old=headers[key]{headers[key]=old+","+value}else{headers[key]=value}
        }
    }
}

package final class NativeAPIHTTPBody: @unchecked Sendable {
    private let reader:NativeAPIByteReader,chunked:Bool
    private var remaining:Int?,chunkRemaining=0,ended=false,afterChunk=false
    init(reader:NativeAPIByteReader,headers:[String:String]) throws {
        self.reader=reader
        chunked=headers["transfer-encoding"]?.lowercased()=="chunked"
        if let encoding=headers["transfer-encoding"],!chunked{throw NativeRuntimeFailure("apiProtocolUnsupported","HTTP transfer encoding 未確認："+encoding)}
        if let value=headers["content-length"]{guard let count=Int(value),count>=0,!chunked else{throw NativeRuntimeFailure("apiProtocolUnsupported","HTTP 長度／chunked 契約不符")};remaining=count}
    }
    func read(_ count:Int) async throws ->Data? {
        if ended{return nil}
        var data=Data()
        while data.count<count {
            if chunked {
                if chunkRemaining==0 {
                    if afterChunk{guard try await reader.read(2)==Data([13,10]) else{throw NativeRuntimeFailure("apiProtocolUnsupported","HTTP chunk 結尾不符")};afterChunk=false}
                    let row=try await reader.line(),size=row.split(separator:";",maxSplits:1).first.map(String.init) ?? ""
                    guard let next=Int(size,radix:16),next>=0,next<=NativeAPIWire.frameLimit+5 else{throw NativeRuntimeFailure("resourceUnavailable","HTTP chunk 大小不符")}
                    if next==0 {
                        var total=0
                        while true{let trailer=try await reader.line();total+=trailer.utf8.count;guard total<=65536 else{throw NativeRuntimeFailure("resourceUnavailable","HTTP trailers 過大")};if trailer.isEmpty{break}}
                        ended=true;break
                    }
                    chunkRemaining=next;afterChunk=true
                }
                let n=min(count-data.count,chunkRemaining);data.append(try await reader.read(n));chunkRemaining-=n
            }else if let length=remaining {
                if length==0{ended=true;break}
                let n=min(count-data.count,length);data.append(try await reader.read(n));remaining=length-n
            }else{
                // This fixed bridge streams chunked or length-delimited HTTP.
                // A close-delimited response cannot prove a complete gRPC ACK.
                throw NativeRuntimeFailure("apiUnconfirmed","API 回應缺少 HTTP 長度／chunked 界線")
            }
        }
        if data.isEmpty{return nil}
        guard data.count==count else{throw NativeRuntimeFailure("apiDisconnected","gRPC frame 在 HTTP body 結束前未完整")}
        return data
    }
}
