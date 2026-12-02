import Foundation
import Combine
import TidewayCore
import TidewayNativeTransport

@MainActor final class NativeAppSpecialized: ObservableObject, CustomReflectable, CustomDebugStringConvertible {
    nonisolated var debugDescription: String {
        "NativeAppSpecialized(\(ObjectIdentifier(self)))"
    }

    nonisolated var customMirror: Mirror {
        Mirror(self, children: EmptyCollection(), displayStyle: .class)
    }

    @Published private(set) var outbounds:[NativeAPIGroupItem]=[]
    @Published private(set) var outboundsAt:Date?
    @Published var status="專門控制尚未連線 · 資料未知"
    @Published private(set) var errors:[String:String]=[:]
    @Published private(set) var operations:[String:NativeSpecializedReceipt]=[:]
    @Published private(set) var progress:[String:ProtoMessage]=[:]
    @Published private(set) var progressCount:[String:Int]=[:]
    @Published private(set) var messages:[String:NativeSpecializedProto]=[:]
    @Published private(set) var updates:[String:Date]=[:]
    @Published var outbound=""
    @Published var stunServer="stun.voipgate.com:3478"
    @Published var configURL=""
    @Published var serial=false
    @Published var maxRuntimeSeconds="20"
    @Published var http3=false
    @Published var busy=false
    @Published private(set) var unknown=false
    @Published private(set) var closeReadback=false
    @Published private(set) var retiredOperationID:UUID?
    @Published private(set) var retiredReceipt:NativeSpecializedReceipt?
    private var pending:NativeAPIRequest?
    private var retiredRequest:NativeAPIRequest?
    private var epoch=UUID()
    var observer:((NativeAPIEvent,Data)->Void)?
    var pendingOperationID:UUID?{pending.map{lookupID($0)}}
    private func lookupID(_ value:NativeAPIRequest)->UUID{value.command=="specializedSend" ? value.id:value.originalID ?? value.id}
    func invalidate(){epoch=UUID();if var original=pending{retiredOperationID=lookupID(original);original.message=nil;retiredRequest=original;retiredReceipt=nil};pending=nil;unknown=false;busy=false;outbounds=[];outboundsAt=nil;errors=[:];progress=[:];messages=[:];updates=[:];progressCount=[:];operations=[:];status="舊核心／通道已失效 · 原生資料未知；舊操作不可重送"}
    func didClose(_ confirmed:Bool){closeReadback=confirmed}
    func ingest(_ event:NativeAPIEvent,bytes:Data) throws {
        if let code=event.code{errors[event.method]=code+" · "+String(decoding:bytes,as:UTF8.self);return}
        errors[event.method]=nil
        guard event.operationID==operations[event.method]?.operationID || event.operationID==pending?.id else{return}
        let value=try ProtoMessage(bytes)
        let native=try NativeSpecializedProto(bytes);messages[event.method]=native;updates[event.method]=event.at
        if event.method=="SubscribeOutbounds" {
            outbounds=try value.bytes(1).map{let p=try ProtoMessage($0);return NativeAPIGroupItem(tag:p.string(1),type:p.string(2),time:p.number(3),delay:p.number(4))}
            outboundsAt=event.at
            status=outbounds.isEmpty ? "核心回報空出站清單；診斷可用性仍須另行確認":"已回讀目前核心出站清單"
        }else {
            progress[event.method]=value;progressCount[event.method,default:0]+=1
        }
        observer?(event,bytes)
    }
    func start(_ observation:NativeAppObservation,method:String,message:Data,sensitiveConfirmed:Bool=false) async {
        guard observation.live,!busy,!unknown else{return};busy=true;defer{busy=false}
        let token=epoch
        do {
            if let original=operations[method],!original.joined{status="沿用原工作 "+original.operationID.uuidString+"；不重複建立訂閱";return}
            var request=try observation.specializedRequest("specializedStart");request.method=method;request.message=message
            request.userConfirmedSensitive=sensitiveConfirmed
            progress[method]=nil;messages[method]=nil;updates[method]=nil;progressCount[method]=0;errors[method]=nil
            pending=request;closeReadback=false;status="正在啟動原生專門操作"
            let reply=try await observation.specializedSend(request)
            guard token==epoch else{return}
            guard reply.successful,let receipt=reply.specialized,receipt.binding==observation.binding,receipt.operationID==request.id else{throw NativeRuntimeFailure(reply.code ?? "outcomeUnknown",reply.message ?? "原專門操作未確認")}
            operations[method]=receipt;pending=nil;status=receipt.mock ? "非金鑰協定樣本；各操作 ACK 與狀態回讀見下方回條":"目前通道的各操作進度、ACK 與狀態回讀見下方回條"
        }catch {
            guard token==epoch else{return}
            let failure=error as? NativeRuntimeFailure
            if failure?.code.hasPrefix("grpc")==true || ["methodUnsupported","humanConfirmationRequired","resourceUnavailable","controlTooLarge","specializedMessageLimit","operationReuseConflict","operationRetired","subscriptionExists","endpointNotCurrent","staleChallenge","challengeExpired","specializedInputs","privateMaterialBoundary"].contains(failure?.code ?? "") {pending=nil;errors[method]=failure.map{$0.code+" · "+$0.message} ?? "操作不可用"}
            else{unknown=true}
            status=failure.map{$0.code+" · "+$0.message} ?? "專門操作結果未知，請回讀原操作"
        }
    }
    func reconcile(_ observation:NativeAppObservation) async {
        guard !busy,let original=pending ?? retiredRequest else{return};busy=true;defer{busy=false};let token=epoch
        let retired=original.binding != observation.binding || original.channel != observation.channel
        do{
            var request=NativeAPIRequest("specializedQuery",sessionID:original.sessionID);request.binding=original.binding;request.channel=original.channel;request.originalID=lookupID(original)
            let reply=try await observation.specializedOutcome(request)
            guard token==epoch else{return}
            guard reply.successful,let receipt=reply.specialized,receipt.operationID==(original.command=="specializedSend" ? original.originalID:request.originalID),receipt.binding==original.binding,original.command != "specializedSend" || reply.complete && reply.originalID==original.id else{throw NativeRuntimeFailure(reply.code ?? "outcomeUnknown",reply.message ?? "原專門操作未確認")}
            if retired{retiredReceipt=receipt;retiredRequest=nil;retiredOperationID=lookupID(original)}else{operations[receipt.method]=receipt}
            pending=nil;unknown=false;status="已回讀原操作 "+receipt.operationID.uuidString+" · "+receipt.stage+(retired ? " · 原通道已退役":"")
        }catch{guard token==epoch else{return};status="原操作仍無可確認回條；保留原 ID，禁止重送";unknown = !retired}
    }
    func subscribe(_ observation:NativeAppObservation) async {await start(observation,method:"SubscribeOutbounds",message:Data())}
    func runSTUN(_ observation:NativeAppObservation) async {await start(observation,method:"StartSTUNTest",message:ProtoMessage.field(1,stunServer)+ProtoMessage.field(2,outbound))}
    func runQuality(_ observation:NativeAppObservation) async {
        guard let seconds=Int32(maxRuntimeSeconds),seconds>=0 else{status="執行秒數須為非負 int32；0 使用原生預設";return}
        await start(observation,method:"StartNetworkQualityTest",message:ProtoMessage.field(1,configURL)+ProtoMessage.field(2,outbound)+ProtoMessage.field(3,serial ? UInt64(1):0)+ProtoMessage.field(4,UInt64(seconds))+ProtoMessage.field(5,http3 ? UInt64(1):0))
    }
    func refresh(_ observation:NativeAppObservation) async {
        guard observation.live else{return};let token=epoch
        for (method,old) in operations where !old.joined || (old.endpointTag != nil && old.acknowledged && !old.readbackConfirmed) {
            do {
                var request=try observation.specializedRequest("specializedQuery");request.originalID=old.operationID
                let reply=try await observation.specializedSend(request)
                guard token==epoch,reply.successful,let receipt=reply.specialized,receipt.operationID==old.operationID,receipt.binding==observation.binding else{continue}
                operations[method]=receipt
                if let message=receipt.message{errors[method]=message}
            }catch{guard token==epoch else{return};status="原專門工作回讀未確認；舊資料不可當作新結果"}
        }
    }
    func cancel(_ observation:NativeAppObservation,method:String) async {
        guard let original=operations[method],!original.joined,!busy else{return};busy=true;defer{busy=false}
        let token=epoch
        do {
            var request=try observation.specializedRequest("specializedCancel");request.originalID=original.operationID
            request.method=method;pending=request
            let reply=try await observation.specializedSend(request)
            guard token==epoch else{return}
            guard reply.successful,let receipt=reply.specialized,receipt.operationID==original.operationID,receipt.joined else{throw NativeRuntimeFailure("outcomeUnknown","取消尚未確認收回")}
            operations[method]=receipt;pending=nil;unknown=false;status="App 串流已收回"
        }catch{guard token==epoch else{return};status="取消結果未知，請回讀原工作";unknown=true}
    }
}
