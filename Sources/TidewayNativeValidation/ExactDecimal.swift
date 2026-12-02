import Foundation
import TidewayNativeDocument

/// Signed, arbitrary-length decimal integer used for exponents. Never expands 10^exponent.
struct DecimalExponent: Sendable, Equatable {
    var sign: Int
    var digits: [UInt8] // most significant first, canonical magnitude
    init(_ token: [UInt8], control: ValidationControl) throws {
        try control.account(token.count*2+32)
        var start=0;var sign=1
        if token.first==45 {sign = -1;start=1}else if token.first==43{start=1}
        while start<token.count && token[start]==48 {try control.tick();start+=1}
        digits=Array(token.dropFirst(start)); self.sign=digits.isEmpty ? 0 : sign
        try control.tick(token.count)
    }
    init(_ integer: Int) {let raw=Array(String(integer).utf8);sign=integer==0 ? 0:(integer<0 ? -1:1);digits=Array(raw.dropFirst(integer<0 ? 1:0));if integer==0{digits=[]}}
    func compared(to other: Self, control: ValidationControl) throws -> Int {
        try control.tick()
        if sign != other.sign{return sign<other.sign ? -1:1}
        if sign==0{return 0}
        if digits.count != other.digits.count{return (digits.count<other.digits.count ? -1:1)*sign}
        for (a,b)in zip(digits,other.digits){try control.tick();if a != b{return(a<b ? -1:1)*sign}}
        return 0
    }
    func adding(_ small: Int, control: ValidationControl) throws -> Self {
        let other=Self(small)
        if other.sign==0{return self};if sign==0{return other}
        let same=sign==other.sign
        let magnitude=try Self.magnitudeCompare(digits,other.digits,control:control)
        let resultSign=same ? sign:(magnitude>=0 ? sign:other.sign)
        let a=same || magnitude>=0 ? digits:other.digits
        let b=same || magnitude>=0 ? other.digits:digits
        var out:[UInt8]=[];var carry=0
        try control.account(max(a.count,b.count)+1)
        for i in 0..<max(a.count,b.count) {
            try control.tick();let x=i<a.count ? Int(a[a.count-1-i]-48):0;let y=i<b.count ? Int(b[b.count-1-i]-48):0
            if same{let n=x+y+carry;out.append(UInt8(n%10)+48);carry=n/10}
            else{var n=x-y-carry;if n<0{n+=10;carry=1}else{carry=0};out.append(UInt8(n)+48)}
        }
        if same && carry>0{out.append(UInt8(carry)+48)}
        while out.last==48{try control.tick();out.removeLast()}
        return .init(sign:out.isEmpty ? 0:resultSign,digits:Array(out.reversed()))
    }
    private init(sign: Int,digits: [UInt8]) {self.sign=sign;self.digits=digits}
    private static func magnitudeCompare(_ a:[UInt8],_ b:[UInt8],control:ValidationControl)throws->Int{
        if a.count != b.count{return a.count<b.count ? -1:1}
        for (x,y)in zip(a,b){try control.tick();if x != y{return x<y ? -1:1}};return 0
    }
}
struct ValidationDecimal: Sendable {
    let negative: Bool
    let digits: [UInt8] // significant mantissa without leading/trailing zeros; empty denotes zero
    let scale: DecimalExponent
    init(_ raw: Data, control: ValidationControl) throws {
        try control.account(raw.count*6+128);let b=Array(raw);var cursor=0
        let negative=b.first==45;if negative{cursor=1}
        var mantissa:[UInt8]=[];var fractional=0;var afterDot=false
        while cursor<b.count && b[cursor] != 69 && b[cursor] != 101 {
            try control.tick();if b[cursor]==46{afterDot=true}else{mantissa.append(b[cursor]);if afterDot{fractional+=1}};cursor+=1
        }
        let exponent=try DecimalExponent(cursor<b.count ? Array(b.dropFirst(cursor+1)):[],control:control)
        var lower=0,upper=mantissa.count
        while lower<upper && mantissa[lower]==48{try control.tick();lower+=1}
        while upper>lower && mantissa[upper-1]==48{try control.tick();upper-=1}
        digits=Array(mantissa[lower..<upper]);self.negative = !digits.isEmpty && negative
        scale=try exponent.adding(mantissa.count-upper-fractional,control:control)
    }
    func isInteger(control:ValidationControl)throws->Bool{if digits.isEmpty{return true};return try scale.compared(to:.init(0),control:control)>=0}
    func compared(to other:Self,control:ValidationControl)throws->Int {
        try control.tick()
        if digits.isEmpty && other.digits.isEmpty{return 0}
        if negative != other.negative{return negative ? -1:1}
        if digits.isEmpty{return other.negative ? 1:-1};if other.digits.isEmpty{return negative ? -1:1}
        let a=try scale.adding(digits.count,control:control),b=try other.scale.adding(other.digits.count,control:control)
        let magnitude=try a.compared(to:b,control:control)
        if magnitude != 0{return negative ? -magnitude:magnitude}
        for i in 0..<max(digits.count,other.digits.count){try control.tick();let x=i<digits.count ? digits[i]:48,y=i<other.digits.count ? other.digits[i]:48;if x != y{return(x<y ? -1:1)*(negative ? -1:1)}}
        return 0
    }
}
