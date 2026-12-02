import Foundation
import TidewayNativeDocument

package enum NativeValidation {
    package static let version="native-validation-v1-sb1.14.2-draft2020-12"
    /// Pure evaluation. Context contains only caller-provided immutable schema/catalog data.
    /// Always returns a report for the exact revision; never saves, checks a core or resolves resources.
    package static func evaluate(_ snapshot:NativeDocumentSnapshot,context:NativeValidationContext,
                                 policy:NativeValidationPolicy = .init(),budget:NativeValidationBudget = .standard,
                                 cancellation:NativeCancellation? = nil) async -> NativeValidationReport {
        let control=ValidationControl(budget,cancellation)
        var diagnostics:[NativeValidationDiagnostic]=[],branches:[NativeValidationBranchResult]=[],pairs=0
        var state:NativeValidationState = .indeterminate
        do {
            try control.tick()
            guard let document=snapshot.document else {
                return terminal(snapshot,context:context,policy:policy,state:.syntaxUnavailable,code:"document.syntaxUnavailable",kind:.documentAmbiguity,control:control)
            }
            guard document.source.digest==snapshot.source.digest,snapshot.revision.draftSourceDigest==snapshot.source.digest else {
                return terminal(snapshot,context:context,policy:policy,state:.indeterminate,code:"document.snapshotMismatch",kind:.documentAmbiguity,control:control)
            }
            let tree=try ValidationTree(document,control:control),builder=ValidationDiagnostics(snapshot,tree:tree,control:control)
            var ambiguity=false
            for (i,n)in document.nodes.enumerated() where n.kind == .object {
                try control.tick()
                for members in tree.fields[i]?.values ?? Dictionary<NativeKeyIdentity,[Int]>().values where members.count>1 {
                    ambiguity=true
                    for m in members {try builder.add(code:"document.duplicateKey",kind:.documentAmbiguity,severity:.warning,slot:.init(m,memberKey:true))}
                }
            }
            let values=ValidationValues(instance:tree,schema:context.schemaTree,control:control)
            let evaluator=ValidationEvaluator(context:context,values:values,control:control)
            let root=try evaluator.evaluate();pairs=evaluator.records.count
            var frontier=[root],seen:Set<Int>=[]
            while let id=frontier.popLast(){try control.tick();if !seen.insert(id).inserted{continue};let r=evaluator.records[id]
                for issue in r.issues {
                    try builder.add(code:issue.code,kind:issue.kind,severity:issue.kind == .schema ? .error:.warning,slot:r.slot,schema:context.schemas[r.schema]?.pointer,schemaIdentity:context.schemas[r.schema]?.pointerIdentity,missing:issue.missing,
                        evidence:[.init(source:context.pin.fixedCoreSchema ? "sing-box fixed schema":"caller schema",pointerOrLines:context.schemas[r.schema]?.pointer ?? "",commit:context.pin.fixedCoreSchema ? context.pin.coreCommit:nil)],branches:r.children)
                }
                // Combinator failures are one visible diagnostic with all branch results available.
                // Avoid listing every unrelated factory's required fields at the top level.
                if r.issues.contains(where:{$0.code.hasPrefix("schema.anyOf") || $0.code.hasPrefix("schema.oneOf") || $0.code.hasPrefix("validator.anyOf") || $0.code.hasPrefix("validator.oneOf")}){continue}
                frontier+=r.children.filter{evaluator.records[$0].truth != .yes}
            }
            for (id,r)in evaluator.records.enumerated(){try control.account(MemoryLayout<NativeValidationBranchResult>.stride+r.children.count*8+r.issues.count*32)
                let pointer=try builder.pointer(values.node(r.slot))
                guard let schema=context.schemas[r.schema]else{throw NativeValidationFailure.invalidSchema}
                let i=values.node(r.slot),node=document.nodes[i]
                let span=r.slot.memberKey ? document.tokens[document.members[r.slot.index].keyTokenIndex].span:node.span
                branches.append(.init(id:id,schemaPointer:schema.pointerIdentity.scalarProjection,schemaPointerIdentity:schema.pointerIdentity,
                    schemaSpan:context.schemaTree.document.nodes[r.schema].span,schemaNodeIndex:r.schema,
                    instancePointer:pointer.scalarProjection,instancePointerIdentity:pointer,span:span,entryOrElementID:node.id,
                    occurrence:tree.occurrences[i],locationKind:r.slot.memberKey ? .memberKey:.value,
                    outcome:r.truth == .yes ? .conforms:(r.truth == .no ? .doesNotConform:.indeterminate),codes:r.issues.map(\.code),childIDs:r.children))
            }
            try ValidationSemantics(context:context,values:values,diagnostics:builder,control:control,policy:policy).evaluate(evaluator.records[root].uses)
            if policy.includeRuntimeReminder {try builder.add(code:"runtime.unverified",kind:.runtimeUnknown,severity:.information,slot:.init(document.rootIndex))}
            if context.pin.fixedCoreSchema && policy.availableBuildTags==nil {try builder.add(code:"build.unverified",kind:.buildUnverified,severity:.information,slot:.init(document.rootIndex))}
            if context.pin.fixedCoreSchema && policy.implementedAppIDs==nil {try builder.add(code:"app.unimplemented",kind:.appUnimplemented,severity:.information,slot:.init(document.rootIndex))}
            state=ambiguity ? .indeterminate:(evaluator.records[root].truth == .yes ? .conforms:(evaluator.records[root].truth == .no ? .doesNotConform:.indeterminate))
            diagnostics=builder.rows
            try control.tick()
        }catch NativeValidationFailure.cancelled {
            return terminal(snapshot,context:context,policy:policy,state:.cancelled,code:"validator.cancelled",kind:.cancelled,control:control)
        }catch NativeValidationFailure.resourceUnavailable {
            return terminal(snapshot,context:context,policy:policy,state:.resourceUnavailable,code:"validator.resourceUnavailable",kind:.resourceUnavailable,control:control)
        }catch NativeDocumentFailure.resourceUnavailable {
            return terminal(snapshot,context:context,policy:policy,state:.resourceUnavailable,code:"validator.resourceUnavailable",kind:.resourceUnavailable,control:control)
        }catch NativeDocumentFailure.cancelled {
            return terminal(snapshot,context:context,policy:policy,state:.cancelled,code:"validator.cancelled",kind:.cancelled,control:control)
        }catch {
            return terminal(snapshot,context:context,policy:policy,state:.indeterminate,code:"validator.unavailable",kind:.validatorLimitation,control:control)
        }
        return .init(version:version,revision:snapshot.revision,sourceDigest:snapshot.source.digest,schemaPin:context.pin,contextDigest:context.digest,policyDigest:policy.digest,catalogProjectionDigest:context.catalogProjectionDigest,
            state:state,diagnostics:diagnostics,branchResults:branches,evaluatedSchemaInstancePairs:pairs,observedWork:control.work,estimatedBytes:control.bytes)
    }
    static func terminal(_ snapshot:NativeDocumentSnapshot,context:NativeValidationContext,policy:NativeValidationPolicy,state:NativeValidationState,code:String,kind:NativeValidationEvidenceKind,control:ValidationControl)->NativeValidationReport{
        let span=try! NativeByteSpan(0,snapshot.source.count)
        let d=NativeValidationDiagnostic(code:code,severity:.warning,evidenceKind:kind,message:ValidationDiagnostics.message(code),instancePointer:"",instancePointerIdentity:.init(""),instancePointerRepresentable:true,occurrence:0,reference:nil,span:span,schemaPointer:nil,schemaPointerIdentity:nil,missingProperty:nil,evidence:[],branchResultIDs:[])
        return .init(version:version,revision:snapshot.revision,sourceDigest:snapshot.source.digest,schemaPin:context.pin,contextDigest:context.digest,policyDigest:policy.digest,catalogProjectionDigest:context.catalogProjectionDigest,state:state,diagnostics:[d],branchResults:[],evaluatedSchemaInstancePairs:0,observedWork:control.work,estimatedBytes:control.bytes)
    }
}
