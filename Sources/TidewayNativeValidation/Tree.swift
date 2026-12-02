import Foundation
import TidewayNativeDocument

struct ValidationTree: Sendable {
    let document: NativeParsedDocument
    let strings: [Int:NativeKeyIdentity]
    let fields: [Int:[NativeKeyIdentity:[Int]]]
    let depths: [Int]
    let occurrences: [Int]
    init(_ document: NativeParsedDocument, control: ValidationControl) throws {
        self.document=document
        try control.account(document.source.count)
        var strings:[Int:NativeKeyIdentity]=[:],fields:[Int:[NativeKeyIdentity:[Int]]]=[:]
        var depths=[Int](repeating:0,count:document.nodes.count),occ=[Int](repeating:0,count:document.nodes.count)
        try control.account(document.nodes.count*96+document.members.count*64)
        for (i,n) in document.nodes.enumerated() {
            try control.tick()
            if let p=n.parentIndex { depths[i]=depths[p]+1 }
            if n.kind == .object {
                var map:[NativeKeyIdentity:[Int]]=[:]
                for m in n.memberIndices { try control.tick();let member=document.members[m];occ[member.valueNodeIndex]=map[member.key]?.count ?? 0;map[member.key,default:[]].append(m) }
                fields[i]=map
            }
            if n.kind == .array {for (j,c)in n.childIndices.enumerated(){try control.tick();occ[c]=j}}
            if n.kind == .string {strings[i]=try ValidationStringIdentity.decode(document.source,span:n.span,control:control)}
        }
        self.strings=strings;self.fields=fields;self.depths=depths;self.occurrences=occ
    }
    func child(_ i: Int,_ key: String) -> Int? { child(i,NativeKeyIdentity(key)) }
    func child(_ i: Int,_ key: NativeKeyIdentity) -> Int? {
        guard let a=fields[i]?[key],a.count==1 else{return nil};return document.members[a[0]].valueNodeIndex
    }
    func raw(_ i: Int) throws -> Data {try document.source.data(in:document.nodes[i].span)}
    func scalar(_ i: Int) -> String? { strings[i]?.scalarProjection }
    func bool(_ i: Int) -> Bool? { let n=document.nodes[i];guard n.kind == .bool else{return nil};return document.tokens[n.tokenIndex].kind == .trueLiteral }
    func array(_ i: Int) -> [Int] { document.nodes[i].kind == .array ? document.nodes[i].childIndices : [] }
    func pointer(_ i: Int,control: ValidationControl) throws -> NativeKeyIdentity {
        var segments:[[UInt32]]=[];var current=i
        while let parent=document.nodes[current].parentIndex {
            try control.tick()
            if let m=document.nodes[current].memberIndex { segments.append(document.members[m].key.codePoints) }
            else { segments.append(Array(String(occurrences[current]).unicodeScalars.map(\.value))) }
            current=parent
        }
        var out:[UInt32]=[]
        for segment in segments.reversed() {
            try control.account(segment.count*8+4);out.append(47)
            for p in segment { try control.tick();if p==126 {out+=[126,48]}else if p==47{out+=[126,49]}else{out.append(p)} }
        }
        return .init(codePoints:out)
    }
}
func escapedSchemaKey(_ key: NativeKeyIdentity) -> String {
    (key.scalarProjection ?? "").replacingOccurrences(of:"~",with:"~0").replacingOccurrences(of:"/",with:"~1")
}

enum ValidationPathEdge: Sendable {case objectMember,arrayElement}
struct ValidationPathStep: Sendable {let key:NativeKeyIdentity;let edge:ValidationPathEdge}
extension ValidationTree {
    func trail(_ index:Int,control:ValidationControl)throws->[ValidationPathStep]{
        var steps:[ValidationPathStep]=[],i=index
        while let parent=document.nodes[i].parentIndex{
            try control.account(32)
            if let m=document.nodes[i].memberIndex{steps.append(.init(key:document.members[m].key,edge:.objectMember))}
            else{steps.append(.init(key:.init(String(occurrences[i])),edge:.arrayElement))}
            i=parent
        };return steps.reversed()
    }
}
