import Foundation
import TidewayNativeDocument

struct ValidationSlot: Hashable, Sendable {let index:Int;let memberKey:Bool;init(_ index:Int,memberKey:Bool=false){self.index=index;self.memberKey=memberKey}}
struct DecimalCacheKey: Hashable {let schema:Bool;let index:Int}
final class ValidationValues {
    let instance:ValidationTree
    let schema:ValidationTree
    let control:ValidationControl
    var decimals:[DecimalCacheKey:ValidationDecimal]=[:]
    init(instance:ValidationTree,schema:ValidationTree,control:ValidationControl){self.instance=instance;self.schema=schema;self.control=control}
    func kind(_ slot:ValidationSlot)->NativeValueKind{slot.memberKey ? .string:instance.document.nodes[slot.index].kind}
    func string(_ slot:ValidationSlot)->NativeKeyIdentity?{slot.memberKey ? instance.document.members[slot.index].key:instance.strings[slot.index]}
    func node(_ slot:ValidationSlot)->Int{slot.memberKey ? instance.document.members[slot.index].valueNodeIndex:slot.index}
    func number(_ index:Int,schema:Bool=false)throws->ValidationDecimal{
        let key=DecimalCacheKey(schema:schema,index:index);if let cached=decimals[key]{return cached}
        let tree=schema ? self.schema:instance
        let value=try ValidationDecimal(tree.raw(index),control:control);decimals[key]=value;return value
    }
    /// Structural JSON equality, including decimal mathematical equality and codepoint strings.
    /// Returns nil when an object cannot be uniquely interpreted due to duplicate keys.
    func equal(_ slot:ValidationSlot,_ schemaIndex:Int)throws->Bool?{
        var stack=[(slot,schemaIndex)]
        while let (a,b)=stack.popLast(){try control.tick();let kind=kind(a),right=schema.document.nodes[b];if kind != right.kind{return false}
            switch kind{
            case .null:break
            case .bool:if instance.bool(a.index) != schema.bool(b){return false}
            case .string:if string(a) != schema.strings[b]{return false}
            case .number:if try number(a.index).compared(to:number(b,schema:true),control:control) != 0{return false}
            case .array:
                let left=instance.array(a.index),r=schema.array(b);if left.count != r.count{return false};try control.account(left.count*24)
                stack += zip(left,r).map{(.init($0.0),$0.1)}
            case .object:
                let left=instance.fields[a.index] ?? [:],r=schema.fields[b] ?? [:]
                if left.values.contains(where:{$0.count != 1}) || r.values.contains(where:{$0.count != 1}){return nil}
                if left.count != r.count{return false};try control.account(left.count*24)
                for (key,members)in left{try control.tick();guard let other=r[key]else{return false};stack.append((.init(instance.document.members[members[0]].valueNodeIndex),schema.document.members[other[0]].valueNodeIndex))}
            }
        };return true
    }
}
/// The two identical fixed patterns are a deterministic ECMAScript-compatible duration grammar.
/// Other patterns are explicitly unsupported, never reported as an invalid instance.
enum ValidationPattern {
    static let duration = "^[-+]?(((\\d+(\\.\\d*)?|\\.\\d+)(ns|us|µs|μs|ms|s|m|h|d))+|0)$"
    static func matches(_ pattern:String,value:NativeKeyIdentity,control:ValidationControl)throws->Bool?{
        guard NativeKeyIdentity(pattern)==NativeKeyIdentity(duration)else{return nil}
        let p=value.codePoints;try control.tick(p.count);if p.isEmpty{return false}
        var i=0;if p[0]==43 || p[0]==45{i=1};if i==p.count{return false}
        if p.count-i==1 && p[i]==48{return true}
        func digit(_ n:UInt32)->Bool{(48...57).contains(n)}
        while i<p.count {
            try control.tick();let start=i
            while i<p.count && digit(p[i]){try control.tick();i+=1}
            let before=i-start
            if i<p.count && p[i]==46 {i+=1;let fraction=i;while i<p.count && digit(p[i]){try control.tick();i+=1};if before==0 && i==fraction{return false}}
            else if before==0{return false}
            guard i<p.count else{return false}
            let unit=p[i];i+=1
            if [110,117,181,956].contains(unit){guard i<p.count && p[i]==115 else{return false};i+=1}
            else if unit==109{if i<p.count && p[i]==115{i+=1}}
            else if ![115,104,100].contains(unit){return false}
        };return true
    }
}
