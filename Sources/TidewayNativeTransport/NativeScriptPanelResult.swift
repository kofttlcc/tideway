import Foundation
import TidewayCore
import TidewayNativeDocument

// Package-private result projection; the original worker result remains in the
// existing values store, including malformed/unknown fields and original text.
package struct NativeScriptPanelResult:Sendable {
    package let text:PanelCache.Content
    package let presentation:NativeScriptPanelPresentation
    package static func decode(_ bytes:Data,name:String)throws->Self {
        guard bytes.count<=65536,let object=try JSONSerialization.jsonObject(with:bytes) as? [String:Any],
              Set(object.keys).isSubset(of:["title","content","style","icon","icon-color"]),
              let title=object["title"] as? String,let content=object["content"] as? String,
              title.utf8.count<=256,content.utf8.count<=8192 else{
            throw NativeRuntimeFailure("panelResultRejected","Panel 結果須提供範圍內的 title/content 文字；原結果保留")
        }
        func optional(_ key:String)throws->String? {
            guard let value=object[key] else{return nil}
            guard let value=value as? String else{throw NativeRuntimeFailure("panelResultRejected","Panel \(key) 須為文字；原結果保留")}
            return value
        }
        let presentation=NativeScriptPanelPresentation(name:name,title:title,content:content,
            style:try optional("style"),icon:try optional("icon"),iconColor:try optional("icon-color"))
        do{try presentation.verify()}catch{throw NativeRuntimeFailure("panelResultRejected","Panel style/icon/icon-color 無效；只接受四種 style 及六位 RGB HEX，原結果保留")}
        return .init(text:.init(title:title,content:content),presentation:presentation)
    }
}

// The driver is the sole reader/writer. complete() publishes the original cache
// checkpoint and this full projection synchronously, before any actor suspension.
// No second durable file, scheduler, executor or observer is introduced.
package struct NativeScriptPanelProjection:Sendable {
    package struct Success:Sendable {
        package let run:NativeAutomationRunSpec
        package let checkpointSequence:UInt64
        package let text:PanelCache.Content
        package let presentation:NativeScriptPanelPresentation
        package let updatedAt:Date
    }
    package private(set) var lastSuccess:[UUID:Success]=[:]
    package init(){}
    package mutating func complete(_ run:NativeAutomationRunSpec,receipt:NativeScriptPhysicalCompletion,
                                  coordinator:NativeAutomationCoordinator,at clock:NativeAutomationClock)->NativeAutomationBatch? {
        let result=receipt.panelResult
        let valid=result.map{$0.text==receipt.panel && $0.presentation.title==$0.text.title && $0.presentation.content==$0.text.content && (try? $0.presentation.verify()) != nil} ?? (receipt.panel==nil)
        let outcome:NativeAutomationOutcome=receipt.outcome == .completed && !valid ? .failed:receipt.outcome
        guard let completion=NativeAutomationAdapters.completion(identity:receipt.identity,expected:run,outcome:outcome,panel:valid ? receipt.panel:nil) else{return nil}
        let batch=coordinator.complete(completion,at:clock),status=coordinator.status()
        let panel=coordinator.panelStatus(scriptID:run.scriptID,at:clock.wallTime),date=clock.wallTime
        guard valid,let result,batch.checkpointWritten,!batch.blocked,
              result.text==receipt.panel,
              status.active.contains(run),status.activePhases[run.runID] == .awaitingJoin,
              status.outcomes[run.runID] == .completed,
              panel.freshness == .fresh || panel.freshness == .expired,
              panel.updatedAt==date,panel.lastSuccess==result.text else{return batch}
        lastSuccess[run.scriptID] = .init(run:run,checkpointSequence:batch.checkpointSequence,text:result.text,presentation:result.presentation,updatedAt:date)
        return batch
    }
    package func receipt(scriptID:UUID,panel:NativeAutomationPanelStatus,persistence:NativeAutomationStoreState)->NativeScriptPanelReceipt {
        if let success=lastSuccess[scriptID] {
            let matched=panel.lastSuccess==success.text && panel.updatedAt==success.updatedAt
            let freshness:NativeScriptPanelFreshness=matched && persistence == .ready ? NativeScriptPanelFreshness(rawValue:panel.freshness.rawValue) ?? .unknown:.unknown
            return .init(scriptID:scriptID,title:success.text.title,content:success.text.content,updatedAt:success.updatedAt,
                         expiresAt:matched ? panel.expiresAt:nil,freshness:freshness,
                         style:success.presentation.style,icon:success.presentation.icon,iconColor:success.presentation.iconColor)
        }
        // Reopened durable text has no exact original run/appearance projection.
        // Invalidate the whole success at this owner boundary: text, timestamps,
        // style and icon fields all stay nil until one exact new success commits.
        // The original durable checkpoint is retained, never rewritten or joined
        // to a separately persisted appearance file.
        let freshness:NativeScriptPanelFreshness=panel.lastSuccess != nil || persistence != .ready ? .unknown:NativeScriptPanelFreshness(rawValue:panel.freshness.rawValue) ?? .unknown
        return .init(scriptID:scriptID,title:nil,content:nil,updatedAt:nil,expiresAt:nil,freshness:freshness)
    }
    package func needsMenuRefresh(scriptID:UUID,panel:NativeAutomationPanelStatus,version:NativeAutomationVersion?)->Bool {
        guard panel.lastSuccess != nil else{return false} // The original never-successful cache is already due.
        guard let success=lastSuccess[scriptID] else{return true}
        return success.run.version != version || panel.lastSuccess != success.text || panel.updatedAt != success.updatedAt
    }
    package mutating func retire(){lastSuccess.removeAll()}
}
