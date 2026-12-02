import Foundation
import Darwin
import TidewayNativeDocument

package struct NativeAPIServiceConfiguration: Sendable {
    let id: String, tag: String, pointer: String, listen: String, port: UInt16, secret: String, tls: Bool, serverName: String
    let otherStaticListeners: [NativeAPIListenSpec]
    let otherDynamicListeners: [NativeAPIListenSpec]
    func candidates(_ values: [NativeOwnedTCPSocket]) -> [NativeOwnedTCPSocket] {
        values.filter { socket in
            NativeAPIListenSpec(host:listen,port:port).matches(socket) &&
            !(port==0 && otherStaticListeners.contains(where: {$0.matches(socket)}))
        }
    }
    func choice(_ values: [NativeOwnedTCPSocket]) -> NativeAPIChoice {
        let matches=candidates(values)
        let uncertain = matches.count != 1 || otherDynamicListeners.contains { other in matches.contains(where:other.matches) } ||
            port>0 && otherStaticListeners.contains { other in matches.contains(where:other.matches) }
        return .init(id:id,label:tag + " · " + pointer,availability:matches.isEmpty ? "listenerUnobserved":uncertain ? "mappingUnknown":"available",
                     nativeListen:listen,nativePort:port,tlsEnabled:tls,tlsServerName:serverName,sourcePointer:pointer,candidateCount:matches.count,mappingConfirmed:!uncertain)
    }
}
package struct NativeAPIListenSpec: Sendable {
    let host: String, port: UInt16
    func hostMatches(_ other: String) -> Bool {
        let lhs=NativeAPIEndpoints.canonicalIP(host),rhs=NativeAPIEndpoints.canonicalIP(other)
        return lhs==rhs || ["0.0.0.0","::"].contains(lhs) || ["0.0.0.0","::"].contains(rhs)
    }
    func matches(_ socket: NativeOwnedTCPSocket) -> Bool {
        guard port==0 || socket.port==port else{return false}
        if host.isEmpty{return true} // Unestablished default: uncertainty only.
        let canonical=NativeAPIEndpoints.canonicalIP(host)
        if canonical=="0.0.0.0" {return socket.wildcard && (socket.raw.ip_flags & 1) != 0}
        if canonical=="::" {return socket.wildcard && socket.ipv6}
        return canonical==NativeAPIEndpoints.canonicalIP(socket.host)
    }
}
package enum NativeAPIEndpoints {
    package static func sourceChoices(_ bytes:Data) throws ->[NativeAPIChoice]{try configurations(bytes).map{$0.choice([])}}
    package static func canonicalIP(_ text: String) -> String {
        let parts=text.split(separator:"%",maxSplits:1).map(String.init),host=parts.first ?? text
        var four=in_addr(),six=in6_addr(),out=[CChar](repeating:0,count:80)
        if inet_pton(AF_INET,host,&four)==1 { _=inet_ntop(AF_INET,&four,&out,socklen_t(out.count));return String(decoding:out.prefix(while:{$0 != 0}).map{UInt8(bitPattern:$0)},as:UTF8.self) }
        if inet_pton(AF_INET6,host,&six)==1 {
            _=inet_ntop(AF_INET6,&six,&out,socklen_t(out.count))
            var result=String(decoding:out.prefix(while:{$0 != 0}).map{UInt8(bitPattern:$0)},as:UTF8.self)
            if parts.count==2 {let scope=UInt32(parts[1]) ?? parts[1].withCString {if_nametoindex($0)};result += "%" + String(scope)}
            return result
        }
        return text
    }
    // Only immutable owner-held source fields are read. Certificate/key fields
    // are not decoded into control discovery or copied into any metadata.
    package static func configurations(_ bytes: Data) throws -> [NativeAPIServiceConfiguration] {
        let parsed=NativeDocumentParser.parse(.init(bytes),budget:.init(maximumEstimatedBytes:128*1024*1024))
        guard let doc=parsed.document else {throw NativeRuntimeFailure("apiConfigurationUnavailable","有效配置的 API 資料無法可靠解析")}
        func child(_ index:Int,_ key:String) throws ->Int? {
            let values=doc.nodes[index].memberIndices.map {doc.members[$0]}.filter {$0.key.scalarProjection==key}
            guard values.count<=1 else {throw NativeRuntimeFailure("apiAmbiguous","有效 API 配置有重複欄位")}
            return values.first?.valueNodeIndex
        }
        func string(_ node:Int?) throws ->String? {
            guard let node else{return nil}
            guard doc.nodes[node].kind == .string else{throw NativeRuntimeFailure("apiConfigurationUnavailable","API 欄位型別不符")}
            return try JSONDecoder().decode(String.self,from:doc.source.data(in:doc.nodes[node].span))
        }
        func port(_ index:Int) throws ->UInt16 {
            guard let node=try child(index,"listen_port") else{return 0}
            return try JSONDecoder().decode(UInt16.self,from:doc.source.data(in:doc.nodes[node].span))
        }
        func array(_ key:String) throws ->[Int] {
            guard let node=try child(doc.rootIndex,key) else{return []}
            guard doc.nodes[node].kind == .array else{throw NativeRuntimeFailure("apiConfigurationUnavailable","原生 "+key+" 並非陣列")}
            return doc.nodes[node].childIndices
        }
        // Only transport semantics established in fixed core code exclude TCP
        // sockets. UDP-only sources never occupy a TCP candidate; unknown
        // transports keep source mapping uncertainty instead of exclusion.
        var all:[(node:Int,transport:String,spec:NativeAPIListenSpec)]=[]
        for key in ["services","inbounds","endpoints"] {
            for node in try array(key) {
                let type=try string(child(node,"type"))
                if key=="services" && type=="api" {
                    all.append((node,"tcp",.init(host:try string(child(node,"listen")) ?? "127.0.0.1",port:try port(node))))
                }else if try child(node,"listen_port") != nil || child(node,"listen") != nil {
                    var transport="unknown"
                    if key=="inbounds",["mixed","http"].contains(type ?? ""){transport="tcp"}
                    if key=="inbounds",type=="direct" {
                        if let network=try child(node,"network") {
                            let networks=doc.nodes[network].kind == .array ? try doc.nodes[network].childIndices.compactMap{try string($0)}:[try string(network) ?? ""]
                            transport=networks.contains("tcp") ? "tcp":networks==["udp"] ? "udp":"unknown"
                        }else{transport="tcp"} // NetworkList.Build defaults to TCP and UDP.
                    }
                    let defaultHost=["mixed","http","direct"].contains(type ?? "") && key=="inbounds" ? "127.0.0.1":""
                    all.append((node,transport,.init(host:try string(child(node,"listen")) ?? defaultHost,port:try port(node))))
                }
            }
        }
        var result:[NativeAPIServiceConfiguration]=[]
        for (offset,node) in try array("services").enumerated() where try string(child(node,"type"))=="api" {
            let tag=try string(child(node,"tag")) ?? "API",listen=try string(child(node,"listen")) ?? "127.0.0.1",listenPort=try port(node)
            let tlsNode=try child(node,"tls")
            let enabled=try tlsNode.flatMap {try child($0,"enabled")}.map {try JSONDecoder().decode(Bool.self,from:doc.source.data(in:doc.nodes[$0].span))} ?? false
            let name=try tlsNode.flatMap {try string(child($0,"server_name"))} ?? ""
            let pointer="/services/"+String(offset),id=NativeWire.digest(Data((pointer+":"+String(node)+":"+tag).utf8))
            let others=all.filter {$0.node != node}
            result.append(.init(id:id,tag:tag,pointer:pointer,listen:listen,port:listenPort,secret:try string(child(node,"secret")) ?? "",tls:enabled,serverName:name,
                                otherStaticListeners:others.filter {$0.transport=="tcp" && $0.spec.port>0}.map(\.spec),
                                otherDynamicListeners:others.filter {$0.transport != "udp" && ($0.spec.port==0 || $0.transport=="unknown")}.map(\.spec)))
        }
        return result
    }
    // Unbound configuration inspection retained for package callers; it cannot
    // open a production connection until an owned socket has been resolved.
    package static func read(_ bytes: Data) throws -> [NativeAPIEndpoint] {
        try configurations(bytes).map { item in
            NativeAPIEndpoint(choice:.init(id:item.id,label:item.tag,availability:item.tls ? "tlsUnsupported":"listenerUnobserved"),port:item.port,ipv6:item.listen.contains(":"),secret:item.secret)
        }
    }
}
