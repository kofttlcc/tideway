import Foundation

package struct NativeNodeReference: Sendable, Hashable {
    package let documentID: UUID
    package let sourceGeneration: UInt64
    package let sourceDigest: NativeDigest
    package let entryOrElementID: UInt64
    package let ancestorEntryIDs: [UInt64]
    package let occurrenceAtGeneration: Int
    package let expectedValueDigest: NativeDigest
}

package enum NativePointerResolution: Sendable {
    case unique(NativeNodeReference)
    case ambiguousMembers([NativeNodeReference])
    case missing
    case invalid(NativeDocumentFailure)
}

package enum NativeValueProjection: Sendable {
    case object([NativeMemberProjection])
    case array([NativeNodeReference])
    case string(NativeStringProjection)
    case number(ExactJSONNumber)
    case bool(Bool)
    case null
    package var kind: NativeValueKind {
        switch self {
        case .object: .object
        case .array: .array
        case .string: .string
        case .number: .number
        case .bool: .bool
        case .null: .null
        }
    }
}
package struct NativeMemberProjection: Sendable {
    package let key: NativeKeyIdentity
    package let keyTokenSpan: NativeByteSpan
    package let value: NativeNodeReference
}

package struct NativeOccurrenceStep: Sendable {
    package let key: NativeKeyIdentity
    package let occurrence: Int
    package init(key: NativeKeyIdentity, occurrence: Int) { self.key = key; self.occurrence = occurrence }
}

extension NativeParsedDocument {
    package func reference(at index: Int, documentID: UUID, generation: UInt64) throws -> NativeNodeReference {
        guard nodes.indices.contains(index) else { throw NativeDocumentFailure.staleNode }
        let node = nodes[index]
        var ancestors: [UInt64] = []
        var parent = node.parentIndex
        while let p = parent {
            if nodes[p].parentIndex != nil { ancestors.append(nodes[p].id) }
            parent = nodes[p].parentIndex
        }
        ancestors.reverse()
        var occurrence = 0
        if let parentIndex = node.parentIndex {
            if let memberIndex = node.memberIndex {
                let key = members[memberIndex].key
                for m in nodes[parentIndex].memberIndices {
                    if m == memberIndex { break }
                    if members[m].key == key { occurrence += 1 }
                }
            } else { occurrence = nodes[parentIndex].childIndices.firstIndex(of: index) ?? 0 }
        }
        return .init(documentID: documentID, sourceGeneration: generation, sourceDigest: source.digest,
            entryOrElementID: node.id, ancestorEntryIDs: ancestors, occurrenceAtGeneration: occurrence,
            expectedValueDigest: try source.digest(in: node.span))
    }
    func checkedIndex(_ ref: NativeNodeReference, documentID: UUID, generation: UInt64) throws -> Int {
        guard ref.documentID == documentID, ref.sourceGeneration == generation, ref.sourceDigest == source.digest,
              let index = nodeIndexByID[ref.entryOrElementID] else { throw NativeDocumentFailure.staleNode }
        let fresh = try reference(at: index, documentID: documentID, generation: generation)
        guard fresh == ref else { throw NativeDocumentFailure.staleNode }
        return index
    }
    package func resolve(_ pointer: String, documentID: UUID, generation: UInt64) -> NativePointerResolution {
        do {
            let segments = try Self.pointerSegments(pointer)
            var index = rootIndex
            for segment in segments {
                let node = nodes[index]
                if node.kind == .object {
                    let matches = node.memberIndices.filter { members[$0].key == segment }
                    if matches.count > 1 {
                        return .ambiguousMembers(try matches.map {
                            try reference(at: members[$0].valueNodeIndex, documentID: documentID, generation: generation)
                        })
                    }
                    guard let member = matches.first else { return .missing }
                    index = members[member].valueNodeIndex
                } else if node.kind == .array {
                    let arrayIndex = try Self.arrayIndex(segment)
                    guard arrayIndex < node.childIndices.count else { return .missing }
                    index = node.childIndices[arrayIndex]
                } else { return .missing }
            }
            return .unique(try reference(at: index, documentID: documentID, generation: generation))
        } catch let failure as NativeDocumentFailure { return .invalid(failure) }
        catch { return .invalid(.invalidPointer) }
    }
    package func resolveOccurrences(
        _ trail: [NativeOccurrenceStep], documentID: UUID, generation: UInt64
    ) throws -> NativeNodeReference {
        var index = rootIndex
        for step in trail {
            guard step.occurrence >= 0, nodes[index].kind == .object else { throw NativeDocumentFailure.wrongKind }
            let matches = nodes[index].memberIndices.filter { members[$0].key == step.key }
            guard step.occurrence < matches.count else { throw NativeDocumentFailure.missing }
            index = members[matches[step.occurrence]].valueNodeIndex
        }
        return try reference(at: index, documentID: documentID, generation: generation)
    }
    package func value(
        _ ref: NativeNodeReference, documentID: UUID, generation: UInt64,
        budget: NativeResourceBudget = .init()
    ) throws -> NativeValueProjection {
        let index = try checkedIndex(ref, documentID: documentID, generation: generation)
        let node = nodes[index]
        switch node.kind {
        case .object:
            return .object(try node.memberIndices.map { m in
                .init(key: members[m].key, keyTokenSpan: tokens[members[m].keyTokenIndex].span,
                    value: try reference(at: members[m].valueNodeIndex, documentID: documentID, generation: generation))
            })
        case .array:
            return .array(try node.childIndices.map { try reference(at: $0, documentID: documentID, generation: generation) })
        case .string:
            let key = try decodedString(at: node.tokenIndex, budget: budget)
            return .string(.init(rawToken: try source.data(in: node.span), scalarValue: key.scalarProjection,
                codePoints: key.codePoints))
        case .number:
            let raw = try source.data(in: node.span)
            return .number(.init(validated: String(decoding: raw, as: UTF8.self)))
        case .bool: return .bool(tokens[node.tokenIndex].kind == .trueLiteral)
        case .null: return .null
        }
    }
    static func pointerSegments(_ pointer: String) throws -> [NativeKeyIdentity] {
        let points = pointer.unicodeScalars.map(\.value)
        if points.isEmpty { return [] }
        guard points.first == 47 else { throw NativeDocumentFailure.invalidPointer }
        var segments: [NativeKeyIdentity] = []
        var current: [UInt32] = []
        var i = 1
        while i < points.count {
            if points[i] == 47 { segments.append(.init(codePoints: current)); current = []; i += 1 }
            else if points[i] == 126 {
                guard i + 1 < points.count else { throw NativeDocumentFailure.invalidPointer }
                switch points[i + 1] {
                case 48: current.append(126)
                case 49: current.append(47)
                default: throw NativeDocumentFailure.invalidPointer
                }
                i += 2
            } else { current.append(points[i]); i += 1 }
        }
        segments.append(.init(codePoints: current))
        return segments
    }
    static func arrayIndex(_ key: NativeKeyIdentity) throws -> Int {
        let points = key.codePoints
        guard !points.isEmpty, points.allSatisfy({ (48...57).contains($0) }),
              points.count == 1 || points[0] != 48 else { throw NativeDocumentFailure.invalidArrayIndex }
        var result = 0
        for digit in points {
            let (times, multiplyOverflow) = result.multipliedReportingOverflow(by: 10)
            let (next, addOverflow) = times.addingReportingOverflow(Int(digit - 48))
            guard !multiplyOverflow, !addOverflow else { throw NativeDocumentFailure.invalidArrayIndex }
            result = next
        }
        return result
    }
}
