import Foundation
import TidewayNativeTransport

// Closed App-only views. Unbounded backend reason/configuration strings and
// private claim tokens are omitted before automatic persistence.
enum NativeSavedBindingState:String,Codable,Sendable {case current,retired,unknown}
enum NativeSavedBindingReason:String,Codable,Sendable {case none,unavailable,revalidationFailed,identityMismatch,unknown}
struct NativeSavedExecutionBinding:Codable,Sendable {
    let instanceID:UUID
    let pid:Int32
    let executableSHA256:String?
    let cdhash:String?
    let executionVersion:UInt32?
    let startedAt:UInt64?
    let bootID:UUID?
    let state:NativeSavedBindingState
    let reason:NativeSavedBindingReason
    init(_ value:NativeExecutionBinding,processes:[NativeProcessReceipt]) {
        instanceID=value.instanceID;pid=value.pid;executableSHA256=NativeSavedObservation.digest(value.executableSHA256)
        cdhash=NativeSavedObservation.digest(value.cdhash,count:40);startedAt=value.startedAt;bootID=value.bootID.flatMap(UUID.init(uuidString:))
        let process=processes.first {$0.instanceID==value.instanceID && $0.pid==value.pid && $0.executableSHA256==value.executableSHA256 && $0.cdhash==value.cdhash && $0.startedAt==value.startedAt && $0.bootID==value.bootID}
        let matched=process != nil && executableSHA256 != nil && cdhash != nil && startedAt != nil && bootID != nil
        if matched,value.executionVersion != nil,value.state=="kernelObservedCurrent",value.reason.isEmpty,process?.alive==true,process?.reaped==false {
            state = .current;executionVersion=value.executionVersion;reason = .none
        }else if matched,value.executionVersion != nil,value.state=="kernelObservedRetired",value.reason.isEmpty,process?.reaped==true,process?.alive==false {
            state = .retired;executionVersion=value.executionVersion;reason = .none
        }else {
            state = .unknown;executionVersion=nil
            reason = !matched ? .identityMismatch : value.reason.contains("revalidation failed") ? .revalidationFailed : value.reason.contains("unavailable") || value.reason.contains("no verified kernel observation") ? .unavailable:.unknown
        }
    }
    func generation(for process:NativeProcessReceipt?)->UInt64? {
        guard state != .unknown,let process,process.instanceID==instanceID,process.pid==pid,
              process.executableSHA256==executableSHA256,process.cdhash==cdhash,process.startedAt==startedAt,
              process.bootID.flatMap(UUID.init(uuidString:))==bootID else{return nil}
        return executionVersion.map(UInt64.init)
    }
    func validate() throws {
        guard pid>0,executableSHA256==nil || NativeSavedObservation.digest(executableSHA256) != nil,
              cdhash==nil || NativeSavedObservation.digest(cdhash,count:40) != nil,
              state == .unknown ? executionVersion==nil : executionVersion != nil && executableSHA256 != nil && cdhash != nil && startedAt != nil && bootID != nil && reason == .none else {
            throw NativeObservationFailure(.ownershipMismatch,"saved private execution binding")
        }
    }
    func matchesRole(_ process:NativeSavedProcessIdentity?)->Bool {
        if state == .unknown{return executionVersion==nil}
        guard let process,instanceID==process.instanceID,pid==process.pid,
              executableSHA256==process.executableSHA256,cdhash==process.cdhash,
              startedAt==process.startedAt,bootID==process.bootID else{return false}
        return state == .current ? process.alive && !process.reaped:!process.alive && process.reaped
    }
    var label:String {
        let prefix=state == .current ? "kernel 已確認" : state == .retired ? "已退役的 kernel 身分":"kernel 身分未知"
        return prefix+" · executionVersion "+(executionVersion.map(String.init) ?? "未知")+" · PID \(pid) · instance "+instanceID.uuidString
    }
}
struct NativeSavedBackendBinding:Codable,Sendable {
    let state:NativeSavedBindingState
    let compositionID:String?
    let compositionDigest:String?
    let coreVersion:String?
    let coreSourceCommit:String?
    let coreSourceSHA256:String?
    let coreBuildSHA256:String?
    let selectedCompositionCoreSHA256:String?
    let workerSourceSHA256:String?
    let workerSHA256:String?
    let workerCDHash:String?
    let profileDigest:String?
    let sourceDigest:String?
    let effectiveDigest:String?
    let platformContract:Int?
    let instance:UUID?
    let responsibilityGeneration:UUID?
    let pid:Int32
    let executionVersion:UInt32?
    let matchesSelectedComposition:Bool?
    init(_ value:NativeBackendBinding,execution:NativeSavedExecutionBinding?,composition:NativeCompatibleComposition?) {
        compositionID=["local-corrected-1","official-1.14.1","official-1.14.2"].contains(value.compositionID) ? value.compositionID:nil
        compositionDigest=NativeSavedObservation.digest(value.compositionDigest)
        coreVersion=value.coreVersion.range(of:"^[0-9]{1,6}\\.[0-9]{1,6}\\.[0-9]{1,6}$",options:.regularExpression) != nil ? value.coreVersion:nil
        coreSourceCommit=NativeSavedObservation.digest(value.coreSourceCommit,count:40)
        coreSourceSHA256=NativeSavedObservation.digest(value.coreSourceSHA256);coreBuildSHA256=NativeSavedObservation.digest(value.coreBuildSHA256)
        selectedCompositionCoreSHA256=NativeSavedObservation.digest(value.selectedCompositionCoreSHA256)
        workerSourceSHA256=NativeSavedObservation.digest(value.workerSourceSHA256);workerSHA256=NativeSavedObservation.digest(value.workerSHA256)
        workerCDHash=NativeSavedObservation.digest(value.workerCDHash,count:40);profileDigest=NativeSavedObservation.digest(value.profileDigest)
        sourceDigest=NativeSavedObservation.digest(value.sourceDigest);effectiveDigest=NativeSavedObservation.digest(value.effectiveDigest)
        platformContract=value.platformContract==1 ? 1:nil;instance=Self.token(value.instance);responsibilityGeneration=Self.token(value.generation);pid=value.pid
        matchesSelectedComposition=composition.map {value.matches($0)}
        let matched=execution?.state == .current && execution?.instanceID==instance && execution?.pid==pid && execution?.executionVersion==value.executionVersion && execution?.executableSHA256==workerSHA256 && execution?.cdhash==workerCDHash && execution?.startedAt==value.startedAt && execution?.bootID==UUID(uuidString:value.bootID)
        let complete=compositionID != nil && compositionDigest != nil && coreVersion != nil && coreSourceCommit != nil && [coreSourceSHA256,coreBuildSHA256,selectedCompositionCoreSHA256,workerSourceSHA256,workerSHA256,profileDigest,sourceDigest,effectiveDigest].allSatisfy {$0 != nil} && workerCDHash != nil && responsibilityGeneration != nil && platformContract != nil
        state = matched && complete && value.backendKind=="native-platform-v1" && matchesSelectedComposition==true ? .current:.unknown
        executionVersion=state == .current ? value.executionVersion:nil
    }
    private static func token(_ value:String)->UUID? {
        if let uuid=UUID(uuidString:value){return uuid}
        guard value.utf8.count==32,value.utf8.allSatisfy({(48...57).contains($0)||(97...102).contains($0)}) else{return nil}
        let array=Array(value);return UUID(uuidString:String(array[0..<8])+"-"+String(array[8..<12])+"-"+String(array[12..<16])+"-"+String(array[16..<20])+"-"+String(array[20..<32]))
    }
    func validate() throws {
        let complete=compositionID != nil && compositionDigest != nil && coreVersion != nil && coreSourceCommit != nil && [coreSourceSHA256,coreBuildSHA256,selectedCompositionCoreSHA256,workerSourceSHA256,workerSHA256,profileDigest,sourceDigest,effectiveDigest].allSatisfy {$0 != nil} && workerCDHash != nil && instance != nil && responsibilityGeneration != nil && platformContract==1
        guard pid>0,[compositionDigest,coreSourceSHA256,coreBuildSHA256,selectedCompositionCoreSHA256,workerSourceSHA256,workerSHA256,profileDigest,sourceDigest,effectiveDigest].allSatisfy({$0==nil || NativeSavedObservation.digest($0) != nil}),
              workerCDHash==nil || NativeSavedObservation.digest(workerCDHash,count:40) != nil,
              coreSourceCommit==nil || NativeSavedObservation.digest(coreSourceCommit,count:40) != nil,
              compositionID==nil || ["local-corrected-1","official-1.14.1","official-1.14.2"].contains(compositionID!),
              coreVersion==nil || coreVersion!.range(of:"^[0-9]{1,6}\\.[0-9]{1,6}\\.[0-9]{1,6}$",options:.regularExpression) != nil,
              platformContract==nil || platformContract==1,
              state == .unknown ? executionVersion==nil : state == .current && executionVersion != nil && matchesSelectedComposition==true && complete else {
            throw NativeObservationFailure(.ownershipMismatch,"saved selected/backend binding")
        }
    }
}
enum NativeSavedCoreOwnershipState:String,Codable,Sendable {case checking,prepared,owned,unknown}
enum NativeSavedCoreBackend:String,Codable,Sendable {case officialExecutable,nativePlatform,officialTUNHelper,fixture,unknown}
struct NativeSavedCoreResponsibility:Codable,Sendable {
    let state:NativeSavedCoreOwnershipState
    let claimState:NativeSavedCoreOwnershipState?
    let session:UUID?
    let instance:UUID?
    let responsibilityGeneration:UUID?
    let backend:NativeSavedCoreBackend?
    let retainedChildren:[UUID]
    let checkingChildren:[UUID]
    let retainedChildCount:Int
    let checkingChildCount:Int
    var retainedPreparations:[UUID]? = nil
    var retainedPreparationCount:Int? = nil
    init(_ value:NativeRuntimeCoreResponsibility) {
        retainedChildren=Array(value.retainedChildren.prefix(128));checkingChildren=Array(value.checkingChildren.prefix(128))
        retainedChildCount=value.retainedChildren.count;checkingChildCount=value.checkingChildren.count
        retainedPreparations=value.retainedPreparations.map {Array($0.prefix(128))};retainedPreparationCount=value.retainedPreparations?.count
        state=value.retainedChildren.count>128 || value.checkingChildren.count>128 || (value.retainedPreparations?.count ?? 0)>128 ? .unknown:NativeSavedCoreOwnershipState(rawValue:value.state) ?? .unknown
        claimState=value.claim.map {NativeSavedCoreOwnershipState(rawValue:$0.state) ?? .unknown}
        session=value.claim?.session;instance=value.claim?.instance;responsibilityGeneration=value.claim?.generation
        backend=value.claim.map {switch $0.backend {case "official-executable":.officialExecutable;case "native-platform-v1":.nativePlatform;case "official-tun-helper":.officialTUNHelper;case "fixture-helper-start-failure":.fixture;default:.unknown}}
    }
    func validate() throws {
        guard retainedChildren.count<=128,checkingChildren.count<=128,retainedChildCount>=retainedChildren.count,checkingChildCount>=checkingChildren.count,
              (retainedPreparations?.count ?? 0)<=128,(retainedPreparationCount ?? 0)>=(retainedPreparations?.count ?? 0) else {
            throw NativeObservationFailure(.resourceLimit,"saved core responsibility bounds")
        }
    }
    var label:String {"核心責任 "+state.rawValue+" · 待回收 child \(retainedChildCount) · checker \(checkingChildCount) · 啟動前資源 \(retainedPreparationCount ?? 0)；責任 UUID 不等於 executionVersion"}
}
