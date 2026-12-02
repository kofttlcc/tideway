import Foundation
import Darwin
import TidewayCore

public struct E2EProcessInfo: Sendable, Equatable {
    public var processID: UInt64?
    public var userID: UInt64?
    public var userName: String?
    public var processPath: String?
    public var packages: [String]

    public init(processID: UInt64? = nil, userID: UInt64? = nil, userName: String? = nil, processPath: String? = nil, packages: [String] = []) {
        self.processID = processID
        self.userID = userID
        self.userName = userName
        self.processPath = processPath
        self.packages = packages
    }
}

public struct E2EAPIConnection: Sendable, Identifiable {
    public let id: String
    public var inbound: String
    public var network: String
    public var source: String
    public var destination: String
    public var domain: String
    public var protocolName: String
    public var createdAt: UInt64
    public var closedAt: UInt64
    public var uplink: UInt64
    public var downlink: UInt64
    public var rule: String
    public var outbound: String
    public var chain: [String]
    public var processInfo: E2EProcessInfo

    public init(
        id: String,
        inbound: String,
        network: String,
        source: String,
        destination: String,
        domain: String,
        protocolName: String,
        createdAt: UInt64,
        closedAt: UInt64,
        uplink: UInt64,
        downlink: UInt64,
        rule: String,
        outbound: String,
        chain: [String],
        processInfo: E2EProcessInfo
    ) {
        self.id = id
        self.inbound = inbound
        self.network = network
        self.source = source
        self.destination = destination
        self.domain = domain
        self.protocolName = protocolName
        self.createdAt = createdAt
        self.closedAt = closedAt
        self.uplink = uplink
        self.downlink = downlink
        self.rule = rule
        self.outbound = outbound
        self.chain = chain
        self.processInfo = processInfo
    }

    public static func decode(_ data: Data) throws -> E2EAPIConnection {
        let p = try ProtoMessage(data)
        var proc = E2EProcessInfo(processID: nil, userID: nil, userName: nil, processPath: nil, packages: [])
        if let rawProc = p.bytes(22).first {
            let pm = try ProtoMessage(rawProc)
            proc.processID = pm.number(1) == 0 ? nil : pm.number(1)
            proc.userID = pm.fields[2] == nil ? nil : pm.number(2)
            proc.userName = pm.string(3).isEmpty ? nil : pm.string(3)
            proc.processPath = pm.string(4).isEmpty ? nil : pm.string(4)
            proc.packages = pm.bytes(5).map { String(decoding: $0, as: UTF8.self) }
        }
        return E2EAPIConnection(
            id: p.string(1),
            inbound: p.string(2),
            network: p.string(5),
            source: p.string(6),
            destination: p.string(7),
            domain: p.string(8),
            protocolName: p.string(9),
            createdAt: p.number(12),
            closedAt: p.number(13),
            uplink: p.number(16),
            downlink: p.number(17),
            rule: p.string(18),
            outbound: p.string(19),
            chain: p.bytes(21).map { String(decoding: $0, as: UTF8.self) },
            processInfo: proc
        )
    }

    public func toTrafficSample() -> TidewayTrafficConnectionSample {
        let uid = processInfo.userID.flatMap { UInt32(exactly: $0) }
        return TidewayTrafficConnectionSample(
            id: id,
            uploadBytes: uplink,
            downloadBytes: downlink,
            processPath: processInfo.processPath,
            userID: uid,
            userName: processInfo.userName,
            isSystemBoundary: uid == 0,
            packageNames: processInfo.packages,
            domain: domain.isEmpty ? nil : domain,
            destination: destination.isEmpty ? nil : destination,
            rule: rule.isEmpty ? nil : rule,
            outbound: outbound.isEmpty ? nil : outbound,
            chain: chain,
            network: network.isEmpty ? nil : network,
            protocolName: protocolName.isEmpty ? nil : protocolName,
            inboundType: inbound.isEmpty ? nil : inbound,
            createdAt: createdAt > 0 ? Date(timeIntervalSince1970: Double(createdAt) / 1000.0) : nil,
            closedAt: closedAt > 0 ? Date(timeIntervalSince1970: Double(closedAt) / 1000.0) : nil
        )
    }
}

public struct E2EClashConnectionsSnapshot: Sendable {
    public struct Item: Sendable {
        public let id: String
        public let network: String
        public let type: String
        public let host: String
        public let destinationIP: String
        public let destinationPort: String
        public let processPath: String
        public let rule: String
        public let chains: [String]
        public let upload: UInt64
        public let download: UInt64

        public init(
            id: String,
            network: String,
            type: String,
            host: String,
            destinationIP: String,
            destinationPort: String,
            processPath: String,
            rule: String,
            chains: [String],
            upload: UInt64,
            download: UInt64
        ) {
            self.id = id
            self.network = network
            self.type = type
            self.host = host
            self.destinationIP = destinationIP
            self.destinationPort = destinationPort
            self.processPath = processPath
            self.rule = rule
            self.chains = chains
            self.upload = upload
            self.download = download
        }

        public func toTrafficSample() -> TidewayTrafficConnectionSample {
            let trimmedID = id.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedDestIP = destinationIP.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedDestPort = destinationPort.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedProc = processPath.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedRule = rule.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedNetwork = network.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedType = type.trimmingCharacters(in: .whitespacesAndNewlines)

            let dest: String? = {
                if !trimmedDestIP.isEmpty && !trimmedDestPort.isEmpty {
                    return trimmedDestIP.contains(":") ? "[\(trimmedDestIP)]:\(trimmedDestPort)" : "\(trimmedDestIP):\(trimmedDestPort)"
                }
                return trimmedDestIP.isEmpty ? nil : trimmedDestIP
            }()
            let inboundType = trimmedType.split(separator: "/").first.map(String.init)
            return TidewayTrafficConnectionSample(
                id: trimmedID,
                uploadBytes: upload,
                downloadBytes: download,
                processPath: trimmedProc.isEmpty ? nil : trimmedProc,
                userID: nil,
                userName: nil,
                domain: trimmedHost.isEmpty ? nil : trimmedHost,
                destination: dest,
                rule: trimmedRule.isEmpty ? nil : trimmedRule,
                outbound: chains.first,
                chain: chains,
                network: trimmedNetwork.isEmpty ? nil : trimmedNetwork,
                inboundType: inboundType
            )
        }
    }
    public let downloadTotal: UInt64
    public let uploadTotal: UInt64
    public let memory: UInt64
    public let connections: [Item]
}

public struct E2EAPIStatusSnapshot: Sendable {
    public let memoryBytes: UInt64
    public let connectionsCount: UInt64
    public let upRate: UInt64
    public let downRate: UInt64
    public let totalUpBytes: UInt64
    public let totalDownBytes: UInt64
}

public final class SingBoxInstance: @unchecked Sendable {
    public let process: ManagedProcess
    public let configURL: URL

    init(process: ManagedProcess, configURL: URL) {
        self.process = process
        self.configURL = configURL
    }

    public func stop() {
        process.stop()
    }

    deinit {
        stop()
    }
}

public enum SingBoxRunner {
    public static func version() throws -> ProcessResult {
        try ProcessRunner.run(
            executable: E2EEnvironment.singBoxBinary.path,
            arguments: ["version"],
            timeout: 5.0
        )
    }

    public static func generate(_ subcommand: String, arguments: [String] = []) throws -> ProcessResult {
        try ProcessRunner.run(
            executable: E2EEnvironment.singBoxBinary.path,
            arguments: ["generate", subcommand] + arguments,
            timeout: 5.0
        )
    }

    public static func generateHelp() throws -> ProcessResult {
        try ProcessRunner.run(
            executable: E2EEnvironment.singBoxBinary.path,
            arguments: ["generate", "--help"],
            timeout: 5.0
        )
    }

    public static func check(configData: Data, in dir: URL) throws -> ProcessResult {
        let cfgURL = dir.appendingPathComponent("check-\(UUID().uuidString).json")
        try configData.write(to: cfgURL)
        return try ProcessRunner.run(
            executable: E2EEnvironment.singBoxBinary.path,
            arguments: ["check", "-c", cfgURL.path],
            cwd: dir,
            timeout: 10.0
        )
    }

    public static func check(configObject: [String: Any], in dir: URL) throws -> ProcessResult {
        let data = try JSONSerialization.data(withJSONObject: configObject, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return try check(configData: data, in: dir)
    }

    public static func start(configObject: [String: Any], in dir: URL, readyPort: Int, timeout: TimeInterval = 5.0) throws -> SingBoxInstance {
        let data = try JSONSerialization.data(withJSONObject: configObject, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return try start(configData: data, in: dir, readyPort: readyPort, timeout: timeout)
    }

    public static func start(configData: Data, in dir: URL, readyPort: Int, timeout: TimeInterval = 5.0) throws -> SingBoxInstance {
        let cfgURL = dir.appendingPathComponent("run-\(UUID().uuidString).json")
        try configData.write(to: cfgURL)
        let proc = try ManagedProcess(
            executable: E2EEnvironment.singBoxBinary,
            arguments: ["run", "-c", cfgURL.path],
            cwd: dir
        )
        let deadline = DispatchTime.now() + timeout
        while DispatchTime.now() < deadline {
            if !proc.isRunning {
                let err = proc.stderrText
                proc.stop()
                throw E2EError.message("sing-box exited early: \(err)")
            }
            if canConnectLoopback(port: readyPort) {
                return SingBoxInstance(process: proc, configURL: cfgURL)
            }
            usleep(25_000)
        }
        let err = proc.stderrText
        proc.stop()
        throw E2EError.message("sing-box did not listen on 127.0.0.1:\(readyPort) within \(timeout)s; stderr: \(err)")
    }

    public static func canConnectLoopback(port: Int) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }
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
        return rc == 0
    }

    public static func waitForLoopback(port: Int, timeout: TimeInterval = 3.0) throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if canConnectLoopback(port: port) { return }
            usleep(20_000)
        }
        throw E2EError.message("Loopback port 127.0.0.1:\(port) did not become ready within \(timeout)s")
    }

    public static func clashGetJSON(port: Int, path: String, secret: String? = nil) async throws -> [String: Any] {
        guard let url = URL(string: "http://127.0.0.1:\(port)\(path)") else {
            throw E2EError.message("Invalid Clash API path: \(path)")
        }
        var request = URLRequest(url: url)
        if let secret, !secret.isEmpty {
            request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
        }
        let session = E2EEnvironment.runLoopbackSession()
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw E2EError.message("Clash API HTTP error for \(path): \(String(decoding: data, as: UTF8.self))")
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw E2EError.message("Clash API non-object JSON for \(path)")
        }
        return obj
    }

    public static func clashConnections(port: Int, secret: String? = nil) async throws -> E2EClashConnectionsSnapshot {
        let obj = try await clashGetJSON(port: port, path: "/connections", secret: secret)
        let rawConns = obj["connections"] as? [[String: Any]] ?? []
        let items: [E2EClashConnectionsSnapshot.Item] = rawConns.map { item in
            let meta = item["metadata"] as? [String: Any] ?? [:]
            let portText = (meta["destinationPort"] as? String)
                ?? (meta["destinationPort"] as? NSNumber)?.stringValue
                ?? ""
            return E2EClashConnectionsSnapshot.Item(
                id: item["id"] as? String ?? "",
                network: meta["network"] as? String ?? "",
                type: meta["type"] as? String ?? "",
                host: meta["host"] as? String ?? "",
                destinationIP: meta["destinationIP"] as? String ?? "",
                destinationPort: portText,
                processPath: meta["processPath"] as? String ?? "",
                rule: item["rule"] as? String ?? "",
                chains: item["chains"] as? [String] ?? [],
                upload: (item["upload"] as? NSNumber)?.uint64Value ?? 0,
                download: (item["download"] as? NSNumber)?.uint64Value ?? 0
            )
        }
        return E2EClashConnectionsSnapshot(
            downloadTotal: (obj["downloadTotal"] as? NSNumber)?.uint64Value ?? 0,
            uploadTotal: (obj["uploadTotal"] as? NSNumber)?.uint64Value ?? 0,
            memory: (obj["memory"] as? NSNumber)?.uint64Value ?? 0,
            connections: items
        )
    }

    /// Calls `daemon.StartedService` via gRPC-Web over raw loopback HTTP/1.1, collecting frames up to `maxFrames` or `windowSeconds`.
    public static func grpcWebCall(
        port: Int,
        method: String,
        message: Data = Data(),
        secret: String? = nil,
        maxFrames: Int = 1,
        windowSeconds: TimeInterval = 1.5
    ) throws -> [Data] {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw E2EError.message("socket failed") }
        defer { Darwin.close(fd) }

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
        guard rc == 0 else { throw E2EError.message("connect to StartedService 127.0.0.1:\(port) failed: errno=\(errno)") }

        var frame = Data([0])
        var lenBE = UInt32(message.count).bigEndian
        withUnsafeBytes(of: &lenBE) { frame.append(contentsOf: $0) }
        frame.append(message)

        var header = "POST /daemon.StartedService/\(method) HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nContent-Type: application/grpc-web+proto\r\nX-Grpc-Web: 1\r\nContent-Length: \(frame.count)\r\nConnection: close\r\n"
        if let secret, !secret.isEmpty {
            header += "Authorization: Bearer \(secret)\r\n"
        }
        header += "\r\n"
        var reqBytes = Data(header.utf8)
        reqBytes.append(frame)
        try writeAll(fd: fd, data: reqBytes)

        let deadline = Date().addingTimeInterval(windowSeconds)
        var buffer = Data()
        var parsedHeaders = false
        var isChunked = false
        var bodyBuffer = Data()
        var frames: [Data] = []
        var chunkParsePos = 0

        func consumeChunkedIfPossible() {
            while true {
                let slice = buffer[chunkParsePos...]
                guard let crlf = slice.range(of: Data("\r\n".utf8)) else { return }
                let sizeStr = String(decoding: slice[..<crlf.lowerBound], as: UTF8.self)
                    .split(separator: ";").first.map(String.init) ?? ""
                guard let chunkSize = Int(sizeStr.trimmingCharacters(in: .whitespaces), radix: 16) else { return }
                let payloadStart = crlf.upperBound
                if chunkSize == 0 {
                    return
                }
                guard buffer.count >= payloadStart + chunkSize + 2 else { return }
                bodyBuffer.append(buffer[payloadStart..<(payloadStart + chunkSize)])
                chunkParsePos = payloadStart + chunkSize + 2
            }
        }

        while Date() < deadline && frames.count < maxFrames {
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let remainingMs = max(10, Int32(deadline.timeIntervalSinceNow * 1000))
            let polled = poll(&pfd, 1, min(remainingMs, 100))
            if polled > 0 && (pfd.revents & Int16(POLLIN | POLLHUP)) != 0 {
                var tmp = [UInt8](repeating: 0, count: 16384)
                let n = Darwin.read(fd, &tmp, tmp.count)
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { break }
                buffer.append(contentsOf: tmp.prefix(n))

                if !parsedHeaders, let headerEnd = buffer.range(of: Data("\r\n\r\n".utf8)) {
                    let headerText = String(decoding: buffer[..<headerEnd.lowerBound], as: UTF8.self).lowercased()
                    isChunked = headerText.contains("transfer-encoding: chunked")
                    parsedHeaders = true
                    if isChunked {
                        chunkParsePos = headerEnd.upperBound
                    } else {
                        bodyBuffer.append(buffer[headerEnd.upperBound...])
                    }
                } else if parsedHeaders {
                    if !isChunked {
                        bodyBuffer.append(contentsOf: tmp.prefix(n))
                    }
                }

                if parsedHeaders && isChunked {
                    consumeChunkedIfPossible()
                }

                while bodyBuffer.count >= 5 {
                    let flag = bodyBuffer[bodyBuffer.startIndex]
                    let b1 = Int(bodyBuffer[bodyBuffer.startIndex + 1])
                    let b2 = Int(bodyBuffer[bodyBuffer.startIndex + 2])
                    let b3 = Int(bodyBuffer[bodyBuffer.startIndex + 3])
                    let b4 = Int(bodyBuffer[bodyBuffer.startIndex + 4])
                    let frameLen = (b1 << 24) | (b2 << 16) | (b3 << 8) | b4
                    guard bodyBuffer.count >= 5 + frameLen else { break }
                    let payload = Data(bodyBuffer[(bodyBuffer.startIndex + 5)..<(bodyBuffer.startIndex + 5 + frameLen)])
                    bodyBuffer.removeFirst(5 + frameLen)
                    if flag == 0 {
                        frames.append(payload)
                        if frames.count >= maxFrames { break }
                    } else if flag == 128 {
                        return frames
                    }
                }
            } else if polled < 0 && errno != EINTR {
                break
            }
        }
        return frames
    }

    public static func grpcConnectionsSnapshot(
        port: Int,
        secret: String? = nil,
        windowSeconds: TimeInterval = 1.5,
        maxFrames: Int = 8
    ) throws -> [String: E2EAPIConnection] {
        let req = ProtoMessage.field(1, UInt64(100_000_000))
        let frames = try grpcWebCall(port: port, method: "SubscribeConnections", message: req, secret: secret, maxFrames: maxFrames, windowSeconds: windowSeconds)
        var map: [String: E2EAPIConnection] = [:]
        for frame in frames {
            let evs = try ProtoMessage(frame)
            if evs.number(2) != 0 { map.removeAll() }
            for rawEv in evs.bytes(1) {
                let p = try ProtoMessage(rawEv)
                let id = p.string(2)
                if let body = p.bytes(3).first {
                    let conn = try E2EAPIConnection.decode(body)
                    map[conn.id] = conn
                } else if var existing = map[id] {
                    existing.uplink += p.number(4)
                    existing.downlink += p.number(5)
                    let closed = p.number(6)
                    if closed > 0 { existing.closedAt = closed }
                    map[id] = existing
                }
            }
        }
        return map
    }

    public static func grpcStatusSnapshot(
        port: Int,
        secret: String? = nil,
        windowSeconds: TimeInterval = 0.5,
        maxFrames: Int = 3
    ) throws -> E2EAPIStatusSnapshot? {
        let req = ProtoMessage.field(1, UInt64(100_000_000))
        let frames = try grpcWebCall(port: port, method: "SubscribeStatus", message: req, secret: secret, maxFrames: maxFrames, windowSeconds: windowSeconds)
        guard let last = frames.last else { return nil }
        let p = try ProtoMessage(last)
        return E2EAPIStatusSnapshot(
            memoryBytes: p.number(1),
            connectionsCount: p.number(3),
            upRate: p.number(6),
            downRate: p.number(7),
            totalUpBytes: p.number(8),
            totalDownBytes: p.number(9)
        )
    }

    private static func writeAll(fd: Int32, data: Data) throws {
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
}
