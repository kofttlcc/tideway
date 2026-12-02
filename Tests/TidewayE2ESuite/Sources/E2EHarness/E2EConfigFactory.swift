import Foundation
import TidewayCore
import TidewayTestSupport

public final class Po0MockState: @unchecked Sendable {
    public struct WhitelistEntry: Sendable {
        public var ip: String
        public var slot: Int?
        public init(ip: String, slot: Int? = nil) {
            self.ip = ip
            self.slot = slot
        }
        func jsonObject() -> [String: Any] {
            var obj: [String: Any] = ["ip": ip]
            if let slot { obj["slot"] = slot }
            return obj
        }
    }

    public struct TokenRule: Sendable {
        public var status: Int
        public var enabled: Bool
        public var currentIp: String
        public var whitelist: [WhitelistEntry]
        public var limit: Int
        public var rawHTMLBody: String?
        public var delayMs: Int

        public init(
            status: Int = 200,
            enabled: Bool = true,
            currentIp: String = "198.51.100.42",
            whitelist: [WhitelistEntry]? = nil,
            limit: Int = 5,
            rawHTMLBody: String? = nil,
            delayMs: Int = 0
        ) {
            self.status = status
            self.enabled = enabled
            self.currentIp = currentIp
            self.whitelist = whitelist ?? [WhitelistEntry(ip: "198.51.100.0/24", slot: 0)]
            self.limit = limit
            self.rawHTMLBody = rawHTMLBody
            self.delayMs = delayMs
        }
    }

    private let lock = NSLock()
    private var rules: [String: TokenRule] = [:]
    private var defaultRule: TokenRule

    public init(defaultRule: TokenRule = TokenRule()) {
        self.defaultRule = defaultRule
    }

    public func setRule(token: String, rule: TokenRule) {
        lock.withLock { rules[token] = rule }
    }

    public func setDefault(_ rule: TokenRule) {
        lock.withLock { defaultRule = rule }
    }

    public func response(for req: RecordedHTTPRequest) -> MockHTTPResponse {
        // Expected path: /api/firewall/<token>/add
        let comps = req.path.split(separator: "/").map(String.init)
        guard comps.count == 4, comps[0] == "api", comps[1] == "firewall", comps[3] == "add", req.method == "POST" else {
            return MockHTTPResponse.json(["error": "not found"], status: 404)
        }
        let token = comps[2]
        let rule = lock.withLock { rules[token] ?? defaultRule }
        if let html = rule.rawHTMLBody {
            return MockHTTPResponse(
                status: rule.status,
                headers: ["Content-Type": "text/html"],
                body: Data(html.utf8),
                delayMs: rule.delayMs
            )
        }
        if rule.status == 403 {
            return MockHTTPResponse.json(["currentIp": rule.currentIp, "error": "slot conflict"], status: 403, delayMs: rule.delayMs)
        }
        return MockHTTPResponse.json([
            "enabled": rule.enabled,
            "whitelist": rule.whitelist.map { $0.jsonObject() },
            "limit": rule.limit,
            "currentIp": rule.currentIp
        ], status: rule.status, delayMs: rule.delayMs)
    }
}

public enum E2EConfigFactory {
    public static func makePo0MockServer(state: Po0MockState) throws -> LoopbackHTTPServer {
        try LoopbackHTTPServer { req in
            state.response(for: req)
        }
    }

    public static func makeMixedConfig(
        mixedPort: Int,
        apiPort: Int? = nil,
        clashPort: Int? = nil,
        outbounds: [[String: Any]] = [["type": "direct", "tag": "DIRECT"]],
        rules: [[String: Any]] = [],
        finalOutbound: String = "DIRECT",
        findProcess: Bool = true,
        mixedUsers: [[String: String]]? = nil
    ) -> [String: Any] {
        var inbound: [String: Any] = [
            "type": "mixed",
            "tag": "mixed-in",
            "listen": "127.0.0.1",
            "listen_port": mixedPort,
            "set_system_proxy": false
        ]
        if let mixedUsers {
            inbound["users"] = mixedUsers
        }

        var root: [String: Any] = [
            "log": ["level": "warn", "timestamp": true],
            "inbounds": [inbound],
            "outbounds": outbounds,
            "route": [
                "find_process": findProcess,
                "rules": rules,
                "final": finalOutbound
            ]
        ]
        if let clashPort {
            root["experimental"] = [
                "clash_api": [
                    "external_controller": "127.0.0.1:\(clashPort)",
                    "default_mode": "Rule"
                ]
            ]
        }
        if let apiPort {
            root["services"] = [
                [
                    "type": "api",
                    "tag": "e2e-api",
                    "listen": "127.0.0.1",
                    "listen_port": apiPort
                ]
            ]
        }
        return root
    }

    public static func makeAetherServerConfig(
        listenPort: Int,
        password: String? = nil,
        key: String? = nil,
        users: [[String: Any]]? = nil,
        privateKey: String? = nil,
        timeWindow: String = "30s",
        handshakeTimeout: String = "6s",
        heartbeatInterval: String = "30s",
        disableShaping: Bool = false,
        multiplex: [String: Any]? = nil,
        rules: [[String: Any]] = []
    ) -> [String: Any] {
        var inbound: [String: Any] = [
            "type": "aether",
            "tag": "aether-in",
            "listen": "127.0.0.1",
            "listen_port": listenPort,
            "time_window": timeWindow,
            "handshake_timeout": handshakeTimeout,
            "heartbeat_interval": heartbeatInterval,
            "disable_shaping": disableShaping
        ]
        if let password { inbound["password"] = password }
        if let key { inbound["key"] = key }
        if let users { inbound["users"] = users }
        if let privateKey { inbound["private_key"] = privateKey }
        if let multiplex { inbound["multiplex"] = multiplex }

        return [
            "log": ["level": "warn", "timestamp": true],
            "inbounds": [inbound],
            "outbounds": [
                ["type": "direct", "tag": "DIRECT"]
            ],
            "route": [
                "rules": rules,
                "final": "DIRECT"
            ]
        ]
    }

    public static func makeAetherOutbound(
        tag: String = "Aether-Out",
        server: String = "127.0.0.1",
        serverPort: Int,
        password: String? = nil,
        key: String? = nil,
        cipher: String = "auto",
        publicKey: String? = nil,
        network: Any? = nil,
        heartbeatInterval: String? = nil,
        disableShaping: Bool = false,
        multiplex: [String: Any]? = nil,
        udpOverTCP: Any? = nil
    ) -> [String: Any] {
        var out: [String: Any] = [
            "type": "aether",
            "tag": tag,
            "server": server,
            "server_port": serverPort,
            "cipher": cipher,
            "disable_shaping": disableShaping
        ]
        if let password { out["password"] = password }
        if let key { out["key"] = key }
        if let publicKey { out["public_key"] = publicKey }
        if let network { out["network"] = network }
        if let heartbeatInterval { out["heartbeat_interval"] = heartbeatInterval }
        if let multiplex { out["multiplex"] = multiplex }
        if let udpOverTCP { out["udp_over_tcp"] = udpOverTCP }
        return out
    }

    public static func makeSocksOutbound(tag: String, port: Int) -> [String: Any] {
        [
            "type": "socks",
            "tag": tag,
            "server": "127.0.0.1",
            "server_port": port,
            "version": "5"
        ]
    }

    private static let probeBuildLock = NSLock()

    public static func makeProbeBinaryCopy(from sourcePath: String = "/usr/bin/curl", named name: String, in dir: URL) throws -> URL {
        _ = sourcePath
        let baseDir = URL(fileURLWithPath: "/tmp/tideway-shared-scratch/e2e-test-tmp", isDirectory: true)
        try FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let baseProbe = baseDir.appendingPathComponent("tideway_e2e_http_probe_v2")

        try probeBuildLock.withLock {
            if !FileManager.default.isExecutableFile(atPath: baseProbe.path) {
                let cSrc = baseDir.appendingPathComponent("tideway_e2e_http_probe_v2.c")
                let cCode = #"""
                #include <arpa/inet.h>
                #include <netinet/in.h>
                #include <stdio.h>
                #include <stdlib.h>
                #include <string.h>
                #include <sys/socket.h>
                #include <sys/time.h>
                #include <unistd.h>

                int main(int argc, char **argv) {
                    const char *proxy = NULL;
                    const char *url = NULL;
                    for (int i = 1; i < argc; i++) {
                        if (strcmp(argv[i], "--silent") == 0) continue;
                        if (strcmp(argv[i], "--noproxy") == 0 && i + 1 < argc) { i++; continue; }
                        if (strcmp(argv[i], "--proxy") == 0 && i + 1 < argc) { proxy = argv[++i]; continue; }
                        if (argv[i][0] != '-') url = argv[i];
                    }
                    if (!proxy || !url) return 2;
                    const char *p = strrchr(proxy, ':');
                    if (!p) return 2;
                    int proxy_port = atoi(p + 1);
                    const char *host_start = strstr(url, "://");
                    if (!host_start) return 2;
                    host_start += 3;
                    const char *path = strchr(host_start, '/');
                    if (!path) path = "/";
                    char hostport[256];
                    size_t hlen = (size_t)(path - host_start);
                    if (hlen >= sizeof(hostport)) return 2;
                    memcpy(hostport, host_start, hlen);
                    hostport[hlen] = '\0';

                    int fd = socket(AF_INET, SOCK_STREAM, 0);
                    if (fd < 0) return 7;
                    struct timeval tv = { .tv_sec = 4, .tv_usec = 0 };
                    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
                    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

                    struct sockaddr_in addr;
                    memset(&addr, 0, sizeof(addr));
                    addr.sin_len = sizeof(addr);
                    addr.sin_family = AF_INET;
                    addr.sin_port = htons((uint16_t)proxy_port);
                    addr.sin_addr.s_addr = inet_addr("127.0.0.1");
                    if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
                        close(fd);
                        return 7;
                    }
                    char req[1024];
                    int rlen = snprintf(req, sizeof(req),
                        "GET %s HTTP/1.1\r\nHost: %s\r\nConnection: close\r\nProxy-Connection: close\r\n\r\n", url, hostport);
                    int sent = 0;
                    while (sent < rlen) {
                        ssize_t w = write(fd, req + sent, (size_t)(rlen - sent));
                        if (w <= 0) { close(fd); return 55; }
                        sent += (int)w;
                    }
                    char buf[16384];
                    ssize_t total = 0;
                    ssize_t n;
                    while ((n = read(fd, buf + total, sizeof(buf) - 1 - (size_t)total)) > 0) {
                        total += n;
                        if (total >= (ssize_t)sizeof(buf) - 1) break;
                        buf[total] = '\0';
                        const char *hdr_end = strstr(buf, "\r\n\r\n");
                        if (hdr_end) {
                            const char *cl = strstr(buf, "Content-Length:");
                            if (!cl) cl = strstr(buf, "content-length:");
                            if (cl && cl < hdr_end) {
                                int expect = atoi(cl + 15);
                                ssize_t have_body = total - (hdr_end + 4 - buf);
                                if (have_body >= expect) break;
                            }
                        }
                    }
                    close(fd);
                    if (total <= 0) return 52;
                    buf[total] = '\0';
                    const char *body = strstr(buf, "\r\n\r\n");
                    if (body) {
                        body += 4;
                        fwrite(body, 1, (size_t)(total - (body - buf)), stdout);
                    }
                    return (strstr(buf, " 200 ") != NULL) ? 0 : 22;
                }
                """#
                try Data(cCode.utf8).write(to: cSrc)
                let cc = try ProcessRunner.run(
                    executable: "/usr/bin/clang",
                    arguments: ["-O2", "-o", baseProbe.path, cSrc.path],
                    timeout: 15.0
                )
                guard cc.exitCode == 0 else {
                    throw E2EError.message("clang probe compile failed: \(cc.stderrText)")
                }
            }
        }

        let target = dir.appendingPathComponent(name)
        try APFSCoWTestSupport.cloneExecutable(baseProbe, to: target)
        return E2EEnvironment.canonicalURL(target)
    }
}

public struct E2EDimensionTotals: Sendable {
    public var byProcess: [String: UInt64] = [:]
    public var byHost: [String: UInt64] = [:]
    public var byRule: [String: UInt64] = [:]
    public var byPolicy: [String: UInt64] = [:]
    public var byProtocol: [String: UInt64] = [:]
    public var totalUp: UInt64 = 0
    public var totalDown: UInt64 = 0
    private var seenBySessionAndID: [String: (up: UInt64, down: UInt64)] = [:]

    public init() {}

    public mutating func ingest(sessionID: String, connections: [E2EClashConnectionsSnapshot.Item]) {
        for item in connections {
            let key = "\(sessionID):\(item.id)"
            let prev = seenBySessionAndID[key] ?? (0, 0)
            let dUp = item.upload >= prev.up ? item.upload - prev.up : item.upload
            let dDown = item.download >= prev.down ? item.download - prev.down : item.download
            seenBySessionAndID[key] = (item.upload, item.download)
            let delta = dUp + dDown
            guard delta > 0 else { continue }

            totalUp += dUp
            totalDown += dDown

            let proc = item.processPath.isEmpty ? "系統 / 未知行程" : item.processPath
            let host = !item.host.isEmpty ? item.host : (!item.destinationIP.isEmpty ? item.destinationIP : "unknown")
            let rule = (item.rule.isEmpty || item.rule.caseInsensitiveCompare("final") == .orderedSame) ? "FINAL" : item.rule
            let policy = item.chains.first ?? "DIRECT"
            let proto = item.network.isEmpty ? "unknown" : item.network.uppercased()

            byProcess[proc, default: 0] += delta
            byHost[host, default: 0] += delta
            byRule[rule, default: 0] += delta
            byPolicy[policy, default: 0] += delta
            byProtocol[proto, default: 0] += delta
        }
    }

    public mutating func ingest(sessionID: String, apiConnections: [E2EAPIConnection]) {
        for item in apiConnections {
            let key = "\(sessionID):\(item.id)"
            let prev = seenBySessionAndID[key] ?? (0, 0)
            let dUp = item.uplink >= prev.up ? item.uplink - prev.up : item.uplink
            let dDown = item.downlink >= prev.down ? item.downlink - prev.down : item.downlink
            seenBySessionAndID[key] = (item.uplink, item.downlink)
            let delta = dUp + dDown
            guard delta > 0 else { continue }

            totalUp += dUp
            totalDown += dDown

            let rawProc = item.processInfo.processPath ?? ""
            let proc = rawProc.isEmpty ? "系統 / 未知行程" : rawProc
            let destHost: String = {
                if let colon = item.destination.lastIndex(of: ":") {
                    let prefix = String(item.destination[..<colon])
                    if prefix.hasPrefix("[") && prefix.hasSuffix("]") {
                        return String(prefix.dropFirst().dropLast())
                    }
                    return prefix
                }
                return item.destination
            }()
            let host = !item.domain.isEmpty ? item.domain : (!destHost.isEmpty ? destHost : "unknown")
            let rule = (item.rule.isEmpty || item.rule.caseInsensitiveCompare("final") == .orderedSame) ? "FINAL" : item.rule
            let policy = item.chain.first ?? (!item.outbound.isEmpty ? item.outbound : "DIRECT")
            let proto = item.network.isEmpty ? "unknown" : item.network.uppercased()

            byProcess[proc, default: 0] += delta
            byHost[host, default: 0] += delta
            byRule[rule, default: 0] += delta
            byPolicy[policy, default: 0] += delta
            byProtocol[proto, default: 0] += delta
        }
    }

    public mutating func reset() {
        byProcess.removeAll()
        byHost.removeAll()
        byRule.removeAll()
        byPolicy.removeAll()
        byProtocol.removeAll()
        totalUp = 0
        totalDown = 0
        seenBySessionAndID.removeAll()
    }
}
