import Foundation

public struct ScriptHostContext:Sendable {
    public let run:ScriptRunIdentity
    public let sourceID:String
    public let endpoint:BrokerEndpoint?
    public let policies:Set<String>
    public let mock:Bool
    public init(run:ScriptRunIdentity,sourceID:String,endpoint:BrokerEndpoint?,policies:Set<String>,mock:Bool=false) {self.run=run;self.sourceID=sourceID;self.endpoint=endpoint;self.policies=policies;self.mock=mock}
}
public actor ScriptHost {
    private let notificationPresenter:any ScriptNotificationPresenter
    private var notificationHandler:(@Sendable (ScriptNotification,ScriptRunIdentity) async ->Bool)?
    private var notificationForwarder:(@Sendable (String?,String?,String?) async ->Void)?
    private let values:EncryptedValues
    private let ledgerFile:URL
    private var ledger:ExternalOperationLedger
    private var cancelled=Set<UUID>()
    private var activeRuns=Set<UUID>()
    private var sessions:[UUID:(UUID,HTTPTransportSession)]=[:]
    private var activeHTTP=0
    private var httpWaiters:[(id:UUID,runID:UUID,continuation:CheckedContinuation<Void,Error>)]=[]
    private var mockValues:[String:Data]=[:]
    public var control:(@Sendable (Data,ScriptRunIdentity) async ->Data)?
    public init(root:URL,vault:any SecretVault) throws {
        try self.init(root:root,vault:vault,notificationPresenter:DaemonSuppressedNotificationPresenter())
    }
    public init(root:URL,vault:any SecretVault,notificationPresenter:any ScriptNotificationPresenter) throws {
        self.notificationPresenter=notificationPresenter
        values=EncryptedValues(file:root.appendingPathComponent("script-values.encrypted.json"),vault:vault)
        ledgerFile=root.appendingPathComponent("external-operations.json")
        if let bytes=try DataRootSelection.optionalData(ledgerFile) {ledger=try JSONDecoder().decode(ExternalOperationLedger.self,from:bytes)} else {ledger=ExternalOperationLedger()}
        ledger.reconcileAfterRestart()
        if !ledger.operations.isEmpty {try DurableFile.write(JSONEncoder().encode(ledger),to:ledgerFile)}
    }
    public func setControl(_ callback:@escaping @Sendable (Data,ScriptRunIdentity) async ->Data) {control=callback}
    func setNotificationHandler(_ callback:@escaping @Sendable (ScriptNotification,ScriptRunIdentity) async ->Bool) {notificationHandler=callback}
    public func setNotificationForwarder(_ callback:(@Sendable (String?,String?,String?) async ->Void)?) {notificationForwarder=callback}
    public func externalOperations() -> [ExternalOperation] {ledger.operations}
    public func authorizeRetry(digest:String) throws -> Int {
        let updated=ledger.authorizeRetry(digest:digest)
        if updated>0 {try saveLedger()}
        return updated
    }
    public var idle:Bool {activeRuns.isEmpty && activeHTTP==0 && sessions.isEmpty && httpWaiters.isEmpty}
    @discardableResult public func begin(_ runID:UUID)->Bool {guard !cancelled.contains(runID) else {return false};activeRuns.insert(runID);return true}
    public func cancel(_ runID:UUID) {
        activeRuns.remove(runID)
        cancelled.insert(runID)
        for (_,item) in sessions where item.0==runID {item.1.invalidateAndCancel()}
        let waiting=httpWaiters.filter {$0.runID==runID}
        httpWaiters.removeAll {$0.runID==runID}
        for waiter in waiting {waiter.continuation.resume(throwing:TidewayError.unavailable("run cancelled"))}
    }
    public func discardFinished(_ runID:UUID) {if !sessions.values.contains(where:{$0.0==runID}) && !httpWaiters.contains(where:{$0.runID==runID}) {cancelled.remove(runID)}}
    public func call(_ data:Data,context:ScriptHostContext) async ->Data {
        do {
            guard activeRuns.contains(context.run.runID),!cancelled.contains(context.run.runID),let body=try JSONSerialization.jsonObject(with:data) as? [String:Any],let op=body["op"] as? String else {throw TidewayError.invalid("cancelled or invalid RPC")}
            if op=="http.start" {return try await http(body,context:context)}
            if op=="store.read" || op=="store.write" {
                if let rawKey=body["key"],!(rawKey is NSNull),!(rawKey is String) {
                    return json(["error":String(describing:TidewayError.invalid("store key")),"code":"invalidInput"])
                }
                let key=(body["key"] as? String) ?? context.sourceID
                guard !key.isEmpty,key.utf8.count<=1024,!key.contains("/"),!key.contains("\\"),!key.utf8.contains(0) else {
                    return json(["error":String(describing:TidewayError.invalid("store key")),"code":"invalidInput"])
                }
                if op=="store.read" {
                    do {
                        let value=context.mock ? mockValues[key]:try values.read(key)
                        return json(["value":value.map {String(decoding:$0,as:UTF8.self)} as Any? ?? NSNull()])
                    } catch {
                        return json(["error":String(describing:error),"code":"storageIO"])
                    }
                }
                let value:Data?
                if body["value"] is NSNull {value=nil} else if let string=body["value"] as? String,string.utf8.count<=16*1024*1024 {value=Data(string.utf8)} else {
                    return json(["error":String(describing:TidewayError.invalid("store value")),"code":"invalidInput"])
                }
                do {
                    if context.mock {mockValues[key]=value} else {try values.write(value,key:key)}
                    return json(["ok":true])
                } catch {
                    return json(["error":String(describing:error),"code":"storageIO"])
                }
            }
            if op=="notify" {
                guard context.run.event != "notification" else {throw TidewayError.invalid("notification loop")}
                guard Set(body.keys).isSubset(of:["op","title","subtitle","body"]),["title","subtitle","body"].allSatisfy({body[$0]==nil || body[$0] is String}) else {throw TidewayError.invalid("unsupported notification options")}
                if context.mock {return json(["ok":true,"mock":true])}
                let notification=ScriptNotification(title:body["title"] as? String,subtitle:body["subtitle"] as? String,body:body["body"] as? String)
                // Event delivery is independent of whether macOS displays it.
                if let notificationHandler {
                    guard await notificationHandler(notification,context.run) else {throw TidewayError.unavailable("notification event rejected")}
                }
                let allowed=await notificationPresenter.authorized()
                guard activeRuns.contains(context.run.runID),!cancelled.contains(context.run.runID) else {throw TidewayError.invalid("cancelled notification")}
                guard allowed else {
                    if let notificationForwarder {
                        await notificationForwarder(notification.title,notification.subtitle,notification.body)
                        return json(["ok":true,"presentation":"forwarded"])
                    }
                    return json(["ok":true,"presentation":"suppressed"])
                }
                try await notificationPresenter.present(notification)
                return json(["ok":true,"presentation":"submitted"])

            }
            if op.hasPrefix("tideway.") {
                if context.mock {throw TidewayError.unsupported("control disabled in editor mock")}
                guard let control else {throw TidewayError.unavailable("control bridge")};return await control(data,context.run)
            }
            throw TidewayError.unsupported("host API")
        } catch {return json(["error":String(describing:error)])}
    }
    private func http(_ body:[String:Any],context:ScriptHostContext) async throws ->Data {
        guard let method=body["method"] as? String,["get","post","put","delete","head","options","patch"].contains(method),let options=body["options"] as? [String:Any],Set(options.keys).isSubset(of:["url","headers","body","timeout","policy","auto-redirect","auto-cookie","idempotent"]),
              let rawURL=options["url"] as? String,let url=URL(string:rawURL),["http","https"].contains(url.scheme ?? ""),url.host != nil,url.user==nil,url.password==nil else {throw TidewayError.invalid("unsupported HTTP options")}
        let idempotent:Bool
        if let rawIdempotent=options["idempotent"],!(rawIdempotent is NSNull) {
            guard let number=rawIdempotent as? NSNumber,CFGetTypeID(number)==CFBooleanGetTypeID() else {throw TidewayError.invalid("unsupported HTTP options")}
            idempotent=number.boolValue
        } else {
            idempotent=false
        }
        let policy=options["policy"] as? String ?? "DIRECT"
        guard context.policies.contains(policy) else {throw TidewayError.invalid("unknown policy")}
        guard options["headers"]==nil || options["headers"] is [String:String] else {throw TidewayError.invalid("HTTP headers")}
        var headers=options["headers"] as? [String:String] ?? [:],payload=Data()
        if let string=options["body"] as? String {payload=Data(string.utf8)}
        else if let object=options["body"],!(object is NSNull) {
            guard object is [String:Any] || object is [Any] else {throw TidewayError.invalid("HTTP body")}
            payload=try JSONSerialization.data(withJSONObject:object,options:[.sortedKeys,.withoutEscapingSlashes])
            if !headers.keys.contains(where:{$0.lowercased()=="content-type"}) {headers["Content-Type"]="application/json"}
        }
        guard payload.count<=16*1024*1024 else {throw TidewayError.invalid("body limit")}
        let timeout=options["timeout"] as? Double ?? 5
        guard timeout.isFinite,timeout>0,timeout<=300 else {throw TidewayError.invalid("HTTP timeout")}
        let redirects=options["auto-redirect"] as? Bool ?? true,cookies=options["auto-cookie"] as? Bool ?? true
        if context.mock {return json(["response":["status":200,"headers":["x-tideway-mock":"true"]],"data":"{}","externalOutcome":"none","mock":true])}
        guard let endpoint=context.endpoint else {throw TidewayError.unavailable("HTTP concurrency limit or core offline")}
        while activeHTTP>=4 {
            try await waitForHTTPSlot(runID:context.run.runID,timeout:timeout)
        }
        guard activeRuns.contains(context.run.runID),!cancelled.contains(context.run.runID) else {throw TidewayError.unavailable("run cancelled")}
        let canonical:[String:Any]=["method":method,"url":rawURL,"policy":policy,"body":payload.base64EncodedString(),"headers":headers.reduce(into:[String:String]()) {$0[$1.key.lowercased()]=$1.value},"auto-redirect":redirects,"auto-cookie":cookies]
        let digest=sha256(try JSONSerialization.data(withJSONObject:canonical,options:.sortedKeys)),mutating = !["get","head","options"].contains(method)
        var operationID:UUID?
        let requestID=UUID()
        var session:HTTPTransportSession?
        activeHTTP+=1
        defer {
            session?.invalidateAndCancel()
            sessions.removeValue(forKey:requestID)
            activeHTTP-=1
            wakeNextHTTPWaiter()
        }
        if mutating {operationID=try ledger.begin(digest:digest,run:context.run,idempotent:idempotent);try saveLedger()}
        let createdSession:HTTPTransportSession
        do {
            createdSession=try HTTPTransport.session(endpoint:.init(port:endpoint.port,username:CoreNetworkHelpers.brokerUsername(for:policy),password:endpoint.password),redirects:redirects,cookies:cookies,timeout:timeout)
        } catch {
            if let operationID {try? ledger.finish(operationID,state:.rejected);ledger.prune();try? saveLedger()}
            throw error
        }
        session=createdSession
        sessions[requestID]=(context.run.runID,createdSession)
        do {
            let response=try await HTTPTransport.request(session:createdSession,url:url,method:method.uppercased(),headers:headers,body:payload.isEmpty ? nil:payload)
            if !activeRuns.contains(context.run.runID) || cancelled.contains(context.run.runID) {throw TidewayError.unavailable("run cancelled")}
            if let operationID {try ledger.finish(operationID,state:.confirmed);ledger.prune();try saveLedger()}
            return json(["response":["status":response.status,"headers":response.headers],"data":String(decoding:response.data,as:UTF8.self),"externalOutcome":"confirmed"])
        } catch let transportError as HTTPTransportError where transportError.isDefinitelyNotSent {
            if let operationID {try? ledger.finish(operationID,state:.rejected);ledger.prune();try? saveLedger()}
            return json(["error":"transport-error","externalOutcome":"rejected"])
        } catch {
            if let operationID {try? ledger.finish(operationID,state:.unknown);ledger.prune();try? saveLedger()}
            return json(["error":mutating ? "external-result-unknown":"transport-error","externalOutcome":mutating ? "unknown":"none"])
        }
    }
    private func waitForHTTPSlot(runID:UUID,timeout:Double) async throws {
        try Task.checkCancellation()
        guard activeRuns.contains(runID),!cancelled.contains(runID) else {throw TidewayError.unavailable("run cancelled")}
        if activeHTTP<4 {return}
        let waiterID=UUID()
        let timeoutTask=Task { [weak self] in
            try? await Task.sleep(for:.seconds(timeout))
            guard !Task.isCancelled else {return}
            await self?.resumeHTTPWaiter(id:waiterID,throwing:TidewayError.unavailable("HTTP concurrency limit or core offline"))
        }
        defer {timeoutTask.cancel()}
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation:CheckedContinuation<Void,Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing:CancellationError())
                    return
                }
                if !activeRuns.contains(runID) || cancelled.contains(runID) {
                    continuation.resume(throwing:TidewayError.unavailable("run cancelled"))
                    return
                }
                if activeHTTP<4 {
                    continuation.resume()
                    return
                }
                httpWaiters.append((id:waiterID,runID:runID,continuation:continuation))
            }
        } onCancel: {
            Task { await self.resumeHTTPWaiter(id:waiterID,throwing:CancellationError()) }
        }
    }
    private func wakeNextHTTPWaiter() {
        guard activeHTTP<4,!httpWaiters.isEmpty else {return}
        let waiter=httpWaiters.removeFirst()
        waiter.continuation.resume()
    }
    private func resumeHTTPWaiter(id:UUID,throwing error:Error) {
        guard let index=httpWaiters.firstIndex(where:{$0.id==id}) else {return}
        let waiter=httpWaiters.remove(at:index)
        waiter.continuation.resume(throwing:error)
    }
    private func saveLedger() throws {try DurableFile.write(JSONEncoder().encode(ledger),to:ledgerFile)}
    private func json(_ value:[String:Any])->Data {(try? JSONSerialization.data(withJSONObject:value,options:[.sortedKeys])) ?? Data("{\"error\":\"serialization\"}".utf8)}
}
