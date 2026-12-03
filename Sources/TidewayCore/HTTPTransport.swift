import Foundation
import CurlBridge

public struct HTTPResult:Sendable {public let status:Int;public let headers:[String:String];public let data:Data}

public enum HTTPTransportError:Error,LocalizedError,Equatable,Sendable {
    /// Failed before transmitting any request bytes on the wire (pre-send libcurl error or request_size == 0).
    case notSent(code:Int32)
    /// Failed after transmitting request bytes (or transmission state is unknown).
    case uncertain(code:Int32,requestSize:Int)

    public var curlCode:Int32 {
        switch self {
        case .notSent(let code),.uncertain(let code,_): return code
        }
    }

    public var isDefinitelyNotSent:Bool {
        if case .notSent = self {return true}
        return false
    }

    public var errorDescription:String? {
        "HTTP transport error \(curlCode)"
    }
}

public struct BrokerEndpoint:Equatable,Sendable {
    public let port:Int;public let username:String?;public let password:String?
    public init(port:Int,username:String?=nil,password:String?=nil) {self.port=port;self.username=username;self.password=password}
}
public final class HTTPTransportSession:@unchecked Sendable {
    let endpoint:BrokerEndpoint?,redirects:Bool,cookies:Bool,timeout:Double,token:OpaquePointer
    init(endpoint:BrokerEndpoint?,redirects:Bool,cookies:Bool,timeout:Double) throws {
        guard let token=xc_cancel_create() else {throw TidewayError.unavailable("HTTP cancellation token")}
        self.endpoint=endpoint;self.redirects=redirects;self.cookies=cookies;self.timeout=timeout;self.token=token
    }
    public func invalidateAndCancel() {xc_cancel_set(token)}
    deinit {xc_cancel_free(token)}
}
public enum HTTPTransport {
    private static let curlQueue = DispatchQueue(
        label: "local.tideway.http-transport.curl",
        qos: .userInitiated,
        attributes: .concurrent
    )
    private static let preSendCurlCodes:Set<Int32> = [
        1, 2, 3, 4, 5, 6, 7, 27, 35, 43, 45, 53, 54, 58, 59, 60, 66, 77, 83, 90, 91, 97, 98
    ]
    /// System libcurl with an explicit proxy and empty no-proxy list: even loopback targets use the selected outbound.
    public static func session(endpoint:BrokerEndpoint?,redirects:Bool=true,cookies:Bool=true,timeout:Double=5) throws ->HTTPTransportSession {
        guard timeout>0,timeout<=300,timeout.isFinite else {throw TidewayError.invalid("HTTP timeout")}
        if let endpoint,!(1...65535).contains(endpoint.port) {throw TidewayError.invalid("broker port")}
        return try HTTPTransportSession(endpoint:endpoint,redirects:redirects,cookies:cookies,timeout:timeout)
    }
    public static func request(session:HTTPTransportSession,url:URL,method:String="GET",headers:[String:String]=[:],body:Data?=nil,limit:Int=16*1024*1024) async throws ->HTTPResult {
        guard ["http","https"].contains(url.scheme ?? ""),url.host != nil,url.user==nil,url.password==nil,!url.absoluteString.utf8.contains(0),["GET","POST","PUT","DELETE","HEAD","OPTIONS","PATCH"].contains(method),limit>0,limit<=16*1024*1024 else {throw TidewayError.invalid("HTTP request")}
        var lines=[String]()
        for (key,value) in headers {
            guard !["proxy-authorization","proxy-connection","host","content-length","transfer-encoding"].contains(key.lowercased()),!key.isEmpty,key.utf8.allSatisfy({$0>32 && $0<127 && $0 != 58}),!value.contains(where:{$0.isNewline}),!value.utf8.contains(0) else {throw TidewayError.invalid("HTTP headers")}
            lines.append(key+": "+value)
        }
        let fields=lines.sorted().joined(separator:"\n"),payload=body ?? Data()
        guard fields.utf8.count<=65536,payload.count<=16*1024*1024 else {throw TidewayError.invalid("HTTP request limit")}
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                curlQueue.async {
                    var response=payload.withUnsafeBytes {pointer in
                        xc_http(url.absoluteString,method,fields,pointer.baseAddress,pointer.count,Int32(session.endpoint?.port ?? 0),session.endpoint?.username ?? "",session.endpoint?.password ?? "",Int(session.timeout*1000),session.redirects ? 1:0,session.cookies ? 1:0,limit,session.token)
                    }
                    defer {xc_response_free(&response)}
                    guard response.code==0 else {
                        if Self.preSendCurlCodes.contains(response.code) || response.sent_size == 0 {
                            continuation.resume(throwing: HTTPTransportError.notSent(code: response.code))
                        } else {
                            continuation.resume(throwing: HTTPTransportError.uncertain(code: response.code, requestSize: Int(max(response.sent_size, response.request_size))))
                        }
                        return
                    }
                    let bytes=response.body.map {Data(bytes:$0,count:response.body_length)} ?? Data()
                    let raw=response.headers.map {String(decoding:UnsafeBufferPointer(start:UnsafeRawPointer($0).assumingMemoryBound(to:UInt8.self),count:response.headers_length),as:UTF8.self)} ?? ""
                    var parsed=[String:String]()
                    for line in raw.components(separatedBy:"\r\n") {
                        if line.hasPrefix("HTTP/") {parsed=[:];continue}
                        guard let colon=line.firstIndex(of:":") else {continue}
                        let key=String(line[..<colon]),value=String(line[line.index(after:colon)...]).trimmingCharacters(in:.whitespaces)
                        parsed[key]=value
                    }
                    continuation.resume(returning: HTTPResult(status:Int(response.status),headers:parsed,data:bytes))
                }
            }
        } onCancel: {
            session.invalidateAndCancel()
        }
    }
}
