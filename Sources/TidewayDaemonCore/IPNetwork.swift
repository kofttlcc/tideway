import Foundation
import Darwin

public struct IPNetwork: Sendable, Equatable {
    public let bytes: [UInt8]
    public let prefixLength: Int
    public init(_ text: String) throws {
        let parts=text.split(separator:"/",omittingEmptySubsequences:false)
        guard parts.count<=2,let address=parts.first else { throw TidewayError.invalid("IP network") }
        let ip=try Self.addressBytes(String(address))
        guard let prefix=parts.count==2 ? Int(parts[1]) : ip.count*8,(0...ip.count*8).contains(prefix) else { throw TidewayError.invalid("IP prefix") }
        prefixLength=prefix
        bytes=ip.enumerated().map { index,byte in
            let bits=max(0,min(8,prefix-index*8))
            return byte & (bits==0 ? 0 : UInt8(truncatingIfNeeded:0xff << (8-bits)))
        }
    }
    public static func addressBytes(_ text: String) throws -> [UInt8] {
        guard !text.utf8.contains(0) else { throw TidewayError.invalid("NUL in IP address") }
        var v4=in_addr(),v6=in6_addr()
        if inet_pton(AF_INET,text,&v4)==1 { return withUnsafeBytes(of:&v4) { Array($0) } }
        if inet_pton(AF_INET6,text,&v6)==1 { return withUnsafeBytes(of:&v6) { Array($0) } }
        throw TidewayError.invalid("IP address")
    }
    public func contains(_ address: String) -> Bool {
        guard let candidate=try? Self.addressBytes(address),candidate.count==bytes.count else { return false }
        for index in bytes.indices {
            let bits=max(0,min(8,prefixLength-index*8))
            let mask: UInt8=bits==0 ? 0 : UInt8(truncatingIfNeeded:0xff << (8-bits))
            if (candidate[index]&mask) != bytes[index] { return false }
        }
        return true
    }
}
