import Foundation
import Darwin

public final class LoopbackTCPEchoServer: @unchecked Sendable {
    public let port: Int
    private let listenFD: Int32
    private let queue = DispatchQueue(label: "tideway.e2e.tcp-echo", attributes: .concurrent)
    private let lock = NSLock()
    private var stopped = false
    private var _connectionsHandled = 0
    private var _bytesReceived = 0

    public var connectionsHandled: Int { lock.withLock { _connectionsHandled } }
    public var bytesReceived: Int { lock.withLock { _bytesReceived } }

    public init() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw E2EError.message("TCP echo socket failed") }
        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = 0

        let bindRc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRc == 0, Darwin.listen(fd, 64) == 0 else {
            Darwin.close(fd)
            throw E2EError.message("TCP echo bind/listen failed: errno=\(errno)")
        }

        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                _ = getsockname(fd, $0, &len)
            }
        }
        self.port = Int(UInt16(bigEndian: addr.sin_port))
        self.listenFD = fd

        queue.async { [weak self] in
            self?.acceptLoop()
        }
    }

    private func acceptLoop() {
        while true {
            lock.lock()
            let isStopped = stopped
            lock.unlock()
            if isStopped { break }

            var pfd = pollfd(fd: listenFD, events: Int16(POLLIN), revents: 0)
            let polled = poll(&pfd, 1, 50)
            if polled <= 0 { continue }

            let clientFD = Darwin.accept(listenFD, nil, nil)
            if clientFD < 0 { continue }

            var nosig: Int32 = 1
            setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &nosig, socklen_t(MemoryLayout<Int32>.size))
            lock.withLock { _connectionsHandled += 1 }

            queue.async { [weak self] in
                defer { Darwin.close(clientFD) }
                var buf = [UInt8](repeating: 0, count: 65536)
                while true {
                    let n = Darwin.read(clientFD, &buf, buf.count)
                    if n < 0 && errno == EINTR { continue }
                    if n <= 0 { break }
                    self?.lock.withLock { self?._bytesReceived += n }
                    var sent = 0
                    while sent < n {
                        let w = buf.withUnsafeBytes { ptr in
                            Darwin.write(clientFD, ptr.baseAddress!.advanced(by: sent), n - sent)
                        }
                        if w < 0 && errno == EINTR { continue }
                        if w <= 0 { return }
                        sent += w
                    }
                }
            }
        }
    }

    public func stop() {
        lock.withLock {
            if !stopped {
                stopped = true
                Darwin.close(listenFD)
            }
        }
    }

    deinit { stop() }
}

public final class LoopbackUDPEchoServer: @unchecked Sendable {
    public let port: Int
    private let sockFD: Int32
    private let queue = DispatchQueue(label: "tideway.e2e.udp-echo")
    private let lock = NSLock()
    private var stopped = false
    private var _datagramsHandled = 0
    private var _bytesReceived = 0

    public var datagramsHandled: Int { lock.withLock { _datagramsHandled } }
    public var bytesReceived: Int { lock.withLock { _bytesReceived } }

    public init() throws {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { throw E2EError.message("UDP echo socket failed") }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = 0

        let bindRc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRc == 0 else {
            Darwin.close(fd)
            throw E2EError.message("UDP echo bind failed")
        }

        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                _ = getsockname(fd, $0, &len)
            }
        }
        self.port = Int(UInt16(bigEndian: addr.sin_port))
        self.sockFD = fd

        queue.async { [weak self] in
            self?.recvLoop()
        }
    }

    private func recvLoop() {
        var buf = [UInt8](repeating: 0, count: 65536)
        while true {
            lock.lock()
            let isStopped = stopped
            lock.unlock()
            if isStopped { break }

            var pfd = pollfd(fd: sockFD, events: Int16(POLLIN), revents: 0)
            let polled = poll(&pfd, 1, 50)
            if polled <= 0 { continue }

            var peer = sockaddr_storage()
            var peerLen = socklen_t(MemoryLayout<sockaddr_storage>.size)
            let n = withUnsafeMutablePointer(to: &peer) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.recvfrom(sockFD, &buf, buf.count, 0, $0, &peerLen)
                }
            }
            if n <= 0 { continue }
            lock.withLock {
                _datagramsHandled += 1
                _bytesReceived += n
            }
            _ = withUnsafePointer(to: &peer) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.sendto(sockFD, buf, n, 0, $0, peerLen)
                }
            }
        }
    }

    public func stop() {
        lock.withLock {
            if !stopped {
                stopped = true
                Darwin.close(sockFD)
            }
        }
    }

    deinit { stop() }
}

public struct RecordedHTTPRequest: Sendable {
    public let method: String
    public let path: String
    public let query: String
    public let headers: [String: String]
    public let body: Data
}

public struct MockHTTPResponse: Sendable {
    public let status: Int
    public let headers: [String: String]
    public let body: Data
    public let delayMs: Int

    public init(status: Int = 200, headers: [String: String] = ["Content-Type": "application/json"], body: Data = Data(), delayMs: Int = 0) {
        self.status = status
        self.headers = headers
        self.body = body
        self.delayMs = delayMs
    }

    public static func json(_ obj: [String: Any], status: Int = 200, delayMs: Int = 0) -> MockHTTPResponse {
        let data = (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])) ?? Data("{}".utf8)
        return MockHTTPResponse(status: status, headers: ["Content-Type": "application/json"], body: data, delayMs: delayMs)
    }
}

public final class LoopbackHTTPServer: @unchecked Sendable {
    public let port: Int
    private let listenFD: Int32
    private let queue = DispatchQueue(label: "tideway.e2e.http-mock", attributes: .concurrent)
    private let lock = NSLock()
    private var stopped = false
    private var _requests: [RecordedHTTPRequest] = []
    private let handler: @Sendable (RecordedHTTPRequest) -> MockHTTPResponse

    public var requests: [RecordedHTTPRequest] { lock.withLock { _requests } }

    public init(handler: @escaping @Sendable (RecordedHTTPRequest) -> MockHTTPResponse) throws {
        self.handler = handler
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw E2EError.message("HTTP server socket failed") }
        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = 0

        let bindRc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRc == 0, Darwin.listen(fd, 64) == 0 else {
            Darwin.close(fd)
            throw E2EError.message("HTTP server bind/listen failed")
        }

        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                _ = getsockname(fd, $0, &len)
            }
        }
        self.port = Int(UInt16(bigEndian: addr.sin_port))
        self.listenFD = fd

        queue.async { [weak self] in
            self?.acceptLoop()
        }
    }

    private func acceptLoop() {
        while true {
            lock.lock()
            let isStopped = stopped
            lock.unlock()
            if isStopped { break }

            var pfd = pollfd(fd: listenFD, events: Int16(POLLIN), revents: 0)
            if poll(&pfd, 1, 50) <= 0 { continue }

            let clientFD = Darwin.accept(listenFD, nil, nil)
            if clientFD < 0 { continue }

            var nosig: Int32 = 1
            setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &nosig, socklen_t(MemoryLayout<Int32>.size))

            queue.async { [weak self] in
                self?.handleClient(clientFD)
            }
        }
    }

    private func handleClient(_ clientFD: Int32) {
        defer { Darwin.close(clientFD) }
        var buffer = Data()
        var buf = [UInt8](repeating: 0, count: 16384)
        var headerEndIndex: Data.Index?

        let deadline = Date().addingTimeInterval(3.0)
        while Date() < deadline {
            var pfd = pollfd(fd: clientFD, events: Int16(POLLIN), revents: 0)
            if poll(&pfd, 1, 50) <= 0 { continue }
            let n = Darwin.read(clientFD, &buf, buf.count)
            if n <= 0 { break }
            buffer.append(contentsOf: buf.prefix(n))
            if let range = buffer.range(of: Data("\r\n\r\n".utf8)) {
                headerEndIndex = range.upperBound
                break
            }
        }
        guard let bodyStart = headerEndIndex else { return }

        let headerText = String(decoding: buffer[..<bodyStart], as: UTF8.self)
        let lines = headerText.components(separatedBy: "\r\n")
        let requestLineParts = (lines.first ?? "").split(separator: " ", maxSplits: 2)
        let method = requestLineParts.count > 0 ? String(requestLineParts[0]) : "GET"
        let fullTarget = requestLineParts.count > 1 ? String(requestLineParts[1]) : "/"
        let qParts = fullTarget.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let path = String(qParts.first ?? "/")
        let query = qParts.count > 1 ? String(qParts[1]) : ""

        var headers: [String: String] = [:]
        for line in lines.dropFirst() where !line.isEmpty {
            if let colon = line.firstIndex(of: ":") {
                let k = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
                let v = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                headers[k] = v
            }
        }
        let contentLen = Int(headers["content-length"] ?? "0") ?? 0
        while buffer.count < bodyStart + contentLen && Date() < deadline {
            var pfd = pollfd(fd: clientFD, events: Int16(POLLIN), revents: 0)
            if poll(&pfd, 1, 50) <= 0 { continue }
            let n = Darwin.read(clientFD, &buf, buf.count)
            if n <= 0 { break }
            buffer.append(contentsOf: buf.prefix(n))
        }
        let body = Data(buffer[bodyStart..<min(buffer.count, bodyStart + contentLen)])
        let recorded = RecordedHTTPRequest(method: method, path: path, query: query, headers: headers, body: body)
        lock.withLock { _requests.append(recorded) }

        let resp = handler(recorded)
        if resp.delayMs > 0 {
            usleep(useconds_t(resp.delayMs) * 1000)
        }
        var headerOut = "HTTP/1.1 \(resp.status) OK\r\nContent-Length: \(resp.body.count)\r\nConnection: close\r\n"
        for (k, v) in resp.headers.sorted(by: { $0.key < $1.key }) {
            headerOut += "\(k): \(v)\r\n"
        }
        headerOut += "\r\n"
        var outData = Data(headerOut.utf8)
        outData.append(resp.body)
        outData.withUnsafeBytes { raw in
            var sent = 0
            while sent < raw.count {
                let w = Darwin.write(clientFD, raw.baseAddress!.advanced(by: sent), raw.count - sent)
                if w <= 0 { break }
                sent += w
            }
        }
    }

    public func stop() {
        lock.withLock {
            if !stopped {
                stopped = true
                Darwin.close(listenFD)
            }
        }
    }

    deinit { stop() }
}

public final class LoopbackSOCKS5TCPSession: @unchecked Sendable {
    private let lock = NSLock()
    private var fd: Int32

    init(fd: Int32) {
        self.fd = fd
    }

    public func echo(_ payload: Data, timeout: TimeInterval = 5.0) throws -> Data {
        let currentFD = lock.withLock { fd }
        guard currentFD >= 0 else { throw E2EError.message("SOCKS5 TCP session closed") }
        try LoopbackProxyClient.writeAll(fd: currentFD, data: payload)
        return try LoopbackProxyClient.readExact(fd: currentFD, count: payload.count, timeout: timeout)
    }

    public func close() {
        lock.withLock {
            if fd >= 0 {
                Darwin.close(fd)
                fd = -1
            }
        }
    }

    deinit { close() }
}

public final class LoopbackSOCKS5UDPSession: @unchecked Sendable {
    private let lock = NSLock()
    private var tcpFD: Int32
    private var udpFD: Int32
    private let relayPort: Int

    init(tcpFD: Int32, udpFD: Int32, relayPort: Int) {
        self.tcpFD = tcpFD
        self.udpFD = udpFD
        self.relayPort = relayPort
    }

    public func echo(
        targetHost: String = "127.0.0.1",
        targetPort: Int,
        payload: Data,
        timeout: TimeInterval = 5.0
    ) throws -> Data {
        let currentUDP = lock.withLock { udpFD }
        guard currentUDP >= 0 else { throw E2EError.message("SOCKS5 UDP session closed") }

        var packet = Data([0x00, 0x00, 0x00])
        var v4 = in_addr()
        if inet_pton(AF_INET, targetHost, &v4) == 1 {
            packet.append(0x01)
            withUnsafeBytes(of: &v4) { packet.append(contentsOf: $0) }
        } else {
            let hb = Array(targetHost.utf8)
            packet.append(0x03)
            packet.append(UInt8(hb.count))
            packet.append(contentsOf: hb)
        }
        var pBE = UInt16(targetPort).bigEndian
        withUnsafeBytes(of: &pBE) { packet.append(contentsOf: $0) }
        packet.append(payload)

        var relayAddr = sockaddr_in()
        relayAddr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        relayAddr.sin_family = sa_family_t(AF_INET)
        relayAddr.sin_port = UInt16(relayPort).bigEndian
        relayAddr.sin_addr.s_addr = inet_addr("127.0.0.1")

        let sent = packet.withUnsafeBytes { raw in
            withUnsafePointer(to: &relayAddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.sendto(currentUDP, raw.baseAddress, raw.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        guard sent == packet.count else { throw E2EError.message("UDP sendto failed") }

        var pfd = pollfd(fd: currentUDP, events: Int16(POLLIN), revents: 0)
        let polled = poll(&pfd, 1, Int32(timeout * 1000))
        guard polled > 0 else { throw E2EError.message("SOCKS5 UDP echo timed out") }

        var recvBuf = [UInt8](repeating: 0, count: 65536)
        let n = Darwin.recv(currentUDP, &recvBuf, recvBuf.count, 0)
        guard n > 10 else { throw E2EError.message("SOCKS5 UDP reply too short: \(n)") }
        let atyp = recvBuf[3]
        let headerSize = atyp == 0x01 ? 10 : atyp == 0x04 ? 22 : (7 + Int(recvBuf[4]))
        guard n >= headerSize else { throw E2EError.message("Malformed SOCKS5 UDP reply header") }
        return Data(recvBuf[headerSize..<n])
    }

    public func close() {
        lock.withLock {
            if udpFD >= 0 {
                Darwin.close(udpFD)
                udpFD = -1
            }
            if tcpFD >= 0 {
                Darwin.close(tcpFD)
                tcpFD = -1
            }
        }
    }

    deinit { close() }
}

public enum LoopbackProxyClient {
    public static func openSOCKS5TCPSession(
        proxyPort: Int,
        targetHost: String = "127.0.0.1",
        targetPort: Int,
        timeout: TimeInterval = 5.0
    ) throws -> LoopbackSOCKS5TCPSession {
        let fd = try connectTCP(port: proxyPort)
        do {
            // SOCKS5 Greeting: VER=5, NMETHODS=1, METHOD=0 (no auth)
            try writeAll(fd: fd, data: Data([0x05, 0x01, 0x00]))
            let authReply = try readExact(fd: fd, count: 2, timeout: timeout)
            guard authReply == Data([0x05, 0x00]) else {
                throw E2EError.message("SOCKS5 greeting rejected: \(Array(authReply))")
            }

            // CONNECT request
            var req = Data([0x05, 0x01, 0x00])
            var v4 = in_addr()
            if inet_pton(AF_INET, targetHost, &v4) == 1 {
                req.append(0x01)
                withUnsafeBytes(of: &v4) { req.append(contentsOf: $0) }
            } else {
                let hostBytes = Array(targetHost.utf8)
                req.append(0x03)
                req.append(UInt8(hostBytes.count))
                req.append(contentsOf: hostBytes)
            }
            var pBE = UInt16(targetPort).bigEndian
            withUnsafeBytes(of: &pBE) { req.append(contentsOf: $0) }
            try writeAll(fd: fd, data: req)

            let hdr = try readExact(fd: fd, count: 4, timeout: timeout)
            guard hdr[0] == 0x05, hdr[1] == 0x00 else {
                throw E2EError.message("SOCKS5 CONNECT failed with code \(hdr[1])")
            }
            let atyp = hdr[3]
            if atyp == 0x01 {
                _ = try readExact(fd: fd, count: 6, timeout: timeout)
            } else if atyp == 0x03 {
                let len = Int((try readExact(fd: fd, count: 1, timeout: timeout))[0])
                _ = try readExact(fd: fd, count: len + 2, timeout: timeout)
            } else if atyp == 0x04 {
                _ = try readExact(fd: fd, count: 18, timeout: timeout)
            }
            return LoopbackSOCKS5TCPSession(fd: fd)
        } catch {
            Darwin.close(fd)
            throw error
        }
    }

    public static func openSOCKS5UDPSession(
        proxyPort: Int,
        timeout: TimeInterval = 5.0
    ) throws -> LoopbackSOCKS5UDPSession {
        let tcpFD = try connectTCP(port: proxyPort)
        do {
            try writeAll(fd: tcpFD, data: Data([0x05, 0x01, 0x00]))
            let authReply = try readExact(fd: tcpFD, count: 2, timeout: timeout)
            guard authReply == Data([0x05, 0x00]) else {
                throw E2EError.message("SOCKS5 UDP greeting rejected")
            }

            // UDP ASSOCIATE 0.0.0.0:0
            let req = Data([0x05, 0x03, 0x00, 0x01, 0, 0, 0, 0, 0, 0])
            try writeAll(fd: tcpFD, data: req)
            let hdr = try readExact(fd: tcpFD, count: 4, timeout: timeout)
            guard hdr[0] == 0x05, hdr[1] == 0x00, hdr[3] == 0x01 else {
                throw E2EError.message("SOCKS5 UDP ASSOCIATE failed: \(Array(hdr))")
            }
            let addrPort = try readExact(fd: tcpFD, count: 6, timeout: timeout)
            let relayPort = Int(UInt16(addrPort[4]) << 8 | UInt16(addrPort[5]))

            let udpFD = socket(AF_INET, SOCK_DGRAM, 0)
            guard udpFD >= 0 else { throw E2EError.message("UDP socket failed") }
            return LoopbackSOCKS5UDPSession(tcpFD: tcpFD, udpFD: udpFD, relayPort: relayPort)
        } catch {
            Darwin.close(tcpFD)
            throw error
        }
    }

    public static func socks5TCPConnectAndEcho(
        proxyPort: Int,
        targetHost: String = "127.0.0.1",
        targetPort: Int,
        payload: Data,
        timeout: TimeInterval = 5.0
    ) throws -> Data {
        let session = try openSOCKS5TCPSession(
            proxyPort: proxyPort,
            targetHost: targetHost,
            targetPort: targetPort,
            timeout: timeout
        )
        defer { session.close() }
        return try session.echo(payload, timeout: timeout)
    }

    public static func socks5UDPAssociateAndEcho(
        proxyPort: Int,
        targetHost: String = "127.0.0.1",
        targetPort: Int,
        payload: Data,
        timeout: TimeInterval = 5.0
    ) throws -> Data {
        let session = try openSOCKS5UDPSession(proxyPort: proxyPort, timeout: timeout)
        defer { session.close() }
        return try session.echo(targetHost: targetHost, targetPort: targetPort, payload: payload, timeout: timeout)
    }

    public static func httpConnectAndEcho(
        proxyPort: Int,
        targetHost: String = "127.0.0.1",
        targetPort: Int,
        payload: Data,
        timeout: TimeInterval = 5.0
    ) throws -> Data {
        let fd = try connectTCP(port: proxyPort)
        defer { Darwin.close(fd) }

        let req = "CONNECT \(targetHost):\(targetPort) HTTP/1.1\r\nHost: \(targetHost):\(targetPort)\r\n\r\n"
        try writeAll(fd: fd, data: Data(req.utf8))

        var buf = Data()
        var headerEnd: Data.Index?
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let remMs = max(1, min(50, Int32(deadline.timeIntervalSinceNow * 1000)))
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let polled = poll(&pfd, 1, remMs)
            if polled < 0 && errno == EINTR { continue }
            if polled <= 0 { continue }
            var tmp = [UInt8](repeating: 0, count: 4096)
            let n = Darwin.read(fd, &tmp, tmp.count)
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { throw E2EError.message("HTTP CONNECT EOF before 200") }
            buf.append(contentsOf: tmp.prefix(n))
            if let end = buf.range(of: Data("\r\n\r\n".utf8)) {
                headerEnd = end.upperBound
                let headerText = String(decoding: buf[..<end.lowerBound], as: UTF8.self)
                let statusLine = headerText.components(separatedBy: "\r\n").first ?? ""
                guard statusLine.contains(" 200 ") else {
                    throw E2EError.message("HTTP CONNECT rejected: \(statusLine)")
                }
                break
            }
        }
        guard let bodyStart = headerEnd else {
            throw E2EError.message("HTTP CONNECT timed out waiting for response headers")
        }
        try writeAll(fd: fd, data: payload)
        var echoed = Data(buf[bodyStart...])
        if echoed.count < payload.count {
            let remaining = try readExact(fd: fd, count: payload.count - echoed.count, timeout: timeout)
            echoed.append(remaining)
        }
        return Data(echoed.prefix(payload.count))
    }

    public static func sendRawAndExpectCleanEOF(port: Int, bytes: Data, timeout: TimeInterval = 3.0) throws -> (received: Data, sawEOF: Bool) {
        let fd = try connectTCP(port: port)
        defer { Darwin.close(fd) }
        try writeAll(fd: fd, data: bytes)

        var received = Data()
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let polled = poll(&pfd, 1, 100)
            if polled <= 0 { continue }
            var tmp = [UInt8](repeating: 0, count: 4096)
            let n = Darwin.read(fd, &tmp, tmp.count)
            if n == 0 { return (received, true) }
            if n < 0 {
                if errno == EINTR { continue }
                throw E2EError.message("Socket read error: errno=\(errno)")
            }
            received.append(contentsOf: tmp.prefix(n))
        }
        return (received, false)
    }

    private static func connectTCP(port: Int) throws -> Int32 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw E2EError.message("socket failed") }
        var nosig: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &nosig, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = UInt16(port).bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")

        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard rc == 0 else {
            let e = errno
            Darwin.close(fd)
            throw E2EError.message("TCP connect 127.0.0.1:\(port) failed: errno=\(e)")
        }
        return fd
    }

    fileprivate static func writeAll(fd: Int32, data: Data) throws {
        try data.withUnsafeBytes { raw in
            var sent = 0
            while sent < raw.count {
                let n = Darwin.write(fd, raw.baseAddress!.advanced(by: sent), raw.count - sent)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw E2EError.message("socket write failed: errno=\(errno)") }
                sent += n
            }
        }
    }

    fileprivate static func readExact(fd: Int32, count: Int, timeout: TimeInterval) throws -> Data {
        var result = Data()
        let deadline = Date().addingTimeInterval(timeout)
        while result.count < count {
            let rem = deadline.timeIntervalSinceNow
            if rem <= 0 { throw E2EError.message("TCP read timed out after receiving \(result.count)/\(count) bytes") }
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let polled = poll(&pfd, 1, max(10, Int32(rem * 1000)))
            if polled <= 0 { continue }
            var buf = [UInt8](repeating: 0, count: count - result.count)
            let n = Darwin.read(fd, &buf, buf.count)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { throw E2EError.message("TCP EOF after \(result.count)/\(count) bytes") }
            result.append(contentsOf: buf.prefix(n))
        }
        return result
    }
}
