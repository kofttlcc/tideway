import Foundation
import Darwin
import TidewayCore
import TidewayNativeDocument

// Internal readiness adapters. No new public/wire contract and no resolver,
// system proxy, Core configuration or credential material is changed here.
struct NativeScriptReadinessListener:Sendable {
    let worker:any NativeWorker
    let socket:NativeOwnedTCPSocket
    let process:NativeProcessReceipt
    let execution:NativeExecutionBinding
    func verify() async throws {
        let current=worker.receipt(),proof=worker.executionBinding()
        guard current.alive,!current.reaped,current.instanceID==process.instanceID,current.pid==process.pid,
              current.startedAt==process.startedAt,current.bootID==process.bootID,current.inputSHA256==process.inputSHA256,current.inputLength==process.inputLength,current.cwd==process.cwd,
              current.executableSHA256==process.executableSHA256,current.cdhash==process.cdhash,
              proof==execution,proof.state=="kernelObservedCurrent",proof.executionVersion != nil,proof.matches(current)
        else{throw NativeRuntimeFailure("scriptReadinessBindingExpired","就緒探測的原核心身分已失效")}
        try await worker.verifyOwnedListener(socket)
    }
    var details:[String:String] {
        ["workerID":process.instanceID.uuidString,"CorePID":String(process.pid),"executionVersion":execution.executionVersion.map(String.init) ?? "unknown",
         "CoreInputSHA256":process.inputSHA256,"listenerIdentity":socket.identity,"listenerHost":socket.host,"listenerPort":String(socket.port)]
    }
}

final class NativeScriptReadinessOperation:@unchecked Sendable {
    let cancellation=ScriptCancellation()
    private let lock=NSLock()
    private var session:HTTPTransportSession?
    func use(_ value:HTTPTransportSession?) {lock.withLock{session=value;if cancellation.cancelled{session?.invalidateAndCancel()}}}
    func cancel(){cancellation.cancel();lock.withLock{session?.invalidateAndCancel()}}
}

struct NativeScriptReadinessResult:Sendable {
    let result:TriState,callbacksJoined:TriState
    var details:[String:String]
    init(_ result:TriState,_ joined:TriState = .yes,_ details:[String:String]=[:]){self.result=result;callbacksJoined=joined;self.details=details}
}

enum NativeScriptReadinessConfiguration {
    struct Target:Sendable {let host:String,port:UInt16,name:String?}
    static func target(_ text:String?,dns:Bool)throws->Target? {
        guard let text,!text.isEmpty else{return nil}
        if dns && !text.contains("://"){return nil}
        let raw=text.contains("://") ? text:"tcp://"+text
        guard let url=URL(string:raw),url.scheme==(dns ? "dns":"tcp"),url.user==nil,url.password==nil,url.query==nil,url.fragment==nil,
              let originalHost=url.host,let value=url.port,(1...65535).contains(value) else{throw NativeRuntimeFailure("scriptReadinessTarget","就緒目標格式無效")}
        let host=originalHost.trimmingCharacters(in:CharacterSet(charactersIn:"[]")),canonical=NativeAPIEndpoints.canonicalIP(host)
        guard canonical=="127.0.0.1" || canonical=="::1" else{throw NativeRuntimeFailure("scriptReadinessTarget","listener／DNS 探測只連線原核心的數值 loopback 入口")}
        let name=dns ? String(url.path.dropFirst()):nil
        guard dns ? name.map({CoreNetworkHelpers.validDomain($0)})==true:(url.path.isEmpty || url.path=="/") else{throw NativeRuntimeFailure("scriptReadinessTarget","DNS 目標需有效名稱，listener 目標不可有路徑")}
        return .init(host:canonical,port:UInt16(value),name:name)
    }
    static func inlets(_ bytes:Data,dns:Bool)throws->[(String,NativeAPIListenSpec)] {
        let parsed=NativeDocumentParser.parse(.init(bytes),budget:.init(maximumEstimatedBytes:128*1024*1024))
        guard let doc=parsed.document else{throw NativeRuntimeFailure("scriptReadinessSource","原有效核心配置無法可靠解析")}
        func child(_ node:Int,_ key:String)throws->Int? {
            let values=doc.nodes[node].memberIndices.map{doc.members[$0]}.filter{$0.key.scalarProjection==key}
            guard values.count<=1 else{throw NativeRuntimeFailure("scriptReadinessSource","就緒來源欄位不唯一")};return values.first?.valueNodeIndex
        }
        func string(_ node:Int?)throws->String?{guard let node else{return nil};guard doc.nodes[node].kind == .string else{throw NativeRuntimeFailure("scriptReadinessSource","就緒来源型別不符")};return try JSONDecoder().decode(String.self,from:doc.source.data(in:doc.nodes[node].span))}
        func array(_ node:Int?)throws->[Int]{guard let node else{return []};guard doc.nodes[node].kind == .array else{throw NativeRuntimeFailure("scriptReadinessSource","就緒來源陣列型別不符")};return doc.nodes[node].childIndices}
        var dnsTags=Set<String>()
        if dns,let route=try child(doc.rootIndex,"route") {
            for rule in try array(child(route,"rules")) {
                let fields=Set(doc.nodes[rule].memberIndices.compactMap{doc.members[$0].key.scalarProjection})
                guard fields==["inbound","action"],try string(child(rule,"action"))=="hijack-dns",let inlet=try child(rule,"inbound") else{continue}
                if doc.nodes[inlet].kind == .string,let tag=try string(inlet){dnsTags.insert(tag)}
                else{for item in try array(inlet){if let tag=try string(item){dnsTags.insert(tag)}}}
            }
        }
        var result:[(String,NativeAPIListenSpec)]=[]
        for inlet in try array(child(doc.rootIndex,"inbounds")) {
            guard let tag=try string(child(inlet,"tag")),let type=try string(child(inlet,"type")),
                  let host=try string(child(inlet,"listen")),let portNode=try child(inlet,"listen_port") else{continue}
            let port=try JSONDecoder().decode(UInt16.self,from:doc.source.data(in:doc.nodes[portNode].span))
            guard port>0,try string(child(inlet,"network")) != "udp",!dns || (type=="direct" && dnsTags.contains(tag)) else{continue}
            result.append((tag,.init(host:host,port:port)))
        }
        return result
    }
}

enum NativeScriptReadinessProbe {
    static func listener(_ context:NativeScriptReadinessListener) async throws ->NativeScriptReadinessResult {
        try await context.verify();var info=context.details;info["basis"]="actual current Core TCP listener; not Internet reachability";return .init(.yes,.yes,info)
    }
    static func dns(_ context:NativeScriptReadinessListener,name:String,deadline:Double,operation:NativeScriptReadinessOperation)async->NativeScriptReadinessResult {
        // The original caller awaits this actual detached Task. Cancellation
        // only sets its own token; this Task alone owns/closes the socket.
        await Task.detached { () -> NativeScriptReadinessResult in
            var info=context.details;info["basis"]="DNS TCP wire through exact current Core direct/hijack-dns inlet"
            let family:Int32=context.socket.ipv6 ? AF_INET6:AF_INET
            let fd=socket(family,SOCK_STREAM,0)
            guard fd>=0 else{return .init(.unknown,.yes,info.merging(["error":"socket-create"],uniquingKeysWith:{$1}))}
            info["ownedFD"]=String(fd);var result:TriState = .unknown
            func ready(_ events:Int16)throws {
                while ProcessInfo.processInfo.systemUptime<deadline {
                    guard !operation.cancellation.cancelled else{throw CancellationError()}
                    var value=pollfd(fd:fd,events:events,revents:0);let count=poll(&value,1,20)
                    if count>0 {
                        if value.revents&events != 0{return}
                        if value.revents&Int16(POLLERR|POLLHUP|POLLNVAL) != 0{throw NativeRuntimeFailure("scriptReadinessDNS","DNS 原連線已關閉")}
                    }else if count<0 && errno != EINTR{throw NativeRuntimeFailure("scriptReadinessDNS","DNS poll 失敗")}
                };throw NativeRuntimeFailure("scriptReadinessTimeout","就緒 DNS 探測到期")
            }
            do {
                try await context.verify()
                guard CoreNetworkHelpers.validDomain(name),fcntl(fd,F_SETFD,FD_CLOEXEC)==0,fcntl(fd,F_SETFL,fcntl(fd,F_GETFL)|O_NONBLOCK)==0 else{throw NativeRuntimeFailure("scriptReadinessDNS","DNS 名稱或 socket flags 無效")}
                var noSignal:Int32=1;guard setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&noSignal,socklen_t(MemoryLayout<Int32>.size))==0 else{throw NativeRuntimeFailure("scriptReadinessDNS","DNS socket signal guard 失敗")}
                let connected:Int32
                if family==AF_INET {
                    var address=sockaddr_in();address.sin_len=UInt8(MemoryLayout<sockaddr_in>.size);address.sin_family=sa_family_t(AF_INET);address.sin_port=context.socket.port.bigEndian
                    guard inet_pton(AF_INET,context.socket.connectHost,&address.sin_addr)==1 else{throw NativeRuntimeFailure("scriptReadinessDNS","DNS 數值目的地無效")}
                    connected=withUnsafePointer(to:&address){$0.withMemoryRebound(to:sockaddr.self,capacity:1){connect(fd,$0,socklen_t(MemoryLayout<sockaddr_in>.size))}}
                }else {
                    var address=sockaddr_in6();address.sin6_len=UInt8(MemoryLayout<sockaddr_in6>.size);address.sin6_family=sa_family_t(AF_INET6);address.sin6_port=context.socket.port.bigEndian
                    guard inet_pton(AF_INET6,context.socket.connectHost,&address.sin6_addr)==1 else{throw NativeRuntimeFailure("scriptReadinessDNS","DNS IPv6 數值目的地無效")}
                    connected=withUnsafePointer(to:&address){$0.withMemoryRebound(to:sockaddr.self,capacity:1){connect(fd,$0,socklen_t(MemoryLayout<sockaddr_in6>.size))}}
                }
                if connected<0 {
                    guard errno==EINPROGRESS else{throw NativeRuntimeFailure("scriptReadinessDNS","DNS connect 失敗")};try ready(Int16(POLLOUT))
                    var error:Int32=0,length=socklen_t(MemoryLayout<Int32>.size)
                    guard getsockopt(fd,SOL_SOCKET,SO_ERROR,&error,&length)==0,error==0 else{throw NativeRuntimeFailure("scriptReadinessDNS","DNS connect 未完成")}
                }
                var local=sockaddr_storage(),localLength=socklen_t(MemoryLayout<sockaddr_storage>.size)
                guard withUnsafeMutablePointer(to:&local,{$0.withMemoryRebound(to:sockaddr.self,capacity:1){getsockname(fd,$0,&localLength)}})==0 else{throw NativeRuntimeFailure("scriptReadinessDNS","DNS 本地端點未知")}
                let localHost:String,localPort:UInt16
                if family==AF_INET{let address=withUnsafePointer(to:local){$0.withMemoryRebound(to:sockaddr_in.self,capacity:1){$0.pointee}};var value=address.sin_addr;var buffer=[CChar](repeating:0,count:Int(INET_ADDRSTRLEN));_ = inet_ntop(AF_INET,&value,&buffer,socklen_t(buffer.count));localHost=String(cString:buffer);localPort=UInt16(bigEndian:address.sin_port)}
                else{let address=withUnsafePointer(to:local){$0.withMemoryRebound(to:sockaddr_in6.self,capacity:1){$0.pointee}};var value=address.sin6_addr;var buffer=[CChar](repeating:0,count:Int(INET6_ADDRSTRLEN));_ = inet_ntop(AF_INET6,&value,&buffer,socklen_t(buffer.count));localHost=String(cString:buffer);localPort=UInt16(bigEndian:address.sin6_port)}
                var peer:NativeOwnedTCPSocket?
                while peer==nil,ProcessInfo.processInfo.systemUptime<deadline,!operation.cancellation.cancelled {
                    do{peer=try await context.worker.acceptedAPIPeer(listener:context.socket,localHost:localHost,localPort:localPort,remoteHost:context.socket.connectHost)}
                    catch let error as NativeRuntimeFailure where error.code=="apiPeerUnconfirmed"{try? await Task.sleep(for:.milliseconds(20))}
                }
                guard let peer else{throw NativeRuntimeFailure("scriptReadinessDNS","DNS 連線未歸屬原核心")}
                try await context.verify();try await context.worker.verifyOwnedAPIPeer(listener:context.socket,peer:peer)
                info["acceptedCorePeerIdentity"]=peer.identity;info["clientLocalPort"]=String(localPort)
                let id=UInt16.random(in:1024...UInt16.max)
                var query:[UInt8]=[UInt8(id>>8),UInt8(id&255),1,0,0,1,0,0,0,0,0,0]
                for label in name.lowercased().split(separator:"."){query += [UInt8(label.utf8.count)]+label.utf8}
                query += [0,0,1,0,1];let wire=[UInt8(query.count>>8),UInt8(query.count&255)]+query
                try wire.withUnsafeBytes {buffer in
                    var offset=0
                    while offset<buffer.count {try ready(Int16(POLLOUT));let count=send(fd,buffer.baseAddress!.advanced(by:offset),buffer.count-offset,0)
                        if count>0{offset+=count}else if count==0 || (errno != EINTR && errno != EAGAIN){throw NativeRuntimeFailure("scriptReadinessDNS","DNS send 失敗")}}
                }
                func read(_ count:Int)throws->[UInt8] {
                    guard count>0,count<=65535 else{throw NativeRuntimeFailure("scriptReadinessDNS","DNS frame 長度無效")};var output=[UInt8]()
                    while output.count<count {try ready(Int16(POLLIN));var bytes=[UInt8](repeating:0,count:count-output.count);let received=recv(fd,&bytes,bytes.count,0)
                        if received>0{output += bytes.prefix(received)}else if received==0 || (errno != EINTR && errno != EAGAIN){throw NativeRuntimeFailure("scriptReadinessDNS","DNS recv 失敗")}}
                    return output
                }
                let prefix=try read(2),response=try read(Int(prefix[0])*256+Int(prefix[1]))
                result=try dnsResult(response,query:query)
                info["wireResult"]=result.rawValue
                info["querySHA256"]=NativeWire.digest(Data(query));info["responseSHA256"]=NativeWire.digest(Data(response));info["responseBytes"]=String(response.count)
                try await context.verify()
                if operation.cancellation.cancelled || ProcessInfo.processInfo.systemUptime>=deadline{result = .unknown}
            }catch{
                // A valid wire reply cannot outlive the final original Core
                // identity check, deadline or cancellation. Never retain an
                // earlier positive/negative result on an observation failure.
                result = .unknown
                info["error"]=error is CancellationError ? "cancelled":(error as? NativeRuntimeFailure)?.code ?? "dns-unknown"
            }
            let before=fcntl(fd,F_GETFD)>=0,closed=Darwin.close(fd)==0
            let closeError=closed ? 0:errno;errno=0;let absent=fcntl(fd,F_GETFD) == -1 && errno==EBADF
            info["beforeCloseFDPresent"]=String(before);info["closeReturned"]=String(closed);info["afterCloseFDAbsent"]=String(absent);info["closeError"]=String(closeError)
            if operation.cancellation.cancelled || ProcessInfo.processInfo.systemUptime>=deadline{result = .unknown}
            return .init(result,closed && absent ? .yes:.unknown,info)
        }.value
    }
    static func dnsResult(_ response:[UInt8],query:[UInt8])throws->TriState {
        guard query.count>=17,response.count>=query.count,response[0]==query[0],response[1]==query[1],response[2]&0x80 != 0,response[2]&0x7a==0,
              response[3]&0x40==0,response[4]==0,response[5]==1,Array(response[12..<query.count])==Array(query[12...]) else{throw NativeRuntimeFailure("scriptReadinessDNSIdentity","DNS 回覆 ID／完整 question 不符")}
        func word(_ index:Int)throws->Int {
            guard index>=0,index+2<=response.count else{throw NativeRuntimeFailure("scriptReadinessDNSIdentity","DNS 欄位不完整")}
            return Int(response[index])*256+Int(response[index+1])
        }
        func name(_ start:Int)throws->(String,Int) {
            var cursor=start,consumed:Int?,labels:[String]=[],seen=Set<Int>(),expanded=1
            for _ in 0..<128 {
                guard cursor<response.count,seen.insert(cursor).inserted else{throw NativeRuntimeFailure("scriptReadinessDNSIdentity","DNS name pointer 循環或越界")}
                let count=Int(response[cursor])
                if count==0{return (labels.joined(separator:"."),consumed ?? cursor+1)}
                if count&0xc0==0xc0 {
                    guard cursor+1<response.count else{throw NativeRuntimeFailure("scriptReadinessDNSIdentity","DNS pointer 不完整")}
                    let next=((count&63)<<8)+Int(response[cursor+1])
                    guard next<cursor else{throw NativeRuntimeFailure("scriptReadinessDNSIdentity","DNS pointer 並非有界的先前名稱")}
                    if consumed==nil{consumed=cursor+2};cursor=next;continue
                }
                guard count<64,cursor+1+count<=response.count else{throw NativeRuntimeFailure("scriptReadinessDNSIdentity","DNS label 無效")}
                let bytes=response[(cursor+1)..<(cursor+1+count)]
                guard bytes.allSatisfy({$0>=33 && $0<=126 && $0 != 46}) else{throw NativeRuntimeFailure("scriptReadinessDNSIdentity","DNS label 並非可核對的名稱")}
                expanded+=count+1;guard expanded<=255 else{throw NativeRuntimeFailure("scriptReadinessDNSIdentity","DNS 展開名稱超過界限")}
                labels.append(String(decoding:bytes,as:UTF8.self).lowercased());cursor+=count+1
            };throw NativeRuntimeFailure("scriptReadinessDNSIdentity","DNS name 展開未完成")
        }
        let (asked,questionEnd)=try name(12)
        guard questionEnd+4==query.count,try word(questionEnd)==1,try word(questionEnd+2)==1 else{throw NativeRuntimeFailure("scriptReadinessDNSIdentity","DNS question 並非原 A/IN 查詢")}
        let answers=try word(6),authorities=try word(8),additional=try word(10)
        guard answers<=128,authorities<=128,additional<=128 else{return .unknown}
        var offset=query.count,addresses=Set<String>(),aliases:[String:String]=[:],conflict=false
        for record in 0..<(answers+authorities+additional) {
            let (owner,end)=try name(offset);offset=end
            guard offset+10<=response.count else{throw NativeRuntimeFailure("scriptReadinessDNSIdentity","DNS RR header 不完整")}
            let type=try word(offset),klass=try word(offset+2),count=try word(offset+8);offset+=10
            guard offset+count<=response.count else{throw NativeRuntimeFailure("scriptReadinessDNSIdentity","DNS RDATA 不完整")}
            if record<answers,klass==1 {
                if type==1 {
                    guard count==4 else{throw NativeRuntimeFailure("scriptReadinessDNSIdentity","DNS A 長度無效")}
                    addresses.insert(owner)
                }else if type==5 {
                    let (target,end)=try name(offset)
                    guard end==offset+count,!target.isEmpty else{throw NativeRuntimeFailure("scriptReadinessDNSIdentity","DNS CNAME 長度／名稱無效")}
                    if let old=aliases[owner],old != target{conflict=true};aliases[owner]=target
                }
            }
            offset+=count
        }
        guard offset==response.count,!conflict else{return .unknown}
        let rcode=response[3]&15
        if rcode==3{return .no};guard rcode==0 else{return .unknown}
        var current=asked,visited=Set<String>()
        for _ in 0..<16 {
            guard visited.insert(current).inserted else{return .unknown}
            if let next=aliases[current] {
                guard !addresses.contains(current) else{return .unknown};current=next;continue
            }
            if addresses.contains(current){return .yes}
            // An unrelated answer can never establish readiness for asked.
            return addresses.isEmpty && aliases.isEmpty ? .no:.unknown
        }
        return .unknown
    }
}
