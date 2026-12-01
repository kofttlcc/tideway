import Foundation
import CryptoKit

package final class NativeOwnedWebSocket: @unchecked Sendable {
    private let connection:NativeOwnedAPIConnection,reader:NativeAPIByteReader,method:String
    private var fragments=Data(),fragmentOpcode:UInt8?
    package init(endpoint:NativeAPIEndpoint,method:String) throws {
        connection=try .init(endpoint:endpoint);reader=NativeAPIByteReader(connection);self.method=method
    }
    package func cancel(){connection.cancel()}
    package func start() async throws {
        try await connection.start()
        var random=SystemRandomNumberGenerator()
        let nonce=Data((0..<16).map{_ in UInt8.random(in:0...255,using:&random)}).base64EncodedString()
        let endpoint=connection.endpoint,authority=(endpoint.ipv6 ? "["+endpoint.host+"]":endpoint.host)+":"+String(endpoint.port)
        // Upgrade has no credentials. Native authorization is in the first
        // gRPC metadata message after TCP acceptance/worker proof succeeds.
        let request="GET /daemon.StartedService/"+method+" HTTP/1.1\r\nHost: "+authority+"\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: "+nonce+"\r\nSec-WebSocket-Protocol: grpc-websockets\r\n\r\n"
        try await connection.send(Data(request.utf8))
        let response=try await reader.header()
        let accept=Data(Insecure.SHA1.hash(data:Data((nonce+"258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))).base64EncodedString()
        guard response.0==101,response.1["upgrade"]?.lowercased()=="websocket",response.1["connection"]?.lowercased().split(separator:",").map({$0.trimmingCharacters(in:.whitespaces)}).contains("upgrade")==true,
              response.1["sec-websocket-accept"]==accept,response.1["sec-websocket-protocol"]=="grpc-websockets",response.1["sec-websocket-extensions"]==nil else{
            throw NativeRuntimeFailure("apiProtocolUnsupported","自有 listener 未確認原生 WebSocket upgrade／subprotocol；未送出認證")
        }
    }
    private func frame(_ bytes:Data,opcode:UInt8) async throws {
        var data=Data([0x80|opcode])
        if bytes.count<126{data.append(0x80|UInt8(bytes.count))}
        else if bytes.count<=65535{data.append(0x80|126);var n=UInt16(bytes.count).bigEndian;withUnsafeBytes(of:&n){data.append(contentsOf:$0)}}
        else{data.append(0x80|127);var n=UInt64(bytes.count).bigEndian;withUnsafeBytes(of:&n){data.append(contentsOf:$0)}}
        var random=SystemRandomNumberGenerator();let mask=(0..<4).map{_ in UInt8.random(in:0...255,using:&random)}
        data.append(contentsOf:mask);data.append(contentsOf:bytes.enumerated().map{$0.element ^ mask[$0.offset%4]})
        try await connection.send(data)
    }
    package func send(_ bytes:Data) async throws {try await frame(bytes,opcode:2)}
    package func receive() async throws ->Data {
        while true {
            let header=try await reader.read(2),h=Array(header),fin=(h[0]&0x80) != 0,opcode=h[0]&0x0f
            guard h[0]&0x70==0,h[1]&0x80==0 else{throw NativeRuntimeFailure("apiProtocolUnsupported","原生 WebSocket masking／extension flags 不符")}
            var count=UInt64(h[1]&0x7f)
            if count==126{count=0;for byte in try await reader.read(2){count=(count<<8)|UInt64(byte)}}
            else if count==127{count=0;for byte in try await reader.read(8){count=(count<<8)|UInt64(byte)}}
            guard count<=UInt64(NativeAPIWire.frameLimit+5) else{throw NativeRuntimeFailure("resourceUnavailable","完整 WebSocket frame 超過 32 MiB；未截斷")}
            if opcode>=8{guard fin,count<=125 else{throw NativeRuntimeFailure("apiProtocolUnsupported","WebSocket control frame 不符")}}
            let bytes=try await reader.read(Int(count))
            if opcode==9{try await frame(bytes,opcode:10);continue}
            if opcode==10{continue}
            if opcode==8{throw NativeRuntimeFailure("apiDisconnected","原生 WebSocket 在完成 ACK 前關閉")}
            if opcode==2 {
                guard fragmentOpcode==nil else{throw NativeRuntimeFailure("apiProtocolUnsupported","重疊 WebSocket 訊息")}
                if fin{return bytes};fragmentOpcode=2;fragments=bytes
            }else if opcode==0,fragmentOpcode==2 {
                guard fragments.count+bytes.count<=NativeAPIWire.frameLimit+5 else{throw NativeRuntimeFailure("resourceUnavailable","完整 WebSocket 訊息超過 32 MiB")}
                fragments.append(bytes)
                if fin{let result=fragments;fragments=Data();fragmentOpcode=nil;return result}
            }else{throw NativeRuntimeFailure("apiProtocolUnsupported","原生 gRPC WebSocket 回傳非 binary 訊息")}
        }
    }
}
