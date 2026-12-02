import Foundation

/// Lossless concrete syntax tree: value spans permit leaf edits without reserializing comments or unknown keys.
public struct JSONCDocument: Sendable {
    public struct Node: Sendable {
        public enum Kind: Sendable { case object, array, string, number, bool, null }
        public let kind: Kind
        public let range: Range<Int>
        public let children: [String: Node]
        public let elements: [Node]
    }
    public let source: Data
    public let root: Node
    public init(_ source: Data) throws {
        guard source.count <= 16 * 1024 * 1024, String(data: source, encoding: .utf8) != nil else {
            throw TidewayError.invalid("JSONC size or UTF-8")
        }
        var parser = Parser(bytes: Array(source))
        root = try parser.value(depth: 0)
        try parser.trivia()
        guard parser.i == source.count else { throw TidewayError.invalid("trailing JSONC data at \(parser.i)") }
        self.source = source
    }
    public init(_ text: String) throws { try self.init(Data(text.utf8)) }
    public func node(at path: [String]) throws -> Node {
        var n = root
        for part in path {
            if n.kind == .array, let index = Int(part), n.elements.indices.contains(index) { n = n.elements[index] }
            else if let child = n.children[part] { n = child }
            else { throw TidewayError.invalid("missing JSONC path") }
        }
        return n
    }
    public func replacing(at path: [String], with replacement: String) throws -> Self {
        let target = try node(at: path)
        _ = try Self(replacement)
        var result = source
        result.replaceSubrange(target.range, with: replacement.utf8)
        return try Self(result)
    }
    public func jsonData() throws -> Data {
        // Copy only syntax tokens, preserving string bytes; strip comments and trailing commas.
        var p = Parser(bytes: Array(source)), result = [UInt8]()
        while p.i < p.bytes.count {
            try p.trivia()
            guard p.i < p.bytes.count else { break }
            if p.bytes[p.i] == 34 {
                let start = p.i; _ = try p.string(); result += p.bytes[start..<p.i]
            } else {
                let b = p.bytes[p.i]; p.i += 1
                if b == 44 {
                    var peek = p; try peek.trivia()
                    if peek.i < peek.bytes.count && [93, 125].contains(peek.bytes[peek.i]) { continue }
                }
                result.append(b)
            }
        }
        return Data(result)
    }
    private struct Parser {
        let bytes: [UInt8]
        var i = 0
        mutating func trivia() throws {
            while i < bytes.count {
                if [32,9,10,13].contains(bytes[i]) { i += 1; continue }
                guard bytes[i] == 47 && i + 1 < bytes.count else { break }
                if bytes[i+1] == 47 {
                    i += 2; while i < bytes.count && bytes[i] != 10 { i += 1 }
                } else if bytes[i+1] == 42 {
                    i += 2
                    while i + 1 < bytes.count && !(bytes[i] == 42 && bytes[i+1] == 47) { i += 1 }
                    guard i + 1 < bytes.count else { throw TidewayError.invalid("unterminated comment") }
                    i += 2
                } else { break }
            }
        }
        mutating func string() throws -> String {
            let start = i; i += 1
            while i < bytes.count {
                if bytes[i] == 92 { i += 2; continue }
                if bytes[i] == 34 {
                    i += 1
                    return try JSONDecoder().decode(String.self, from: Data(bytes[start..<i]))
                }
                i += 1
            }
            throw TidewayError.invalid("unterminated string")
        }
        mutating func value(depth: Int) throws -> Node {
            guard depth <= 128 else { throw TidewayError.invalid("JSONC nesting exceeds 128") }
            try trivia(); let start = i
            guard i < bytes.count else { throw TidewayError.invalid("missing value") }
            var children = [String: Node](), elements = [Node]()
            let kind: Node.Kind
            switch bytes[i] {
            case 123, 91:
                let object = bytes[i] == 123, close: UInt8 = object ? 125 : 93
                kind = object ? .object : .array; i += 1; try trivia()
                while i < bytes.count && bytes[i] != close {
                    if object {
                        guard bytes[i] == 34 else { throw TidewayError.invalid("object key at \(i)") }
                        let key = try string(); try trivia()
                        guard children[key] == nil else { throw TidewayError.invalid("duplicate key \(key)") }
                        guard i < bytes.count && bytes[i] == 58 else { throw TidewayError.invalid("missing colon") }
                        i += 1; children[key] = try value(depth: depth + 1)
                    } else { elements.append(try value(depth: depth + 1)) }
                    try trivia()
                    guard i < bytes.count else { throw TidewayError.invalid("unclosed container") }
                    if bytes[i] == close { break }
                    guard bytes[i] == 44 else { throw TidewayError.invalid("missing comma") }
                    i += 1; try trivia()
                }
                guard i < bytes.count && bytes[i] == close else { throw TidewayError.invalid("unclosed container") }
                i += 1
            case 34: kind = .string; _ = try string()
            default:
                while i < bytes.count && ![32,9,10,13,44,93,125,47].contains(bytes[i]) { i += 1 }
                let token = String(decoding: bytes[start..<i], as: UTF8.self)
                if token == "null" { kind = .null }
                else if token == "true" || token == "false" { kind = .bool }
                else {
                    guard token.range(of: #"^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?$"#, options: .regularExpression) != nil else {
                        throw TidewayError.invalid("invalid primitive at \(start)")
                    }
                    kind = .number
                }
            }
            return Node(kind: kind, range: start..<i, children: children, elements: elements)
        }
    }
}

public enum RevisionMerge {
    public struct Conflict: Equatable, Sendable { public let base: Data; public let local: Data; public let external: Data }
    public enum Result: Sendable { case merged(Data), conflict(Conflict) }
    /// Safe initial three-way merge. Different edits are retained as a conflict until structural merge exists.
    public static func merge(base: Data, local: Data, external: Data) -> Result {
        if local == external || external == base { return .merged(local) }
        if local == base { return .merged(external) }
        return .conflict(Conflict(base: base, local: local, external: external))
    }
}
