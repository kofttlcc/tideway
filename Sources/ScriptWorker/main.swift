import Foundation
import JavaScriptCore
import Darwin

// A dedicated process per invocation. No FileManager, shell, sockets, or management secrets exposed to JavaScript.
// The supervisor must impose deadline/RSS/output limits and terminate this process on synchronous loops.
func send(_ object: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { exit(70) }
    FileHandle.standardOutput.write(data + Data([10]))
}
func readLineFromParent() -> String? {
    var bytes = [UInt8](), byte: UInt8 = 0
    while bytes.count <= 32 * 1024 * 1024 {
        let n = Darwin.read(STDIN_FILENO, &byte, 1)
        if n == 0 { return nil }
        if n < 0 { if errno == EINTR { continue }; return nil }
        if byte == 10 { return String(bytes: bytes, encoding: .utf8) }
        bytes.append(byte)
    }
    return nil
}
func parse(_ line: String) -> [String: Any]? {
    guard let d = line.data(using: .utf8) else { return nil }
    return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
}

// MARK: - Async Function Unhandled-Rejection Instrumentation

private enum JSTokenKind: Equatable {
    case identifier(String)
    case number
    case string
    case templateFull
    case templateHead
    case templateMiddle
    case templateTail
    case regex
    case punct(String)
}

private struct JSToken {
    let kind: JSTokenKind
    let start: String.Index
    let end: String.Index
    let text: String
    let hadNewlineBefore: Bool
}

private func checkJSSyntax(_ script: String, in context: JSContext) -> Bool {
    guard let jsScript = JSStringCreateWithUTF8CString(script) else { return false }
    defer { JSStringRelease(jsScript) }
    return JSCheckScriptSyntax(context.jsGlobalContextRef, jsScript, nil, 1, nil)
}

private func isJSIdentStart(_ ch: Character) -> Bool {
    if ch == "_" || ch == "$" { return true }
    guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else { return ch.isLetter }
    let v = scalar.value
    if (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A) { return true }
    return v > 0x7F && ch.isLetter
}

private func isJSIdentCont(_ ch: Character) -> Bool {
    if isJSIdentStart(ch) { return true }
    return ch >= "0" && ch <= "9"
}

private func isJSNewline(_ ch: Character) -> Bool {
    ch == "\n" || ch == "\r" || ch == "\u{2028}" || ch == "\u{2029}"
}

private func scanTemplateSegment(
    in source: String,
    from startIdx: String.Index,
    isHead: Bool,
    hadNewlineBefore: Bool
) -> (JSToken, String.Index, openedExpr: Bool)? {
    var i = startIdx
    let end = source.endIndex
    if isHead {
        guard i < end, source[i] == "`" else { return nil }
        i = source.index(after: i)
    }
    while i < end {
        let ch = source[i]
        if ch == "\\" {
            i = source.index(after: i)
            if i < end { i = source.index(after: i) }
            continue
        }
        if ch == "`" {
            let tokEnd = source.index(after: i)
            let kind: JSTokenKind = isHead ? .templateFull : .templateTail
            return (JSToken(kind: kind, start: startIdx, end: tokEnd, text: String(source[startIdx..<tokEnd]), hadNewlineBefore: hadNewlineBefore), tokEnd, false)
        }
        if ch == "$" {
            let next = source.index(after: i)
            if next < end, source[next] == "{" {
                let tokEnd = source.index(after: next)
                let kind: JSTokenKind = isHead ? .templateHead : .templateMiddle
                return (JSToken(kind: kind, start: startIdx, end: tokEnd, text: String(source[startIdx..<tokEnd]), hadNewlineBefore: hadNewlineBefore), tokEnd, true)
            }
        }
        i = source.index(after: i)
    }
    return nil
}

private func tokenizeJS(_ source: String) -> [JSToken] {
    var tokens = [JSToken]()
    var braceStack = [Bool]() // true = template ${...} expression brace
    var parenStack = [Bool]() // true = control-flow condition paren (if/while/for/with)
    var canPrecedeRegex = true
    var i = source.startIndex
    let end = source.endIndex

    let regexPrecedingPuncts: Set<String> = [
        ";", ",", "(", "[", "{", ":", "?", "=", "=>", "!", "~", "+", "-", "*", "/", "%", "**",
        "&", "|", "^", "<", ">", "<=", ">=", "==", "!=", "===", "!==", "&&", "||", "??",
        "<<", ">>", ">>>", "+=", "-=", "*=", "/=", "%=", "**=", "&=", "|=", "^=", "<<=", ">>=", ">>>=",
        "&&=", "||=", "??=", "..."
    ]
    let regexPrecedingKeywords: Set<String> = [
        "return", "throw", "case", "else", "do", "typeof", "void", "delete", "in", "instanceof", "of", "yield", "await", "new"
    ]
    let controlConditionKeywords: Set<String> = ["if", "while", "for", "with"]
    let multiPuncts = [
        ">>>=", "===", "!==", ">>>", "<<=", ">>=", "**=", "&&=", "||=", "??=", "...",
        "=>", "++", "--", "&&", "||", "??", "==", "!=", "<=", ">=", "**", "<<", ">>",
        "+=", "-=", "*=", "/=", "%=", "&=", "|=", "^="
    ]

    while i < end {
        var hadNewline = false
        while i < end {
            let ch = source[i]
            if isJSNewline(ch) {
                hadNewline = true
                let next = source.index(after: i)
                if ch == "\r", next < end, source[next] == "\n" {
                    i = source.index(after: next)
                } else {
                    i = next
                }
                continue
            }
            if ch == " " || ch == "\t" || ch == "\u{0B}" || ch == "\u{0C}" || ch == "\u{FEFF}" {
                i = source.index(after: i)
                continue
            }
            if ch == "/" {
                let next = source.index(after: i)
                if next < end, source[next] == "/" {
                    i = source.index(after: next)
                    while i < end, !isJSNewline(source[i]) { i = source.index(after: i) }
                    continue
                }
                if next < end, source[next] == "*" {
                    i = source.index(after: next)
                    while i < end {
                        if isJSNewline(source[i]) { hadNewline = true }
                        if source[i] == "*" {
                            let afterStar = source.index(after: i)
                            if afterStar < end, source[afterStar] == "/" {
                                i = source.index(after: afterStar)
                                break
                            }
                        }
                        i = source.index(after: i)
                    }
                    continue
                }
            }
            break
        }
        guard i < end else { break }

        let tokStart = i
        let ch = source[i]

        // Template literal start
        if ch == "`" {
            if let (tok, nextIdx, opened) = scanTemplateSegment(in: source, from: tokStart, isHead: true, hadNewlineBefore: hadNewline) {
                tokens.append(tok)
                i = nextIdx
                if opened {
                    braceStack.append(true)
                    canPrecedeRegex = true
                } else {
                    canPrecedeRegex = false
                }
                continue
            }
        }

        // String literal
        if ch == "'" || ch == "\"" {
            let quote = ch
            i = source.index(after: i)
            while i < end {
                let c = source[i]
                i = source.index(after: i)
                if c == "\\" {
                    if i < end { i = source.index(after: i) }
                } else if c == quote {
                    break
                }
            }
            tokens.append(JSToken(kind: .string, start: tokStart, end: i, text: String(source[tokStart..<i]), hadNewlineBefore: hadNewline))
            canPrecedeRegex = false
            continue
        }

        // Regex literal
        if ch == "/", canPrecedeRegex {
            var j = source.index(after: i)
            var inClass = false
            var closed = false
            while j < end {
                let c = source[j]
                if isJSNewline(c) { break }
                j = source.index(after: j)
                if c == "\\" {
                    if j < end, !isJSNewline(source[j]) { j = source.index(after: j) }
                } else if c == "[" {
                    inClass = true
                } else if c == "]", inClass {
                    inClass = false
                } else if c == "/", !inClass {
                    closed = true
                    break
                }
            }
            if closed {
                while j < end, isJSIdentCont(source[j]) { j = source.index(after: j) }
                tokens.append(JSToken(kind: .regex, start: tokStart, end: j, text: String(source[tokStart..<j]), hadNewlineBefore: hadNewline))
                i = j
                canPrecedeRegex = false
                continue
            }
        }

        // Number literal
        let nextAfterDot = source.index(after: i)
        if (ch >= "0" && ch <= "9") || (ch == "." && nextAfterDot < end && source[nextAfterDot] >= "0" && source[nextAfterDot] <= "9") {
            while i < end {
                let c = source[i]
                if (c >= "0" && c <= "9") || (c >= "a" && c <= "z") || (c >= "A" && c <= "Z") || c == "." || c == "_" {
                    if (c == "e" || c == "E") {
                        let expNext = source.index(after: i)
                        if expNext < end, (source[expNext] == "+" || source[expNext] == "-") {
                            i = source.index(after: expNext)
                            continue
                        }
                    }
                    i = source.index(after: i)
                } else {
                    break
                }
            }
            tokens.append(JSToken(kind: .number, start: tokStart, end: i, text: String(source[tokStart..<i]), hadNewlineBefore: hadNewline))
            canPrecedeRegex = false
            continue
        }

        // Identifier / keyword
        if isJSIdentStart(ch) {
            i = source.index(after: i)
            while i < end, isJSIdentCont(source[i]) { i = source.index(after: i) }
            let text = String(source[tokStart..<i])
            tokens.append(JSToken(kind: .identifier(text), start: tokStart, end: i, text: text, hadNewlineBefore: hadNewline))
            canPrecedeRegex = regexPrecedingKeywords.contains(text)
            continue
        }

        // Closing brace may resume a template literal
        if ch == "}", let isTemplateBrace = braceStack.popLast(), isTemplateBrace {
            if let (tok, nextIdx, opened) = scanTemplateSegment(in: source, from: tokStart, isHead: false, hadNewlineBefore: hadNewline) {
                tokens.append(tok)
                i = nextIdx
                if opened {
                    braceStack.append(true)
                    canPrecedeRegex = true
                } else {
                    canPrecedeRegex = false
                }
                continue
            }
        }

        // Punctuation (watch out for `?.` followed by a digit like `x?.1:2`)
        var matchedPunct: String?
        if source[tokStart...].hasPrefix("?.") {
            let afterQDot = source.index(tokStart, offsetBy: 2)
            if afterQDot >= end || !(source[afterQDot] >= "0" && source[afterQDot] <= "9") {
                matchedPunct = "?."
            }
        }
        if matchedPunct == nil {
            for candidate in multiPuncts where source[tokStart...].hasPrefix(candidate) {
                matchedPunct = candidate
                break
            }
        }
        let punct = matchedPunct ?? String(ch)
        i = source.index(tokStart, offsetBy: punct.count)
        tokens.append(JSToken(kind: .punct(punct), start: tokStart, end: i, text: punct, hadNewlineBefore: hadNewline))

        if punct == "{" {
            braceStack.append(false)
        } else if punct == "(" {
            let prevIsControl = tokens.count >= 2 && {
                if case .identifier(let kw) = tokens[tokens.count - 2].kind {
                    return controlConditionKeywords.contains(kw)
                }
                return false
            }()
            parenStack.append(prevIsControl)
        } else if punct == ")" {
            let wasControl = parenStack.popLast() ?? false
            canPrecedeRegex = wasControl
            continue
        }
        canPrecedeRegex = regexPrecedingPuncts.contains(punct) || punct == "}"
    }

    return tokens
}

private func instrumentAsyncFunctions(_ source: String, in context: JSContext) -> String {
    guard source.contains("async") else { return source }
    guard checkJSSyntax(source, in: context) else { return source }

    let tokens = tokenizeJS(source)
    func matchCloseParen(from openIdx: Int) -> Int? {
        guard openIdx < tokens.count, tokens[openIdx].kind == .punct("(") else { return nil }
        var depth = 0
        for idx in openIdx..<tokens.count {
            if tokens[idx].kind == .punct("(") { depth += 1 }
            else if tokens[idx].kind == .punct(")") {
                depth -= 1
                if depth == 0 { return idx }
            }
        }
        return nil
    }
    func matchCloseBracket(from openIdx: Int) -> Int? {
        guard openIdx < tokens.count, tokens[openIdx].kind == .punct("[") else { return nil }
        var depth = 0
        for idx in openIdx..<tokens.count {
            if tokens[idx].kind == .punct("[") { depth += 1 }
            else if tokens[idx].kind == .punct("]") {
                depth -= 1
                if depth == 0 { return idx }
            }
        }
        return nil
    }
    func matchCloseBrace(from openIdx: Int) -> Int? {
        guard openIdx < tokens.count, tokens[openIdx].kind == .punct("{") else { return nil }
        var depth = 0
        for idx in openIdx..<tokens.count {
            switch tokens[idx].kind {
            case .punct("{"), .templateHead:
                depth += 1
            case .punct("}"), .templateTail:
                depth -= 1
                if depth == 0 { return idx }
            default:
                break
            }
        }
        return nil
    }

    let exprPrecedingPuncts: Set<String> = [
        "(", "[", ",", ":", "?", "=", "=>", "!", "~", "+", "-", "*", "/", "%", "**",
        "&", "|", "^", "<", ">", "<=", ">=", "==", "!=", "===", "!==", "&&", "||", "??",
        "<<", ">>", ">>>", "+=", "-=", "*=", "/=", "%=", "**=", "&=", "|=", "^=", "<<=", ">>=", ">>>=",
        "&&=", "||=", "??=", "..."
    ]
    let exprPrecedingKeywords: Set<String> = [
        "return", "throw", "yield", "await", "typeof", "void", "delete", "new", "case", "in", "instanceof", "of"
    ]
    let nonExprEndKeywords: Set<String> = [
        "return", "throw", "case", "else", "do", "typeof", "void", "delete", "in", "instanceof", "of", "yield", "await", "new"
    ]
    let continuingPuncts: Set<String> = [
        ".", "?.", "?", ":", "+", "-", "*", "/", "%", "**", "&", "|", "^", "&&", "||", "??",
        "==", "!=", "===", "!==", "<", ">", "<=", ">=", "<<", ">>", ">>>", "=", "+=", "-=", "*=", "/=",
        "%=", "**=", "&=", "|=", "^=", "<<=", ">>=", ">>>=", "&&=", "||=", "??="
    ]
    let continuingKeywords: Set<String> = ["in", "instanceof"]

    func isExpressionStartBefore(_ idx: Int) -> Bool {
        guard idx > 0 else { return false }
        switch tokens[idx - 1].kind {
        case .punct(let p): return exprPrecedingPuncts.contains(p)
        case .identifier(let kw): return exprPrecedingKeywords.contains(kw)
        default: return false
        }
    }
    func canEndExpression(_ token: JSToken) -> Bool {
        switch token.kind {
        case .number, .string, .templateFull, .templateTail, .regex: return true
        case .identifier(let id): return !nonExprEndKeywords.contains(id)
        case .punct(let p): return p == ")" || p == "]" || p == "}" || p == "++" || p == "--"
        case .templateHead, .templateMiddle: return false
        }
    }
    func canContinueAfterNewline(_ token: JSToken) -> Bool {
        switch token.kind {
        case .punct(let p): return continuingPuncts.contains(p)
        case .identifier(let id): return continuingKeywords.contains(id)
        default: return false
        }
    }
    func findAssignmentExpressionEnd(from startIdx: Int) -> Int {
        var paren = 0, bracket = 0, brace = 0
        var lastIdx = startIdx
        var idx = startIdx
        while idx < tokens.count {
            let tok = tokens[idx]
            if paren == 0 && bracket == 0 && brace == 0 {
                if case .punct(let p) = tok.kind, [";", ",", ")", "]", "}"].contains(p) {
                    return lastIdx
                }
                if idx > startIdx, tok.hadNewlineBefore, canEndExpression(tokens[idx - 1]), !canContinueAfterNewline(tok) {
                    return lastIdx
                }
            }
            switch tok.kind {
            case .punct("("): paren += 1
            case .punct(")"): if paren > 0 { paren -= 1 }
            case .punct("["): bracket += 1
            case .punct("]"): if bracket > 0 { bracket -= 1 }
            case .punct("{"), .templateHead: brace += 1
            case .punct("}"), .templateTail: if brace > 0 { brace -= 1 }
            default: break
            }
            lastIdx = idx
            idx += 1
        }
        return lastIdx
    }

    struct SpanReplacement {
        let start: String.Index
        let end: String.Index
        let text: String
    }
    var replacements = [SpanReplacement]()
    var prefixes = [(index: String.Index, order: Int, text: String)]()
    var suffixes = [(index: String.Index, order: Int, text: String)]()
    var orderSeq = 0

    for i in tokens.indices {
        guard case .identifier("async") = tokens[i].kind else { continue }
        if i > 0 {
            switch tokens[i - 1].kind {
            case .punct("."), .punct("?."), .identifier("function"): continue
            default: break
            }
        }
        guard i + 1 < tokens.count, !tokens[i + 1].hadNewlineBefore else { continue }

        // 1. async function [name](...) { ... }
        if case .identifier("function") = tokens[i + 1].kind {
            if i + 2 < tokens.count, tokens[i + 2].kind == .punct("*") { continue }
            var nameIdx: Int?
            var cursor = i + 2
            if cursor < tokens.count, case .identifier = tokens[cursor].kind {
                nameIdx = cursor
                cursor += 1
            }
            guard let closeParen = matchCloseParen(from: cursor),
                  closeParen + 1 < tokens.count,
                  let closeBrace = matchCloseBrace(from: closeParen + 1) else { continue }

            orderSeq += 1
            let ord = orderSeq
            if let nameIdx, !isExpressionStartBefore(i) {
                let name = tokens[nameIdx].text
                replacements.append(SpanReplacement(
                    start: tokens[i].start,
                    end: tokens[nameIdx].end,
                    text: "function \(name)(...__tideway_args) { return __tidewayWrapAsync(async function \(name)"
                ))
                suffixes.append((tokens[closeBrace].end, ord, ").apply(this, __tideway_args); }"))
            } else {
                prefixes.append((tokens[i].start, ord, "__tidewayWrapAsync("))
                suffixes.append((tokens[closeBrace].end, ord, ")"))
            }
            continue
        }

        // 2. async (params) => body
        if tokens[i + 1].kind == .punct("("),
           let closeParen = matchCloseParen(from: i + 1),
           closeParen + 1 < tokens.count,
           !tokens[closeParen + 1].hadNewlineBefore,
           tokens[closeParen + 1].kind == .punct("=>") {
            let bodyStart = closeParen + 2
            guard bodyStart < tokens.count else { continue }
            let endIdx: Int
            if tokens[bodyStart].kind == .punct("{") {
                guard let closeBrace = matchCloseBrace(from: bodyStart) else { continue }
                endIdx = closeBrace
            } else {
                endIdx = findAssignmentExpressionEnd(from: bodyStart)
            }
            orderSeq += 1
            let ord = orderSeq
            prefixes.append((tokens[i].start, ord, "__tidewayWrapAsync("))
            suffixes.append((tokens[endIdx].end, ord, ")"))
            continue
        }

        // 3. async ident => body
        if case .identifier = tokens[i + 1].kind,
           i + 2 < tokens.count,
           !tokens[i + 2].hadNewlineBefore,
           tokens[i + 2].kind == .punct("=>") {
            let bodyStart = i + 3
            guard bodyStart < tokens.count else { continue }
            let endIdx: Int
            if tokens[bodyStart].kind == .punct("{") {
                guard let closeBrace = matchCloseBrace(from: bodyStart) else { continue }
                endIdx = closeBrace
            } else {
                endIdx = findAssignmentExpressionEnd(from: bodyStart)
            }
            orderSeq += 1
            let ord = orderSeq
            prefixes.append((tokens[i].start, ord, "__tidewayWrapAsync("))
            suffixes.append((tokens[endIdx].end, ord, ")"))
            continue
        }

        // 4. Object / class async method: async name(...) { ... } / async [expr](...) { ... }
        let nameEndIdx: Int?
        switch tokens[i + 1].kind {
        case .identifier, .string, .number:
            nameEndIdx = i + 1
        case .punct("["):
            nameEndIdx = matchCloseBracket(from: i + 1)
        default:
            nameEndIdx = nil
        }
        if let nameEndIdx,
           let closeParen = matchCloseParen(from: nameEndIdx + 1),
           closeParen + 1 < tokens.count,
           let closeBrace = matchCloseBrace(from: closeParen + 1) {
            orderSeq += 1
            let ord = orderSeq
            replacements.append(SpanReplacement(start: tokens[i].start, end: tokens[i + 1].start, text: ""))
            prefixes.append((tokens[closeParen + 1].end, ord, " return __tidewayWrapAsyncPromise((async () => {"))
            suffixes.append((tokens[closeBrace].start, ord, " })()); "))
        }
    }

    guard !replacements.isEmpty || !prefixes.isEmpty || !suffixes.isEmpty else { return source }

    var prefixMap = [String.Index: [(Int, String)]]()
    for item in prefixes { prefixMap[item.index, default: []].append((item.order, item.text)) }
    var suffixMap = [String.Index: [(Int, String)]]()
    for item in suffixes { suffixMap[item.index, default: []].append((item.order, item.text)) }
    var replaceMap = [String.Index: SpanReplacement]()
    for item in replacements { replaceMap[item.start] = item }

    var points = Set<String.Index>()
    points.insert(source.startIndex)
    points.insert(source.endIndex)
    for item in replacements { points.insert(item.start); points.insert(item.end) }
    for item in prefixes { points.insert(item.index) }
    for item in suffixes { points.insert(item.index) }

    var out = ""
    out.reserveCapacity(source.count + 256)
    var cursor = source.startIndex
    for pos in points.sorted() {
        if cursor < pos {
            out += source[cursor..<pos]
            cursor = pos
        }
        if let suffs = suffixMap[pos] {
            for (_, text) in suffs.sorted(by: { $0.0 > $1.0 }) { out += text }
        }
        if let prefs = prefixMap[pos] {
            for (_, text) in prefs.sorted(by: { $0.0 < $1.0 }) { out += text }
        }
        if let rep = replaceMap[pos], cursor == pos {
            out += rep.text
            cursor = rep.end
        }
    }
    if cursor < source.endIndex {
        out += source[cursor..<source.endIndex]
    }
    return checkJSSyntax(out, in: context) ? out : source
}

// MARK: - Main Worker Entry

guard geteuid() != 0 else { send(["type": "fatal", "code": "root-worker-forbidden"]); exit(77) }
guard let line = readLineFromParent(), let request = parse(line),
      let source = request["source"] as? String, let globals = request["globals"] as? [String: Any],
      source.utf8.count <= 4 * 1024 * 1024 else { send(["type":"fatal", "code":"invalid-run"]); exit(65) }
// Only the package-private native supervisor opts in; other callers retain the legacy log limit.
let nativeFullLogs = (request["nativeFullLogs"] as? NSNumber).map {
    CFGetTypeID($0) == CFBooleanGetTypeID() && $0.boolValue
} ?? false
guard let context = JSContext() else { exit(70) }
if #available(macOS 13.3, *) { context.isInspectable = false }
var ended = false, failed = false, sequence = 0
var inbox = [[String: Any]]()
var timers = [(id: Int, due: UInt64, callback: JSValue)]()
var timerSequence = 0
let start = DispatchTime.now().uptimeNanoseconds
context.exceptionHandler = { _, _ in
    // Exception text can contain secrets from script arguments or URLs.
    if !ended { failed = true; ended = true; send(["type":"exception", "code":"script-exception"]) }
}
let unhandledRejection: @convention(block) () -> Void = {
    if !ended { failed = true; ended = true; send(["type":"exception", "code":"script-unhandled-rejection"]) }
}
let log: @convention(block) (String) -> Void = { value in
    if !ended { send(["type":"log", "message":nativeFullLogs ? value : String(value.prefix(12000))]) }
}
let done: @convention(block) (String) -> Void = { value in
    if !ended { ended = true; send(["type":"done", "json":value]) }
}
let rpc: @convention(block) (String) -> String = { text in
    guard !ended, let body = parse(text) else { return "{\"error\":\"run-ended\"}" }
    sequence += 1; let id = sequence
    send(["type":"rpc", "id":id, "body":body])
    while let line = readLineFromParent(), let response = parse(line) {
        if response["type"] as? String == "reply", response["id"] as? Int == id {
            let data = (try? JSONSerialization.data(withJSONObject: response["body"] ?? [:], options: [.fragmentsAllowed])) ?? Data("null".utf8)
            return String(decoding: data, as: UTF8.self)
        }
        inbox.append(response)
        if inbox.count > 1024 { ended = true; return "{\"error\":\"inbox-limit\"}" }
    }
    ended = true
    return "{\"error\":\"broker-disconnected\"}"
}
let timer: @convention(block) (JSValue, Double) -> Int = { callback, milliseconds in
    guard !ended, milliseconds.isFinite, milliseconds >= 0, milliseconds <= 300000, timers.count < 4096 else { return -1 }
    timerSequence += 1
    timers.append((timerSequence, DispatchTime.now().uptimeNanoseconds + UInt64(milliseconds * 1_000_000), callback))
    return timerSequence
}
context.setObject(log, forKeyedSubscript: "__log" as NSString)
context.setObject(done, forKeyedSubscript: "__done" as NSString)
context.setObject(rpc, forKeyedSubscript: "__rpc" as NSString)
context.setObject(timer, forKeyedSubscript: "__timer" as NSString)
context.setObject(unhandledRejection, forKeyedSubscript: "__unhandledRejection" as NSString)
context.setObject(["system": "macOS", "language": "zh-Hant", "compatibility": "Tideway Tideway native/JSC"], forKeyedSubscript: "$environment" as NSString)
for (key, value) in globals {
    guard ["$argument", "$script", "$network", "$event", "$input", "$trigger", "$cronexp", "$environment"].contains(key) else { continue }
    context.setObject(value, forKeyedSubscript: key as NSString)
}
context.evaluateScript(#"""
(function () {
  "use strict";
  const hostLog = __log, hostDone = __done, hostRPC = __rpc, hostTimer = __timer, hostUnhandledRejection = __unhandledRejection;
  delete globalThis.__log; delete globalThis.__done; delete globalThis.__rpc; delete globalThis.__timer; delete globalThis.__unhandledRejection;
  let complete = false, callbacks = new Map();
  const notificationContext = !!(globalThis.$event && $event.name === "notification");

  // Track unhandled Promise rejections in JS (JSC public headers lack JSGlobalContextSetUnhandledRejectionCallback).
  const OrigPromise = globalThis.Promise;
  const origThen = OrigPromise.prototype.then;
  const origReject = OrigPromise.reject;
  const origResolve = OrigPromise.resolve;
  const origFinally = OrigPromise.prototype.finally;
  const rawOf = new WeakMap(), handled = new WeakSet(), unhandled = new Set();
  function markHandled(p) {
    const r = rawOf.get(p) || p;
    if (r && (typeof r === "object" || typeof r === "function")) {
      handled.add(r);
      unhandled.delete(r);
    }
  }
  function markUnhandled(p) {
    const r = rawOf.get(p) || p;
    if (r && (typeof r === "object" || typeof r === "function") && !handled.has(r)) {
      unhandled.add(r);
    }
  }
  function wrapPromise(raw) {
    if (rawOf.has(raw)) return raw;
    const px = new Proxy(raw, {
      get(t, p) {
        if (p === "then") return function (onF, onR) { return trackedThen(t, onF, onR); };
        if (p === "catch") return function (onR) { return trackedThen(t, undefined, onR); };
        if (p === "finally") return function (onFinally) { return origFinally.call(px, onFinally); };
        if (p === "constructor") return TrackedPromise;
        const v = Reflect.get(t, p, t);
        return typeof v === "function" ? v.bind(t) : v;
      }
    });
    rawOf.set(px, raw);
    return px;
  }
  function adoptReturn(ret, childRaw) {
    if (ret && (typeof ret === "object" || typeof ret === "function")) {
      const rr = rawOf.get(ret) || ret;
      if (unhandled.has(rr)) {
        markHandled(rr);
        if (childRaw) markUnhandled(childRaw);
      } else if (rr instanceof OrigPromise) {
        markHandled(rr);
        origThen.call(rr, undefined, function () {
          if (childRaw) markUnhandled(childRaw);
        });
      }
    }
    return ret;
  }
  function trackedThen(rawThis, onFulfilled, onRejected) {
    if (!(rawThis instanceof OrigPromise)) return origThen.call(rawThis, onFulfilled, onRejected);
    markHandled(rawThis);
    let childRaw;
    const wf = typeof onFulfilled === "function"
      ? function (v) {
          try { return adoptReturn(onFulfilled.call(this, v), childRaw); }
          catch (e) { if (childRaw) markUnhandled(childRaw); throw e; }
        }
      : onFulfilled;
    const wr = function (r) {
      if (typeof onRejected === "function") {
        try { return adoptReturn(onRejected.call(this, r), childRaw); }
        catch (e) { if (childRaw) markUnhandled(childRaw); throw e; }
      }
      if (childRaw) markUnhandled(childRaw);
      throw r;
    };
    childRaw = origThen.call(rawThis, wf, wr);
    return wrapPromise(childRaw);
  }
  OrigPromise.prototype.then = function (onF, onR) {
    return trackedThen(rawOf.get(this) || this, onF, onR);
  };
  const TrackedPromise = new Proxy(OrigPromise, {
    get(t, p, receiver) {
      if (p === "reject") {
        return function (r) {
          if (this === TrackedPromise) {
            const raw = origReject.call(OrigPromise, r);
            markUnhandled(raw);
            return wrapPromise(raw);
          }
          return origReject.call(this, r);
        };
      }
      if (p === "resolve") {
        return function (v) {
          if (this === TrackedPromise) {
            if (rawOf.has(v) && v.constructor === TrackedPromise) return v;
            return wrapPromise(origResolve.call(OrigPromise, v));
          }
          return origResolve.call(this, v);
        };
      }
      return Reflect.get(t, p, receiver);
    },
    construct(t, args, nt) {
      const executor = args[0];
      if (typeof executor !== "function") return Reflect.construct(t, args, nt);
      let rejected = false, instance;
      const raw = Reflect.construct(t, [(res, rej) => {
        try {
          executor(res, r => {
            rejected = true;
            if (instance) markUnhandled(instance);
            rej(r);
          });
        } catch (e) {
          rejected = true;
          if (instance) markUnhandled(instance);
          rej(e);
        }
      }], nt === TrackedPromise ? t : nt);
      instance = raw;
      if (rejected) markUnhandled(raw);
      return nt === TrackedPromise ? wrapPromise(raw) : raw;
    }
  });
  Object.defineProperty(OrigPromise.prototype, "constructor", { value: TrackedPromise, writable: true, configurable: true });
  globalThis.Promise = TrackedPromise;

  function wrapAsyncPromise(raw) {
    if (!(raw instanceof OrigPromise)) return raw;
    if (rawOf.has(raw)) return raw;
    origThen.call(raw, undefined, function () {
      markUnhandled(raw);
    });
    return wrapPromise(raw);
  }
  function wrapAsync(fn) {
    if (typeof fn !== "function") return fn;
    return function (...args) {
      return wrapAsyncPromise(fn.apply(this, args));
    };
  }
  Object.defineProperty(globalThis, "__tidewayWrapAsyncPromise", { value: wrapAsyncPromise, writable: false, enumerable: false, configurable: false });
  Object.defineProperty(globalThis, "__tidewayWrapAsync", { value: wrapAsync, writable: false, enumerable: false, configurable: false });

  globalThis.__checkUnhandledRejections = function () {
    if (!complete && unhandled.size > 0) {
      unhandled.clear();
      complete = true;
      callbacks.clear();
      hostUnhandledRejection();
    }
  };

  function callRaw(body) {
    if (complete) throw new Error("run-ended");
    return JSON.parse(hostRPC(JSON.stringify(body)));
  }
  function call(body) {
    const result = callRaw(body);
    if (result && result.error) throw new Error(result.error);
    return result;
  }
  function normalizeResponse(resp) {
    if (!resp || typeof resp !== "object") return resp || null;
    const code = resp.statusCode !== undefined ? resp.statusCode : resp.status;
    const status = resp.status !== undefined ? resp.status : resp.statusCode;
    return Object.assign({}, resp, {status: status, statusCode: code});
  }
  globalThis.console = Object.freeze({log: (...v) => { if (!complete) hostLog(v.map(String).join(" ")); }});
  globalThis.$done = function (value) {
    if (complete) return;
    let json = JSON.stringify(value === undefined ? null : value);
    complete = true; callbacks.clear(); unhandled.clear(); hostDone(json);
  };
  globalThis.setTimeout = function (fn, delay) {
    if (typeof fn !== "function") throw new Error("unsupported-timer-callback");
    const id = hostTimer(fn, Number(delay || 0));
    if (id < 0) throw new Error("timer-limit");
    return id;
  };
  globalThis.$persistentStore = Object.freeze({
    read: key => {
      const result = callRaw({op:"store.read", key:key === undefined ? null : key});
      if (result && result.error) {
        if (result.code === "storageIO") return null;
        throw new Error(result.error);
      }
      return result.value;
    },
    write: (value, key) => {
      const result = callRaw({op:"store.write", value:value === undefined ? null : value, key:key === undefined ? null : key});
      if (result && result.error) {
        if (result.code === "storageIO") return false;
        throw new Error(result.error);
      }
      return result.ok;
    }
  });
  globalThis.$notification = Object.freeze({post: (title, subtitle, body, options, ...extra) => {
    if (notificationContext) throw new Error("notification-loop");
    if (extra.some(value => value !== undefined)) throw new Error("unsupported-notification-options");
    if (options !== undefined && options !== null && (typeof options !== "object" || Array.isArray(options))) {
      throw new Error("unsupported-notification-options");
    }
    const request = {op:"notify"};
    if (title !== undefined && title !== null) request.title = String(title);
    if (subtitle !== undefined && subtitle !== null) request.subtitle = String(subtitle);
    if (body !== undefined && body !== null) request.body = String(body);
    return call(request);
  }});
  const client = {};
  for (const method of ["get","post","put","delete","head","options","patch"]) {
    client[method] = (options, callback) => {
      if (typeof callback !== "function") throw new Error("callback-required");
      try {
        const result = call({op:"http.start", method, options:typeof options === "string" ? {url:options} : options});
        callbacks.set(result.requestID, callback);
      } catch (err) {
        const message = String((err && err.message) || err);
        const notify = () => { if (!complete) callback(message, null, null); };
        try {
          if (typeof setTimeout === "function") setTimeout(notify, 0);
          else Promise.resolve().then(notify);
        } catch (_) {
          Promise.resolve().then(notify);
        }
      }
    };
  }
  globalThis.$httpClient = Object.freeze(client);
  globalThis.$utils = Object.freeze({});
  globalThis.__deliver = function (event) {
    if (complete) return;
    const callback = callbacks.get(event.requestID);
    if (callback) {
      callbacks.delete(event.requestID);
      if (event.type === "control.result") {
        if (event.error) throw new Error(event.error);
        callback(event.value);
      } else callback(event.error || null, normalizeResponse(event.response), event.data === undefined ? null : event.data);
    }
  };
  const tideway = Object.freeze({
    setSelectGroupPolicy: (group, policy) => !!call({op:"tideway.select",group:String(group),policy:String(policy)}).ok,
    selectGroupDetails: () => call({op:"tideway.groups"}).value,
    setOutboundMode: mode => !!call({op:"tideway.mode",mode:String(mode)}).ok,
    logbook: content => !!call({op:"tideway.logbook",content:String(content)}).ok,
    retestGroup: (group, callback) => {
      if (typeof callback !== "function") throw new Error("callback-required");
      const result = call({op:"tideway.retest",group:String(group)});
      callbacks.set(result.requestID, callback);
    }
  });
  globalThis.$tideway = new Proxy(tideway, {get: (target, key) => key in target ? target[key] : function () { throw new Error("unsupported-api:$tideway." + String(key)); }});
  globalThis.$httpAPI = function (method, path, bodyOrCallback, maybeCallback) {
    let body = bodyOrCallback;
    let callback = maybeCallback;
    if (typeof bodyOrCallback === "function" && maybeCallback === undefined) {
      callback = bodyOrCallback;
      body = null;
    }
    if (typeof callback !== "function") throw new Error("callback-required");
    const m = String(method || "GET").toUpperCase();
    const p = String(path || "");
    const defer = fn => {
      if (typeof setTimeout === "function") setTimeout(fn, 0);
      else Promise.resolve().then(fn);
    };
    defer(() => {
      try {
        if (m === "GET" && p === "/v1/policies") {
          const details = tideway.selectGroupDetails();
          callback(null, {status:200, statusCode:200}, JSON.stringify(details));
          return;
        }
        if (m === "POST" && p === "/v1/policies/select") {
          const payload = typeof body === "string" ? JSON.parse(body) : (body || {});
          const ok = tideway.setSelectGroupPolicy(payload.group_name || payload.group || "", payload.policy || "");
          callback(null, {status:200, statusCode:200}, JSON.stringify({ok:!!ok}));
          return;
        }
        if (m === "GET" && p === "/v1/outbound") {
          const details = tideway.selectGroupDetails();
          callback(null, {status:200, statusCode:200}, JSON.stringify({mode:(details && details.mode) || "rule", details}));
          return;
        }
        if (m === "POST" && p === "/v1/outbound") {
          const payload = typeof body === "string" ? JSON.parse(body) : (body || {});
          const ok = tideway.setOutboundMode(payload.mode || "");
          callback(null, {status:200, statusCode:200}, JSON.stringify({ok:!!ok}));
          return;
        }
      } catch (e) {
        callback({error:String((e && e.message) || e)}, null, null);
        return;
      }
      callback({error:"unsupported-http-api:" + m + " " + p}, null, null);
    });
  };
})();
"""#)
let deliver = context.objectForKeyedSubscript("__deliver")
let checkUnhandledRejections = context.objectForKeyedSubscript("__checkUnhandledRejections")
context.evaluateScript("delete globalThis.__deliver; delete globalThis.__checkUnhandledRejections")
let instrumentedSource = instrumentAsyncFunctions(source, in: context)
if !ended {
    context.evaluateScript(instrumentedSource, withSourceURL: URL(string: "tideway-script://selected-version"))
    if !ended { _ = checkUnhandledRejections?.call(withArguments: []) }
}
while !ended {
    // Parent events are consumed only on the JSC thread, never from a concurrent callback.
    var fd = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
    let ready = poll(&fd, 1, 5)
    if ready > 0 && (fd.revents & Int16(POLLIN)) != 0 {
        guard let line = readLineFromParent(), let response = parse(line) else { ended = true; failed = true; break }
        inbox.append(response)
    } else if ready > 0 && (fd.revents & Int16(POLLHUP | POLLERR)) != 0 { ended = true; failed = true; break }
    let events = inbox; inbox.removeAll(keepingCapacity: true)
    for event in events where !ended {
        if ["http.result","control.result"].contains(event["type"] as? String ?? "") {
            _ = deliver?.call(withArguments: [event])
        }
    }
    let now = DispatchTime.now().uptimeNanoseconds
    let due = timers.filter { $0.due <= now }
    timers.removeAll { $0.due <= now }
    for item in due where !ended { _ = item.callback.call(withArguments: []) }
    if !ended { _ = checkUnhandledRejections?.call(withArguments: []) }
}
timers.removeAll(); inbox.removeAll()
send(["type":"exit", "elapsedMs":Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000, "failed":failed])
exit(failed ? 1 : 0)
