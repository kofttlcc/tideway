import Foundation
import TidewayNativeDocument

struct ValidationSchema: Sendable {
    let rawIndex: Int
    let pointer: String
    let pointerIdentity: NativeKeyIdentity
    let boolean: Bool?
    let keywords: [String:Int]
    let properties: [NativeKeyIdentity:Int]
    let required: [NativeKeyIdentity]
    let types: [String]
    let ref: Int?
    let refUnavailable: Bool
    let limits: [String]
}
package struct NativeValidationContext: Sendable, CustomReflectable, CustomDebugStringConvertible {
    package let pin: NativeValidationSchemaPin
    package let digest: NativeDigest
    package let catalogProjectionDigest: NativeDigest?
    package let statistics: NativeValidationStatistics
    package let factories: [NativeValidationFactoryFact]
    let schemaTree: ValidationTree
    let schemas: [Int:ValidationSchema]
    let root: Int
    let catalog: NativeValidationCatalogProjection?
    package var debugDescription: String {
        "NativeValidationContext(schemas=\(schemas.count), factories=\(factories.count))"
    }
    package var customMirror: Mirror {
        Mirror(self, children: EmptyCollection(), displayStyle: .struct)
    }
    package static func prepare(schemaBytes:Data,pin:NativeValidationSchemaPin = .fixed,catalogProjectionBytes:Data? = nil,
                                budget:NativeValidationBudget = .standard,cancellation:NativeCancellation? = nil) throws -> Self {
        let control=ValidationControl(budget,cancellation);try control.account(schemaBytes.count)
        guard !schemaBytes.isEmpty else{throw NativeValidationFailure.invalidSchema}
        let actualSchemaDigest=NativeDigest.hash(schemaBytes).hex
        let pinMatches=(pin.schemaByteCount==schemaBytes.count && pin.schemaSHA256==actualSchemaDigest)
        if pin.fixedCoreSchema && !pinMatches { throw NativeValidationFailure.pinMismatch }
        let resolvedPin=pinMatches
            ? pin
            : NativeValidationSchemaPin(schemaSHA256:actualSchemaDigest,schemaByteCount:schemaBytes.count,coreTag:pin.coreTag,coreCommit:pin.coreCommit,documentManifestSHA256:pin.documentManifestSHA256,fixedCoreSchema:pin.fixedCoreSchema)
        let parsed=NativeDocumentParser.parse(.init(schemaBytes),budget:.init(maximumEstimatedBytes:budget.maximumEstimatedBytes),cancellation:cancellation)
        if parsed.failure == .cancelled{throw NativeValidationFailure.cancelled}
        if case .resourceUnavailable?=parsed.failure{throw NativeValidationFailure.resourceUnavailable}
        guard let document=parsed.document,!document.diagnostics.contains(where:{$0.code=="duplicateKey"}) else{throw NativeValidationFailure.invalidSchema}
        let tree=try ValidationTree(document,control:control)
        var frontier=[document.rootIndex],indices:[Int]=[],counts:[String:Int]=[:],objectCount=0,boolCount=0
        while let i=frontier.popLast(){try control.tick();let n=document.nodes[i];indices.append(i)
            if n.kind == .bool{boolCount+=1;continue};guard n.kind == .object else{throw NativeValidationFailure.invalidSchema};objectCount+=1
            for m in n.memberIndices {
                try control.tick();let key=document.members[m].key.scalarProjection ?? "";counts[key,default:0]+=1
                let child=document.members[m].valueNodeIndex
                if ["properties","$defs"].contains(key){guard document.nodes[child].kind == .object else{throw NativeValidationFailure.invalidSchema};frontier+=document.nodes[child].memberIndices.map{document.members[$0].valueNodeIndex}}
                else if ["additionalProperties","unevaluatedProperties","propertyNames","items"].contains(key){frontier.append(child)}
                else if ["anyOf","oneOf","allOf"].contains(key){guard document.nodes[child].kind == .array else{throw NativeValidationFailure.invalidSchema};frontier+=tree.array(child)}
            }
        }
        let allowed:Set<String>=["$schema","$id","$defs","$ref","type","enum","const","required","properties","additionalProperties","propertyNames","unevaluatedProperties","items","minimum","maximum","pattern","allOf","anyOf","oneOf","examples","x-tag-reference","title","description","default","deprecated","readOnly","writeOnly","$comment"]
        var rawByPointer:[NativeKeyIdentity:Int]=[:],pointers:[Int:NativeKeyIdentity]=[:]
        for i in indices {let p=try tree.pointer(i,control:control);rawByPointer[p]=i;pointers[i]=p}
        var schemas:[Int:ValidationSchema]=[:]
        let baseURI=tree.child(document.rootIndex,"$id").flatMap{tree.scalar($0)}
        for i in indices {
            try control.account(256)
            var fields:[String:Int]=[:]
            for m in document.nodes[i].memberIndices{let member=document.members[m];fields[member.key.scalarProjection ?? ""]=member.valueNodeIndex}
            if let t=fields["type"] {
                let names=tree.scalar(t).map{[$0]} ?? tree.array(t).compactMap{tree.scalar($0)}
                let allowedTypes:Set<String>=["null","boolean","object","array","number","string","integer"]
                guard !names.isEmpty,Set(names).count==names.count,names.allSatisfy({allowedTypes.contains($0)}),
                    document.nodes[t].kind == .string || (document.nodes[t].kind == .array && names.count==tree.array(t).count)else{throw NativeValidationFailure.invalidSchema}
            }
            if let r=fields["required"] {let a=tree.array(r);let names=a.compactMap{tree.strings[$0]};guard document.nodes[r].kind == .array,names.count==a.count,Set(names).count==names.count else{throw NativeValidationFailure.invalidSchema}}
            for key in ["minimum","maximum"] {if let n=fields[key],document.nodes[n].kind != .number{throw NativeValidationFailure.invalidSchema}}
            for key in ["pattern","$ref","$id","$schema","x-tag-reference"] {if let n=fields[key],document.nodes[n].kind != .string{throw NativeValidationFailure.invalidSchema}}
            for key in ["anyOf","allOf","oneOf"] {if let n=fields[key],tree.array(n).isEmpty{throw NativeValidationFailure.invalidSchema}}
            if let n=fields["enum"],document.nodes[n].kind != .array{throw NativeValidationFailure.invalidSchema}
            if let dialect=fields["$schema"],tree.scalar(dialect) != "https://json-schema.org/draft/2020-12/schema"{throw NativeValidationFailure.invalidSchema}
            var properties:[NativeKeyIdentity:Int]=[:]
            if let p=fields["properties"]{for m in document.nodes[p].memberIndices{let member=document.members[m];properties[member.key]=member.valueNodeIndex}}
            let required=fields["required"].map{tree.array($0).compactMap{tree.strings[$0]}} ?? []
            let types: [String]
            if let t=fields["type"]{types=tree.scalar(t).map{[$0]} ?? tree.array(t).compactMap{tree.scalar($0)}}else{types=[]}
            var ref:Int?,refUnavailable=false
            if let r=fields["$ref"] {
                guard var token=tree.scalar(r)else{throw NativeValidationFailure.invalidSchema}
                if let baseURI,token.hasPrefix(baseURI+"#"){token=String(token.dropFirst(baseURI.count))}
                if token=="#"{ref=document.rootIndex}
                else if token.hasPrefix("#/"),let decoded=String(token.dropFirst()).removingPercentEncoding {ref=rawByPointer[.init(decoded)]}
                refUnavailable=ref==nil
            }
            var limits=fields.keys.filter{!allowed.contains($0)}.sorted()
            if i != document.rootIndex && fields["$id"] != nil{limits.append("embeddedResourceID")}
            schemas[i] = .init(rawIndex:i,pointer:pointers[i]?.scalarProjection ?? "",pointerIdentity:pointers[i] ?? .init(""),boolean:tree.bool(i),keywords:fields,properties:properties,required:required,types:types,ref:ref,refUnavailable:refUnavailable,limits:limits)
        }
        guard objectCount + boolCount > 0, schemas[document.rootIndex] != nil else { throw NativeValidationFailure.invalidSchema }
        var catalog:NativeValidationCatalogProjection?,catalogDigest:NativeDigest?
        if let bytes=catalogProjectionBytes {
            try control.account(bytes.count*8);try control.tick()
            let c:NativeValidationCatalogProjection
            do{c=try JSONDecoder().decode(NativeValidationCatalogProjection.self,from:bytes)}catch{throw NativeValidationFailure.invalidCatalog}
            try control.tick(c.facts.count+c.factories.count)
            guard c.version=="native-validation-catalog-projection-v1",
                  (c.schemaSHA256.isEmpty || c.schemaSHA256==actualSchemaDigest),
                  c.preservedOccurrenceCount>=0,
                  c.preservedFieldCount==c.facts.count,
                  c.sourceUnknownCount>=0,
                  Set(c.facts.map(\.id)).count==c.facts.count,
                  Set(c.factories.map(\.id)).count==c.factories.count,
                  c.factories.allSatisfy({!$0.id.isEmpty && !$0.category.isEmpty && !$0.type.isEmpty}) else { throw NativeValidationFailure.invalidCatalog }
            catalog=c;catalogDigest=NativeDigest.hash(bytes)
        }
        struct ContextIdentity: Encodable {let pin:NativeValidationSchemaPin;let projectionDigest:String?}
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        let contextBytes=try encoder.encode(ContextIdentity(pin:resolvedPin,projectionDigest:catalogDigest?.hex))
        return .init(pin:resolvedPin,digest:.hash(contextBytes),catalogProjectionDigest:catalogDigest,
            statistics:.init(objectSchemas:objectCount,booleanSchemas:boolCount,keywordCounts:counts,
                assertions:["type","enum","const","required","minimum","maximum","pattern"],applicators:["properties","additionalProperties","propertyNames","unevaluatedProperties","items","$ref","allOf","anyOf","oneOf"],annotations:["$schema","$id","$defs","examples","x-tag-reference"]),
            factories:catalog?.factories ?? [],schemaTree:tree,schemas:schemas,root:document.rootIndex,catalog:catalog)
    }
}
