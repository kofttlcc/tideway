import Foundation
import TidewayCore
import TidewayNativeDocument
import TidewayNativeTransport

/// App-only draft. Stored options and their wire representation are unchanged.
struct NativeScriptAutomationForm:Equatable {
    struct Condition:Identifiable {
        var id=UUID(),field="interfaceType",value="",inverted=false
    }
    var timeZone="",wakePolicy="skipMissed",conditions:[Condition]=[]
    var readinessKind="stable",readinessTarget="",readinessPolicy="",readinessTimeout="30"
    init(_ value:NativeScriptAutomationOptions?=nil) {
        timeZone=value?.timeZoneID ?? "";wakePolicy=value?.wakePolicy ?? "skipMissed"
        conditions=(value?.conditions ?? []).map{.init(field:$0.field,value:$0.value,inverted:$0.inverted)}
        readinessKind=value?.readiness?.kind ?? "stable";readinessTarget=value?.readiness?.target ?? ""
        readinessPolicy=value?.readiness?.policy ?? "";readinessTimeout=String(value?.readiness?.timeout ?? 30)
    }
    var exactStrings:[String] {[timeZone,wakePolicy,readinessKind,readinessTarget,readinessPolicy,readinessTimeout]+conditions.flatMap{[$0.field,$0.value,$0.inverted ? "1":"0"]}}
    static func ==(a:Self,b:Self)->Bool {
        a.exactStrings.count==b.exactStrings.count && zip(a.exactStrings,b.exactStrings).allSatisfy{$0.0.utf8.elementsEqual($0.1.utf8)}
    }
    private func changed(_ a:String,_ b:String)->Bool {!a.utf8.elementsEqual(b.utf8)}
    func applying(_ original:NativeScriptAutomationOptions?,baseline:Self,type:String,event:String,triggerChanged:Bool)throws->NativeScriptAutomationOptions? {
        func fail(_ text:String)throws->Never{throw NativeProductFailure.message(text)}
        var value=original ?? NativeScriptAutomationOptions()
        let oldRows=baseline.conditions.map{[$0.field,$0.value,$0.inverted ? "1":"0"]}.flatMap{$0}
        let newRows=conditions.map{[$0.field,$0.value,$0.inverted ? "1":"0"]}.flatMap{$0}
        let conditionsChanged=oldRows.count != newRows.count || !zip(oldRows,newRows).allSatisfy({$0.0.utf8.elementsEqual($0.1.utf8)})
        if !timeZone.isEmpty,TimeZone(identifier:timeZone)==nil{try fail("時區無效；請填合法名稱，例如 Asia/Taipei，或明示使用系統時區")}
        guard ["skipMissed","catchUpOnce"].contains(wakePolicy) else{try fail("睡眠補跑選項無效；請選略過或恢復後補一次")}
        guard conditions.count<=16 else{try fail("網路變更條件最多 16 條")}
        for condition in conditions {
            guard let field=NetworkCondition.Field(rawValue:condition.field),condition.value.utf8.count<=512 else{try fail("網路條件欄位無效，或值超過 512 bytes；原設定保留")}
            if field == .address || field == .subnet {
                guard (try? IPNetwork(condition.value)) != nil else{try fail("IP／子網條件需有效 IPv4、IPv6 或 CIDR，例如 192.168.1.0/24")}
            }
        }
        if !conditions.isEmpty && (type != "event" || event != "network-changed") && (conditionsChanged || triggerChanged){try fail("網路條件只用於網路變更事件；請改回網路變更，或明示清除條件")}
        if readinessKind != "stable" && (type != "event" || event != "network-changed"){try fail("就緒檢查只用於網路變更事件；請改回網路變更，或明示清除就緒設定")}
        if changed(timeZone,baseline.timeZone){value.timeZoneID=timeZone.isEmpty ? nil:timeZone}
        if changed(wakePolicy,baseline.wakePolicy){value.wakePolicy=wakePolicy}
        let rows=conditions.map{NativeScriptNetworkCondition(field:$0.field,value:$0.value,inverted:$0.inverted)}
        if conditionsChanged{value.conditions=rows.isEmpty ? nil:rows}
        let readinessChanged=zip([readinessKind,readinessTarget,readinessPolicy,readinessTimeout],[baseline.readinessKind,baseline.readinessTarget,baseline.readinessPolicy,baseline.readinessTimeout]).contains{changed($0.0,$0.1)}
        if readinessKind=="stable" {
            if !readinessTarget.isEmpty || !readinessPolicy.isEmpty{try fail("僅等穩定不使用目標或策略；請明示清除就緒設定，原值保留")}
            if readinessChanged{value.readiness=nil}
        }else {
            guard ["listener","dns","http"].contains(readinessKind),let seconds=Double(readinessTimeout),seconds.isFinite,(1...300).contains(seconds) else{try fail("就緒檢查種類或期限無效；期限需為 1…300 秒，預設 30 秒")}
            if readinessKind=="http" {
                guard let url=URL(string:readinessTarget),["http","https"].contains(url.scheme ?? ""),url.host?.isEmpty==false,url.user==nil,url.password==nil,!readinessPolicy.isEmpty else{try fail("HTTP 就緒需合法 http(s) 網址（不可含帳密）及已配置的具名連線策略")}
            }else {
                guard readinessPolicy.isEmpty else{try fail("listener／DNS 就緒不支援單次策略覆寫；請明示清除策略，原值保留")}
                if readinessKind=="listener" {if !readinessTarget.isEmpty{_ = try Self.endpoint(readinessTarget,dns:false)}}
                else if readinessTarget.contains("://"){_ = try Self.endpoint(readinessTarget,dns:true)}
                else if !CoreNetworkHelpers.validDomain(readinessTarget){try fail("DNS 就緒請填有效網域，或 dns://127.0.0.1:埠/網域")}
            }
            if readinessChanged {
                value.readiness = .init(id:original?.readiness?.id ?? UUID(),kind:readinessKind,target:readinessTarget.isEmpty ? nil:readinessTarget,policy:readinessPolicy.isEmpty ? nil:readinessPolicy,timeout:seconds)
            }
        }
        if original==nil,self==baseline{return nil}
        return value
    }
    static func endpoint(_ text:String,dns:Bool)throws->String {
        let raw=text.contains("://") ? text:"tcp://"+text
        guard let url=URL(string:raw),url.scheme==(dns ? "dns":"tcp"),url.user==nil,url.password==nil,url.query==nil,url.fragment==nil,
              let host=url.host,let port=url.port,(1...65535).contains(port) else{throw NativeProductFailure.message("本機就緒入口格式無效；listener 使用 127.0.0.1:埠，DNS 使用 dns://127.0.0.1:埠/網域")}
        let canonical=NativeAPIEndpoints.canonicalIP(host.trimmingCharacters(in:CharacterSet(charactersIn:"[]")))
        guard ["127.0.0.1","::1"].contains(canonical),dns ? CoreNetworkHelpers.validDomain(String(url.path.dropFirst())):(url.path.isEmpty || url.path=="/") else{throw NativeProductFailure.message("就緒入口需為目前核心的數值 loopback TCP 入口；DNS 路徑需有效網域")}
        return (canonical=="::1" ? "[::1]":canonical)+":"+String(port)
    }
    static func entries(_ bytes:Data,dns:Bool)throws->[String] {
        let parsed=NativeDocumentParser.parse(.init(bytes));guard let doc=parsed.document else{throw NativeProductFailure.message("有效配置無法解析；入口清單保持未知")}
        func child(_ node:Int,_ key:String)throws->Int? {
            let rows=doc.nodes[node].memberIndices.map{doc.members[$0]}.filter{$0.key.scalarProjection==key}
            guard rows.count<=1 else{throw NativeProductFailure.message("就緒入口的配置欄位重複；請先修正原設定")};return rows.first?.valueNodeIndex
        }
        func text(_ node:Int?)throws->String?{guard let node else{return nil};return try JSONDecoder().decode(String.self,from:doc.source.data(in:doc.nodes[node].span))}
        func array(_ node:Int?)throws->[Int]{guard let node else{return []};guard doc.nodes[node].kind == .array else{throw NativeProductFailure.message("就緒入口或規則清單型別無效；原設定保留")};return doc.nodes[node].childIndices}
        var dnsTags=Set<String>()
        if dns,let route=try child(doc.rootIndex,"route") {
            for rule in try array(child(route,"rules")) {
                let keys=Set(doc.nodes[rule].memberIndices.compactMap{doc.members[$0].key.scalarProjection})
                if keys==["inbound","action"],try text(child(rule,"action"))=="hijack-dns",let inlet=try child(rule,"inbound") {
                    if doc.nodes[inlet].kind == .string,let tag=try text(inlet){dnsTags.insert(tag)}
                    else{for row in try array(inlet){if let tag=try text(row){dnsTags.insert(tag)}}}
                }
            }
        }
        var result:[String]=[]
        for row in try array(child(doc.rootIndex,"inbounds")) {
            guard let tag=try text(child(row,"tag")),let kind=try text(child(row,"type")),let host=try text(child(row,"listen")),let p=try child(row,"listen_port"),try text(child(row,"network")) != "udp",!dns || (kind=="direct" && dnsTags.contains(tag)) else{continue}
            let port=try JSONDecoder().decode(UInt16.self,from:doc.source.data(in:doc.nodes[p].span)),canonical=NativeAPIEndpoints.canonicalIP(host)
            guard port>0,["127.0.0.1","::1","0.0.0.0","::"].contains(canonical) else{continue}
            result.append((["::1","::"].contains(canonical) ? "[::1]":"127.0.0.1")+":"+String(port))
        }
        return result
    }
}
