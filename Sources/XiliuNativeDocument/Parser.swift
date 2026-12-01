import Foundation

package enum NativeValueKind: String, Sendable {
    case object, array, string, number, bool, null
}

package struct NativeNode: Sendable {
    package internal(set) var id: UInt64
    package let kind: NativeValueKind
    package internal(set) var span: NativeByteSpan
    package let tokenIndex: Int
    package let parentIndex: Int?
    package internal(set) var memberIndex: Int?
    package internal(set) var childIndices: [Int] = []
    package internal(set) var memberIndices: [Int] = []
    package internal(set) var followingCommaToken: Int?
}

package struct NativeMember: Sendable {
    package let key: NativeKeyIdentity
    package let keyTokenIndex: Int
    package let colonTokenIndex: Int
    package let valueNodeIndex: Int
}

package struct NativeParsedDocument: Sendable {
    package let source: NativeByteSource
    package let tokens: [NativeToken]
    package internal(set) var nodes: [NativeNode]
    package let members: [NativeMember]
    package let rootIndex: Int
    package let diagnostics: [NativeDiagnostic]
    package let maximumDepth: Int
    package let estimatedBytes: Int
    package internal(set) var nextNodeID: UInt64
    var nodeIndexByID: [UInt64: Int]
    func memberAtomSpan(_ member: NativeMember) -> NativeByteSpan {
        .init(unchecked: tokens[member.keyTokenIndex].span.lower, nodes[member.valueNodeIndex].span.upper)
    }
    func atomSpan(_ nodeIndex: Int) -> NativeByteSpan {
        let node = nodes[nodeIndex]
        if let memberIndex = node.memberIndex { return memberAtomSpan(members[memberIndex]) }
        return node.span
    }
    func decodedString(at tokenIndex: Int, budget: NativeResourceBudget = .init()) throws -> NativeKeyIdentity {
        let token = tokens[tokenIndex]
        guard token.kind == .string else { throw NativeDocumentFailure.wrongKind }
        var control = try NativeParseControl(sourceBytes: source.count, budget: budget, cancellation: nil)
        let (extra, overflow) = token.span.count.multipliedReportingOverflow(by: 8)
        guard !overflow else { throw NativeDocumentFailure.arithmeticOverflow }
        try control.account(extra)
        return try NativeLexer(source: source, control: control).decodedString(token.span)
    }
}

package struct NativeParseResult: Sendable {
    package let source: NativeByteSource
    package let document: NativeParsedDocument?
    package let failure: NativeDocumentFailure?
    package let diagnostics: [NativeDiagnostic]
    package let rawTokens: [NativeToken]
    init(source: NativeByteSource, document: NativeParsedDocument?, failure: NativeDocumentFailure?,
         diagnostics: [NativeDiagnostic], rawTokens: [NativeToken]? = nil) {
        self.source = source; self.document = document; self.failure = failure; self.diagnostics = diagnostics
        self.rawTokens = rawTokens ?? document?.tokens ?? []
    }
}

package enum NativeDocumentParser {
    package static func parse(
        _ source: NativeByteSource, budget: NativeResourceBudget = .init(),
        cancellation: NativeCancellation? = nil, firstNodeID: UInt64 = 1
    ) -> NativeParseResult {
        var rawTokens: [NativeToken] = []
        var priorDiagnostics: [NativeDiagnostic] = []
        do {
            let control = try NativeParseControl(sourceBytes: source.count, budget: budget, cancellation: cancellation)
            var lexer = NativeLexer(source: source, control: control)
            do { try lexer.run() }
            catch {
                rawTokens = lexer.tokens; priorDiagnostics = lexer.diagnostics
                throw error
            }
            rawTokens = lexer.tokens; priorDiagnostics = lexer.diagnostics
            var builder = NativeTreeBuilder(source: source, tokens: lexer.tokens,
                diagnostics: lexer.diagnostics, control: lexer.control, nextID: firstNodeID)
            let doc = try builder.run()
            return .init(source: source, document: doc, failure: nil, diagnostics: doc.diagnostics)
        } catch let failure as NativeDocumentFailure {
            let diagnostic: NativeDiagnostic
            switch failure {
            case let .syntax(code, span): diagnostic = .init(code: code, span: span)
            case .cancelled: diagnostic = .init(code: "cancelled", span: .init(unchecked: 0, source.count))
            case .resourceUnavailable:
                diagnostic = .init(code: "resourceUnavailable", span: .init(unchecked: 0, source.count))
            default: diagnostic = .init(code: "parseUnavailable", span: .init(unchecked: 0, source.count))
            }
            switch failure {
            case .resourceUnavailable, .cancelled:
                // Release partial arenas when parsing resources are unavailable; all source bytes remain opaque.
                rawTokens = [.init(kind: .opaqueInvalid, span: .init(unchecked: 0, source.count), hasLoneSurrogate: false)]
                priorDiagnostics = []
            default:
                let consumed = rawTokens.last?.span.upper ?? 0
                if consumed < source.count {
                    rawTokens.append(.init(kind: .opaqueInvalid, span: .init(unchecked: consumed, source.count),
                        hasLoneSurrogate: false))
                }
            }
            return .init(source: source, document: nil, failure: failure, diagnostics: priorDiagnostics + [diagnostic],
                rawTokens: rawTokens)
        } catch {
            // All production parser paths above throw typed failures.
            return .init(source: source, document: nil, failure: .invalidEditValue,
                diagnostics: [.init(code: "parseUnavailable", span: .init(unchecked: 0, source.count))])
        }
    }
}

private struct NativeParseFrame {
    let nodeIndex: Int
    var state = 0
    var keyToken: Int?
    var key: NativeKeyIdentity?
    var colonToken: Int?
    var lastChild: Int?
    var seenKeys: Set<NativeKeyIdentity> = []
}

private struct NativeTreeBuilder {
    let source: NativeByteSource
    let tokens: [NativeToken]
    var diagnostics: [NativeDiagnostic]
    var control: NativeParseControl
    var nextID: UInt64
    var cursor = 0
    var root: Int?
    var nodes: [NativeNode] = []
    var members: [NativeMember] = []
    var frames: [NativeParseFrame] = []
    var maximumDepth = 0

    mutating func run() throws -> NativeParsedDocument {
        while true {
            try control.checkpoint()
            while cursor < tokens.count && tokens[cursor].kind.isTrivia { cursor += 1 }
            guard cursor < tokens.count else { break }
            if frames.isEmpty {
                guard root == nil else { throw failure("multipleRoots") }
                root = try value(parent: nil)
                continue
            }
            let frameIndex = frames.count - 1
            let parentIndex = frames[frameIndex].nodeIndex
            let token = tokens[cursor]
            if nodes[parentIndex].kind == .object {
                switch frames[frameIndex].state {
                case 0:
                    if token.kind == .objectClose { close(); continue }
                    guard token.kind == .string else { throw failure("expectedObjectKey") }
                    let (extra, overflow) = token.span.count.multipliedReportingOverflow(by: 8)
                    guard !overflow else { throw NativeDocumentFailure.arithmeticOverflow }
                    try control.account(extra + 160)
                    let key = try NativeLexer(source: source, control: control).decodedString(token.span)
                    if !frames[frameIndex].seenKeys.insert(key).inserted {
                        try control.account(96)
                        diagnostics.append(.init(code: "duplicateKey", span: token.span))
                    }
                    frames[frameIndex].keyToken = cursor
                    frames[frameIndex].key = key
                    frames[frameIndex].state = 1; cursor += 1
                case 1:
                    guard token.kind == .colon else { throw failure("expectedColon") }
                    frames[frameIndex].colonToken = cursor
                    frames[frameIndex].state = 2; cursor += 1
                case 2:
                    _ = try value(parent: parentIndex)
                default:
                    if token.kind == .objectClose { close(); continue }
                    guard token.kind == .comma else { throw failure("expectedObjectComma") }
                    if let child = frames[frameIndex].lastChild { nodes[child].followingCommaToken = cursor }
                    frames[frameIndex].state = 0; cursor += 1
                }
            } else {
                if frames[frameIndex].state == 0 {
                    if token.kind == .arrayClose { close(); continue }
                    _ = try value(parent: parentIndex)
                } else {
                    if token.kind == .arrayClose { close(); continue }
                    guard token.kind == .comma else { throw failure("expectedArrayComma") }
                    if let child = frames[frameIndex].lastChild { nodes[child].followingCommaToken = cursor }
                    frames[frameIndex].state = 0; cursor += 1
                }
            }
        }
        guard frames.isEmpty else { throw eof("unclosedContainer") }
        guard let root else { throw eof("missingRoot") }
        var lookup: [UInt64: Int] = [:]
        lookup.reserveCapacity(nodes.count)
        for (index, node) in nodes.enumerated() { lookup[node.id] = index }
        return .init(source: source, tokens: tokens, nodes: nodes, members: members, rootIndex: root,
            diagnostics: diagnostics, maximumDepth: maximumDepth, estimatedBytes: control.estimate,
            nextNodeID: nextID, nodeIndexByID: lookup)
    }
    mutating func value(parent: Int?) throws -> Int {
        let token = tokens[cursor]
        let kind: NativeValueKind
        switch token.kind {
        case .objectOpen: kind = .object
        case .arrayOpen: kind = .array
        case .string: kind = .string
        case .number: kind = .number
        case .trueLiteral, .falseLiteral: kind = .bool
        case .nullLiteral: kind = .null
        default: throw failure("expectedValue")
        }
        guard nextID < UInt64.max else { throw NativeDocumentFailure.revisionOverflow }
        try control.account(192)
        let index = nodes.count
        nodes.append(.init(id: nextID, kind: kind, span: token.span,
            tokenIndex: cursor, parentIndex: parent, memberIndex: nil))
        nextID += 1
        if let parent {
            let frameIndex = frames.count - 1
            if nodes[parent].kind == .object {
                guard let key = frames[frameIndex].key, let keyToken = frames[frameIndex].keyToken,
                      let colon = frames[frameIndex].colonToken else { throw failure("expectedObjectKey") }
                let memberIndex = members.count
                members.append(.init(key: key, keyTokenIndex: keyToken, colonTokenIndex: colon, valueNodeIndex: index))
                nodes[index].memberIndex = memberIndex
                nodes[parent].memberIndices.append(memberIndex)
                frames[frameIndex].state = 3
                frames[frameIndex].key = nil
            } else { frames[frameIndex].state = 1 }
            nodes[parent].childIndices.append(index)
            frames[frameIndex].lastChild = index
        }
        cursor += 1
        if kind == .object || kind == .array {
            try control.account(192)
            frames.append(.init(nodeIndex: index))
            maximumDepth = max(maximumDepth, frames.count)
        }
        return index
    }
    mutating func close() {
        let frame = frames.removeLast()
        nodes[frame.nodeIndex].span = .init(unchecked: nodes[frame.nodeIndex].span.lower, tokens[cursor].span.upper)
        cursor += 1
    }
    func failure(_ code: String) -> NativeDocumentFailure { .syntax(code: code, span: tokens[cursor].span) }
    func eof(_ code: String) -> NativeDocumentFailure {
        .syntax(code: code, span: .init(unchecked: source.count, source.count))
    }
}
