import Foundation

package actor NativeSpecializedHub {
    private struct Job {
        var receipt:NativeSpecializedReceipt
        let digest:String
        var task:Task<Void,Never>?,socket:NativeGRPCWebSocket?
        var statusSequence:UInt64=0,intent:NativeSpecializedProto?
        var certificate:Data?
    }
    private let endpoint:NativeAPIEndpoint,binding:NativeAPIBinding
    private let publish:@Sendable(String,Data,String?,UUID) async throws ->Void
    private var jobs:[UUID:Job]=[:],closed=false
    private var statusSequence:UInt64=0,statuses:[String:[NativeSpecializedProto]]=[:]
    private var statusSequences:[String:UInt64]=[:]
    package init(endpoint:NativeAPIEndpoint,binding:NativeAPIBinding,publish:@escaping @Sendable(String,Data,String?,UUID) async throws ->Void){self.endpoint=endpoint;self.binding=binding;self.publish=publish}
    package func start(_ request:NativeAPIRequest) async throws ->NativeSpecializedReceipt {
        guard !closed,let method=request.method,NativeSpecializedMethods.all.contains(method),let message=request.message else{throw NativeRuntimeFailure("methodUnsupported","專門操作尚未選取或通道已過期")}
        let digest=NativeWire.digest(try NativeWire.canonical(request))
        if let job=jobs[request.id]{
            guard job.digest==digest else{throw NativeRuntimeFailure("operationReuseConflict","同一專門操作不能更改參數")}
            if NativeSpecializedMethods.udpSessions.contains(method) && (job.receipt.joined || job.receipt.stage=="failed" || job.socket==nil) {
                return try await rebindUDPSession(request.id,request:request)
            }
            return job.receipt
        }
        guard !NativeSpecializedMethods.subscriptions.contains(method) || !jobs.values.contains(where:{$0.receipt.method==method && !$0.receipt.joined}) else{throw NativeRuntimeFailure("subscriptionExists","沿用現有原生訂閱；本次沒有另開串流")}
        guard jobs.values.filter({!$0.receipt.joined}).count<12,jobs.count<4096 else{throw NativeRuntimeFailure("resourceUnavailable","專門工作名額／回讀預算已滿；未開始新操作")}
        var receipt=NativeSpecializedReceipt(operationID:request.id,method:method,messageSHA256:NativeWire.digest(message),binding:binding)
        let input=try NativeSpecializedProto(message)
        try validate(method,input:input)
        if Self.actions.contains(method){receipt.endpointTag=input.string(1);receipt.challengeID=method.contains("Challenge") || method.contains("AuthResponse") ? input.string(2):nil}
        var messageToSend=message
        if method=="StartSTUNTest" {
            let serverRaw=input.string(1)
            let (canonicalServer,_,_,isLiteral)=Self.normalizeSTUNServer(serverRaw)
            receipt.isLiteralIP=isLiteral
            receipt.normalizedServer=canonicalServer
            var proto=NativeSpecializedProto.field(1,canonicalServer)
            if input.has(2){proto+=NativeSpecializedProto.field(2,input.string(2))}
            messageToSend=proto
        }
        if method=="GetTailscaleCertificate" {
            guard request.userConfirmedSensitive else{throw NativeRuntimeFailure("humanConfirmationRequired","憑證包含私密材料，需使用者在 App 明確確認")}
        }
        let socket=try NativeGRPCWebSocket(endpoint:endpoint,method:method)
        jobs[request.id]=Job(receipt:receipt,digest:digest,socket:socket,statusSequence:statusSequence,intent:input)
        launchJobTask(request.id,method:method,message:messageToSend,socket:socket)
        return receipt
    }
    private func received(_ id:UUID,data:Data) async throws {
        guard !closed,var job=jobs[id],job.receipt.stage=="running" else{throw CancellationError()}
        job.receipt.messageCount+=1;job.receipt.receivedBytes+=data.count;jobs[id]=job
        if job.receipt.method=="GetTailscaleCertificate" {
            // Product-only data. Never publish through observation events.
            job.certificate=data;job.receipt.certificateAvailable=true;jobs[id]=job;return
        }
        if Self.statusMethods.contains(job.receipt.method){statusSequence+=1;statusSequences[job.receipt.method]=statusSequence;statuses[job.receipt.method]=try NativeSpecializedProto(data).nested(1);updateReadback()}
        try await publish(job.receipt.method,data,nil,id)
    }
    private func finished(_ id:UUID,error:Error?) async {
        guard var job=jobs[id] else{return}
        if job.receipt.stage=="cancelling" || closed || error is CancellationError {job.receipt.stage="cancelled"}
        else if let error {
            let failure=error as? NativeRuntimeFailure
            job.receipt.stage="failed";job.receipt.code=failure?.code ?? "apiDisconnected"
            job.receipt.message=Self.accountMethods.contains(job.receipt.method) ? "帳號操作未完成；回讀目前狀態，敏感回應不進入事件紀錄":failure?.message ?? "原生專門串流中斷；完整結果未確認"
            try? await publish(job.receipt.method,Data(job.receipt.message!.utf8),job.receipt.code,id)
        }else{job.receipt.stage="completed";job.receipt.acknowledged=true}
        job.receipt.joined=true;job.receipt.finished=Date();job.socket=nil;job.task=nil;jobs[id]=job
        if job.receipt.stage != "completed"{jobs[id]?.certificate=nil;jobs[id]?.receipt.certificateAvailable=false}
        updateReadback()
    }
    package func query(_ id:UUID) throws ->NativeSpecializedReceipt {
        guard let job=jobs[id] else{throw NativeRuntimeFailure("outcomeUnknown","原專門工作無可確認收據；不重送執行")};return job.receipt
    }
    package func cancel(_ id:UUID) async throws ->NativeSpecializedReceipt {
        guard var job=jobs[id] else{throw NativeRuntimeFailure("outcomeUnknown","原取消工作身分不可確認")}
        if !job.receipt.joined {
            job.receipt.stage="cancelling";jobs[id]=job;job.task?.cancel();job.socket?.cancel();await job.task?.value
        }
        return try query(id)
    }
    package func send(_ id:UUID,message:Data) async throws ->NativeSpecializedReceipt {
        guard let job=jobs[id],job.receipt.method=="ProvideUSBDevices",job.receipt.stage=="running",let socket=job.socket else{throw NativeRuntimeFailure("staleBinding","USB provider 串流已失效")}
        try await socket.send(message);return try query(id)
    }
    package func activeCount()->Int{jobs.values.filter{!$0.receipt.joined}.count}
    package func receipts()->[NativeSpecializedReceipt]{jobs.values.map(\.receipt)}
    package func takeCertificate(_ id:UUID,confirmed:Bool) throws ->Data {
        guard confirmed,var job=jobs[id],job.receipt.method=="GetTailscaleCertificate",!job.receipt.mock,job.receipt.stage=="completed",job.receipt.acknowledged,let bytes=job.certificate else{throw NativeRuntimeFailure("certificateUnavailable","沒有此人工作業的可保存憑證；不會再次執行 RPC")}
        job.certificate=nil;job.receipt.certificateAvailable=false;jobs[id]=job;return bytes
    }
    package func close() async {
        closed=true
        for id in Array(jobs.keys){_ = try? await cancel(id)}
        for id in Array(jobs.keys){jobs[id]?.certificate=nil;jobs[id]?.receipt.certificateAvailable=false}
    }
    private static let actions:Set<String>=["SetTailscaleExitNode","TailscaleLogout","SubmitOpenConnectAuthResponse","CancelOpenConnectAuthChallenge","SubmitOpenVPNChallengeResponse","CancelOpenVPNChallenge"]
    private static let accountMethods:Set<String>=["StartTailscalePing","SetTailscaleExitNode","TailscaleLogout","GetTailscaleCertificate","SubmitOpenConnectAuthResponse","CancelOpenConnectAuthChallenge","SubmitOpenVPNChallengeResponse","CancelOpenVPNChallenge"]
    private static let statusMethods:Set<String>=["SubscribeTailscaleStatus","SubscribeOpenConnectStatus","SubscribeOpenVPNStatus","SubscribeUSBIPServerStatus"]
    private func source(_ method:String)->String? {
        if method=="SetTailscaleExitNode" || method=="TailscaleLogout"{return "SubscribeTailscaleStatus"}
        if method.contains("OpenConnect"){return "SubscribeOpenConnectStatus"}
        if method.contains("OpenVPN"){return "SubscribeOpenVPNStatus"};return nil
    }
    private func validate(_ method:String,input:NativeSpecializedProto) throws {
        if method=="StartSTUNTest" {
            let serverRaw=input.string(1)
            let parsed=Self.normalizeSTUNServer(serverRaw)
            guard parsed.port>0 && parsed.port<=65535 else{throw NativeRuntimeFailure("invalidArgument","STUN 伺服器通訊埠無效（1-65535）")}
        }
        guard Self.actions.contains(method) || method=="StartTailscalePing" || method=="GetTailscaleCertificate" else{return}
        let stream=method=="StartTailscalePing" || method=="GetTailscaleCertificate" ? "SubscribeTailscaleStatus":source(method)!
        guard let endpoint=statuses[stream]?.first(where:{$0.string(1)==input.string(1)}),!input.string(1).isEmpty else{throw NativeRuntimeFailure("endpointNotCurrent","先回讀目前核心的端點；此要求尚未送到核心")}
        if method=="GetTailscaleCertificate"{guard !input.string(2).isEmpty,input.signed(3)>=0 else{throw NativeRuntimeFailure("specializedInputs","憑證須提供網域與非負有效秒數；尚未送出")}}
        if method.contains("Challenge") || method=="SubmitOpenConnectAuthResponse" {
            guard let challenge=try endpoint.first(4),!input.string(2).isEmpty,challenge.string(1)==input.string(2) else{throw NativeRuntimeFailure("staleChallenge","原 challenge／端點已更換，沒有送到新 challenge")}
            if method.contains("OpenVPN"),challenge.signed(9)>0,challenge.signed(9)<=Int64(Date().timeIntervalSince1970){throw NativeRuntimeFailure("challengeExpired","原 OpenVPN challenge 已到期，尚未送出")}
        }
        if method=="SubmitOpenConnectAuthResponse"{guard input.has(3) != input.has(4) else{throw NativeRuntimeFailure("specializedInputs","OpenConnect response 須對應 form 或 browser oneof；尚未送出")}}
    }
    package static func normalizeSTUNServer(_ raw:String)->(server:String,host:String,port:Int,isLiteralIP:Bool) {
        let trimmed=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        if trimmed.isEmpty{return ("stun.voipgate.com:3478","stun.voipgate.com",3478,false)}
        var host=""
        var port:Int?
        if trimmed.hasPrefix("[") {
            if let closeIdx=trimmed.firstIndex(of:"]") {
                host=String(trimmed[trimmed.index(after:trimmed.startIndex)..<closeIdx])
                let rest=trimmed[trimmed.index(after:closeIdx)...]
                if rest.hasPrefix(":") {port=Int(rest.dropFirst())}
            }else{host=String(trimmed.dropFirst())}
        }else{
            let colons=trimmed.filter{$0==":"}.count
            if colons==0 {host=trimmed}
            else if colons==1 {let parts=trimmed.split(separator:":",maxSplits:1).map(String.init);host=parts[0];port=Int(parts[1])}
            else{
                if let lastColon=trimmed.lastIndex(of:":") {
                    let portCandidate=String(trimmed[trimmed.index(after:lastColon)...])
                    let hostCandidate=String(trimmed[..<lastColon])
                    if let p=Int(portCandidate),(1...65535).contains(p) {
                        var sin6=sockaddr_in6()
                        if inet_pton(AF_INET6,hostCandidate,&sin6.sin6_addr)==1{host=hostCandidate;port=p}
                        else{host=trimmed}
                    }else{host=trimmed}
                }else{host=trimmed}
            }
        }
        let resolvedPort=(port != nil && port! > 0 && port! <= 65535) ? port! : 3478
        var sin4=sockaddr_in()
        let isIPv4=inet_pton(AF_INET,host,&sin4.sin_addr)==1
        var sin6=sockaddr_in6()
        let isIPv6=inet_pton(AF_INET6,host,&sin6.sin6_addr)==1
        let isLiteral=isIPv4 || isIPv6
        let formattedServer=isIPv6 ? "[\(host)]:\(resolvedPort)" : "\(host):\(resolvedPort)"
        return (formattedServer,host,resolvedPort,isLiteral)
    }
    private func launchJobTask(_ id:UUID,method:String,message:Data,socket:NativeGRPCWebSocket) {
        jobs[id]?.task=Task{[weak self] in
            guard let self else{return}
            let isUDPSession=NativeSpecializedMethods.udpSessions.contains(method)
            let maxRetries=isUDPSession ? 2:0
            var attempt=0,currentSocket=socket
            while true {
                do {
                    try await currentSocket.run(message:message,bidirectional:method=="ProvideUSBDevices"){data in try await self.received(id,data:data)}
                    await self.finished(id,error:nil)
                    break
                }catch{
                    attempt+=1
                    if attempt<=maxRetries && !Task.isCancelled && (error as? NativeRuntimeFailure)?.code=="apiDisconnected" {
                        do {
                            await self.recordRetry(id)
                            try currentSocket.rebind()
                            continue
                        }catch{
                            await self.finished(id,error:error)
                            break
                        }
                    }else{
                        await self.finished(id,error:error)
                        break
                    }
                }
            }
        }
    }
    private func rebindUDPSession(_ id:UUID,request:NativeAPIRequest) async throws ->NativeSpecializedReceipt {
        guard var job=jobs[id] else{throw NativeRuntimeFailure("outcomeUnknown","原專門工作身分不可確認")}
        job.task?.cancel();job.socket?.cancel();await job.task?.value
        let method=job.receipt.method
        let message=request.message ?? Data()
        let input=try NativeSpecializedProto(message)
        var messageToSend=message
        if method=="StartSTUNTest" {
            let serverRaw=input.string(1)
            let (canonicalServer,_,_,isLiteral)=Self.normalizeSTUNServer(serverRaw)
            job.receipt.isLiteralIP=isLiteral
            job.receipt.normalizedServer=canonicalServer
            var proto=NativeSpecializedProto.field(1,canonicalServer)
            if input.has(2){proto+=NativeSpecializedProto.field(2,input.string(2))}
            messageToSend=proto
        }
        job.receipt.stage="running";job.receipt.acknowledged=false;job.receipt.joined=false;job.receipt.finished=nil;job.receipt.code=nil;job.receipt.message=nil
        job.receipt.retryCount+=1;job.receipt.rebound=true
        let newSocket=try NativeGRPCWebSocket(endpoint:endpoint,method:method)
        job.socket=newSocket;jobs[id]=job
        launchJobTask(id,method:method,message:messageToSend,socket:newSocket)
        return job.receipt
    }
    private func recordRetry(_ id:UUID) {
        if var job=jobs[id]{job.receipt.retryCount+=1;job.receipt.rebound=true;jobs[id]=job}
    }

    private func updateReadback() {
        for id in Array(jobs.keys) {
            guard var job=jobs[id],job.receipt.acknowledged,let intent=job.intent,let stream=source(job.receipt.method),(statusSequences[stream] ?? 0)>job.statusSequence,let status=statuses[stream]?.first(where:{$0.string(1)==intent.string(1)}) else{continue}
            job.receipt.readbackObserved=true
            switch job.receipt.method {
            case "SetTailscaleExitNode":job.receipt.readbackConfirmed=((try? status.first(9)?.string(12)) ?? "") == intent.string(2)
            case "TailscaleLogout":job.receipt.readbackConfirmed=status.string(2)=="NeedsLogin"
            default:job.receipt.readbackConfirmed=((try? status.first(4)?.string(1)) ?? "") != intent.string(2)
            }
            jobs[id]=job
        }
    }
}
