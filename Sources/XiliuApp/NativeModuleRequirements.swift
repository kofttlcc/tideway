import Foundation
import Darwin

struct NativeModuleEnvironment:Sendable {
    enum Value:Sendable {case string(String),number(Double),unknown}
    let values:[String:Value]
    static var current:Self {
        var size=256;var model=[CChar](repeating:0,count:size)
        let known=sysctlbyname("hw.model",&model,&size,nil,0)==0
        return .init(values:["SYSTEM":.string("macOS"),"SYSTEM_VERSION":.string(ProcessInfo.processInfo.operatingSystemVersionString),
            "DEVICE_MODEL":known ? .string(String(cString:model)):.unknown,
            "LANGUAGE":Locale.preferredLanguages.first.map(Value.string) ?? .unknown,"CORE_VERSION":.unknown,"DEVICE_NAME":.unknown])
    }
}
enum NativeModuleCondition:String,Sendable {case allowed,denied,unknown,unsupported}
struct NativeModuleRequirement {
    private enum Token:Equatable {case word(String),text(String),number(Double),op(String),left,right,end}
    private var tokens:[Token],offset=0,depth=0
    private let environment:NativeModuleEnvironment
    static func evaluate(_ input:String,environment:NativeModuleEnvironment = .current)->NativeModuleCondition {
        do{var parser=try Self(input,environment:environment);let value=try parser.or();guard parser.peek == .end else{return .unsupported};return value}catch{return .unsupported}
    }
    private init(_ input:String,environment:NativeModuleEnvironment) throws {
        guard input.utf8.count<=2048 else{throw NativeProductFailure.message("requirement budget")};self.environment=environment
        var text=input.trimmingCharacters(in:.whitespaces)
        if text.count>=2,text.first=="\"",text.last=="\""{text=String(text.dropFirst().dropLast())}
        let chars=Array(text);var i=0,result:[Token]=[]
        while i<chars.count {
            let c=chars[i]
            if c.isWhitespace{i+=1;continue}
            if c=="("{result.append(.left);i+=1;continue};if c==")"{result.append(.right);i+=1;continue}
            if c=="'" {
                i+=1;var value="",closed=false
                while i<chars.count {let t=chars[i];i+=1;if t=="'"{closed=true;break};if t=="\\"{guard i<chars.count,["'","\\"].contains(chars[i]) else{throw NativeProductFailure.message("requirement escape")};value.append(chars[i]);i+=1}else{value.append(t)}}
                guard closed,value.utf8.count<=256 else{throw NativeProductFailure.message("requirement string")};result.append(.text(value));continue
            }
            if "=!><&|".contains(c) {
                var op=String(c);i+=1
                if i<chars.count,"=!><&|".contains(chars[i]){op.append(chars[i]);i+=1}
                guard ["=","==",">=","=>","<=","=<",">","<","!=","<>","!","&&","||"].contains(op) else{throw NativeProductFailure.message("requirement operator")};result.append(.op(op));continue
            }
            let start=i
            while i<chars.count && (chars[i].isLetter || chars[i].isNumber || "_.-".contains(chars[i])){i+=1}
            guard i>start else{throw NativeProductFailure.message("requirement token")}
            let value=String(chars[start..<i]);if let number=Double(value),number.isFinite{result.append(.number(number))}else{result.append(.word(value))}
        }
        tokens=result+[.end]
    }
    private var peek:Token{offset<tokens.count ? tokens[offset]:.end}
    private mutating func take()->Token{let t=peek;if offset<tokens.count-1{offset+=1};return t}
    private func isOperator(_ names:[String])->Bool {switch peek{case .word(let value),.op(let value):names.contains(value.uppercased());default:false}}
    private mutating func or() throws->NativeModuleCondition {
        var value=try and()
        while isOperator(["OR","||"]){_ = take();let next=try and();value = value == .allowed || next == .allowed ? .allowed:(value == .unknown || next == .unknown ? .unknown:.denied)}
        return value
    }
    private mutating func and() throws->NativeModuleCondition {
        var value=try unary()
        while isOperator(["AND","&&"]){_ = take();let next=try unary();value = value == .denied || next == .denied ? .denied:(value == .unknown || next == .unknown ? .unknown:.allowed)}
        return value
    }
    private mutating func unary() throws->NativeModuleCondition {
        depth+=1;defer{depth-=1};guard depth<=32 else{throw NativeProductFailure.message("requirement depth")}
        if isOperator(["NOT","!"]){_ = take();let value=try unary();return value == .unknown ? .unknown:(value == .allowed ? .denied:.allowed)}
        if peek == .left {_ = take();let value=try or();guard take() == .right else{throw NativeProductFailure.message("requirement parentheses")};return value}
        let lhs=try scalar(),op=take()
        let name:String;switch op{case .op(let v),.word(let v):name=v.uppercased();default:throw NativeProductFailure.message("requirement comparison")}
        guard ["=","==",">=","=>","<=","=<",">","<","!=","<>","BEGINSWITH","CONTAINS","ENDSWITH","LIKE","MATCHES"].contains(name) else{throw NativeProductFailure.message("requirement operator")}
        let rhs=try scalar()
        if case .unknown=lhs {return .unknown};if case .unknown=rhs {return .unknown}
        func truth(_ value:Bool)->NativeModuleCondition{value ? .allowed:.denied}
        switch (lhs,rhs) {
        case (.number(let a),.number(let b)):
            switch name{case "=","==":return truth(a==b);case "!=","<>":return truth(a != b);case ">":return truth(a>b);case "<":return truth(a<b);case ">=","=>":return truth(a>=b);case "<=","=<":return truth(a<=b);default:throw NativeProductFailure.message("requirement number operator")}
        case (.string(let a),.string(let b)):
            switch name {
            case "=","==":return truth(a==b);case "!=","<>":return truth(a != b);case ">":return truth(a>b);case "<":return truth(a<b);case ">=","=>":return truth(a>=b);case "<=","=<":return truth(a<=b)
            case "BEGINSWITH":return truth(a.hasPrefix(b));case "CONTAINS":return truth(a.contains(b));case "ENDSWITH":return truth(a.hasSuffix(b))
            case "LIKE":return truth(Self.glob(b,a))
            case "MATCHES":return truth(try regex(b,a))
            default:throw NativeProductFailure.message("requirement string operator")
            }
        default:throw NativeProductFailure.message("requirement type mismatch")
        }
    }
    private mutating func scalar() throws->NativeModuleEnvironment.Value {
        switch take(){case .text(let value):return .string(value);case .number(let value):return .number(value);case .word(let name):return environment.values[name] ?? .unknown;default:throw NativeProductFailure.message("requirement value")}
    }
    // LIKE uses a bounded dynamic program, not a backtracking regex.
    private static func glob(_ pattern:String,_ value:String)->Bool {
        let p=Array(pattern),v=Array(value);var row=[Bool](repeating:false,count:v.count+1);row[0]=true
        for c in p {var next=[Bool](repeating:false,count:v.count+1);if c=="*"{next[0]=row[0]}
            for i in v.indices{next[i+1]=c=="*" ? (row[i+1] || next[i]):(row[i] && (c=="?" || c==v[i]))};row=next}
        return row[v.count]
    }
    private func regex(_ pattern:String,_ value:String) throws->Bool {
        // Finite MATCHES policy: no groups, alternatives, repeats in braces or
        // backreferences, and at most one optional/unbounded quantifier. Other
        // grammar remains visible as unsupported; no synchronous ReDoS path.
        guard pattern.utf8.count<=128,value.utf8.count<=256,
              !pattern.contains(where:{"()|{}".contains($0)}),pattern.filter({"*+?".contains($0)}).count<=1,
              pattern.range(of:#"\\[1-9]"#,options:.regularExpression)==nil else{throw NativeProductFailure.message("MATCHES 超出有限可用語法")}
        let expression=try NSRegularExpression(pattern:pattern)
        return expression.firstMatch(in:value,range:NSRange(value.startIndex...,in:value))?.range==NSRange(value.startIndex...,in:value)
    }
}
