import Foundation
import TidewayNativeDocument

/// The input span is already syntax-checked by the accepted NativeDocument CST.
/// Decode its exact JSON codepoints/code units with caller cancellation at each segment.
/// Escaped surrogate pairs and lone units follow Tokens.swift's identity contract.
enum ValidationStringIdentity {
    static func decode(_ source:NativeByteSource,span:NativeByteSpan,control:ValidationControl)throws->NativeKeyIdentity{
        try control.account(span.count*4)
        return try source.bytes.withUnsafeBytes{raw in
            let bytes=raw.bindMemory(to:UInt8.self);var points:[UInt32]=[];var i=span.lower+1
            func hex(_ j:Int)->UInt32{var value:UInt32=0;for k in (j+2)..<(j+6){let c=bytes[k];let n=c>=97 ? c-87:(c>=65 ? c-55:c-48);value=(value<<4)|UInt32(n)};return value}
            while i<span.upper-1 {
                try control.tick()
                if bytes[i]==92 {
                    switch bytes[i+1] {
                    case 117:
                        let high=hex(i);i+=6
                        if (0xD800...0xDBFF).contains(high),i+6<span.upper,bytes[i]==92,bytes[i+1]==117 {
                            let low=hex(i)
                            if (0xDC00...0xDFFF).contains(low){points.append(0x10000+((high-0xD800)<<10)+low-0xDC00);i+=6;continue}
                        };points.append(high)
                    case 98:points.append(8);i+=2
                    case 102:points.append(12);i+=2
                    case 110:points.append(10);i+=2
                    case 114:points.append(13);i+=2
                    case 116:points.append(9);i+=2
                    default:points.append(UInt32(bytes[i+1]));i+=2
                    }
                }else if bytes[i]<128{points.append(UInt32(bytes[i]));i+=1}
                else{
                    let first=bytes[i],length=first<224 ? 2:(first<240 ? 3:4)
                    var value=UInt32(first & (length==2 ? 0x1F:(length==3 ? 0x0F:0x07)))
                    for k in 1..<length{value=(value<<6)|UInt32(bytes[i+k]&0x3F)};points.append(value);i+=length
                }
            };return .init(codePoints:points)
        }
    }
}
