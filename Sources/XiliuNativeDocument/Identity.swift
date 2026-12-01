import Foundation

extension NativeParsedDocument {
    func applying(_ patches: [NativeEditPatch], budget: NativeResourceBudget,
                  cancellation: NativeCancellation?, accountCurrentDocument: Bool = true) throws -> NativeByteSource {
        var total = source.count
        for patch in patches {
            let (next, overflow) = total.addingReportingOverflow(patch.replacement.count - patch.oldSpan.count)
            guard !overflow, next >= 0 else { throw NativeDocumentFailure.arithmeticOverflow }
            total = next
        }
        var control = try NativeParseControl(sourceBytes: accountCurrentDocument ? estimatedBytes : 0,
            budget: budget, cancellation: cancellation)
        try control.account(total)
        var bytes = Data(); bytes.reserveCapacity(total)
        var cursor = 0
        for patch in patches {
            try control.checkpoint()
            try source.append(.init(unchecked: cursor, patch.oldSpan.lower), to: &bytes)
            bytes.append(patch.replacement)
            cursor = patch.oldSpan.upper
        }
        try source.append(.init(unchecked: cursor, source.count), to: &bytes)
        try control.checkpoint()
        return .init(bytes)
    }

    /// Identity follows trustworthy byte atoms, including equal-value occurrences and their descendants.
    mutating func reconnectIdentities(from old: NativeParsedDocument, patches: [NativeEditPatch]) throws {
        let newBySpan = Dictionary(uniqueKeysWithValues: nodes.enumerated().map { ($0.element.span, $0.offset) })
        var reassigned: [Int: UInt64] = [:]
        var patchStarts: [Int] = []
        var delta = 0
        for patch in patches {
            patchStarts.append(patch.oldSpan.lower + delta)
            delta += patch.replacement.count - patch.oldSpan.count
        }
        func offset(_ position: Int, end: Bool) -> Int? {
            var shift = 0
            for patch in patches {
                let span = patch.oldSpan
                if span.count == 0 {
                    if span.lower < position || (span.lower == position && !end) { shift += patch.replacement.count }
                } else if span.upper <= position {
                    shift += patch.replacement.count - span.count
                } else if position > span.lower && position < span.upper { return nil }
            }
            return position + shift
        }
        for node in old.nodes {
            var explicit: NativeByteSpan?
            var consumed = false
            for (p, patch) in patches.enumerated() {
                if let transfer = patch.transfers.first(where: { $0.originalSpan.contains(node.span) }) {
                    let start = patchStarts[p] + transfer.replacementOffset
                    explicit = .init(unchecked: start + node.span.lower - transfer.originalSpan.lower,
                        start + node.span.upper - transfer.originalSpan.lower)
                    break
                }
                if patch.replacementNodeID == node.id {
                    explicit = .init(unchecked: patchStarts[p], patchStarts[p] + patch.replacement.count)
                    break
                }
                if patch.oldSpan.count > 0 && patch.oldSpan.contains(node.span) { consumed = true }
                else if patch.oldSpan.intersects(node.span) && !node.span.contains(patch.oldSpan) { consumed = true }
            }
            let target: NativeByteSpan?
            if let explicit { target = explicit }
            else if !consumed, let lower = offset(node.span.lower, end: false), let upper = offset(node.span.upper, end: true) {
                target = .init(unchecked: lower, upper)
            } else { target = nil }
            if let target, let newIndex = newBySpan[target] {
                guard reassigned[newIndex] == nil else { throw NativeDocumentFailure.invalidOrder }
                reassigned[newIndex] = node.id
            }
        }
        for (index, id) in reassigned { nodes[index].id = id }
        guard Set(nodes.map(\.id)).count == nodes.count else { throw NativeDocumentFailure.invalidOrder }
        nodeIndexByID = Dictionary(uniqueKeysWithValues: nodes.enumerated().map { ($0.element.id, $0.offset) })
    }
}
