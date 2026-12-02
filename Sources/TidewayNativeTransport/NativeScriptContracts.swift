import Foundation
import TidewayCore
import TidewayNativeDocument

package struct NativeScriptBinding:Codable,Equatable,Sendable {
    package let api:NativeAPIBinding,manifestDigest:String
    package init(api:NativeAPIBinding,manifestDigest:String){self.api=api;self.manifestDigest=manifestDigest}
    package init(snapshotID:UUID,workerID:UUID,revision:NativeRuntimeRevision,sourceDigest:String,manifestDigest:String){
        api=NativeAPIBinding(snapshotID:snapshotID,workerID:workerID,revision:revision,sourceDigest:sourceDigest);self.manifestDigest=manifestDigest
    }
}
package struct NativeScriptDefinition:Codable,Equatable,Sendable {
    package let sourceID:UUID,versionID:UUID,name:String,namespace:String
    package let rawSHA256:String,rawByteCount:Int,definitionDigest:String,dependencyDigest:String
    package let options:NativeScriptOptions
    package init(record:NativeScriptRecord,version:NativeScriptVersion)throws {
        sourceID=record.id;versionID=version.id;name=record.name;namespace=record.namespace
        rawSHA256=version.source.digest;rawByteCount=version.source.byteCount;definitionDigest=try version.definitionDigest;dependencyDigest=version.dependencyDigest;options=version.options
    }
}
package struct NativeExternalOperationSummary:Codable,Sendable,Equatable {
    package let id:UUID,requestDigest:String,state:String,recordedAt:Date,scriptHash:String
    package init(id:UUID,requestDigest:String,state:String,recordedAt:Date,scriptHash:String) {
        self.id=id;self.requestDigest=requestDigest;self.state=state;self.recordedAt=recordedAt;self.scriptHash=scriptHash
    }
}
package struct NativeScriptRequest:Codable,Sendable {
    package var command:String,id=UUID(),runID:UUID?,sourceID:UUID?,offset:Int?,data:Data?
    package var root:NativeDirectoryPin?,definition:NativeScriptDefinition?,binding:NativeScriptBinding?
    package var mock=false,input:Data?,event:String?,networkEpoch:UInt64=0
    package var panelOpen:Bool?
    package var traceAfterSequence:UInt64?,traceThroughSequence:UInt64?,traceSHA256:String?,traceOffset:Int?
    package var digest:String?=nil
    package init(_ command:String){self.command=command}
}
package struct NativeScriptRunReceipt:Codable,Sendable {
    package let id:UUID,definition:NativeScriptDefinition,binding:NativeScriptBinding?
    package let mock:Bool,trigger:String,globalsSHA256:String,executionSHA256:String,executionByteCount:Int
    package var status:String,execution:ScriptExecution?,hostHTTPJoined=false,controlsJoined=false
    package var automationRun:NativeAutomationRunSpec?,workerTermination:TriState?,callbackCompletion:TriState?,didNotLaunch:Bool?
    package var workerOwnership:NativeScriptWorkerOwnership?
    package var startedAt=Date(),finishedAt:Date?,resultBytes:Int=0,resultSHA256:String?,logBytes:Int=0,logSHA256:String?
}
package struct NativeScriptReply:Codable,Sendable {
    package var id:UUID,code:String?,message:String?,nextOffset:Int?,data:Data?,complete=false
    package var receipt:NativeScriptRunReceipt?,activeSources:[UUID]=[],runIDs:[UUID]=[],joined=false
    package var admittedRunID:UUID?,automation:NativeScriptAutomationReceipt?,panels:[NativeScriptPanelReceipt]=[]
    package var tracePage:NativeAutomationTracePage?,traceFailureKind:NativeLogbookIssueKind?,traceSourceSessionID:UUID?
    package var externalOperations:[NativeExternalOperationSummary]?=nil
    package init(id:UUID){self.id=id}
}
