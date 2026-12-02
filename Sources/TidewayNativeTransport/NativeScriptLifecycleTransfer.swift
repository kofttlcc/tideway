import Foundation
import TidewayCore
import TidewayNativeDocument

// A local, paged preparation for one immutable apply. Existing wire fields,
// saved activation/schema and coordinator checkpoint formats stay unchanged.
package struct NativeScriptLifecycleChoice:Codable,Sendable {
    package let activation:NativeScriptActivation,definition:NativeScriptDefinition
    package init(activation:NativeScriptActivation,definition:NativeScriptDefinition){self.activation=activation;self.definition=definition}
    package func verify()throws {
        let d=definition
        guard activation.versionID==d.versionID,activation.definitionDigest==d.definitionDigest,
              !d.name.isEmpty,!d.namespace.contains("/"),!d.namespace.contains("\\"),d.namespace.utf8.count<=1024,
              d.rawByteCount>0,d.rawByteCount<=4*1024*1024,
              [d.rawSHA256,d.definitionDigest,d.dependencyDigest].allSatisfy({$0.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil}) else{
            throw NativeRuntimeFailure("lifecycleSavedChoice","原保存授權／版本／来源身分不符")
        }
        try d.options.verify();if d.options.type=="cron"{_ = try CronExpression(d.options.cronexp!)}
    }
}
package struct NativeScriptLifecycleItem:Codable,Equatable,Sendable {
    package let sourceID:UUID,versionID:UUID,choiceByteCount:Int,choiceSHA256:String,sourceByteCount:Int,sourceSHA256:String
    package init(choice:NativeScriptLifecycleChoice,bytes:Data) {
        sourceID=choice.definition.sourceID;versionID=choice.definition.versionID;choiceByteCount=bytes.count;choiceSHA256=NativeWire.digest(bytes)
        sourceByteCount=choice.definition.rawByteCount;sourceSHA256=choice.definition.rawSHA256
    }
    package func verify()throws {
        // The count remains 128, matching NativeScriptState. Each source keeps
        // its existing 4 MiB budget; definition pages have a separate explicit
        // 4 MiB local budget, including a fully escaped 16 KiB argument.
        guard choiceByteCount>0,choiceByteCount<=4*1024*1024,sourceByteCount>0,sourceByteCount<=4*1024*1024,
              [choiceSHA256,sourceSHA256].allSatisfy({$0.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil}) else{
            throw NativeRuntimeFailure("lifecycleItemBudget","局部來源／定義長度或雜湊無效")
        }
    }
}
package struct NativeScriptLifecycleHeader:Codable,Equatable,Sendable {
    package var format=1
    package let applyOperationID:UUID,snapshotID:UUID,revision:NativeRuntimeRevision,manifestDigest:String,count:Int,itemsSHA256:String
    package init(operation:UUID,snapshot:UUID,revision:NativeRuntimeRevision,manifest:String,items:[NativeScriptLifecycleItem])throws {
        applyOperationID=operation;snapshotID=snapshot;self.revision=revision;manifestDigest=manifest;count=items.count
        itemsSHA256=NativeWire.digest(try NativeWire.canonical(items))
    }
    package func verify()throws {
        guard format==1,(0...128).contains(count),[manifestDigest,itemsSHA256].allSatisfy({$0.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil}) else{
            throw NativeRuntimeFailure("lifecycleBatchIdentity","局部批次 count／digest／版本無效")
        }
    }
}
package struct NativeScriptLifecycleItemHeader:Codable,Sendable {
    package let preparationID:UUID,index:Int,item:NativeScriptLifecycleItem
    package init(preparationID:UUID,index:Int,item:NativeScriptLifecycleItem){self.preparationID=preparationID;self.index=index;self.item=item}
}
package struct NativeScriptLifecycleEntry:Sendable {
    package let choice:NativeScriptLifecycleChoice,bytes:Data
}
package struct NativeScriptLifecycleTransfer:Sendable {
    package let header:NativeScriptLifecycleHeader,root:NativeDirectoryPin,entries:[NativeScriptLifecycleEntry]
}
package struct NativeScriptLifecycleReceipt:Codable,Sendable {
    package let operationID:UUID,preparationID:UUID,snapshotID:UUID,count:Int,itemsSHA256:String,state:String,trigger:String?
    package let binding:NativeScriptBinding?,restoredSources:[UUID],runIDs:[UUID]
    package init(header:NativeScriptLifecycleHeader,preparation:UUID,state:String,trigger:String?=nil,binding:NativeScriptBinding?=nil,sources:[UUID]=[],runs:[UUID]=[]) {
        operationID=header.applyOperationID;preparationID=preparation;snapshotID=header.snapshotID;count=header.count;itemsSHA256=header.itemsSHA256
        self.state=state;self.trigger=trigger;self.binding=binding;restoredSources=sources;runIDs=runs
    }
}
package struct NativeScriptLifecyclePreparation:Sendable {
    package let id:UUID,header:NativeScriptLifecycleHeader
    package private(set) var entries:[NativeScriptLifecycleEntry]=[],items:[NativeScriptLifecycleItem]=[],committed=false
    private struct Upload:Sendable {let id:UUID,header:NativeScriptLifecycleItemHeader;var bytes=Data()}
    private var upload:Upload?,usedUploads:Set<UUID>=[]
    package init(id:UUID,header:NativeScriptLifecycleHeader)throws{try header.verify();self.id=id;self.header=header}
    package mutating func begin(id:UUID,header:NativeScriptLifecycleItemHeader)throws {
        try header.item.verify()
        guard !committed,upload==nil,header.preparationID==self.id,header.index==entries.count,header.index<self.header.count,
              !usedUploads.contains(id),!items.contains(where:{$0.sourceID==header.item.sourceID}) else{
            throw NativeRuntimeFailure("lifecyclePageIdentity","需同一完整批次／順序／唯一來源及原 upload ID")
        }
        usedUploads.insert(id);upload=Upload(id:id,header:header)
    }
    package mutating func input(id:UUID,offset:Int,bytes:Data)throws->Int {
        guard !committed,var value=upload,value.id==id,offset==value.bytes.count,!bytes.isEmpty,bytes.count<=32768,
              value.bytes.count+bytes.count<=value.header.item.choiceByteCount+value.header.item.sourceByteCount else{
            throw NativeRuntimeFailure("lifecyclePageIdentity","原頁 offset／資料預算不符")
        }
        value.bytes.append(bytes);upload=value;return value.bytes.count
    }
    package mutating func seal(id:UUID)throws {
        guard !committed,let value=upload,value.id==id else{throw NativeRuntimeFailure("lifecyclePageIdentity","需原 upload")}
        let item=value.header.item
        guard value.bytes.count==item.choiceByteCount+item.sourceByteCount else{throw NativeRuntimeFailure("lifecyclePageIncomplete","定義及來源尚未完整")}
        let definitionBytes=value.bytes.prefix(item.choiceByteCount),sourceBytes=Data(value.bytes.dropFirst(item.choiceByteCount))
        guard NativeWire.digest(Data(definitionBytes))==item.choiceSHA256,NativeWire.digest(sourceBytes)==item.sourceSHA256,
              String(data:sourceBytes,encoding:.utf8) != nil else{throw NativeRuntimeFailure("lifecycleSourceIdentity","完整原 bytes／SHA 不符")}
        // Deliberately not NativeWire.decode: an individual definition can be
        // larger than 64 KiB. The entire blob is bounded and arrived as pages.
        let choice=try JSONDecoder().decode(NativeScriptLifecycleChoice.self,from:Data(definitionBytes));try choice.verify()
        guard try NativeWire.canonical(choice)==definitionBytes,NativeScriptLifecycleItem(choice:choice,bytes:Data(definitionBytes))==item else{
            throw NativeRuntimeFailure("lifecycleSavedChoice","canonical choice／來源引用不符")
        }
        entries.append(.init(choice:choice,bytes:sourceBytes));items.append(item);upload=nil
    }
    package mutating func commit()throws {
        guard !committed,upload==nil,entries.count==header.count,NativeWire.digest(try NativeWire.canonical(items))==header.itemsSHA256 else{
            throw NativeRuntimeFailure("lifecycleBatchIncomplete","完整 count／順序／digest 尚未一致；不截斷來源")
        }
        committed=true
    }
}

// In-memory authority captured only from the original committed preparation.
// This is not Codable and cannot be supplied by a wire request.
package struct NativeScriptLifecycleConsumption:Sendable {
    package let preparationID:UUID,header:NativeScriptLifecycleHeader,root:NativeDirectoryPin
    package let connectionID:UUID,sessionID:UUID,ownerEpoch:UUID,transitionToken:UUID
    private let entryCount:Int
    package init(preparation:NativeScriptLifecyclePreparation,root:NativeDirectoryPin,connectionID:UUID,sessionID:UUID,ownerEpoch:UUID,transitionToken:UUID)throws {
        guard preparation.committed else{throw NativeRuntimeFailure("lifecycleBatchIncomplete","原批次未commit，不能建立收束權威")}
        preparationID=preparation.id;header=preparation.header;entryCount=preparation.entries.count
        self.root=root;self.connectionID=connectionID;self.sessionID=sessionID;self.ownerEpoch=ownerEpoch;self.transitionToken=transitionToken
    }
    package func confirmsEmptyNoDispatch(transfer:NativeScriptLifecycleTransfer,connectionID:UUID,sessionID:UUID?,ownerEpoch:UUID,
                                        operationID:UUID,transitionToken:UUID?,snapshotID:UUID?,revision:NativeRuntimeRevision?,manifestDigest:String,
                                        failureCode:String,core:NativeRuntimeReceipt,current:NativeProcessReceipt?,execution:NativeExecutionBinding?,
                                        responsibility:NativeScriptLifecycleResponsibility)->Bool {
        let expectedSession = sessionID ?? self.sessionID
        guard self.connectionID==connectionID,self.sessionID==expectedSession,self.ownerEpoch==ownerEpoch,self.transitionToken==transitionToken,
              header==transfer.header,root==transfer.root,header.applyOperationID==operationID,header.snapshotID==snapshotID,
              header.revision==revision,header.manifestDigest==manifestDigest,entryCount==0,transfer.entries.isEmpty,
              NativeScriptLifecycleEmptyTerminal.isEmpty(header),responsibility.absent,
              !failureCode.isEmpty,
              core.ownerEpoch==ownerEpoch,core.sessionID==expectedSession,core.operationID==operationID,
              core.snapshotID==header.snapshotID,core.manifestDigest==header.manifestDigest else{return false}
        if core.stage=="runningReadinessUnknown" {
            guard failureCode=="lifecycleCoreUnknown",
                  core.successful,
                  let current,let original=core.worker,let execution,current.alive,!current.reaped,
                  original.alive,!original.reaped,current.inputSHA256==original.inputSHA256,current.inputLength==original.inputLength,
                  execution.state=="kernelObservedCurrent",execution.reason.isEmpty,
                  execution.executionVersion != nil,execution.matches(current),execution.matches(original) else{return false}
            return true
        }
        return NativeScriptLifecycleEmptyTerminal.preDispatchFailureStages.contains(core.stage) && !core.successful && core.scriptResponsibilityRetained != true
    }
}

package struct NativeScriptLifecycleResponsibility:Sendable {
    package var closed,hasOwner,hasRoot,initializing,retiring:Bool
    package var mutationsInFlight:Int
    package var hasPreparation,created,dispatchAttempted:Bool
    package var absent:Bool {!closed && !hasOwner && !hasRoot && !initializing && !retiring && mutationsInFlight==0 && !hasPreparation && !created && !dispatchAttempted}
}

package enum NativeScriptLifecycleEmptyTerminal {
    package static let preDispatchFailureStages: Set<String> = [
        "applyFailed", "restored", "restoreFailed", "cancelledComplete", "rejected", "checkFailed", "checkRejected",
        "restoring", "recoveryRequired", "beforeStop", "starting"
    ]
    // Existing retirement decision, kept independent of the new empty proof.
    package static func retiredOwnerNoDispatch(created:Bool,dispatchAttempted:Bool,joined:Bool)->Bool {
        !dispatchAttempted && created && joined
    }
    package static func isEmpty(_ header:NativeScriptLifecycleHeader)->Bool {
        header.count==0 && (try? NativeWire.canonical([NativeScriptLifecycleItem]())).map(NativeWire.digest)==header.itemsSHA256
    }
    // Caller must additionally verify the live root pin and editor object/basis.
    // Epoch, receipt identities and complete empty sets are compared here so
    // consumer tests exercise the exact production decision, without an App.
    package static func matches(header:NativeScriptLifecycleHeader,preparationID:UUID,sessionID:UUID,ownerEpoch:UUID?,
                                root:NativeDirectoryPin,currentRoot:NativeDirectoryPin,editorEpoch:UUID,currentEditorEpoch:UUID,
                                receipt:NativeRuntimeReceipt,reply:NativeScriptReply,proof:NativeScriptLifecycleReceipt)->Bool {
        let validCoreStage = (receipt.successful && receipt.stage=="runningReadinessUnknown")
            || (Self.preDispatchFailureStages.contains(receipt.stage) && !receipt.successful)
        let validReplyCode = (receipt.successful && receipt.stage=="runningReadinessUnknown")
            ? (reply.code=="lifecycleCoreUnknown")
            : (reply.code != nil)
        guard let ownerEpoch,receipt.ownerEpoch==ownerEpoch,(receipt.sessionID==sessionID || (receipt.originalSessionID ?? receipt.sessionID)==sessionID),
              (receipt.originalOperationID ?? receipt.operationID)==header.applyOperationID,reply.id==header.applyOperationID,
              proof.preparationID==preparationID,proof.operationID==header.applyOperationID,proof.snapshotID==header.snapshotID,
              proof.count==header.count,proof.itemsSHA256==header.itemsSHA256,isEmpty(header),root==currentRoot,editorEpoch==currentEditorEpoch,
              proof.state=="failedBeforeDispatch",!reply.complete,reply.joined,validReplyCode,
              receipt.scriptResponsibilityRetained != true,proof.binding==nil,proof.restoredSources.isEmpty,proof.runIDs.isEmpty,
              reply.activeSources.isEmpty,reply.runIDs.isEmpty,reply.admittedRunID==nil,reply.receipt==nil,
              validCoreStage,receipt.snapshotID==header.snapshotID,
              receipt.manifestDigest==header.manifestDigest else{return false}
        return true
    }
}
