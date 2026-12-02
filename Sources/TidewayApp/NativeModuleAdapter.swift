import Foundation
import TidewayCore
import TidewayNativeDocument

enum NativeModuleIdentity {
    static func uuid(_ text:String)->UUID {
        let h=NativeDigest.hash(Data(text.utf8)).hex;let a=Array(h.prefix(32));let value=String(a[0..<8])+"-"+String(a[8..<12])+"-"+String(a[12..<16])+"-"+String(a[16..<20])+"-"+String(a[20..<32]);return UUID(uuidString:value)!
    }
}
struct NativeModuleCompilation {
    let layer:NativeEditableOverlayLayer
    let analysis:NativeModuleAnalysis
    let general:[String:[String]]
}
/// Emits only attributable structural edits. The user's full native document
/// is never converted into NativeProfile; ruleMatch is a rule-language utility.
@MainActor enum NativeModuleAdapter {
    static func outboundTags(in snapshot:NativeDocumentSnapshot)->Set<String> {
        var tags=Set<String>()
        for path in ["/outbounds","/endpoints"] {
            guard case .unique(let ref)=snapshot.resolve(path),case .array(let items)=(try? snapshot.value(ref)) else{continue}
            for item in items {
                if case .object(let members)=try? snapshot.value(item),
                   let tagMember=members.first(where:{$0.key.scalarProjection=="tag"}),
                   case .string(let value)=try? snapshot.value(tagMember.value),
                   let name=value.scalarValue,!name.isEmpty {
                    tags.insert(name)
                }
            }
        }
        return tags
    }
    static func analyzeStatic(_ record:NativeModuleRecord,bytes:Data,base:NativeDocumentSnapshot?,general:[String:[String]]=[:],dependencies:[Int:String]=[:]) throws->NativeModuleAnalysis {
        var analysis=try NativeModuleParser.analyze(bytes,arguments:record.parameters)
        if (!analysis.panels.isEmpty || !analysis.staticPanels.isEmpty) && !record.nativeDifferencesAccepted {
            let msg="Panel 是本 App 原生擴充；動態秒值／Tideway module Panel／position UNKNOWN，靜態不排程，須明確接受差異，完整模組停用"
            analysis.blockers.append(msg);analysis.differenceBlockers.append(msg)
        }
        for (line,reason) in dependencies.sorted(by:{$0.key<$1.key}){analysis.blockers.append("第 \(line) 行 Script 來源依賴："+reason);analysis.excludedLines.insert(line)}
        var nextGeneral=general,ruleEntries:[NativeModuleEntry]=[]
        for entry in analysis.entries {
            do {
                switch entry.section {
                case "Rule":ruleEntries.append(entry)
                case "General":
                    let (key,value)=try TidewayLexer.assignment(entry.text)
                    guard ["skip-proxy","dns-server","ipv6"].contains(key) else{throw NativeProductFailure.message("General \(key) 尚需對應 App/native 能力")}
                    if key=="ipv6" {
                        guard ["true","false"].contains(value) else{throw NativeProductFailure.message("ipv6 須為 Boolean")}
                        nextGeneral[key]=[value]
                        analysis.differences.append("ipv6：只調整明示的原生 route.default_domain_resolver strategy，不是全域網路 IPv6 開關；缺 resolver 時保存意圖，待明確接入")
                        if record.nativeDifferencesAccepted,let base,case .unique(let resolverRef)=base.resolve("/route/default_domain_resolver"),let resolver=try? base.value(resolverRef) {
                            if case .string(let server)=resolver {
                                guard server.scalarValue != nil else{throw NativeProductFailure.message("resolver 名稱不可判讀")}
                            } else if resolver.kind != .object {throw NativeProductFailure.message("resolver 需要 object 或 server tag")}
                        } else if !record.nativeDifferencesAccepted{let msg="請明確接受 ipv6 的 App/native 差異";analysis.blockers.append(msg);analysis.differenceBlockers.append(msg)}
                    } else {
                        if key=="dns-server",(value.hasPrefix("%APPEND%") || value.hasPrefix("%INSERT%")),nextGeneral[key]==nil {throw NativeProductFailure.message("DNS APPEND/INSERT 需要先明示 App dns-server 來源清單；既有 native server 不推測為 Tideway 地址，保留完整身分與選項，解析條件尚待比對")}
                        let values=try list(value,old:nextGeneral[key] ?? [])
                        nextGeneral[key]=values
                        if key=="skip-proxy" {
                            analysis.differences.append("skip-proxy：保存 App 接管意圖，不修改系統 proxy；系統接管與回復尚未提供。此值不是 sing-box 根欄位")
                        } else {
                            analysis.differences.append("dns-server：App 使用明示原生順序與首個 server 作 route default resolver；保留既有 DNS/rules/final，不宣稱 Tideway 並發/fallback 等價，相關解析條件尚待實機比對")
                            if !record.nativeDifferencesAccepted{let msg="請明確接受 dns-server 的 App/native 順序與 resolver 差異";analysis.blockers.append(msg);analysis.differenceBlockers.append(msg);continue}
                            for value in values{_ = try dnsServer(value)}
                        }
                    }
                case "Host":
                    let (host,value)=try TidewayLexer.assignment(entry.text),addresses=try TidewayLexer.fields(value).map(TidewayLexer.unquote)
                    guard host.range(of:"^[A-Za-z0-9.-]+$",options:.regularExpression) != nil,!addresses.isEmpty,
                          addresses.allSatisfy({(try? IPNetwork.addressBytes($0)) != nil}) else{throw NativeProductFailure.message("Host wildcard/alias/resolver 語意尚待 Tideway／原生解析條件比對；完整來源保留停用")}
                    guard record.nativeDifferencesAccepted else{let msg="請明確接受 Host 的 scoped native DNS 差異";analysis.blockers.append(msg);analysis.differenceBlockers.append(msg);continue}
                    analysis.differences.append("Host：新增明示 hosts server 與置頂 scoped DNS rule；不變更既有 resolver/final；真實 DNS 條件與 wildcard/alias 尚待 Tideway／原生解析條件比對")
                case "Script":break
                default:break
                }
            } catch {
                analysis.excludedLines.insert(entry.line);analysis.blockers.append("第 \(entry.line) 行："+NativeModuleDisplay.source(error.localizedDescription))
            }
        }
        let availableTags=base.map{outboundTags(in:$0)}
        for entry in ruleEntries.reversed() {
            do {
                let values=try TidewayLexer.fields(entry.text),type=values.first ?? ""
                if type=="FINAL"{throw NativeProductFailure.message("模組 [Rule] 不支援 FINAL 規則；請於主設定檔路由設定預設策略")}
                let count=3
                guard values.count>=count else{throw NativeProductFailure.message("Rule 欄位不足")}
                let policy=try TidewayLexer.unquote(values[count-1])
                let builtinPolicies=Set(["DIRECT","REJECT","REJECT-TINYGIF"])
                if !builtinPolicies.contains(policy),let availableTags {
                    guard availableTags.contains(policy) else{throw NativeProductFailure.message("模組 Rule 引用的策略「\(policy)」不存在於目前設定檔")}
                }
                let flags=Array(values.dropFirst(count));guard flags.allSatisfy({$0=="no-resolve"}) else{throw NativeProductFailure.message("Rule flag 語意尚待 Tideway／原生解析條件比對")}
                let hasNoResolve=flags.contains("no-resolve")
                let isLiteralIPNoResolve=["IP-CIDR","IP-CIDR6"].contains(type) && hasNoResolve
                if ["IP-CIDR","IP-CIDR6","SRC-IP"].contains(type) || hasNoResolve {
                    analysis.differences.append("IP/no-resolve：保留原生匹配行為；未解析 domain 不暗加 resolve。Tideway 首 IPv4/IPv6 與核心 Any 差異、先解析及 dns-failed 條件尚待 Tideway／原生解析條件比對")
                    if !isLiteralIPNoResolve && !record.nativeDifferencesAccepted{let msg="IP/no-resolve 需明確接受目前 native 差異，解析條件的驗證仍必要";analysis.blockers.append(msg);analysis.differenceBlockers.append(msg)}
                }
                if policy=="REJECT-TINYGIF" {
                    analysis.differences.append("REJECT-TINYGIF：原生 reject 不產生 GIF HTTP 回應；需明確接受此差異")
                    if !record.nativeDifferencesAccepted{let msg="REJECT-TINYGIF 差異未確認";analysis.blockers.append(msg);analysis.differenceBlockers.append(msg)}
                }
                _ = try CoreNetworkHelpers.ruleMatch(type:type,value:TidewayLexer.unquote(values[1]))
            } catch{analysis.excludedLines.insert(entry.line);analysis.blockers.append("第 \(entry.line) 行："+NativeModuleDisplay.source(error.localizedDescription))}
        }
        return analysis
    }
    static func compile(_ record:NativeModuleRecord,bytes:Data,base:NativeDocumentSnapshot,general:[String:[String]],dependencies:[Int:String]=[:]) async throws->NativeModuleCompilation {
        var analysis=try NativeModuleParser.analyze(bytes,arguments:record.parameters)
        if (!analysis.panels.isEmpty || !analysis.staticPanels.isEmpty) && !record.nativeDifferencesAccepted {
            let msg="Panel 是本 App 原生擴充；動態秒值／Tideway module Panel／position UNKNOWN，靜態不排程，須明確接受差異，完整模組停用"
            analysis.blockers.append(msg);analysis.differenceBlockers.append(msg)
        }
        for (line,reason) in dependencies.sorted(by:{$0.key<$1.key}){analysis.blockers.append("第 \(line) 行 Script 來源依賴："+reason);analysis.excludedLines.insert(line)}
        var layer=NativeEditableOverlayLayer(id:record.id,name:record.name,kind:.module,enabled:record.enabled,
            sourceOrigin:NativeModuleDisplay.origin(record.origin)+" · "+NativeDigest.hash(bytes).hex.prefix(16))
        let builder=NativeModulePatchBuilder(base:base,id:record.id,source:layer.sourceOrigin)
        var nextGeneral=general,ruleEntries:[NativeModuleEntry]=[]
        for entry in analysis.entries {
            do {
                switch entry.section {
                case "Rule":ruleEntries.append(entry)
                case "General":
                    let (key,value)=try TidewayLexer.assignment(entry.text)
                    guard ["skip-proxy","dns-server","ipv6"].contains(key) else{throw NativeProductFailure.message("General \(key) 尚需對應 App/native 能力")}
                    if key=="ipv6" {
                        guard ["true","false"].contains(value) else{throw NativeProductFailure.message("ipv6 須為 Boolean")}
                        nextGeneral[key]=[value]
                        analysis.differences.append("ipv6：只調整明示的原生 route.default_domain_resolver strategy，不是全域網路 IPv6 開關；缺 resolver 時保存意圖，待明確接入")
                        if record.nativeDifferencesAccepted,let resolver=try await builder.value("/route/default_domain_resolver") {
                            if case .string(let server)=resolver {
                                guard let name=server.scalarValue else{throw NativeProductFailure.message("resolver 名稱不可判讀")}
                                try await builder.upsert(parent:"/route",key:"default_domain_resolver",value:["server":name],line:entry.line)
                            } else if resolver.kind != .object {throw NativeProductFailure.message("resolver 需要 object 或 server tag")}
                            try await builder.upsert(parent:"/route/default_domain_resolver",key:"strategy",value:value=="true" ? "prefer_ipv6":"ipv4_only",line:entry.line)
                        } else if !record.nativeDifferencesAccepted{let msg="請明確接受 ipv6 的 App/native 差異";analysis.blockers.append(msg);analysis.differenceBlockers.append(msg)}
                    } else {
                        if key=="dns-server",(value.hasPrefix("%APPEND%") || value.hasPrefix("%INSERT%")),nextGeneral[key]==nil {throw NativeProductFailure.message("DNS APPEND/INSERT 需要先明示 App dns-server 來源清單；既有 native server 不推測為 Tideway 地址，保留完整身分與選項，解析條件尚待比對")}
                        let values=try list(value,old:nextGeneral[key] ?? [])
                        nextGeneral[key]=values
                        if key=="skip-proxy" {
                            analysis.differences.append("skip-proxy：保存 App 接管意圖，不修改系統 proxy；系統接管與回復尚未提供。此值不是 sing-box 根欄位")
                        } else {
                            analysis.differences.append("dns-server：App 使用明示原生順序與首個 server 作 route default resolver；保留既有 DNS/rules/final，不宣稱 Tideway 並發/fallback 等價，相關解析條件尚待實機比對")
                            if !record.nativeDifferencesAccepted{let msg="請明確接受 dns-server 的 App/native 順序與 resolver 差異";analysis.blockers.append(msg);analysis.differenceBlockers.append(msg);continue}
                            try await builder.ensureObject("/dns",line:entry.line);try await builder.ensureArray("/dns/servers",line:entry.line)
                            var first:String?
                            for value in values {
                                let tag=try await builder.newTag("module-dns-"+record.id.uuidString.prefix(8)+"-"+NativeDigest.hash(Data(value.utf8)).hex.prefix(8))
                                var object=try dnsServer(value);object["tag"]=tag
                                try await builder.element("/dns/servers",value:object,prepend:false,line:entry.line)
                                if first==nil{first=tag}
                            }
                            if let first {
                                try await builder.ensureObject("/route",line:entry.line)
                                let existing=try await builder.value("/route/default_domain_resolver")
                                if existing?.kind != .object {try await builder.upsert(parent:"/route",key:"default_domain_resolver",value:["server":first],line:entry.line)}
                                else{try await builder.upsert(parent:"/route/default_domain_resolver",key:"server",value:first,line:entry.line)}
                            }
                        }
                    }
                case "Host":
                    let (host,value)=try TidewayLexer.assignment(entry.text),addresses=try TidewayLexer.fields(value).map(TidewayLexer.unquote)
                    guard host.range(of:"^[A-Za-z0-9.-]+$",options:.regularExpression) != nil,!addresses.isEmpty,
                          addresses.allSatisfy({(try? IPNetwork.addressBytes($0)) != nil}) else{throw NativeProductFailure.message("Host wildcard/alias/resolver 語意尚待 Tideway／原生解析條件比對；完整來源保留停用")}
                    guard record.nativeDifferencesAccepted else{let msg="請明確接受 Host 的 scoped native DNS 差異";analysis.blockers.append(msg);analysis.differenceBlockers.append(msg);continue}
                    analysis.differences.append("Host：新增明示 hosts server 與置頂 scoped DNS rule；不變更既有 resolver/final；真實 DNS 條件與 wildcard/alias 尚待 Tideway／原生解析條件比對")
                    try await builder.ensureObject("/dns",line:entry.line);try await builder.ensureArray("/dns/servers",line:entry.line);try await builder.ensureArray("/dns/rules",line:entry.line)
                    let tag=try await builder.newTag("module-host-"+record.id.uuidString.prefix(8)+"-"+String(entry.line))
                    try await builder.element("/dns/servers",value:["type":"hosts","tag":tag,"predefined":[host.lowercased():addresses]],prepend:false,line:entry.line)
                    try await builder.element("/dns/rules",value:["domain":[host.lowercased()],"action":"route","server":tag],prepend:true,line:entry.line)
                case "Script":break // Source relationships saved; execution belongs to E04.
                default:break // The parser blocks the complete original, never applies its easy subset.
                }
            } catch {
                analysis.excludedLines.insert(entry.line);analysis.blockers.append("第 \(entry.line) 行："+NativeModuleDisplay.source(error.localizedDescription))
            }
        }
        for entry in ruleEntries.reversed() {
            do {
                let values=try TidewayLexer.fields(entry.text),type=values.first ?? ""
                if type=="FINAL"{throw NativeProductFailure.message("模組 [Rule] 不支援 FINAL 規則；請於主設定檔路由設定預設策略")}
                let count=3
                guard values.count>=count else{throw NativeProductFailure.message("Rule 欄位不足")}
                let policy=try TidewayLexer.unquote(values[count-1])
                let builtinPolicies=Set(["DIRECT","REJECT","REJECT-TINYGIF"])
                if !builtinPolicies.contains(policy) {
                    let tags=try await builder.outboundTags()
                    guard tags.contains(policy) else{throw NativeProductFailure.message("模組 Rule 引用的策略「\(policy)」不存在於目前設定檔")}
                }
                let flags=Array(values.dropFirst(count));guard flags.allSatisfy({$0=="no-resolve"}) else{throw NativeProductFailure.message("Rule flag 語意尚待 Tideway／原生解析條件比對")}
                let hasNoResolve=flags.contains("no-resolve")
                let isLiteralIPNoResolve=["IP-CIDR","IP-CIDR6"].contains(type) && hasNoResolve
                if ["IP-CIDR","IP-CIDR6","SRC-IP"].contains(type) || hasNoResolve {
                    analysis.differences.append("IP/no-resolve：保留原生匹配行為；未解析 domain 不暗加 resolve。Tideway 首 IPv4/IPv6 與核心 Any 差異、先解析及 dns-failed 條件尚待 Tideway／原生解析條件比對")
                    if !isLiteralIPNoResolve && !record.nativeDifferencesAccepted{let msg="IP/no-resolve 需明確接受目前 native 差異，解析條件的驗證仍必要";analysis.blockers.append(msg);analysis.differenceBlockers.append(msg)}
                }
                if policy=="REJECT-TINYGIF" {
                    analysis.differences.append("REJECT-TINYGIF：原生 reject 不產生 GIF HTTP 回應；需明確接受此差異")
                    if !record.nativeDifferencesAccepted{let msg="REJECT-TINYGIF 差異未確認";analysis.blockers.append(msg);analysis.differenceBlockers.append(msg)}
                }
                var value=try CoreNetworkHelpers.ruleMatch(type:type,value:TidewayLexer.unquote(values[1]))
                if policy=="DIRECT" {
                    let direct=try await builder.directTag(line:entry.line);value["action"]="route";value["outbound"]=direct
                } else if ["REJECT","REJECT-TINYGIF"].contains(policy) {
                    value["action"]="reject"
                } else {
                    value["action"]="route";value["outbound"]=policy
                }
                try await builder.ensureObject("/route",line:entry.line);try await builder.ensureArray("/route/rules",line:entry.line)
                try await builder.element("/route/rules",value:value,prepend:true,line:entry.line)
            } catch{analysis.excludedLines.insert(entry.line);analysis.blockers.append("第 \(entry.line) 行："+NativeModuleDisplay.source(error.localizedDescription))}
        }
        layer.patches=builder.patches
        layer.impacts=Array(Set(builder.patches.map{"原生路徑 "+$0.pointer}+analysis.differences+analysis.blockers.map{"阻擋："+$0})).sorted()
        if !analysis.canEnable {layer.enabled=false}
        return .init(layer:layer,analysis:analysis,general:nextGeneral)
    }
    static func list(_ input:String,old:[String]) throws->[String] {
        let append=input.hasPrefix("%APPEND%"),insert=input.hasPrefix("%INSERT%")
        let value=(append || insert ? String(input.dropFirst(8)):input).trimmingCharacters(in:.whitespaces)
        guard !value.isEmpty,!value.contains("%APPEND%"),!value.contains("%INSERT%") else{throw NativeProductFailure.message("list operator 須單一且位於開頭")}
        let values=try TidewayLexer.fields(value).map(TidewayLexer.unquote)
        guard !values.contains("") else{throw NativeProductFailure.message("空 list member")}
        return append ? old+values:(insert ? values+old:values)
    }
    private static func dnsServer(_ value:String) throws->[String:Any] {
        if value=="system"{return ["type":"local"]}
        if let url=URLComponents(string:value),let scheme=url.scheme,let host=url.host {
            guard ["udp","tcp","tls","https"].contains(scheme),url.user==nil,url.password==nil else{throw NativeProductFailure.message("DNS URL 語意未對應")}
            var result:[String:Any]=["type":scheme,"server":host]
            if let port=url.port{result["server_port"]=port}
            if scheme=="https"{result["path"]=url.percentEncodedPath+(url.percentEncodedQuery.map{"?"+$0} ?? "")}
            return result
        }
        _ = try IPNetwork.addressBytes(value);return ["type":"udp","server":value]
    }
}

@MainActor final class NativeModulePatchBuilder {
    let session:NativeDocumentSession,id:UUID,source:String
    private(set) var patches:[NativeEditableOverlayPatch]=[]
    init(base:NativeDocumentSnapshot,id:UUID,source:String){session=NativeDocumentSession(source:base.source,documentID:base.revision.documentID);self.id=id;self.source=source}
    private var ordinaryDirect:String?
    func value(_ path:String) async throws->NativeValueProjection? {
        let snapshot=await session.snapshot()
        switch snapshot.resolve(path) {
        case .missing:return nil
        case .unique(let ref):return try snapshot.value(ref)
        default:throw NativeProductFailure.message("原生路徑重複或不可判讀："+path)
        }
    }
    func ensureObject(_ path:String,line:Int) async throws {
        if let value=try await value(path){guard value.kind == .object else{throw NativeProductFailure.message("需要原生 object："+path)};return}
        let pair=split(path);if !pair.0.isEmpty{try await ensureObject(pair.0,line:line)};try await upsert(parent:pair.0,key:pair.1,value:[String:Any](),line:line)
    }
    func ensureArray(_ path:String,line:Int) async throws {
        if let value=try await value(path){guard value.kind == .array else{throw NativeProductFailure.message("需要原生 array："+path)};return}
        let pair=split(path);try await ensureObject(pair.0,line:line);try await upsert(parent:pair.0,key:pair.1,value:[Any](),line:line)
    }
    func upsert(parent:String,key:String,value:Any,line:Int) async throws {
        let s=await session.snapshot();guard case .unique(let ref)=s.resolve(parent) else{throw NativeProductFailure.message("原生 parent 缺失")}
        let token=try encode(value),keyToken=try JSONEncoder().encode(key),child=parent+"/"+key.replacingOccurrences(of:"~",with:"~0").replacingOccurrences(of:"/",with:"~1")
        let edit:NativeEdit
        switch s.resolve(child){case .missing:edit = .insertMember(parent:ref,member:.init(keyToken:keyToken,valueToken:token),beforeMemberID:nil);case .unique(let item):edit = .replaceValue(item,token:token);default:throw NativeProductFailure.message("原生 child 重複")}
        try await commit(.upsertMember,parent,keyToken,token,line,edit,s)
    }
    func element(_ path:String,value:Any,prepend:Bool,line:Int) async throws {
        let s=await session.snapshot();guard case .unique(let ref)=s.resolve(path) else{throw NativeProductFailure.message("原生 array 缺失")};let token=try encode(value)
        try await commit(prepend ? .prependElement:.appendElement,path,nil,token,line,.insertElement(parent:ref,token:token,beforeIndex:prepend ? 0:nil),s)
    }
    private func commit(_ action:NativeOverlayAction,_ path:String,_ key:Data?,_ token:Data,_ line:Int,_ edit:NativeEdit,_ snapshot:NativeDocumentSnapshot) async throws {
        let preview=try await session.preview(edits:[edit],expected:snapshot.revision);_ = try await session.commit(preview,acknowledgedEffects:preview.requiredAcknowledgements)
        patches.append(.init(id:NativeModuleIdentity.uuid(id.uuidString+":"+String(patches.count)+":"+String(line)+":"+path),action:action,pointer:path,keyToken:key,payload:token,sourceOrigin:source+"#line="+String(line),rule:"moduleSourceLine:"+String(line)))
    }
    func newTag(_ proposal:String) async throws->String {
        let snapshot=await session.snapshot();var tags=Set<String>()
        func scan(_ ref:NativeNodeReference) throws {
            switch try snapshot.value(ref) {
            case .object(let members):
                for member in members {
                    if member.key.scalarProjection=="tag",case .string(let value)=try snapshot.value(member.value),let name=value.scalarValue{tags.insert(name)}
                    try scan(member.value)
                }
            case .array(let items):for item in items{try scan(item)}
            default:break
            }
        }
        guard case .unique(let root)=snapshot.resolve("") else{throw NativeProductFailure.message("原生 root 不可判讀")}
        try scan(root);var tag=proposal,index=0;while tags.contains(tag){index+=1;tag=proposal+"-"+String(index)};return tag
    }
    func outboundTags() async throws->Set<String> {
        NativeModuleAdapter.outboundTags(in:await session.snapshot())
    }
    func directTag(line:Int) async throws->String {
        if let ordinaryDirect{return ordinaryDirect}
        let tag=try await newTag("module-direct-"+id.uuidString.prefix(8));try await ensureArray("/outbounds",line:line)
        try await element("/outbounds",value:["type":"direct","tag":tag],prepend:false,line:line);ordinaryDirect=tag;return tag
    }
    private func split(_ path:String)->(String,String){let index=path.lastIndex(of:"/")!;return (String(path[..<index]),String(path[path.index(after:index)...]))}
    private func encode(_ value:Any) throws->Data{try JSONSerialization.data(withJSONObject:value,options:[.fragmentsAllowed,.sortedKeys,.withoutEscapingSlashes])}
}
