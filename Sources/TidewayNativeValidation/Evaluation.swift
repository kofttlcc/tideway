import Foundation
import TidewayNativeDocument

enum ValidationTruth: Sendable {case yes,no,unknown}
struct ValidationIssue: Sendable {let code:String;let kind:NativeValidationEvidenceKind;let missing:NativeKeyIdentity?;init(_ code:String,kind:NativeValidationEvidenceKind = .schema,missing:NativeKeyIdentity?=nil){self.code=code;self.kind=kind;self.missing=missing}}
struct ValidationUse: Sendable {let slot:ValidationSlot;let kind:NativeKeyIdentity;let schemaPointer:String}
struct ValidationPair: Hashable {let schema:Int;let slot:ValidationSlot}
enum ValidationRole {case ref,all,any,one,property(NativeKeyIdentity),additional(NativeKeyIdentity),name,item,unevaluated(NativeKeyIdentity)}
struct ValidationJob {let schema:Int;let slot:ValidationSlot;let role:ValidationRole}
struct ValidationRecord: Sendable {
    let schema:Int;let slot:ValidationSlot;let truth:ValidationTruth;let issues:[ValidationIssue];let children:[Int]
    let evaluated:Set<NativeKeyIdentity>;let incompleteAnnotations:Bool;let uses:[ValidationUse]
}
struct ValidationFrame {
    let pair:ValidationPair
    var truth:ValidationTruth = .yes
    var issues:[ValidationIssue]=[]
    var jobs:[ValidationJob]=[]
    var childIDs:[Int]=[]
    var cursor=0
    var evaluated:Set<NativeKeyIdentity>=[]
    var annotationsIncomplete=false
    var uses:[ValidationUse]=[]
    var stage=0
}
final class ValidationEvaluator {
    let context:NativeValidationContext;let values:ValidationValues;let control:ValidationControl
    var records:[ValidationRecord]=[];var memo:[ValidationPair:Int]=[:];var active:Set<ValidationPair>=[]
    init(context:NativeValidationContext,values:ValidationValues,control:ValidationControl){self.context=context;self.values=values;self.control=control}
    func evaluate()throws->Int{
        var stack=[ValidationFrame(pair:.init(schema:context.root,slot:.init(values.instance.document.rootIndex)))]
        while !stack.isEmpty {
            try control.tick();let last=stack.count-1
            if stack[last].stage==0 {
                try control.account(384);active.insert(stack[last].pair)
                try enter(&stack[last]);stack[last].stage=1
            }
            if stack[last].cursor<stack[last].jobs.count {
                let job=stack[last].jobs[stack[last].cursor];let pair=ValidationPair(schema:job.schema,slot:job.slot)
                if let completed=memo[pair]{stack[last].childIDs.append(completed);stack[last].cursor+=1;continue}
                if active.contains(pair){
                    try control.account(192)
                    let id=records.count;records.append(.init(schema:pair.schema,slot:pair.slot,truth:.unknown,issues:[.init("validator.recursiveSameLocation",kind:.validatorLimitation)],children:[],evaluated:[],incompleteAnnotations:true,uses:[]))
                    stack[last].childIDs.append(id);stack[last].cursor+=1;continue
                }
                stack.append(.init(pair:pair));continue
            }
            if stack[last].stage==1 {
                try combine(&stack[last]);stack[last].stage=2
                if let s=context.schemas[stack[last].pair.schema],let unevaluated=s.keywords["unevaluatedProperties"],values.kind(stack[last].pair.slot) == .object {
                    let slot=stack[last].pair.slot
                    if stack[last].annotationsIncomplete {
                        if stack[last].truth != .no{stack[last].truth = .unknown};stack[last].issues.append(.init("validator.evaluatedPropertiesUnknown",kind:.validatorLimitation))
                    }else{
                        for m in values.instance.document.nodes[slot.index].memberIndices {
                            try control.tick();let member=values.instance.document.members[m]
                            if !stack[last].evaluated.contains(member.key){stack[last].jobs.append(.init(schema:unevaluated,slot:.init(member.valueNodeIndex),role:.unevaluated(member.key)))}
                        }
                        if stack[last].cursor<stack[last].jobs.count{continue}
                    }
                }
            }
            try finishUnevaluated(&stack[last])
            let frame=stack.removeLast();active.remove(frame.pair)
            let id=records.count;try control.account(192+frame.childIDs.count*8+frame.evaluated.count*32+frame.uses.count*48)
            records.append(.init(schema:frame.pair.schema,slot:frame.pair.slot,truth:frame.truth,issues:frame.issues,children:frame.childIDs,
                evaluated:frame.truth == .yes ? frame.evaluated:[],incompleteAnnotations:frame.annotationsIncomplete || frame.truth == .unknown,uses:frame.uses))
            memo[frame.pair]=id
            if stack.isEmpty{return id}
            stack[stack.count-1].childIDs.append(id);stack[stack.count-1].cursor+=1
        };throw NativeValidationFailure.invalidSchema
    }
    func fail(_ f:inout ValidationFrame,_ code:String,kind:NativeValidationEvidenceKind = .schema,missing:NativeKeyIdentity?=nil){f.truth = .no;f.issues.append(.init(code,kind:kind,missing:missing))}
    func unknown(_ f:inout ValidationFrame,_ code:String,kind:NativeValidationEvidenceKind = .validatorLimitation){if f.truth != .no{f.truth = .unknown};f.issues.append(.init(code,kind:kind))}
    func enter(_ f:inout ValidationFrame)throws{
        guard let s=context.schemas[f.pair.schema]else{throw NativeValidationFailure.invalidSchema}
        let slot=f.pair.slot,kind=values.kind(slot),tree=context.schemaTree
        if let b=s.boolean{if !b{fail(&f,"schema.false")};return}
        if !s.limits.isEmpty{unknown(&f,"validator.keywordUnsupported")}
        if s.refUnavailable{unknown(&f,"validator.referenceUnavailable")}
        if kind == .object,values.instance.fields[slot.index]?.values.contains(where:{$0.count>1}) == true {
            unknown(&f,"document.duplicateKey",kind:.documentAmbiguity);return
        }
        if !s.types.isEmpty {
            var accepted=false
            for t in s.types{try control.tick();switch t {
            case "integer":if kind == .number {if try values.number(slot.index).isInteger(control:control){accepted=true}}
            case "number":if kind == .number{accepted=true}
            case "object":if kind == .object{accepted=true}
            case "array":if kind == .array{accepted=true}
            case "string":if kind == .string{accepted=true}
            case "boolean":if kind == .bool{accepted=true}
            case "null":if kind == .null{accepted=true}
            default:unknown(&f,"validator.typeUnsupported")
            }}
            if !accepted{fail(&f,"schema.type")}
        }
        if let c=s.keywords["const"]{let equals=try values.equal(slot,c);if equals==false{fail(&f,"schema.const")}else if equals==nil{unknown(&f,"document.equalityAmbiguous",kind:.documentAmbiguity)}}
        if let e=s.keywords["enum"] {
            var accepted=false,ambiguous=false
            for v in tree.array(e){try control.tick();let equals=try values.equal(slot,v);if equals==true{accepted=true;break};if equals==nil{ambiguous=true}}
            if !accepted{if ambiguous{unknown(&f,"document.equalityAmbiguous",kind:.documentAmbiguity)}else{fail(&f,"schema.enum")}}
        }
        if kind == .number{
            if let minimum=s.keywords["minimum"],try values.number(slot.index).compared(to:values.number(minimum,schema:true),control:control)<0{fail(&f,"schema.minimum")}
            if let maximum=s.keywords["maximum"],try values.number(slot.index).compared(to:values.number(maximum,schema:true),control:control)>0{fail(&f,"schema.maximum")}
        }
        if kind == .string,let pattern=s.keywords["pattern"],let token=tree.scalar(pattern),let string=values.string(slot){let matches=try ValidationPattern.matches(token,value:string,control:control);if matches==false{fail(&f,"schema.pattern")}else if matches==nil{unknown(&f,"validator.patternUnsupported")}}
        if let target=s.ref{f.jobs.append(.init(schema:target,slot:slot,role:.ref))}
        for (key,role)in [("allOf",ValidationRole.all),("anyOf",.any),("oneOf",.one)]{
            if let i=s.keywords[key]{for child in tree.array(i){try control.tick();f.jobs.append(.init(schema:child,slot:slot,role:role))}}
        }
        if kind == .object {
            let members=values.instance.document.nodes[slot.index].memberIndices,fields=values.instance.fields[slot.index] ?? [:]
            for key in s.required{try control.tick();if fields[key]==nil{fail(&f,"schema.required",missing:key)}}
            for m in members{try control.tick();let member=values.instance.document.members[m]
                if let property=s.properties[member.key]{f.jobs.append(.init(schema:property,slot:.init(member.valueNodeIndex),role:.property(member.key)))}
                else if let additional=s.keywords["additionalProperties"]{f.jobs.append(.init(schema:additional,slot:.init(member.valueNodeIndex),role:.additional(member.key)))}
                if let names=s.keywords["propertyNames"]{f.jobs.append(.init(schema:names,slot:.init(m,memberKey:true),role:.name))}
            }
        }else if kind == .array,let items=s.keywords["items"]{for i in values.instance.array(slot.index){try control.tick();f.jobs.append(.init(schema:items,slot:.init(i),role:.item))}}
        if let r=s.keywords["x-tag-reference"],let name=tree.strings[r]{try collectUse(slot,kind:name,schemaPointer:s.pointer,into:&f.uses)}
        try control.account(f.jobs.count*48+f.issues.count*80)
    }
    func collectUse(_ slot:ValidationSlot,kind:NativeKeyIdentity,schemaPointer:String,into uses:inout[ValidationUse])throws{
        if values.kind(slot) == .string{uses.append(.init(slot:slot,kind:kind,schemaPointer:schemaPointer))}
        else if values.kind(slot) == .array{for i in values.instance.array(slot.index){try control.tick();if values.kind(.init(i)) == .string{uses.append(.init(slot:.init(i),kind:kind,schemaPointer:schemaPointer))}}}
    }
    func combine(_ f:inout ValidationFrame)throws{
        var any:[Int]=[],one:[Int]=[],all:[Int]=[],properties:[(NativeKeyIdentity,Int)]=[],additional:[(NativeKeyIdentity,Int)]=[]
        for (j,id)in zip(f.jobs,f.childIDs){try control.tick();let r=records[id]
            switch j.role{
            case .any:any.append(id)
            case .one:one.append(id)
            case .all:all.append(id)
            case .property(let key):properties.append((key,id));mergeTruth(r.truth,into:&f);f.uses+=r.uses
            case .additional(let key):additional.append((key,id));mergeTruth(r.truth,into:&f);f.uses+=r.uses
            case .ref:mergeTruth(r.truth,into:&f);if r.truth == .yes{f.evaluated.formUnion(r.evaluated)};f.annotationsIncomplete = f.annotationsIncomplete || r.incompleteAnnotations;f.uses+=r.uses
            case .item,.name:mergeTruth(r.truth,into:&f);f.uses+=r.uses
            case .unevaluated:break
            }
        }
        for list in [properties,additional]{if list.allSatisfy({records[$0.1].truth == .yes}){f.evaluated.formUnion(list.map(\.0))};if list.contains(where:{records[$0.1].truth == .unknown}){f.annotationsIncomplete=true}}
        if !all.isEmpty {for id in all{mergeTruth(records[id].truth,into:&f)};if all.allSatisfy({records[$0].truth == .yes}){for id in all{f.evaluated.formUnion(records[id].evaluated)}};for id in all{f.annotationsIncomplete = f.annotationsIncomplete || records[id].incompleteAnnotations;f.uses+=records[id].uses}}
        for (ids,isOne)in [(any,false),(one,true)] where !ids.isEmpty {
            let passes=ids.filter{records[$0].truth == .yes},unknowns=ids.filter{records[$0].truth == .unknown}
            if isOne {
                if passes.count>1{fail(&f,"schema.oneOfMultiple")}
                else if passes.isEmpty && unknowns.isEmpty{fail(&f,"schema.oneOfNone")}
                else if !unknowns.isEmpty{unknown(&f,"validator.oneOfUnknown");f.annotationsIncomplete=true}
            }else{
                if passes.isEmpty{if unknowns.isEmpty{fail(&f,"schema.anyOf")}else{unknown(&f,"validator.anyOfUnknown")}}
                if !unknowns.isEmpty{f.annotationsIncomplete=true}
            }
            if !isOne || (passes.count==1 && unknowns.isEmpty){for id in passes{f.evaluated.formUnion(records[id].evaluated);f.annotationsIncomplete = f.annotationsIncomplete || records[id].incompleteAnnotations;f.uses+=records[id].uses}}
        }
    }
    func finishUnevaluated(_ f:inout ValidationFrame)throws{
        var additions:[NativeKeyIdentity]=[],allValid=true
        for (j,id)in zip(f.jobs,f.childIDs){if case .unevaluated(let key)=j.role {try control.tick();let r=records[id];mergeTruth(r.truth,into:&f);f.uses+=r.uses;additions.append(key);allValid = allValid && r.truth == .yes;f.annotationsIncomplete = f.annotationsIncomplete || r.incompleteAnnotations}}
        if allValid{f.evaluated.formUnion(additions)}
    }
    func mergeTruth(_ truth:ValidationTruth,into f:inout ValidationFrame){if truth == .no{f.truth = .no}else if truth == .unknown && f.truth == .yes{f.truth = .unknown}}
}
