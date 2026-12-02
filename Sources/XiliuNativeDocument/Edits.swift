import Foundation

package struct NativeNewMember: Sendable {
    package let keyToken: Data
    package let valueToken: Data
    package init(keyToken: Data, valueToken: Data) {
        self.keyToken = keyToken; self.valueToken = valueToken
    }
}

/// Classification is supplied by the caller; this engine does not infer a sing-box schema.
package struct NativeBranchPlan: Sendable {
    package let classificationID: String
    package let discriminator: NativeNodeReference
    package let newTypeToken: Data
    package let retainedMemberIDs: [UInt64]
    package let archivedMemberIDs: [UInt64]
    package let newMembers: [NativeNewMember]
    package let missingRequiredKeys: [NativeKeyIdentity]
    package init(classificationID: String, discriminator: NativeNodeReference, newTypeToken: Data,
        retainedMemberIDs: [UInt64], archivedMemberIDs: [UInt64],
        newMembers: [NativeNewMember] = [], missingRequiredKeys: [NativeKeyIdentity] = []) {
        self.classificationID = classificationID; self.discriminator = discriminator
        self.newTypeToken = newTypeToken; self.retainedMemberIDs = retainedMemberIDs
        self.archivedMemberIDs = archivedMemberIDs; self.newMembers = newMembers
        self.missingRequiredKeys = missingRequiredKeys
    }
}

package enum NativeEdit: Sendable {
    case replaceValue(NativeNodeReference, token: Data)
    case insertMember(parent: NativeNodeReference, member: NativeNewMember,
                      beforeMemberID: UInt64?, allowDuplicate: Bool = false)
    case insertMembers(parent: NativeNodeReference, members: [NativeNewMember])
    case mutateMembers(parent: NativeNodeReference, removedMemberIDs: [UInt64], newMembers: [NativeNewMember])
    case removeMember(NativeNodeReference)
    case renameMember(NativeNodeReference, keyToken: Data)
    case insertElement(parent: NativeNodeReference, token: Data, beforeIndex: Int?)
    case removeElement(NativeNodeReference)
    case mutateElements(parent: NativeNodeReference, removedElementIDs: [UInt64], appendedTokens: [Data])
    case moveElement(NativeNodeReference, toIndexAfterRemoval: Int)
    case reorderMembers(parent: NativeNodeReference, memberIDs: [UInt64])
    case switchType(parent: NativeNodeReference, plan: NativeBranchPlan)
}

package struct NativeEditPatch: Sendable {
    package let oldSpan: NativeByteSpan
    package let replacement: Data
    let replacementNodeID: UInt64?
    let transfers: [NativeAtomTransfer]
    init(_ span: NativeByteSpan, _ replacement: Data, nodeID: UInt64? = nil,
         transfers: [NativeAtomTransfer] = []) {
        self.oldSpan = span; self.replacement = replacement
        self.replacementNodeID = nodeID; self.transfers = transfers
    }
}
struct NativeAtomTransfer: Sendable {
    let originalSpan: NativeByteSpan
    let replacementOffset: Int
}
package struct NativeArchivedAtom: Sendable {
    package let archiveID: UUID
    package let nodeID: UInt64
    package let originalSpan: NativeByteSpan
    package let bytes: Data
    package let digest: NativeDigest
    init(nodeID: UInt64, originalSpan: NativeByteSpan, bytes: Data, digest: NativeDigest) {
        archiveID = UUID(); self.nodeID = nodeID; self.originalSpan = originalSpan
        self.bytes = bytes; self.digest = digest
    }
}
package enum NativeEditEffectKind: String, Sendable {
    case archiveAtom, typeBranchChange, duplicateKeyIntroduced, missingRequiredField, syntaxSupport
}
package struct NativeEditEffect: Sendable {
    package let id: Int
    package let kind: NativeEditEffectKind
    package let detail: String
    package let requiresAcknowledgement: Bool
}

struct NativeEditPlan {
    var patches: [NativeEditPatch] = []
    var archives: [NativeArchivedAtom] = []
    var effects: [NativeEditEffect] = []
    var missingRequired: [NativeKeyIdentity] = []
    mutating func effect(_ kind: NativeEditEffectKind, _ detail: String, acknowledgement: Bool) {
        effects.append(.init(id: effects.count, kind: kind, detail: detail,
            requiresAcknowledgement: acknowledgement))
    }
}

struct NativeEditPlanner {
    let document: NativeParsedDocument
    let documentID: UUID
    let generation: UInt64
    let budget: NativeResourceBudget
    let cancellation: NativeCancellation?
    var plan = NativeEditPlan()

    mutating func build(_ edits: [NativeEdit]) throws -> NativeEditPlan {
        for edit in edits {
            if cancellation?.isCancelled == true || Task.isCancelled { throw NativeDocumentFailure.cancelled }
            try append(edit)
        }
        plan.patches.sort {
            $0.oldSpan.lower == $1.oldSpan.lower ? $0.oldSpan.upper < $1.oldSpan.upper : $0.oldSpan.lower < $1.oldSpan.lower
        }
        for (i, patch) in plan.patches.enumerated() {
            try document.source.check(patch.oldSpan)
            if i > 0 {
                let previous = plan.patches[i - 1].oldSpan
                if previous.upper > patch.oldSpan.lower ||
                   (previous.count == 0 && previous.lower == patch.oldSpan.lower) {
                    throw NativeDocumentFailure.overlappingEdits
                }
            }
        }
        return plan
    }
    func index(_ ref: NativeNodeReference) throws -> Int {
        try document.checkedIndex(ref, documentID: documentID, generation: generation)
    }
    func literal(_ bytes: Data, kind: NativeValueKind? = nil) throws -> NativeParsedDocument {
        let result = NativeDocumentParser.parse(.init(bytes), budget: budget, cancellation: cancellation)
        if let failure = result.failure {
            switch failure {
            case .resourceUnavailable, .cancelled: throw failure
            default: throw NativeDocumentFailure.invalidEditValue
            }
        }
        guard let doc = result.document, doc.nodes[doc.rootIndex].span == .init(unchecked: 0, bytes.count),
              kind == nil || doc.nodes[doc.rootIndex].kind == kind else { throw NativeDocumentFailure.invalidEditValue }
        return doc
    }
    func key(_ bytes: Data) throws -> NativeKeyIdentity {
        let doc = try literal(bytes, kind: .string)
        return try doc.decodedString(at: doc.nodes[doc.rootIndex].tokenIndex, budget: budget)
    }
    mutating func append(_ edit: NativeEdit) throws {
        switch edit {
        case let .replaceValue(ref, token):
            let i = try index(ref); _ = try literal(token)
            plan.patches.append(.init(document.nodes[i].span, token, nodeID: document.nodes[i].id))
        case let .renameMember(ref, keyToken):
            let i = try index(ref)
            guard let memberIndex = document.nodes[i].memberIndex, let parent = document.nodes[i].parentIndex else {
                throw NativeDocumentFailure.wrongKind
            }
            let newKey = try key(keyToken)
            guard !document.nodes[parent].memberIndices.contains(where: {
                $0 != memberIndex && document.members[$0].key == newKey
            }) else { throw NativeDocumentFailure.duplicateKey }
            plan.patches.append(.init(document.tokens[document.members[memberIndex].keyTokenIndex].span, keyToken))
        case let .insertMember(parent, member, beforeID, allowDuplicate):
            try insertMember(parent, member, beforeID: beforeID, allowDuplicate: allowDuplicate)
        case let .insertMembers(parent, members):
            let p=try index(parent)
            guard document.nodes[p].kind == .object else{throw NativeDocumentFailure.wrongKind}
            // Aggregate insertion preserves existing atoms and trivia, without
            // implying a type change or resetting required-field diagnostics.
            try branchStructure(parent:p,archivedIDs:[],newMembers:members)
        case let .mutateMembers(parent, removedIDs, members):
            let p=try index(parent),removed=Set(removedIDs)
            guard document.nodes[p].kind == .object,
                  removed.count==removedIDs.count,
                  removed.isSubset(of:Set(document.nodes[p].childIndices.map{document.nodes[$0].id})),
                  removed.count<document.nodes[p].childIndices.count else{throw NativeDocumentFailure.invalidOrder}
            // One task may clear adjacent fields and add new ones together.
            // Reuse the CST grouping so comma ranges never overlap.
            try branchStructure(parent:p,archivedIDs:removed,newMembers:members)
        case let .removeMember(ref):
            let i = try index(ref)
            guard document.nodes[i].memberIndex != nil else { throw NativeDocumentFailure.wrongKind }
            try remove(i, preferPreviousComma: false, acknowledgement: false)
        case let .insertElement(parent, token, beforeIndex):
            let p = try index(parent)
            guard document.nodes[p].kind == .array else { throw NativeDocumentFailure.wrongKind }
            _ = try literal(token)
            let position = beforeIndex ?? document.nodes[p].childIndices.count
            try insertAtom(parent: p, token: token, position: position)
        case let .removeElement(ref):
            let i = try index(ref)
            guard let parent = document.nodes[i].parentIndex, document.nodes[parent].kind == .array else {
                throw NativeDocumentFailure.wrongKind
            }
            try remove(i, preferPreviousComma: true, acknowledgement: false)
        case let .mutateElements(parent, removedIDs, appendedTokens):
            let p = try index(parent)
            guard document.nodes[p].kind == .array else { throw NativeDocumentFailure.wrongKind }
            try mutateArrayElements(parent: p, removedIDs: removedIDs, appendedTokens: appendedTokens)
        case let .moveElement(ref, destination):
            let i = try index(ref)
            guard let parent = document.nodes[i].parentIndex, document.nodes[parent].kind == .array else {
                throw NativeDocumentFailure.wrongKind
            }
            var order = document.nodes[parent].childIndices
            guard let sourcePosition = order.firstIndex(of: i), destination >= 0, destination < order.count else {
                throw NativeDocumentFailure.invalidArrayIndex
            }
            order.remove(at: sourcePosition); order.insert(i, at: destination)
            try reorder(parent: parent, order: order)
        case let .reorderMembers(parent, memberIDs):
            let p = try index(parent)
            guard document.nodes[p].kind == .object else { throw NativeDocumentFailure.wrongKind }
            let original = document.nodes[p].childIndices
            guard memberIDs.count == original.count, Set(memberIDs).count == original.count,
                  Set(memberIDs) == Set(original.map { document.nodes[$0].id }) else {
                throw NativeDocumentFailure.invalidOrder
            }
            try reorder(parent: p, order: memberIDs.map { document.nodeIndexByID[$0]! })
        case let .switchType(parent, branch):
            let p = try index(parent), discriminator = try index(branch.discriminator)
            guard document.nodes[p].kind == .object, document.nodes[discriminator].parentIndex == p,
                  document.nodes[discriminator].memberIndex != nil, !branch.classificationID.isEmpty else {
                throw NativeDocumentFailure.wrongKind
            }
            let retained = Set(branch.retainedMemberIDs), archived = Set(branch.archivedMemberIDs)
            let children = Set(document.nodes[p].childIndices.map { document.nodes[$0].id })
            let discriminatorID = document.nodes[discriminator].id
            guard retained.count == branch.retainedMemberIDs.count, archived.count == branch.archivedMemberIDs.count,
                  retained.isDisjoint(with: archived), !retained.contains(discriminatorID), !archived.contains(discriminatorID),
                  retained.union(archived).union([discriminatorID]) == children else {
                throw NativeDocumentFailure.invalidOrder
            }
            _ = try literal(branch.newTypeToken, kind: .string)
            plan.patches.append(.init(document.nodes[discriminator].span, branch.newTypeToken, nodeID: discriminatorID))
            plan.effect(.typeBranchChange, "Explicit caller classification \(branch.classificationID)", acknowledgement: true)
            try branchStructure(parent: p, archivedIDs: archived, newMembers: branch.newMembers)
            plan.missingRequired += branch.missingRequiredKeys
            for missing in branch.missingRequiredKeys {
                plan.effect(.missingRequiredField, "Caller classification \(branch.classificationID): \(missing.codePoints)",
                    acknowledgement: false)
            }
        }
    }
    mutating func insertMember(
        _ ref: NativeNodeReference, _ member: NativeNewMember, beforeID: UInt64?, allowDuplicate: Bool
    ) throws {
        let p = try index(ref)
        guard document.nodes[p].kind == .object else { throw NativeDocumentFailure.wrongKind }
        let newKey = try key(member.keyToken)
        _ = try literal(member.valueToken)
        let duplicate = document.nodes[p].memberIndices.contains { document.members[$0].key == newKey }
        if duplicate && !allowDuplicate { throw NativeDocumentFailure.duplicateKey }
        if duplicate {
            plan.effect(.duplicateKeyIntroduced, "Explicit duplicate decoded key \(newKey.codePoints)", acknowledgement: true)
        }
        let position: Int
        if let id = beforeID {
            guard let found = document.nodes[p].childIndices.firstIndex(where: { document.nodes[$0].id == id }) else {
                throw NativeDocumentFailure.staleNode
            }
            position = found
        } else { position = document.nodes[p].childIndices.count }
        var atom = member.keyToken; atom.append(58); atom.append(member.valueToken)
        try insertAtom(parent: p, token: atom, position: position)
    }
    mutating func insertAtom(parent: Int, token: Data, position: Int) throws {
        let container = document.nodes[parent]
        guard position >= 0, position <= container.childIndices.count else { throw NativeDocumentFailure.invalidArrayIndex }
        let close = container.span.upper - 1
        if container.childIndices.isEmpty {
            plan.patches.append(.init(.init(unchecked: close, close), token)); return
        }
        if position < container.childIndices.count {
            let next = container.childIndices[position]
            let start: Int
            if position == 0 { start = document.tokens[container.tokenIndex].span.upper }
            else {
                let previous = document.nodes[container.childIndices[position - 1]]
                start = previous.followingCommaToken.map { document.tokens[$0].span.upper } ?? previous.span.upper
            }
            let coreStart = document.atomSpan(next).lower
            let comments = document.tokens.filter { $0.kind.isComment && $0.span.lower >= start && $0.span.upper <= coreStart }
            // Inline trivia remains owned by the preceding atom. Newline-leading trivia stays with the anchor.
            var offset = start
            if position > 0 {
                for comment in comments {
                    if !document.source.hasNewline(from: start, to: comment.span.lower) { offset = comment.span.upper }
                    else { break }
                }
            }
            if comments.isEmpty { offset = coreStart }
            var text = Data()
            let precedingLineComment = document.tokens.contains {
                $0.kind == .lineComment && $0.span.upper == offset
            }
            if precedingLineComment {
                text.append(contentsOf: [10])
                plan.effect(.syntaxSupport, "Newline before insertion after an inline line comment", acknowledgement: false)
            }
            text.append(token); text.append(44)
            plan.patches.append(.init(.init(unchecked: offset, offset), text))
        } else {
            let last = document.nodes[container.childIndices.last!]
            if let comma = last.followingCommaToken {
                let offset = document.tokens[comma].span.upper
                var text = token; text.append(44)
                plan.patches.append(.init(.init(unchecked: offset, offset), text))
            } else {
                let gap = NativeByteSpan(unchecked: last.span.upper, close)
                let hasComments = document.tokens.contains { $0.kind.isComment && gap.contains($0.span) }
                if hasComments {
                    var text = Data([44])
                    text.append(try document.source.data(in: gap)); text.append(token)
                    plan.patches.append(.init(gap, text))
                    plan.effect(.syntaxSupport, "Separator before preserved end trivia", acknowledgement: false)
                } else {
                    var text = Data([44]); text.append(token)
                    plan.patches.append(.init(.init(unchecked: last.span.upper, last.span.upper), text))
                }
            }
        }
    }
    mutating func remove(_ index: Int, preferPreviousComma: Bool, acknowledgement: Bool) throws {
        let node = document.nodes[index]
        guard let p = node.parentIndex,
              let position = document.nodes[p].childIndices.firstIndex(of: index) else {
            throw NativeDocumentFailure.wrongKind
        }
        let atom = document.atomSpan(index)
        var lower = atom.lower, upper = atom.upper
        if preferPreviousComma && position > 0,
           let comma = document.nodes[document.nodes[p].childIndices[position - 1]].followingCommaToken {
            lower = document.tokens[comma].span.lower
        } else if let comma = node.followingCommaToken {
            upper = document.tokens[comma].span.upper
        } else if position > 0,
                  let comma = document.nodes[document.nodes[p].childIndices[position - 1]].followingCommaToken {
            lower = document.tokens[comma].span.lower
        }
        let span = NativeByteSpan(unchecked: lower, upper)
        let retainedComments = try commentsRetained(in: span)
        plan.patches.append(.init(span, retainedComments))
        try archive(index, acknowledgement: acknowledgement)
    }
    mutating func archive(_ index: Int, acknowledgement: Bool) throws {
        let node = document.nodes[index], atom = document.atomSpan(index)
        let bytes = try document.source.data(in: atom)
        plan.archives.append(.init(nodeID: node.id, originalSpan: atom, bytes: bytes, digest: .hash(bytes)))
        if acknowledgement {
            plan.effect(.archiveAtom, "Archive member \(node.id) from caller-classified branch", acknowledgement: true)
        }
    }
    func commentsRetained(in span: NativeByteSpan) throws -> Data {
        var retainedComments = Data()
        for token in document.tokens where token.kind.isComment && span.contains(token.span) {
            retainedComments.append(try document.source.data(in: token.span))
            if token.kind == .lineComment {
                // Keep a line terminator so following punctuation/keys cannot become commented out.
                let end = token.span.upper
                let newline = document.tokens.first { $0.kind == .whitespace && $0.span.lower == end }
                if let newline, document.source.hasNewline(from: newline.span.lower, to: newline.span.upper) {
                    let raw = try document.source.data(in: newline.span)
                    let prefix = raw.prefix { $0 == 10 || $0 == 13 }
                    retainedComments.append(contentsOf: prefix.isEmpty ? Data([10]) : Data(prefix))
                } else { retainedComments.append(10) }
            }
        }
        return retainedComments
    }
    /// One branch operation groups contiguous removals and appends all new atoms once.
    /// Ordinary overlapping user edits remain rejected by build().
    mutating func branchStructure(parent: Int, archivedIDs: Set<UInt64>, newMembers: [NativeNewMember]) throws {
        let children = document.nodes[parent].childIndices
        let survivors = children.filter { !archivedIDs.contains(document.nodes[$0].id) }
        var knownKeys = Set(survivors.compactMap { document.nodes[$0].memberIndex.map { document.members[$0].key } })
        var newAtoms = Data()
        for (position, member) in newMembers.enumerated() {
            let identity = try key(member.keyToken)
            guard knownKeys.insert(identity).inserted else { throw NativeDocumentFailure.duplicateKey }
            _ = try literal(member.valueToken)
            if position > 0 { newAtoms.append(44) }
            newAtoms.append(member.keyToken); newAtoms.append(58); newAtoms.append(member.valueToken)
        }
        var tailPatch: Int?
        var position = 0
        while position < children.count {
            guard archivedIDs.contains(document.nodes[children[position]].id) else { position += 1; continue }
            let first = position
            while position + 1 < children.count && archivedIDs.contains(document.nodes[children[position + 1]].id) { position += 1 }
            let last = position
            var lower = document.atomSpan(children[first]).lower
            var upper = document.atomSpan(children[last]).upper
            if last < children.count - 1, let comma = document.nodes[children[last]].followingCommaToken {
                upper = document.tokens[comma].span.upper
            } else {
                guard first > 0, let comma = document.nodes[children[first - 1]].followingCommaToken else {
                    throw NativeDocumentFailure.invalidOrder
                }
                lower = document.tokens[comma].span.lower
                if let trailing = document.nodes[children[last]].followingCommaToken {
                    upper = document.tokens[trailing].span.upper
                }
                tailPatch = plan.patches.count
            }
            let span = NativeByteSpan(unchecked: lower, upper)
            plan.patches.append(.init(span, try commentsRetained(in: span)))
            for i in first...last { try archive(children[i], acknowledgement: true) }
            position += 1
        }
        if !newAtoms.isEmpty {
            if let tailPatch {
                let old = plan.patches[tailPatch]
                var replacement = Data([44]); replacement.append(old.replacement); replacement.append(newAtoms)
                plan.patches[tailPatch] = .init(old.oldSpan, replacement)
            } else {
                // Aggregate insertion avoids equal-offset patches for a multi-field branch.
                try insertAtom(parent: parent, token: newAtoms, position: children.count)
            }
        }
    }

    mutating func mutateArrayElements(parent: Int, removedIDs: [UInt64], appendedTokens: [Data]) throws {
        let children = document.nodes[parent].childIndices
        let removedSet = Set(removedIDs)
        guard removedSet.count == removedIDs.count,
              removedSet.isSubset(of: Set(children.map { document.nodes[$0].id })) else {
            throw NativeDocumentFailure.invalidOrder
        }
        var newAtoms = Data()
        for (idx, token) in appendedTokens.enumerated() {
            _ = try literal(token)
            if idx > 0 { newAtoms.append(44) }
            newAtoms.append(token)
        }
        guard !removedSet.isEmpty || !newAtoms.isEmpty else { return }

        if removedSet.count == children.count {
            let container = document.nodes[parent]
            let interior = NativeByteSpan(unchecked: document.tokens[container.tokenIndex].span.upper, container.span.upper - 1)
            var replacement = try commentsRetained(in: interior)
            replacement.append(newAtoms)
            plan.patches.append(.init(interior, replacement))
            for child in children {
                try archive(child, acknowledgement: false)
            }
            return
        }

        var tailPatch: Int?
        var position = 0
        while position < children.count {
            guard removedSet.contains(document.nodes[children[position]].id) else { position += 1; continue }
            let first = position
            while position + 1 < children.count && removedSet.contains(document.nodes[children[position + 1]].id) { position += 1 }
            let last = position
            var lower = document.atomSpan(children[first]).lower
            var upper = document.atomSpan(children[last]).upper
            if last < children.count - 1, let comma = document.nodes[children[last]].followingCommaToken {
                upper = document.tokens[comma].span.upper
            } else {
                guard first > 0, let comma = document.nodes[children[first - 1]].followingCommaToken else {
                    throw NativeDocumentFailure.invalidOrder
                }
                lower = document.tokens[comma].span.lower
                if let trailing = document.nodes[children[last]].followingCommaToken {
                    upper = document.tokens[trailing].span.upper
                }
                tailPatch = plan.patches.count
            }
            let span = NativeByteSpan(unchecked: lower, upper)
            plan.patches.append(.init(span, try commentsRetained(in: span)))
            for i in first...last {
                try archive(children[i], acknowledgement: false)
            }
            position += 1
        }
        if !newAtoms.isEmpty {
            if let tailPatch {
                let old = plan.patches[tailPatch]
                var replacement = Data([44]); replacement.append(old.replacement); replacement.append(newAtoms)
                plan.patches[tailPatch] = .init(old.oldSpan, replacement)
            } else {
                try insertAtom(parent: parent, token: newAtoms, position: children.count)
            }
        }
    }

    /// Reorder raw atoms and owned trivia. No value/key/number is reconstructed.
    mutating func reorder(parent: Int, order: [Int]) throws {
        let original = document.nodes[parent].childIndices
        guard order != original else { return }
        let container = document.nodes[parent]
        let interior = NativeByteSpan(unchecked: document.tokens[container.tokenIndex].span.upper, container.span.upper - 1)
        var leading: [Int: [NativeByteSpan]] = [:], trailing: [Int: [NativeByteSpan]] = [:]
        var boundaryPrefix: [NativeByteSpan] = [], boundarySuffix: [NativeByteSpan] = []
        for (position, child) in original.enumerated() {
            let atom = document.atomSpan(child)
            let start = position == 0 ? interior.lower : document.nodes[original[position - 1]].span.upper
            let gap = NativeByteSpan(unchecked: start, atom.lower)
            let previous = position == 0 ? nil : original[position - 1]
            let split = triviaSplit(gap, afterValue: previous != nil)
            if let previous { trailing[previous] = split.inline }
            else { boundaryPrefix = split.inline }
            leading[child] = split.leading
        }
        if let last = original.last {
            let gap = NativeByteSpan(unchecked: document.nodes[last].span.upper, interior.upper)
            let split = triviaSplit(gap, afterValue: true)
            trailing[last] = split.inline; boundarySuffix = split.leading
        }
        var rendered = Data()
        func append(_ spans: [NativeByteSpan], to bytes: inout Data) throws {
            for span in spans { bytes.append(try document.source.data(in: span)) }
        }
        try append(boundaryPrefix, to: &rendered)
        var transfers: [NativeAtomTransfer] = []
        var openLineComment = terminalLineComment(boundaryPrefix)
        let trailingComma = original.last.flatMap { document.nodes[$0].followingCommaToken } != nil
        for (position, child) in order.enumerated() {
            let lead = leading[child] ?? []
            if let comment = openLineComment, !lineBreakBeforeContent(lead) {
                rendered.append(lineEnding(after: comment))
                plan.effect(.syntaxSupport, "Line terminator before moved atom after // trivia", acknowledgement: false)
            }
            try append(lead, to: &rendered)
            let atom = document.atomSpan(child)
            transfers.append(.init(originalSpan: atom, replacementOffset: rendered.count))
            rendered.append(try document.source.data(in: atom))
            // A separator must precede // inline trivia, otherwise it is swallowed by the comment.
            if position < order.count - 1 || trailingComma { rendered.append(44) }
            let trail = trailing[child] ?? []
            try append(trail, to: &rendered)
            openLineComment = terminalLineComment(trail)
        }
        try append(boundarySuffix, to: &rendered)
        plan.patches.append(try trimReorder(interior, rendered, transfers: transfers))
    }
    func terminalLineComment(_ parts: [NativeByteSpan]) -> NativeToken? {
        let comments = document.tokens.filter { token in token.kind.isComment && parts.contains { $0.contains(token.span) } }
        guard let last = comments.last, last.kind == .lineComment, let end = parts.last?.upper,
              !document.source.hasNewline(from: last.span.upper, to: end) else { return nil }
        return last
    }
    func lineBreakBeforeContent(_ parts: [NativeByteSpan]) -> Bool {
        document.source.bytes.withUnsafeBytes { raw in
            let b = raw.bindMemory(to: UInt8.self)
            for part in parts {
                for i in part.lower..<part.upper {
                    if b[i] == 10 || b[i] == 13 { return true }
                    if b[i] != 32 && b[i] != 9 { return false }
                }
            }
            return false
        }
    }
    func lineEnding(after comment: NativeToken) -> Data {
        document.source.bytes.withUnsafeBytes { raw in
            let b = raw.bindMemory(to: UInt8.self), end = comment.span.upper
            if end < b.count && b[end] == 13 {
                return end + 1 < b.count && b[end + 1] == 10 ? Data([13, 10]) : Data([13])
            }
            return Data([10])
        }
    }
    func triviaSplit(_ span: NativeByteSpan, afterValue: Bool) -> (inline: [NativeByteSpan], leading: [NativeByteSpan]) {
        let comments = document.tokens.filter { $0.kind.isComment && span.contains($0.span) }
        var split = span.lower
        // Same physical line comments belong to the preceding value; at opening boundary they stay in the container.
        for comment in comments {
            if !document.source.hasNewline(from: span.lower, to: comment.span.lower) { split = comment.span.upper }
            else { break }
        }
        if !afterValue && comments.isEmpty { split = span.lower }
        func withoutComma(_ lower: Int, _ upper: Int) -> [NativeByteSpan] {
            var parts: [NativeByteSpan] = []; var cursor = lower
            for token in document.tokens where token.kind == .comma && token.span.lower >= lower && token.span.upper <= upper {
                if cursor < token.span.lower { parts.append(.init(unchecked: cursor, token.span.lower)) }
                cursor = token.span.upper
            }
            if cursor < upper { parts.append(.init(unchecked: cursor, upper)) }
            return parts
        }
        return (withoutComma(span.lower, split), withoutComma(split, span.upper))
    }
    func trimReorder(_ span: NativeByteSpan, _ bytes: Data, transfers: [NativeAtomTransfer]) throws -> NativeEditPatch {
        let old = try document.source.data(in: span)
        var prefix = 0, suffix = 0
        old.withUnsafeBytes { oldRaw in
            bytes.withUnsafeBytes { newRaw in
                let a = oldRaw.bindMemory(to: UInt8.self), b = newRaw.bindMemory(to: UInt8.self)
                while prefix < min(a.count, b.count) && a[prefix] == b[prefix] { prefix += 1 }
                while suffix < min(a.count, b.count) - prefix && a[a.count - 1 - suffix] == b[b.count - 1 - suffix] {
                    suffix += 1
                }
            }
        }
        let source = NativeByteSource(bytes)
        let control = try NativeParseControl(sourceBytes: bytes.count, budget: budget, cancellation: cancellation)
        var lexer = NativeLexer(source: source, control: control); try lexer.run()
        let newBoundaries = Set(lexer.tokens.flatMap { [$0.span.lower, $0.span.upper] } + [0, bytes.count])
        let oldBoundaries = Set(document.tokens.flatMap { [$0.span.lower, $0.span.upper] } + [span.lower, span.upper])
        prefix = newBoundaries.filter { $0 <= prefix && oldBoundaries.contains(span.lower + $0) }.max() ?? 0
        suffix = newBoundaries.map { bytes.count - $0 }.filter {
            $0 <= suffix && $0 <= min(old.count, bytes.count) - prefix && oldBoundaries.contains(span.upper - $0)
        }.max() ?? 0
        let newSpan = NativeByteSpan(unchecked: span.lower + prefix, span.upper - suffix)
        let trimmed = bytes.subdata(in: prefix..<(bytes.count - suffix))
        return .init(newSpan, trimmed, transfers: transfers.map {
            .init(originalSpan: $0.originalSpan, replacementOffset: $0.replacementOffset - prefix)
        })
    }
}
