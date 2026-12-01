import Foundation
import CryptoKit

package struct NativeChunkFrame: Sendable {
    package let transferID: UUID, operationID: UUID, sessionID: UUID, offset: UInt64
    package let payload: Data
    package init(transferID: UUID, operationID: UUID, sessionID: UUID, offset: UInt64, payload: Data) {
        self.transferID = transferID; self.operationID = operationID; self.sessionID = sessionID
        self.offset = offset; self.payload = payload
    }
    package func encoded() throws -> Data {
        guard !payload.isEmpty, payload.count <= NativeWire.chunkLimit else { throw NativeRuntimeFailure("chunkSize", "raw chunk 長度不符") }
        var bytes = Data("XND1".utf8)
        func integer<T: FixedWidthInteger>(_ value: T) { var n = value.bigEndian; withUnsafeBytes(of: &n) { bytes.append(contentsOf: $0) } }
        func uuid(_ value: UUID) { var n = value.uuid; withUnsafeBytes(of: &n) { bytes.append(contentsOf: $0) } }
        integer(UInt16(1)); integer(UInt16(0)); integer(UInt8(1)); integer(UInt8(0)); integer(UInt16(0))
        uuid(transferID); uuid(operationID); uuid(sessionID); integer(offset); integer(UInt32(payload.count))
        bytes.append(contentsOf: SHA256.hash(data: payload))
        precondition(bytes.count == NativeWire.headerLength)
        bytes.append(payload); return bytes
    }
    package static func decode(_ bytes: Data, chunkLimit: Int = NativeWire.chunkLimit) throws -> Self {
        guard bytes.count >= NativeWire.headerLength, bytes.count <= NativeWire.headerLength + chunkLimit,
              bytes.prefix(4) == Data("XND1".utf8) else { throw NativeRuntimeFailure("frameHeader", "XND1 frame 長度或 magic 不符") }
        let b = [UInt8](bytes.prefix(NativeWire.headerLength))
        func integer(_ at: Int, _ width: Int) -> UInt64 { b[at..<(at + width)].reduce(0) { ($0 << 8) | UInt64($1) } }
        guard integer(4, 2) == 1, integer(6, 2) == 0, b[8] == 1, b[9] == 0, integer(10, 2) == 0 else {
            throw NativeRuntimeFailure("versionMismatch", "frame 版本、flags 或 reserved 不符")
        }
        let length = integer(68, 4), offset = integer(60, 8)
        guard length > 0, length <= UInt64(chunkLimit), length == UInt64(bytes.count - NativeWire.headerLength),
              !offset.addingReportingOverflow(length).overflow else { throw NativeRuntimeFailure("frameLength", "frame payload／offset 不符") }
        let payload = Data(bytes.dropFirst(NativeWire.headerLength))
        guard Data(SHA256.hash(data: payload)) == Data(b[72..<104]) else { throw NativeRuntimeFailure("chunkDigest", "raw chunk SHA-256 不符") }
        func uuid(_ at: Int) -> UUID {
            UUID(uuid: (b[at],b[at+1],b[at+2],b[at+3],b[at+4],b[at+5],b[at+6],b[at+7],b[at+8],b[at+9],b[at+10],b[at+11],b[at+12],b[at+13],b[at+14],b[at+15]))
        }
        return .init(transferID: uuid(12), operationID: uuid(28), sessionID: uuid(44), offset: offset, payload: payload)
    }
}
