import Foundation
import Darwin
import NativeListenerBridge

package struct NativeOwnedTCPSocket: @unchecked Sendable {
    package let raw: XNObservedTCPSocket
    package init(raw: XNObservedTCPSocket) { self.raw = raw }
    package var host: String { withUnsafeBytes(of: raw.local_address) { String(decoding: $0.prefix(while: {$0 != 0}), as: UTF8.self) } }
    package var peerHost: String { withUnsafeBytes(of: raw.remote_address) { String(decoding: $0.prefix(while: {$0 != 0}), as: UTF8.self) } }
    package var port: UInt16 { raw.local_port }
    package var ipv6: Bool { raw.family == AF_INET6 }
    package var wildcard: Bool { host == "0.0.0.0" || host == "::" }
    package var connectHost: String { wildcard ? (ipv6 ? "::1" : "127.0.0.1") : host }
    package var identity: String { NativeWire.digest(Data("\(raw.fd):\(raw.generation):\(raw.socket_identity):\(host):\(port):\(raw.ip_flags)".utf8)) }
    package var display: String { (ipv6 ? "[\(host)]" : host) + ":\(port)" }
    package static func inventory(pid: Int32) throws -> [Self] {
        var values = [XNObservedTCPSocket](repeating: .init(), count: 8192), count: UInt32 = 0, error: Int32 = 0
        let deadline = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) + 1_000_000_000
        guard xn_owned_tcp_inventory(pid, deadline, &values, UInt32(values.count), &count, &error) == 0 else {
            throw NativeRuntimeFailure("listenerObservationUnavailable", "自有核心 TCP socket 觀察未完整成立（\(error)）")
        }
        return values.prefix(Int(count)).map { .init(raw: $0) }
    }
    package func recheck(pid: Int32) throws {
        var expected = raw, error: Int32 = 0
        guard xn_owned_tcp_recheck(pid, clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) + 500_000_000, &expected, &error) == 0 else {
            throw NativeRuntimeFailure("listenerChanged", "原 listener／連線 FD 與 socket generation 已失效（\(error)）")
        }
    }
}
