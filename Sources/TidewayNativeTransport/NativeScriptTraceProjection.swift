import Foundation
import TidewayCore

extension NativeAutomationTraceBinding {
    package init(_ value:NativeScriptBinding) {
        let r=value.api.revision
        self.init(snapshotID:value.api.snapshotID,workerID:value.api.workerID,documentID:r.documentID,savedRevision:r.savedRevision,draftGeneration:r.draftGeneration,identityGeneration:r.identityGeneration,sourceDigest:r.sourceDigest,sidecarDigest:r.sidecarDigest,assetBaseDigest:r.assetBaseDigest,coreInputSHA256:value.api.sourceDigest,manifestDigest:value.manifestDigest)
    }
}
extension NativeAutomationTraceScript {
    package static func request(_ request: NativeScriptRequest, session: UUID?, state: NativeAutomationTraceScriptState) -> Self {
        let definition=request.definition
        return .init(command:NativeAutomationTraceCommand(rawValue:request.command) ?? .unknown,state:state,
            requestID:request.id,requestSessionID:session,runID:request.runID,sourceID:definition?.sourceID ?? request.sourceID,
            versionID:definition?.versionID,sourceSHA256:NativeAutomationTraceCodec.validDigest(definition?.rawSHA256),
            definitionSHA256:NativeAutomationTraceCodec.validDigest(definition?.definitionDigest),
            dependencySHA256:NativeAutomationTraceCodec.validDigest(definition?.dependencyDigest),binding:request.binding.map(NativeAutomationTraceBinding.init),
            mock:request.mock || request.command=="syntax",trigger:.unknown,automationRun:nil,
            originalReceiptSHA256:nil,startedMilliseconds:nil,finishedMilliseconds:nil,worker:nil,
            workerTermination:nil,callbackCompletion:nil,hostHTTPJoined:nil,controlsJoined:nil,childReaped:nil,externalOutcome:.unknown)
    }
    package static func receipt(_ value: NativeScriptRunReceipt) throws -> Self {
        if let execution=value.execution {
            guard execution.identity.runID==value.id,execution.identity.scriptHash==value.definition.rawSHA256,
                  execution.identity.revision==(value.binding?.api.revision.savedRevision ?? 0),
                  value.workerOwnership.map({$0.run==execution.identity}) ?? true else {
                throw TidewayError.invalid("script receipt full identity")
            }
        }
        if let run=value.automationRun {
            guard run.runID==value.id,run.scriptID==value.definition.sourceID,run.version.versionID==value.definition.versionID,
                  run.version.scriptSHA256==value.definition.rawSHA256,run.profileID==value.binding?.api.revision.documentID,
                  run.configurationRevision==value.binding?.api.revision.savedRevision,
                  value.execution.map({$0.identity==run.scriptHostIdentity}) ?? true else {
                throw TidewayError.invalid("script automation receipt full identity")
            }
        }
        return .init(command:.receipt,state:.init(value.status),requestID:nil,requestSessionID:nil,runID:value.id,
            sourceID:value.definition.sourceID,versionID:value.definition.versionID,
            sourceSHA256:NativeAutomationTraceCodec.validDigest(value.definition.rawSHA256),
            definitionSHA256:NativeAutomationTraceCodec.validDigest(value.definition.definitionDigest),
            dependencySHA256:NativeAutomationTraceCodec.validDigest(value.definition.dependencyDigest),binding:value.binding.map(NativeAutomationTraceBinding.init),mock:value.mock,
            trigger:.init(value.trigger),automationRun:value.automationRun,originalReceiptSHA256:NativeWire.digest(try NativeWire.canonical(value)),
            startedMilliseconds:try NativeAutomationTraceCodec.milliseconds(value.startedAt),
            finishedMilliseconds:try value.finishedAt.map{try NativeAutomationTraceCodec.milliseconds($0)},
            worker:value.workerOwnership.map(NativeAutomationTraceWorker.init),workerTermination:value.workerTermination,
            callbackCompletion:value.callbackCompletion,hostHTTPJoined:value.hostHTTPJoined,controlsJoined:value.controlsJoined,
            childReaped:value.execution?.childReaped,externalOutcome:NativeAutomationTraceExternalOutcome(rawValue:value.execution?.externalOutcome ?? "unknown") ?? .unknown)
    }
}
