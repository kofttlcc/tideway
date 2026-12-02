import Foundation
import TidewayNativeDocument
import TidewayNativeTransport

struct NativeDataCandidateTarget:Equatable {
    let descriptorID:UUID
    let revision:NativeRevisionToken
    let metadataDigest:String
    @MainActor static func current(_ workspace:NativeAppWorkspace) throws ->Self {
        guard let descriptor=workspace.activeDocument,let snapshot=workspace.editor.snapshot,let metadata=workspace.editor.metadata else{throw NativeProductFailure.message("候選缺少目前文件身分。")}
        return .init(descriptorID:descriptor.id,revision:snapshot.revision,metadataDigest:NativeWire.digest(try NativeWire.canonical(metadata)))
    }
}
struct NativeDataCandidate {
    let id=UUID()
    let target:NativeDataCandidateTarget
    let jobID:UUID
    let invocationDigest:String
    let bytes:Data
    let sources:[NativeProductSourceInput]
    let transformation:NativeProductTransformation
    let workDirectory:URL
}
enum NativeDataCandidateReview {
    // This only compares parser spans for display. The fixed core owns merging.
    static func structuralDiff(sources:[NativeProductSourceInput],result:Data)->String {
        func leaves(_ bytes:Data)->[String:String] {
            guard let doc=NativeDocumentParser.parse(.init(bytes)).document else{return [:]}
            var values:[String:String]=[:]
            func visit(_ index:Int,_ path:String) {
                let node=doc.nodes[index]
                if node.kind == .object{for id in node.memberIndices{let member=doc.members[id];if let key=member.key.scalarProjection{visit(member.valueNodeIndex,path+"/"+key.replacingOccurrences(of:"~",with:"~0").replacingOccurrences(of:"/",with:"~1"))}}}
                else if node.kind == .array{for (offset,child) in node.childIndices.enumerated(){visit(child,path+"/"+String(offset))}}
                else if let raw=try? doc.source.data(in:node.span){values[path]=NativeWire.digest(raw)}
            }
            visit(doc.rootIndex,"");return values
        }
        let after=leaves(result);var lines=["原始來源 → 合併結果的結構差異（不顯示值）；原件 bytes 另外保存。"]
        for (order,source) in sources.enumerated() {
            let before=leaves(source.bytes),paths=Set(before.keys).union(after.keys).sorted().filter{before[$0] != after[$0]}
            lines.append("來源 \(order+1)：\(source.bytes.count) bytes → \(result.count) bytes，\(paths.count) 個變動位置")
            lines+=paths.prefix(80).map{path in (before[path]==nil ? "+ ":after[path]==nil ? "− ":"~ ")+path}
            if paths.count>80{lines.append("預覽列出前 80 個位置；完整結果可在核心工具核對。")}
        }
        return lines.joined(separator:"\n")
    }
}
