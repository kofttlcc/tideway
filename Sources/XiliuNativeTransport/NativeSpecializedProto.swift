import Foundation

// Private fixed-proto reader; preserves repeated fields and wire-1 doubles.
// No change to the public Core protobuf API.
package struct NativeSpecializedProto:Sendable {
    private var numbers:[Int:[UInt64]]=[:],data:[Int:[Data]]=[:],fixed:[Int:[UInt64]]=[:]
    package init(_ bytes:Data) throws {
        let b=Array(bytes);var offset=0
        func number() throws ->UInt64 {
            var value:UInt64=0
            for shift in stride(from:0,through:63,by:7){guard offset<b.count else{throw NativeRuntimeFailure("protoIncomplete","原生 protobuf varint 不完整")};let byte=b[offset];offset+=1;guard shift<63 || byte<2 else{throw NativeRuntimeFailure("protoInvalid","原生 protobuf varint 溢位")};value |= UInt64(byte & 127)<<shift;if byte<128{return value}}
            throw NativeRuntimeFailure("protoInvalid","原生 protobuf varint 無終點")
        }
        while offset<b.count {
            let key=try number(),field=Int(key>>3);guard field>0 else{throw NativeRuntimeFailure("protoInvalid","原生 protobuf field 無效")}
            switch key & 7 {
            case 0:numbers[field,default:[]].append(try number())
            case 2:
                let length=try number();guard length<=UInt64(b.count-offset) else{throw NativeRuntimeFailure("protoIncomplete","原生 protobuf bytes 不完整")}
                data[field,default:[]].append(Data(b[offset..<(offset+Int(length))]));offset+=Int(length)
            case 1,5:
                let size=key & 7 == 1 ? 8:4;guard b.count-offset>=size else{throw NativeRuntimeFailure("protoIncomplete","原生 protobuf fixed 欄位不完整")}
                var value:UInt64=0;for index in 0..<size{value |= UInt64(b[offset+index])<<(index*8)};offset+=size;fixed[field,default:[]].append(value)
            default:throw NativeRuntimeFailure("protoInvalid","原生 protobuf wire type 無效")
            }
        }
    }
    package func number(_ field:Int)->UInt64{numbers[field]?.last ?? 0}
    package func signed(_ field:Int)->Int64{Int64(bitPattern:number(field))}
    package func flag(_ field:Int)->Bool{number(field) != 0}
    package func double(_ field:Int)->Double{Double(bitPattern:fixed[field]?.last ?? 0)}
    package func bytes(_ field:Int)->[Data]{data[field] ?? []}
    package func string(_ field:Int)->String{data[field]?.last.map{String(decoding:$0,as:UTF8.self)} ?? ""}
    package func strings(_ field:Int)->[String]{bytes(field).map{String(decoding:$0,as:UTF8.self)}}
    package func nested(_ field:Int) throws ->[Self]{try bytes(field).map{try Self($0)}}
    package func first(_ field:Int) throws ->Self?{try data[field]?.last.map{try Self($0)}}
    package func has(_ field:Int)->Bool{numbers[field] != nil || data[field] != nil || fixed[field] != nil}
    package static func varint(_ value:UInt64)->Data{var n=value,result=Data();while n>127{result.append(UInt8(n & 127)|128);n>>=7};result.append(UInt8(n));return result}
    package static func field(_ id:Int,_ value:UInt64)->Data{varint(UInt64(id<<3))+varint(value)}
    package static func field(_ id:Int,_ value:String)->Data{field(id,Data(value.utf8))}
    package static func field(_ id:Int,_ value:Data)->Data{varint(UInt64((id<<3)|2))+varint(UInt64(value.count))+value}
    package static func doubleField(_ id:Int,_ value:Double)->Data{var bits=value.bitPattern.littleEndian;return varint(UInt64((id<<3)|1))+withUnsafeBytes(of:&bits){Data($0)}}
}
