import Foundation
import TidewayNativeDocument
import TidewayNativeTransport
import TidewayNativeUI

struct NativeModuleStaticPanelConfiguration:Equatable,Sendable {
    let id:UUID,moduleID:UUID,versionID:UUID
    let dependencyDigest:String
    let presentation:NativeScriptPanelPresentation
    static func configurations(_ state:NativeModuleState,reports:[UUID:NativeModuleAnalysis])throws->[Self] {
        struct Dependency:Encodable {
            let moduleID:UUID,versionID:UUID,groupID:UUID,source:NativeModuleSourceRef
            let parameters:[String:String],presentation:NativeScriptPanelPresentation
            let compositionBasis:String?
        }
        var values:[Self]=[]
        for module in state.modules where module.enabled {
            guard let version=module.current,let report=reports[module.id],report.canEnable else{throw NativeUIFailure.stale}
            guard report.sourceDigest==version.source.digest,report.argumentBasis==module.parameters else{throw NativeUIFailure.stale}
            if report.staticPanels.isEmpty{continue}
            guard module.nativeDifferencesAccepted else{throw NativeUIFailure.stale}
            for panel in report.staticPanels {
                guard !report.excludedLines.contains(panel.line) else{throw NativeUIFailure.stale}
                try panel.presentation.verify()
                let dependency=NativeWire.digest(try NativeWire.canonical(Dependency(moduleID:module.id,versionID:version.id,groupID:version.groupID,
                    source:version.source,parameters:module.parameters,presentation:panel.presentation,compositionBasis:state.compositionBasis)))
                values.append(.init(id:NativeModuleIdentity.uuid("native-module-static-panel:"+module.id.uuidString+":"+panel.presentation.name),
                                    moduleID:module.id,versionID:version.id,dependencyDigest:dependency,presentation:panel.presentation))
            }
        }
        guard Set(values.map(\.id)).count==values.count else{throw NativeUIFailure.stale};return values
    }
}

struct NativeModuleStaticPanelScope:Equatable {
    let epoch:UInt64,identity:String,root:URL,documentID:UUID?
    let editor:ObjectIdentifier
    func verify(_ current:Self)throws {guard self==current else{throw NativeUIFailure.stale}}
}
