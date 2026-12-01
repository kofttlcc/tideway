import Foundation

package struct NativeMergeConflict: Sendable {
    package let reason: String
    package let localPaths: [NativeMergePath]
    package let externalPaths: [NativeMergePath]
}
package enum NativeMergeOutcome: Sendable {
    case candidate(Data, [NativeEditPatch])
    case conflict(NativeMergeConflict)
}
private struct MergeChange {
    let path: NativeMergePath
    let edit: NativeEdit
}
package enum NativeThreeWayMerge {
    package static func merge(base: Data, local: Data, external: Data, safety: NativeMergeSafety?,
                              budget: NativeResourceBudget = .init(), cancellation: NativeCancellation? = nil) throws -> NativeMergeOutcome {
        try storeCheckpoint(cancellation)
        // A changed invalid external file is never projected away, even when local == base.
        if external != base {
            let check = NativeDocumentParser.parse(.init(external), budget: budget, cancellation: cancellation)
            if let failure = check.failure {
                if case .cancelled = failure { throw NativeStoreFailure.cancelled }
                if case let .resourceUnavailable(required, limit) = failure { throw NativeStoreFailure.resourceUnavailable(required: required, budget: limit) }
                return conflict("invalidExternal")
            }
        }
        if local == external { return .candidate(local, []) }
        if local == base { return .candidate(external, []) }
        if external == base { return .candidate(local, []) }
        let source = NativeByteSource(base)
        let bp = try storeParse(source, budget: budget, cancellation: cancellation)
        let lp = try storeParse(.init(local), budget: budget, cancellation: cancellation)
        let ep = try storeParse(.init(external), budget: budget, cancellation: cancellation)
        guard let b = bp.document, let l = lp.document, let e = ep.document else { return conflict("invalidMergeInput") }
        let id = UUID()
        do {
            let lc = try changes(b, l, documentID: id, cancellation: cancellation)
            let ec = try changes(b, e, documentID: id, cancellation: cancellation)
            let lpaths = lc.map(\.path), epaths = ec.map(\.path)
            guard let safety, safety.permits(lpaths + epaths), !safety.referencesOverlap(lpaths, epaths) else {
                return conflict("unclassifiedOrReferenceOverlap", lpaths, epaths)
            }
            var planner = NativeEditPlanner(document: b, documentID: id, generation: 0, budget: budget, cancellation: cancellation)
            let lpatch = try planner.build(lc.map(\.edit)).patches
            planner = .init(document: b, documentID: id, generation: 0, budget: budget, cancellation: cancellation)
            let epatch = try planner.build(ec.map(\.edit)).patches
            // Prove anchors account for every byte, including trivia/order/structural punctuation.
            guard try b.applying(lpatch, budget: budget, cancellation: cancellation).bytes == local,
                  try b.applying(epatch, budget: budget, cancellation: cancellation).bytes == external else {
                return conflict("unreliableTriviaOrStructure", lpaths, epaths)
            }
            var all = lpatch
            for patch in epatch {
                if all.contains(where: { $0.oldSpan == patch.oldSpan && $0.replacement == patch.replacement }) { continue }
                if all.contains(where: { overlaps($0.oldSpan, patch.oldSpan) }) {
                    return conflict("overlappingWindows", lpaths, epaths)
                }
                all.append(patch)
            }
            // Separate non-overlapping windows still cannot merge parent removal with descendant edits.
            for a in lc { for z in ec where a.path.contains(z.path) || z.path.contains(a.path) {
                if a.path != z.path || !sameChange(a.edit, z.edit) { return conflict("overlappingAnchors", lpaths, epaths) }
            } }
            all.sort { $0.oldSpan.lower < $1.oldSpan.lower }
            let candidate = try b.applying(all, budget: budget, cancellation: cancellation)
            guard try storeParse(candidate, budget: budget, cancellation: cancellation).document != nil else {
                return conflict("invalidCandidate", lpaths, epaths)
            }
            return .candidate(candidate.bytes, all)
        } catch let failure as NativeDocumentFailure {
            switch failure {
            case .cancelled: throw NativeStoreFailure.cancelled
            case let .resourceUnavailable(required, limit): throw NativeStoreFailure.resourceUnavailable(required: required, budget: limit)
            default: return conflict("unreliableAnchor: \(failure)")
            }
        }
    }
    private static func sameChange(_ a: NativeEdit, _ b: NativeEdit) -> Bool {
        if case let .replaceValue(_, x) = a, case let .replaceValue(_, y) = b { return x == y }
        return false
    }
    private static func overlaps(_ a: NativeByteSpan, _ b: NativeByteSpan) -> Bool {
        if a.count == 0 || b.count == 0 { return a.lower <= b.upper && b.lower <= a.upper }
        return a.lower < b.upper && b.lower < a.upper
    }
    private static func conflict(_ reason: String, _ a: [NativeMergePath] = [], _ b: [NativeMergePath] = []) -> NativeMergeOutcome {
        .conflict(.init(reason: reason, localPaths: a, externalPaths: b))
    }
    private static func changes(_ base: NativeParsedDocument, _ variant: NativeParsedDocument,
                                documentID: UUID, cancellation: NativeCancellation?) throws -> [MergeChange] {
        var queue: [(Int, Int, [[UInt32]])] = [(base.rootIndex, variant.rootIndex, [])]
        var result: [MergeChange] = []
        while let (bi, vi, path) = queue.popLast() {
            try storeCheckpoint(cancellation)
            let bn = base.nodes[bi], vn = variant.nodes[vi]
            if try base.source.data(in: bn.span) == variant.source.data(in: vn.span) { continue }
            let ref = try base.reference(at: bi, documentID: documentID, generation: 0)
            if bn.kind == .object, vn.kind == .object {
                let bm = bn.memberIndices.map { base.members[$0] }, vm = vn.memberIndices.map { variant.members[$0] }
                guard Set(bm.map(\.key)).count == bm.count, Set(vm.map(\.key)).count == vm.count else { throw NativeDocumentFailure.ambiguous }
                let commonB = bm.filter { m in vm.contains { $0.key == m.key } }.map(\.key)
                let commonV = vm.filter { m in bm.contains { $0.key == m.key } }.map(\.key)
                guard commonB == commonV else { throw NativeDocumentFailure.invalidOrder }
                for m in bm {
                    let childPath = path + [m.key.codePoints]
                    if let other = vm.first(where: { $0.key == m.key }) {
                        guard try base.source.data(in: base.tokens[m.keyTokenIndex].span) ==
                            variant.source.data(in: variant.tokens[other.keyTokenIndex].span) else { throw NativeDocumentFailure.ambiguous }
                        queue.append((m.valueNodeIndex, other.valueNodeIndex, childPath))
                    } else {
                        let child = try base.reference(at: m.valueNodeIndex, documentID: documentID, generation: 0)
                        result.append(.init(path: .init(points: childPath), edit: .removeMember(child)))
                    }
                }
                for (i, m) in vm.enumerated() where !bm.contains(where: { $0.key == m.key }) {
                    let next = vm.dropFirst(i + 1).first { item in bm.contains { $0.key == item.key } }
                    let before = next.flatMap { item in bm.first { $0.key == item.key } }.map { base.nodes[$0.valueNodeIndex].id }
                    let member = NativeNewMember(keyToken: try variant.source.data(in: variant.tokens[m.keyTokenIndex].span),
                        valueToken: try variant.source.data(in: variant.nodes[m.valueNodeIndex].span))
                    result.append(.init(path: .init(points: path + [m.key.codePoints]),
                        edit: .insertMember(parent: ref, member: member, beforeMemberID: before)))
                }
            } else {
                // Arrays are atomic anchors. Never infer stable identities from indexes or reorder them.
                result.append(.init(path: .init(points: path), edit: .replaceValue(ref, token: try variant.source.data(in: vn.span))))
            }
        }
        return result
    }
}

func storeParse(_ source: NativeByteSource, budget: NativeResourceBudget = .init(), cancellation: NativeCancellation?) throws -> NativeParseResult {
    let result = NativeDocumentParser.parse(source, budget: budget, cancellation: cancellation)
    if case .cancelled = result.failure { throw NativeStoreFailure.cancelled }
    if case let .resourceUnavailable(required, limit) = result.failure { throw NativeStoreFailure.resourceUnavailable(required: required, budget: limit) }
    return result
}
