import Foundation
import Security
import TidewayCore
import TidewayNativeDocument

package struct NativeScriptBrokerRoute:Codable,Equatable,Sendable {
    package let policy,outbound:String
    package init(policy:String,outbound:String){self.policy=policy;self.outbound=outbound}
}
// This material belongs to an explicitly reviewed native overlay. It is never
// sent to ScriptWorker, ordinary logs or an implicit configuration generator.
package struct NativeScriptBrokerMaterial:Codable,Equatable,Sendable {
    package let id:UUID
    package let port:UInt16
    package let password:String
    package let routes:[NativeScriptBrokerRoute]
    package var tag:String {"tideway-script-broker-v1-"+id.uuidString.lowercased()}
    package init(id:UUID=UUID(),port:UInt16,routes:[NativeScriptBrokerRoute])throws {
        guard port>0,!routes.isEmpty,routes.count<=64,Set(routes.map(\.policy)).count==routes.count,
              Set(routes.map {CoreNetworkHelpers.brokerUsername(for:$0.policy)}).count==routes.count,
              routes.allSatisfy({!$0.policy.isEmpty && !$0.outbound.isEmpty && $0.policy.utf8.count<=512 && $0.outbound.utf8.count<=512 && !$0.policy.utf8.contains(0) && !$0.outbound.utf8.contains(0)}) else {
            throw NativeRuntimeFailure("scriptBrokerDefinition","認證入口與策略映射無效")
        }
        var random=[UInt8](repeating:0,count:32)
        guard SecRandomCopyBytes(kSecRandomDefault,random.count,&random)==errSecSuccess else{throw NativeRuntimeFailure("scriptBrokerRandom","無法建立本地認證材料")}
        self.id=id;self.port=port;self.routes=routes;password=Data(random).base64EncodedString()
    }
    package func inboundBytes()throws->Data {
        try JSONSerialization.data(withJSONObject:["type":"mixed","tag":tag,"listen":"127.0.0.1","listen_port":port,
            "users":routes.map {["username":CoreNetworkHelpers.brokerUsername(for:$0.policy),"password":password]}],options:[.sortedKeys,.withoutEscapingSlashes])
    }
    package func routeBytes()throws->[Data] {
        var rows:[[String:Any]]=routes.map {["inbound":[tag],"auth_user":[CoreNetworkHelpers.brokerUsername(for:$0.policy)],"action":"route","outbound":$0.outbound]}
        rows.append(["inbound":[tag],"action":"reject"])
        return try rows.map {try JSONSerialization.data(withJSONObject:$0,options:[.sortedKeys,.withoutEscapingSlashes])}
    }
}
package struct NativeScriptBrokerConfiguration:Sendable {
    package let id:UUID,tag:String,port:UInt16,password:String,policies:Set<String>,sourceSHA256:String
    package var endpoint:BrokerEndpoint {BrokerEndpoint(port:Int(port),password:password)}
    package func listener(in sockets:[NativeOwnedTCPSocket])throws->NativeOwnedTCPSocket {
        let matches=sockets.filter {!$0.ipv6 && $0.host=="127.0.0.1" && $0.port==port}
        guard matches.count==1 else{throw NativeRuntimeFailure("scriptBrokerListenerUnknown","本地認證入口未歸屬於實際 current worker")}
        return matches[0]
    }
    package static func inspect(_ bytes:Data,descriptor:NativeSnapshotDescriptor)throws->Self? {
        let parsed=NativeDocumentParser.parse(.init(bytes),budget:.init(maximumEstimatedBytes:128*1024*1024))
        guard let doc=parsed.document else{throw NativeRuntimeFailure("scriptBrokerSource","有效配置無法可靠解析")}
        func child(_ index:Int,_ key:String)throws->Int? {
            let matches=doc.nodes[index].memberIndices.map {doc.members[$0]}.filter {$0.key.scalarProjection==key}
            guard matches.count<=1 else{throw NativeRuntimeFailure("scriptBrokerAmbiguous","認證入口／路由有重複欄位")}
            return matches.first?.valueNodeIndex
        }
        func string(_ node:Int?)throws->String? {
            guard let node else{return nil}
            guard doc.nodes[node].kind == .string else{throw NativeRuntimeFailure("scriptBrokerType","認證入口欄位型別不符")}
            return try JSONDecoder().decode(String.self,from:doc.source.data(in:doc.nodes[node].span))
        }
        func array(_ node:Int?)throws->[Int] {
            guard let node else{return []}
            guard doc.nodes[node].kind == .array else{throw NativeRuntimeFailure("scriptBrokerType","認證入口清單型別不符")}
            return doc.nodes[node].childIndices
        }
        func strings(_ node:Int?)throws->[String] {
            if let node,doc.nodes[node].kind == .string {return [try string(node)!]}
            return try array(node).map {guard let value=try string($0) else{throw NativeRuntimeFailure("scriptBrokerType","缺少策略字串")};return value}
        }
        let inboundNodes=try array(child(doc.rootIndex,"inbounds"))
        let brokers=try inboundNodes.filter {try string(child($0,"tag"))?.hasPrefix("tideway-script-broker-v1-")==true}
        guard !brokers.isEmpty else{return nil}
        guard brokers.count==1,let node=brokers.first,let tag=try string(child(node,"tag")),
              let id=UUID(uuidString:String(tag.dropFirst("tideway-script-broker-v1-".count))),
              let proof=descriptor.composedProof,proof.confirmation.enabledLayers.contains(where:{$0.id==id && $0.kind=="runtimeExtension" && $0.enabled}),
              try string(child(node,"type"))=="mixed",try string(child(node,"listen"))=="127.0.0.1",
              let portNode=try child(node,"listen_port") else{throw NativeRuntimeFailure("scriptBrokerNotConfirmed","此入口須來自已明確確認的運行擴充層")}
        let port=try JSONDecoder().decode(UInt16.self,from:doc.source.data(in:doc.nodes[portNode].span))
        guard port>0 else{throw NativeRuntimeFailure("scriptBrokerPort","認證入口需明示固定 loopback port")}
        let users=try array(child(node,"users"))
        guard !users.isEmpty,users.count<=64 else{throw NativeRuntimeFailure("scriptBrokerUsers","認證入口使用者清單無效")}
        var passwords:[String:String]=[:]
        for user in users {
            guard let name=try string(child(user,"username")),let password=try string(child(user,"password")),password.utf8.count>=32,password.utf8.count<=1024,passwords[name]==nil else {
                throw NativeRuntimeFailure("scriptBrokerUsers","認證入口使用者身分／材料不符")
            }
            passwords[name]=password
        }
        guard Set(passwords.values).count==1,let password=passwords.values.first else{throw NativeRuntimeFailure("scriptBrokerUsers","認證入口材料不一致")}
        let outboundNodes=try array(child(doc.rootIndex,"outbounds"))
        let tags=try outboundNodes.compactMap {try string(child($0,"tag"))}
        guard Set(tags).count==tags.count else{throw NativeRuntimeFailure("scriptBrokerAmbiguous","outbound tag 不唯一")}
        let routeNode=try child(doc.rootIndex,"route")
        let rules=try routeNode.map {try array(child($0,"rules"))} ?? []
        var policies=Set<String>(),usedUsers=Set<String>(),closed=false
        for rule in rules {
            let inbound=try strings(child(rule,"inbound"))
            if inbound != [tag] {
                guard closed else{throw NativeRuntimeFailure("scriptBrokerShadowed","策略映射必須在其他路由前並有拒絕未知使用者規則")}
                continue
            }
            guard !closed else{throw NativeRuntimeFailure("scriptBrokerAmbiguous","broker 路由閉集後仍有同入口規則")}
            let fields=Set(doc.nodes[rule].memberIndices.compactMap {doc.members[$0].key.scalarProjection})
            if try string(child(rule,"action"))=="reject" {
                guard fields==["inbound","action"],usedUsers==Set(passwords.keys) else{throw NativeRuntimeFailure("scriptBrokerReject","未知策略拒絕規則或使用者閉集不完整")}
                closed=true;continue
            }
            guard fields==["inbound","auth_user","action","outbound"],try string(child(rule,"action"))=="route",
                  let outbound=try string(child(rule,"outbound")),tags.contains(outbound) else{throw NativeRuntimeFailure("scriptBrokerRoute","策略只可映射至目前已存在的 native outbound")}
            let names=try strings(child(rule,"auth_user"));guard names.count==1,let name=names.first,passwords[name] != nil,usedUsers.insert(name).inserted else{throw NativeRuntimeFailure("scriptBrokerRoute","策略使用者配對不唯一")}
            // The reviewed layer records exact policy labels in its impacts;
            // source username hashes do not reveal or guess a policy name.
            let declared=proof.confirmation.enabledLayers.first {$0.id==id}!.impacts
                .filter {$0.hasPrefix("script-policy:")}.map {String($0.dropFirst("script-policy:".count))}
            guard let policy=declared.first(where:{CoreNetworkHelpers.brokerUsername(for:$0)==name}),policies.insert(policy).inserted else{throw NativeRuntimeFailure("scriptBrokerPolicy","策略名稱不在明確預覽的閉集")}
        }
        guard closed,!policies.isEmpty else{throw NativeRuntimeFailure("scriptBrokerReject","沒有完整策略映射與未知策略拒絕")}
        return .init(id:id,tag:tag,port:port,password:password,policies:policies,sourceSHA256:NativeWire.digest(bytes))
    }
}
