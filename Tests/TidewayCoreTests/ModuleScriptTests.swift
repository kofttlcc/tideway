import Darwin
import Foundation
import Security
import Testing
import TidewayTestSupport
@testable import TidewayCore

private struct MockScriptNotificationPresenter: ScriptNotificationPresenter {
    func authorized() async -> Bool { true }
    func present(_ notification: ScriptNotification) async throws {}
}

private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func withLock<T>(_ body: (inout Value) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}

private final class LoopbackConnectProxyServer: @unchecked Sendable {
    private let listenFD: Int32
    let port: Int
    private let handler: @Sendable (_ method: String, _ path: String, _ proxyAuth: String?) -> (Int, String)
    private let stopped = LockedBox(false)
    private var acceptThread: Thread?

    init(handler: @escaping @Sendable (_ method: String, _ path: String, _ proxyAuth: String?) -> (Int, String)) throws {
        self.handler = handler
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw TidewayError.unavailable("socket failed") }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(0).bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindResult = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0, Darwin.listen(fd, 16) == 0 else {
            Darwin.close(fd)
            throw TidewayError.unavailable("bind/listen failed")
        }

        var boundAddr = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &boundAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(fd, $0, &len)
            }
        }
        guard nameResult == 0 else {
            Darwin.close(fd)
            throw TidewayError.unavailable("getsockname failed")
        }

        self.listenFD = fd
        self.port = Int(UInt16(bigEndian: boundAddr.sin_port))
        let thread = Thread { [weak self] in self?.serveLoop() }
        self.acceptThread = thread
        thread.start()
    }

    func stop() {
        stopped.withLock { $0 = true }
        Darwin.shutdown(listenFD, SHUT_RDWR)
        Darwin.close(listenFD)
    }

    deinit {
        stop()
    }

    private func serveLoop() {
        while !stopped.withLock({ $0 }) {
            var addr = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let client = withUnsafeMutablePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.accept(listenFD, $0, &len)
                }
            }
            if client < 0 {
                if errno == EINTR { continue }
                break
            }
            DispatchQueue.global().async { [handler] in
                Self.handleClient(client, handler: handler)
            }
        }
    }

    private static func readHeaders(fd: Int32) -> (headerText: String, leftover: Data)? {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        let delimiter = Data("\r\n\r\n".utf8)
        while buffer.count < 65536 {
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n <= 0 { return nil }
            buffer.append(contentsOf: chunk[..<n])
            if let range = buffer.range(of: delimiter) {
                let headerData = buffer[..<range.lowerBound]
                let leftover = Data(buffer[range.upperBound...])
                return (String(decoding: headerData, as: UTF8.self), leftover)
            }
        }
        return nil
    }

    private static func writeAll(fd: Int32, data: Data) {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < raw.count {
                let n = Darwin.write(fd, base.advanced(by: offset), raw.count - offset)
                if n <= 0 { break }
                offset += n
            }
        }
    }

    private static func handleClient(
        _ fd: Int32,
        handler: @Sendable (_ method: String, _ path: String, _ proxyAuth: String?) -> (Int, String)
    ) {
        defer { Darwin.close(fd) }
        guard let connect = readHeaders(fd: fd) else { return }
        let connectLines = connect.headerText.components(separatedBy: "\r\n")
        guard let requestLine = connectLines.first, requestLine.hasPrefix("CONNECT ") else { return }
        let proxyAuth = connectLines.first(where: { $0.lowercased().hasPrefix("proxy-authorization:") })?
            .split(separator: ":", maxSplits: 1)
            .dropFirst()
            .first?
            .trimmingCharacters(in: .whitespaces)

        writeAll(fd: fd, data: Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8))

        guard let inner = readHeaders(fd: fd) else { return }
        let innerLines = inner.headerText.components(separatedBy: "\r\n")
        let parts = (innerLines.first ?? "").split(separator: " ")
        let method = parts.count >= 1 ? String(parts[0]) : "GET"
        let path = parts.count >= 2 ? String(parts[1]) : "/"

        let (status, body) = handler(method, path, proxyAuth)
        let bodyData = Data(body.utf8)
        let responseHead = "HTTP/1.1 \(status) OK\r\nContent-Type: application/json\r\nContent-Length: \(bodyData.count)\r\nConnection: close\r\n\r\n"
        writeAll(fd: fd, data: Data(responseHead.utf8) + bodyData)
    }
}

private enum ModuleScriptTestFixtures {
    static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .resolvingSymlinksInPath()
    }

    static func makeIsolatedTempDir(_ label: String) throws -> URL {
        try APFSCoWTestSupport.makeIsolatedTempDir(suite: "module-script", label: label)
    }

    static func builtScriptWorkerURL() throws -> URL {
        var candidates: [URL] = []
        var testBundleCursor = Bundle(for: LockedBox<Int>.self).bundleURL.resolvingSymlinksInPath()
        for _ in 0..<5 {
            candidates.append(testBundleCursor.appendingPathComponent("ScriptWorker"))
            testBundleCursor = testBundleCursor.deletingLastPathComponent()
        }
        if let arg0 = CommandLine.arguments.first, !arg0.isEmpty {
            var cursor = URL(fileURLWithPath: arg0).resolvingSymlinksInPath()
            for _ in 0..<6 {
                cursor = cursor.deletingLastPathComponent()
                candidates.append(cursor.appendingPathComponent("ScriptWorker"))
            }
        }
        for bundle in Bundle.allBundles where bundle.bundleURL.pathExtension == "xctest" {
            candidates.append(bundle.bundleURL.deletingLastPathComponent().appendingPathComponent("ScriptWorker"))
        }
        candidates.append(URL(fileURLWithPath: "/tmp/tideway-shared-scratch/scratch/arm64-apple-macosx/debug/ScriptWorker"))
        candidates.append(repoRoot.appendingPathComponent(".build/test-scratch/out/Products/Debug/ScriptWorker"))
        candidates.append(repoRoot.appendingPathComponent(".build/test-scratch/debug/ScriptWorker"))
        candidates.append(repoRoot.appendingPathComponent(".build/out/Products/Debug/ScriptWorker"))
        candidates.append(repoRoot.appendingPathComponent(".build/debug/ScriptWorker"))
        if let found = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) {
            return found.resolvingSymlinksInPath()
        }
        throw TidewayError.unavailable("ScriptWorker built binary not found")
    }

    static func prepareSandboxedWorkerApp(in dir: URL, entitlements: URL) throws -> (executable: URL, sha256: String, cdhash: String, requirement: String) {
        let built = try builtScriptWorkerURL()
        let (_, binary) = try APFSCoWTestSupport.stageSignedScriptWorkerApp(
            from: built,
            entitlements: entitlements,
            into: dir
        )

        var staticCode: SecStaticCode?
        var info: CFDictionary?
        guard SecStaticCodeCreateWithPath(binary as CFURL, [], &staticCode) == errSecSuccess, let staticCode,
              SecStaticCodeCheckValidity(staticCode, [], nil) == errSecSuccess,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any],
              let unique = dict[kSecCodeInfoUnique as String] as? Data else {
            throw TidewayError.unavailable("unable to inspect ad-hoc signed ScriptWorker")
        }
        let cdhash = unique.map { String(format: "%02x", $0) }.joined()
        let digest = sha256(try Data(contentsOf: binary))
        let requirement = try ProductIdentity.requirement(for: binary)
        return (binary.resolvingSymlinksInPath(), digest, cdhash, requirement)
    }

    static func extractNativeScriptOwnerPrelude() throws -> String {
        let ownerURL = repoRoot.appendingPathComponent("Sources/TidewayNativeTransport/NativeScriptOwner.swift")
        let source = try String(contentsOf: ownerURL, encoding: .utf8)
        let marker = "private static let prelude=\"\"\"\n"
        guard let startRange = source.range(of: marker),
              let endRange = source.range(of: "\n    \"\"\"", range: startRange.upperBound..<source.endIndex) else {
            throw TidewayError.unavailable("NativeScriptOwner.prelude not found")
        }
        return String(source[startRange.upperBound..<endRange.lowerBound])
    }

    static let po0SGModule = #"""
    #!name=po0 防火墙自动加白
    #!desc=调用 po0 防火墙 API 将本机当前出口 IP 加入白名单。支持多 token（英文逗号分割，对应多台机器），network-changed 事件与每 10 分钟 cron 自动触发，附带手动刷新面板。
    #!category=po0
    #!author=reallinzc
    #!arguments=tokens:""
    #!arguments-desc=tokens: po0 防火墙 API token（pgnfw_ 开头），多台机器用英文逗号 , 分割；可选在 token 后加 @槽位（如 pgnfw_xxx@0）钉固定坑位、永不被淘汰

    [Rule]
    # 加白 API 必须直连，确保 API 看到的是本机真实出口 IP 而不是代理出口
    IP-CIDR,124.221.69.228/32,DIRECT,no-resolve

    [Script]
    po0-fw-cron = type=cron,cronexp="*/10 * * * *",script-path=https://raw.githubusercontent.com/reallinzc/po0fw/main/scripts/po0-firewall-whitelist.js,timeout=60,argument="tokens={{{tokens}}}"
    po0-fw-event = type=event,event-name=network-changed,script-path=https://raw.githubusercontent.com/reallinzc/po0fw/main/scripts/po0-firewall-whitelist.js,timeout=60,argument="tokens={{{tokens}}}"
    po0-fw-panel = type=generic,script-path=https://raw.githubusercontent.com/reallinzc/po0fw/main/scripts/po0-firewall-whitelist.js,timeout=60,argument="tokens={{{tokens}}}"

    [Panel]
    po0-fw = script-name=po0-fw-panel,title=po0 防火墙加白,content=点击刷新,update-interval=300
    """#

    static let po0ScriptJS = #"""
    var INLINE_TOKENS = "";

    var API_BASE = "https://124.221.69.228/api/firewall/"; // + <token> + "/add"
    var STORE_PREFIX = "po0_fw_";
    var TOKENS_KEY = "po0fw_tokens";
    var HIST_WINDOW_MS = 24 * 3600 * 1000;

    var isQX = typeof $task !== "undefined";
    var isTidewayLike = typeof $httpClient !== "undefined";

    function storeRead(key) {
      if (isQX) return $prefs.valueForKey(key);
      if (typeof $persistentStore !== "undefined") return $persistentStore.read(key);
      return null;
    }

    function storeWrite(value, key) {
      if (isQX) return $prefs.setValueForKey(value, key);
      if (typeof $persistentStore !== "undefined") return $persistentStore.write(value, key);
      return false;
    }

    function notify(title, subtitle, body) {
      if (isQX) $notify(title, subtitle, body);
      else if (typeof $notification !== "undefined") $notification.post(title, subtitle, body);
    }

    function httpRequest(method, opts) {
      return new Promise(function (resolve) {
        if (isQX) {
          opts.method = method;
          $task.fetch(opts).then(
            function (resp) {
              resolve({ body: resp.body, status: resp.statusCode });
            },
            function (err) {
              resolve({ error: String((err && err.error) || err) });
            }
          );
        } else if (isTidewayLike) {
          var fn = method === "POST" ? $httpClient.post : $httpClient.get;
          fn(opts, function (error, response, body) {
            if (error) resolve({ error: String(error) });
            else resolve({ body: body, status: response && (response.status || response.statusCode) });
          });
        } else {
          resolve({ error: "unsupported client" });
        }
      });
    }

    function getArgumentTokens() {
      if (typeof $argument === "undefined" || $argument === null) return "";
      if (typeof $argument === "object") return String($argument.tokens || "");
      if (typeof $argument === "string" && $argument.length > 0) {
        if (/^["'].*["']$/.test($argument)) $argument = $argument.slice(1, -1);
        if ($argument.charAt(0) === "{") {
          try {
            return String(JSON.parse($argument).tokens || "");
          } catch (e) {}
        }
        var pairs = $argument.split("&");
        for (var i = 0; i < pairs.length; i++) {
          var idx = pairs[i].indexOf("=");
          if (idx > 0 && pairs[i].slice(0, idx) === "tokens") {
            return decodeURIComponent(pairs[i].slice(idx + 1));
          }
        }
        if ($argument.indexOf("pgnfw_") === 0) return $argument;
      }
      return "";
    }

    function onCellular() {
      try {
        var iface =
          ($network.v4 && $network.v4.primaryInterface) ||
          ($network.v6 && $network.v6.primaryInterface) ||
          "";
        return iface.indexOf("pdp_ip") === 0;
      } catch (e) {
        return false;
      }
    }

    function finish(title, content, allOk) {
      if (isQX) {
        $done();
        return;
      }
      $done({
        title: title,
        content: content,
        icon: allOk ? "checkmark.shield" : "exclamationmark.shield",
        "icon-color": allOk ? "#34C759" : "#FF3B30",
      });
    }

    function sameC24(a, b) {
      if (!a || !b) return false;
      a = String(a);
      b = String(b);
      if (a === b) return true;
      if (a.slice(-3) !== "/24" && b.slice(-3) !== "/24") return false;
      var pa = a.replace("/24", "").split(".");
      var pb = b.replace("/24", "").split(".");
      return (
        pa.length === 4 && pb.length === 4 && pa[0] === pb[0] && pa[1] === pb[1] && pa[2] === pb[2]
      );
    }

    function readHistory(key) {
      try {
        var h = JSON.parse(storeRead(key) || "[]");
        var cutoff = Date.now() - HIST_WINDOW_MS;
        return h.filter(function (e) {
          return e.ts > cutoff;
        });
      } catch (e) {
        return [];
      }
    }

    function apiCall(token, slot) {
      var url = API_BASE + encodeURIComponent(token) + "/add";
      if (slot !== null && slot !== undefined && slot !== "") {
        url += "?slot=" + encodeURIComponent(slot);
      }
      return httpRequest("POST", {
        url: url,
        headers: { "Content-Type": "application/json" },
        body: "",
        timeout: 15,
      }).then(function (r) {
        if (r.error) return { error: r.error };
        var data = null;
        try {
          data = JSON.parse(r.body);
        } catch (e) {}
        if (r.status === 403) {
          return {
            error: "槽位冲突：本机 IP 已在其它槽位，请先去 UI 删除",
            conflict: true,
            currentIp: data && data.currentIp,
          };
        }
        if (!data) return { error: "响应异常: " + String(r.body).slice(0, 80) };
        var raw = Array.isArray(data.whitelist) ? data.whitelist : [];
        data.slotOf = {};
        raw.forEach(function (e) {
          if (e && typeof e === "object" && e.slot !== null && e.slot !== undefined) {
            data.slotOf[e.ip] = e.slot;
          }
        });
        data.whitelist = raw.map(function (e) {
          return e && typeof e === "object" ? e.ip : e;
        });
        data.applied =
          data.enabled === true &&
          data.whitelist.some(function (ip) {
            return sameC24(ip, data.currentIp);
          });
        return data;
      });
    }

    function ensureWhitelisted(item, index) {
      var kvState = STORE_PREFIX + index;
      var kvHist = STORE_PREFIX + "hist_" + index;
      var cellular = onCellular();
      var ctx = { kvState: kvState, kvHist: kvHist, slot: item.slot };

      return apiCall(item.token, item.slot).then(function (st) {
        if (st.applied) {
          var hist = readHistory(kvHist);
          var last = hist.length ? hist[hist.length - 1] : null;
          if (!last || last.ip !== st.currentIp) {
            hist.push({ ip: st.currentIp, src: cellular ? "cell" : "fixed", ts: Date.now() });
            storeWrite(JSON.stringify(hist.slice(-10)), kvHist);
          }
        }
        ctx.st = st;
        return ctx;
      });
    }

    function describe(index, ctx) {
      var st = ctx.st;
      var pin = ctx.slot !== null && ctx.slot !== undefined && ctx.slot !== "" ? " 📌" + ctx.slot : "";
      var head = "#" + (index + 1) + pin + " ";
      if (st.error) return head + "❌ " + st.error;
      if (st.enabled === false) return head + "⚠️ 防火墙未启用";
      if (!st.applied) return head + "❌ 加白未生效 " + st.whitelist.length + "/" + st.limit;

      var hist = readHistory(ctx.kvHist);
      var cellIps = {};
      hist.forEach(function (e) {
        if (e.src === "cell") cellIps[e.ip] = true;
      });
      var slotOf = st.slotOf || {};
      var ips = st.whitelist
        .map(function (ip) {
          var slotTag = slotOf[ip] !== undefined ? " 📌" + slotOf[ip] : "";
          return ip + slotTag + (cellIps[ip] ? " 📶" : "") + (sameC24(ip, st.currentIp) ? " ←" : "");
        })
        .join("\n    ");
      return head + "✅ " + st.whitelist.length + "/" + st.limit + "\n    " + ips;
    }

    var tokens = (getArgumentTokens() || storeRead(TOKENS_KEY) || INLINE_TOKENS || "")
      .split(/[,|;、\s]+/)
      .map(function (s) {
        return s.trim();
      })
      .filter(function (s) {
        return s.indexOf("pgnfw_") === 0;
      })
      .map(function (s) {
        var at = s.indexOf("@");
        if (at === -1) return { token: s, slot: null };
        var n = parseInt(s.slice(at + 1), 10);
        return { token: s.slice(0, at), slot: isNaN(n) ? null : n };
      });

    if (tokens.length === 0) {
      notify(
        "po0 防火墙加白",
        "未配置 token",
        "模块参数 tokens / 存储 key po0fw_tokens / 脚本内 INLINE_TOKENS 三选一填入 pgnfw_ token"
      );
      finish("po0 加白：未配置 token", "请填入 pgnfw_ token，多个用 | 分割", false);
    } else {
      Promise.all(
        tokens.map(function (t, i) {
          return ensureWhitelisted(t, i);
        })
      ).then(function (results) {
        var okCount = 0;
        var exitIp = "?";
        var lines = [];
        var changed = false;

        for (var i = 0; i < results.length; i++) {
          var st = results[i].st;
          if (st.applied) okCount++;
          if (st.currentIp) exitIp = st.currentIp;
          lines.push(describe(i, results[i]));

          var state = (st.currentIp || "?") + "|" + (st.applied ? "1" : "0");
          if (storeRead(results[i].kvState) !== state) {
            storeWrite(state, results[i].kvState);
            changed = true;
          }
        }

        var allOk = okCount === results.length;
        var title =
          "po0 加白 " + okCount + "/" + results.length + " · 出口 " + exitIp + (onCellular() ? " 📶" : "");
        var content = lines.join("\n");

        if (changed) {
          notify("po0 防火墙加白", title, content);
        }
        finish(title, content, allOk);
      });
    }
    """#
}

@Suite("M2 Tideway Module, Cron & ScriptWorker End-to-End Tests")
struct ModuleScriptTests {
    @Test("po0-firewall-whitelist.sgmodule parses metadata, rules, scripts, panel, and compiles via ModuleCompiler")
    func po0ModuleParseAndRuleMatch() throws {
        let doc = try TidewayDocument(ModuleScriptTestFixtures.po0SGModule, source: "po0-firewall-whitelist.sgmodule")
        #expect(doc.metadata["name"] == "po0 防火墙自动加白")
        #expect(doc.metadata["category"] == "po0")
        #expect(doc.metadata["author"] == "reallinzc")
        #expect(doc.metadata["arguments"] == "tokens:\"\"")
        #expect(doc.metadata["arguments-desc"]?.contains("pgnfw_") == true)

        let ruleEntries = doc.entries.filter { $0.section == "Rule" }
        #expect(ruleEntries.count == 1)
        let ruleFields = try TidewayLexer.fields(ruleEntries[0].text)
        #expect(ruleFields == ["IP-CIDR", "124.221.69.228/32", "DIRECT", "no-resolve"])
        let ruleMatch = try CoreNetworkHelpers.ruleMatch(type: ruleFields[0], value: ruleFields[1])
        #expect(ruleMatch["ip_cidr"] as? String == "124.221.69.228/32")

        let scriptEntries = doc.entries.filter { $0.section == "Script" }
        #expect(scriptEntries.count == 3)
        for entry in scriptEntries {
            let (name, value) = try TidewayLexer.assignment(entry.text)
            let opts = try TidewayLexer.options(value)
            #expect(["po0-fw-cron", "po0-fw-event", "po0-fw-panel"].contains(name))
            #expect(opts["timeout"] == "60")
            #expect(opts["argument"] == "tokens={{{tokens}}}")
        }

        let panelEntries = doc.entries.filter { $0.section == "Panel" }
        #expect(panelEntries.count == 1)
        let (panelName, panelVal) = try TidewayLexer.assignment(panelEntries[0].text)
        let panelOpts = try TidewayLexer.options(panelVal)
        #expect(panelName == "po0-fw")
        #expect(panelOpts["script-name"] == "po0-fw-panel")
        #expect(panelOpts["title"] == "po0 防火墙加白")
        #expect(panelOpts["content"] == "点击刷新")
        #expect(panelOpts["update-interval"] == "300")

        var capabilities = ModuleCapabilities()
        capabilities.literalIPNoResolve = true
        capabilities.panelExtension = true
        let candidate = try ModuleCompiler.prepare(
            ModuleScriptTestFixtures.po0SGModule,
            source: "po0-firewall-whitelist.sgmodule",
            arguments: ["tokens": "pgnfw_tokenA@0,pgnfw_tokenB"],
            capabilities: capabilities
        )
        #expect(candidate.enabled)
        #expect(candidate.parameters["tokens"] == "pgnfw_tokenA@0,pgnfw_tokenB")
        let expandedCron = candidate.expanded.entries.first { $0.section == "Script" && $0.text.hasPrefix("po0-fw-cron") }
        let (_, cronVal) = try TidewayLexer.assignment(try #require(expandedCron).text)
        let cronOpts = try TidewayLexer.options(cronVal)
        #expect(cronOpts["argument"] == "tokens=pgnfw_tokenA@0,pgnfw_tokenB")
    }

    @Test("CronExpression '*/10 * * * *' triggers at 0, 10, 20, 30, 40, 50 minutes")
    func po0CronExpressionMatchesTenMinuteBoundaries() throws {
        let utc = try #require(TimeZone(identifier: "UTC"))
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = utc

        let expr = try CronExpression("*/10 * * * *")
        #expect(!expr.hasDOMAndDOWRestriction)

        for minute in [0, 10, 20, 30, 40, 50] {
            let date = try #require(cal.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 4, minute: minute, second: 0)))
            #expect(expr.matches(date, timeZone: utc))
        }
        for minute in [1, 5, 9, 11, 25, 49, 59] {
            let date = try #require(cal.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 4, minute: minute, second: 0)))
            #expect(!expr.matches(date, timeZone: utc))
        }
        let nonZeroSec = try #require(cal.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 4, minute: 20, second: 1)))
        #expect(!expr.matches(nonZeroSec, timeZone: utc))
    }

    @Test("ScriptWorker executes po0-firewall-whitelist.js unconfigured and configured flows with persistence, loopback HTTP, network, notifications, and Tideway JS APIs")
    func scriptWorkerEndToEndPo0AndTidewayAPIs() async throws {
        let dir = try ModuleScriptTestFixtures.makeIsolatedTempDir("e2e")
        defer { try? FileManager.default.removeItem(at: dir) }

        let entitlements = ModuleScriptTestFixtures.repoRoot.appendingPathComponent("Packaging/ScriptWorker.entitlements")
        let identity = try ModuleScriptTestFixtures.prepareSandboxedWorkerApp(in: dir, entitlements: entitlements)
        let supervisor = try ScriptSupervisor(
            executable: identity.executable,
            sha256: identity.sha256,
            cdhash: identity.cdhash,
            requirement: identity.requirement
        )

        let hostRoot = dir.appendingPathComponent("host", isDirectory: true)
        try FileManager.default.createDirectory(at: hostRoot, withIntermediateDirectories: true)
        let host = try ScriptHost(root: hostRoot, vault: MemoryVault(), notificationPresenter: MockScriptNotificationPresenter())

        let recordedNotifications = LockedBox<[ScriptNotification]>([])
        await host.setNotificationHandler { notification, _ in
            recordedNotifications.withLock { $0.append(notification) }
            return true
        }

        // 1. Unconfigured tokens="" ($argument = "tokens=")
        let unconfiguredGlobals = try JSONSerialization.data(withJSONObject: [
            "$argument": "tokens=",
            "$script": ["name": "po0-fw-panel", "type": "generic", "startTime": Date().timeIntervalSince1970, "sessionID": "run1", "binaryBodyMode": false],
            "$network": ["v4": ["primaryInterface": "en0"], "v6": ["primaryInterface": NSNull()]],
            "$input": ["purpose": "panel", "panelName": "po0-fw"],
            "$trigger": "button",
        ])
        let runUnconfigured = ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(ModuleScriptTestFixtures.po0ScriptJS.utf8)), networkEpoch: 1, event: "button")
        let unconfiguredResult = await supervisor.run(
            source: ModuleScriptTestFixtures.po0ScriptJS,
            globals: unconfiguredGlobals,
            name: "po0-fw-panel",
            timeout: 10,
            context: ScriptHostContext(run: runUnconfigured, sourceID: "po0-fw", endpoint: nil, policies: ["DIRECT"], mock: false),
            host: host
        )
        #expect(unconfiguredResult.execution.status == "success")
        #expect(unconfiguredResult.execution.childReaped)
        let unconfDone = try JSONSerialization.jsonObject(with: try #require(unconfiguredResult.execution.value)) as? [String: Any]
        #expect(unconfDone?["title"] as? String == "po0 加白：未配置 token")
        #expect(unconfDone?["icon"] as? String == "exclamationmark.shield")
        #expect(unconfDone?["icon-color"] as? String == "#FF3B30")
        let notifCount1 = recordedNotifications.withLock { $0.count }
        #expect(notifCount1 == 1)

        // 2. Configured tokens with real loopback CONNECT proxy & HTTP server (mock: false)
        let conflictMode = LockedBox(false)
        let requestedPaths = LockedBox<[String]>([])
        let expectedUser = CoreNetworkHelpers.brokerUsername(for: "DIRECT")
        let expectedAuth = "Basic " + Data("\(expectedUser):broker-secret".utf8).base64EncodedString()
        let authMatched = LockedBox(true)

        let proxy = try LoopbackConnectProxyServer { method, path, proxyAuth in
            if proxyAuth != expectedAuth {
                authMatched.withLock { $0 = false }
            }
            requestedPaths.withLock { $0.append("\(method) \(path)") }
            if conflictMode.withLock({ $0 }) && path.contains("pgnfw_tokenA") {
                return (403, #"{"enabled":true,"whitelist":[{"ip":"203.0.113.0/24","slot":2}],"limit":5,"currentIp":"203.0.113.0/24"}"#)
            }
            return (200, #"{"enabled":true,"whitelist":[{"ip":"203.0.113.0/24","slot":0},{"ip":"198.51.100.1"}],"limit":5,"currentIp":"203.0.113.0/24"}"#)
        }
        defer { proxy.stop() }

        let localPo0JS = ModuleScriptTestFixtures.po0ScriptJS.replacingOccurrences(
            of: "https://124.221.69.228/api/firewall/",
            with: "http://127.0.0.1:\(proxy.port)/api/firewall/"
        )
        let endpoint = BrokerEndpoint(port: proxy.port, username: expectedUser, password: "broker-secret")

        // 2a. First run on cellular (pdp_ip0) -> status changed, notification sent, 📶 tagged
        let runCell = ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(localPo0JS.utf8)), networkEpoch: 2, event: "button")
        let globalsCell = try JSONSerialization.data(withJSONObject: [
            "$argument": "tokens=pgnfw_tokenA@0,pgnfw_tokenB",
            "$script": ["name": "po0-fw-panel", "type": "generic", "startTime": Date().timeIntervalSince1970, "sessionID": "run2", "binaryBodyMode": false],
            "$network": ["v4": ["primaryInterface": "pdp_ip0", "primaryAddress": "10.0.0.2"], "v6": ["primaryInterface": NSNull()]],
            "$input": ["purpose": "panel", "panelName": "po0-fw"],
            "$trigger": "button",
        ])
        let resCell = await supervisor.run(
            source: localPo0JS,
            globals: globalsCell,
            name: "po0-fw-panel",
            timeout: 10,
            context: ScriptHostContext(run: runCell, sourceID: "po0-fw", endpoint: endpoint, policies: ["DIRECT"], mock: false),
            host: host
        )
        #expect(resCell.execution.status == "success")
        #expect(authMatched.withLock { $0 })
        let pathsRun1 = requestedPaths.withLock { $0 }
        #expect(pathsRun1.contains("POST /api/firewall/pgnfw_tokenA/add?slot=0"))
        #expect(pathsRun1.contains("POST /api/firewall/pgnfw_tokenB/add"))

        let doneCell = try JSONSerialization.jsonObject(with: try #require(resCell.execution.value)) as? [String: Any]
        #expect(doneCell?["title"] as? String == "po0 加白 2/2 · 出口 203.0.113.0/24 📶")
        #expect((doneCell?["content"] as? String)?.contains("✅ 2/5") == true)
        #expect((doneCell?["content"] as? String)?.contains("203.0.113.0/24 📌0 📶 ←") == true)
        #expect(doneCell?["icon"] as? String == "checkmark.shield")
        #expect(doneCell?["icon-color"] as? String == "#34C759")
        #expect(recordedNotifications.withLock { $0.count } == 2)

        // 2b. Second run on Wi-Fi (en0), same IP -> persistentStore suppresses duplicate notification, history keeps 📶
        let runWifi = ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(localPo0JS.utf8)), networkEpoch: 3, event: "cron")
        let globalsWifi = try JSONSerialization.data(withJSONObject: [
            "$argument": "tokens=pgnfw_tokenA@0,pgnfw_tokenB",
            "$script": ["name": "po0-fw-cron", "type": "cron", "startTime": Date().timeIntervalSince1970, "sessionID": "run3", "binaryBodyMode": false],
            "$network": ["v4": ["primaryInterface": "en0", "primaryAddress": "192.168.1.10"], "v6": ["primaryInterface": NSNull()]],
            "$cronexp": "*/10 * * * *",
            "$trigger": "cron",
        ])
        let resWifi = await supervisor.run(
            source: localPo0JS,
            globals: globalsWifi,
            name: "po0-fw-cron",
            timeout: 10,
            context: ScriptHostContext(run: runWifi, sourceID: "po0-fw", endpoint: endpoint, policies: ["DIRECT"], mock: false),
            host: host
        )
        #expect(resWifi.execution.status == "success")
        let doneWifi = try JSONSerialization.jsonObject(with: try #require(resWifi.execution.value)) as? [String: Any]
        #expect(doneWifi?["title"] as? String == "po0 加白 2/2 · 出口 203.0.113.0/24")
        #expect((doneWifi?["content"] as? String)?.contains("203.0.113.0/24 📌0 📶 ←") == true)
        #expect(recordedNotifications.withLock { $0.count } == 2)

        // 2c. Third run with HTTP 403 conflict on tokenA -> error icon & conflict message
        conflictMode.withLock { $0 = true }
        let runConflict = ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(localPo0JS.utf8)), networkEpoch: 4, event: "button")
        let resConflict = await supervisor.run(
            source: localPo0JS,
            globals: globalsWifi,
            name: "po0-fw-panel",
            timeout: 10,
            context: ScriptHostContext(run: runConflict, sourceID: "po0-fw", endpoint: endpoint, policies: ["DIRECT"], mock: false),
            host: host
        )
        #expect(resConflict.execution.status == "success")
        let doneConflict = try JSONSerialization.jsonObject(with: try #require(resConflict.execution.value)) as? [String: Any]
        #expect(doneConflict?["title"] as? String == "po0 加白 1/2 · 出口 203.0.113.0/24")
        #expect((doneConflict?["content"] as? String)?.contains("槽位冲突") == true)
        #expect(doneConflict?["icon"] as? String == "exclamationmark.shield")
        #expect(doneConflict?["icon-color"] as? String == "#FF3B30")

        // 3. Tideway JS bridge compatibility checks ($notification 4th arg, $httpClient statusCode, $persistentStore undefined, $httpAPI, $utils, $environment, $script, $input, $trigger)
        await host.setControl { data, _ in
            let body = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            if body["op"] as? String == "tideway.groups" {
                return (try? JSONSerialization.data(withJSONObject: ["value": ["mode": "rule", "groups": ["Proxy"]]])) ?? Data()
            }
            return Data(#"{"ok":true}"#.utf8)
        }

        let compatJS = #"""
        $persistentStore.write("temp-val", "compat_key");
        const readBefore = $persistentStore.read("compat_key");
        const cleared = $persistentStore.write(undefined, "compat_key");
        const readAfter = $persistentStore.read("compat_key");

        $notification.post("Title", "Sub", "Body", { url: "https://example.com", sound: false });
        let invalidNotifyThrew = false;
        try { $notification.post("Title", "Sub", "Body", "bad-options"); } catch (e) { invalidNotifyThrew = true; }

        const utilsGeo = $utils.geoip;
        const utilsJSON = JSON.stringify($utils);

        $httpClient.post("http://127.0.0.1:\#(proxy.port)/api/firewall/pgnfw_compat/add", function (err, resp, body) {
          $httpAPI("GET", "/v1/policies", function (apiErr, apiResp, apiData) {
            $httpAPI("POST", "/v1/custom/unsupported", { x: 1 }, function (unsupErr, unsupResp, unsupData) {
              $done({
                readBefore,
                cleared,
                readAfter,
                invalidNotifyThrew,
                utilsGeoIsUndefined: utilsGeo === undefined,
                utilsJSON,
                httpStatus: resp && resp.status,
                httpStatusCode: resp && resp.statusCode,
                envSystem: $environment && $environment.system,
                scriptName: $script && $script.name,
                trigger: $trigger,
                inputPurpose: $input && $input.purpose,
                policiesErr: apiErr,
                policiesBody: apiData,
                unsupErr: unsupErr && unsupErr.error
              });
            });
          });
        });
        """#
        let runCompat = ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(compatJS.utf8)), networkEpoch: 5, event: "button")
        let globalsCompat = try JSONSerialization.data(withJSONObject: [
            "$script": ["name": "compat-script", "type": "generic"],
            "$input": ["purpose": "panel", "panelName": "compat"],
            "$trigger": "button",
            "$environment": ["system": "macOS", "language": "zh-Hant", "compatibility": "Tideway"]
        ])
        let resCompat = await supervisor.run(
            source: compatJS,
            globals: globalsCompat,
            name: "compat-script",
            timeout: 10,
            context: ScriptHostContext(run: runCompat, sourceID: "compat", endpoint: endpoint, policies: ["DIRECT"], mock: false),
            host: host
        )
        #expect(resCompat.execution.status == "success")
        #expect(resCompat.execution.childReaped)
        let compatDone = try JSONSerialization.jsonObject(with: try #require(resCompat.execution.value)) as? [String: Any]
        #expect(compatDone?["readBefore"] as? String == "temp-val")
        #expect(compatDone?["cleared"] as? Bool == true)
        #expect(compatDone?["readAfter"] is NSNull)
        #expect(compatDone?["invalidNotifyThrew"] as? Bool == true)
        #expect(compatDone?["utilsGeoIsUndefined"] as? Bool == true)
        #expect(compatDone?["utilsJSON"] as? String == "{}")
        #expect(compatDone?["httpStatus"] as? Int == 200)
        #expect(compatDone?["httpStatusCode"] as? Int == 200)
        #expect(compatDone?["envSystem"] as? String == "macOS")
        #expect(compatDone?["scriptName"] as? String == "compat-script")
        #expect(compatDone?["trigger"] as? String == "button")
        #expect(compatDone?["inputPurpose"] as? String == "panel")
        #expect(compatDone?["policiesErr"] is NSNull)
        #expect((compatDone?["policiesBody"] as? String)?.contains("Proxy") == true)
        #expect(compatDone?["unsupErr"] as? String == "unsupported-http-api:POST /v1/custom/unsupported")
    }

    @Test("9-token po0fw Promise.all completes promptly without SIGKILL timeout in direct and NativeScriptOwner.prelude modes")
    func nineTokenPo0PromiseAllCompletesWithoutTimeoutHang() async throws {
        let dir = try ModuleScriptTestFixtures.makeIsolatedTempDir("nine-tokens")
        defer { try? FileManager.default.removeItem(at: dir) }

        let entitlements = ModuleScriptTestFixtures.repoRoot.appendingPathComponent("Packaging/ScriptWorker.entitlements")
        let identity = try ModuleScriptTestFixtures.prepareSandboxedWorkerApp(in: dir, entitlements: entitlements)
        let supervisor = try ScriptSupervisor(
            executable: identity.executable,
            sha256: identity.sha256,
            cdhash: identity.cdhash,
            requirement: identity.requirement
        )

        let hostRoot = dir.appendingPathComponent("host", isDirectory: true)
        try FileManager.default.createDirectory(at: hostRoot, withIntermediateDirectories: true)
        let host = try ScriptHost(root: hostRoot, vault: MemoryVault(), notificationPresenter: MockScriptNotificationPresenter())
        await host.setNotificationHandler { _, _ in true }

        let proxy = try LoopbackConnectProxyServer { _, _, _ in
            Thread.sleep(forTimeInterval: 0.15)
            return (200, #"{"enabled":true,"whitelist":[{"ip":"203.0.113.0/24","slot":0}],"limit":5,"currentIp":"203.0.113.0/24"}"#)
        }
        defer { proxy.stop() }

        let expectedUser = CoreNetworkHelpers.brokerUsername(for: "DIRECT")
        let endpoint = BrokerEndpoint(port: proxy.port, username: expectedUser, password: "broker-secret")
        let localPo0JS = ModuleScriptTestFixtures.po0ScriptJS.replacingOccurrences(
            of: "https://124.221.69.228/api/firewall/",
            with: "http://127.0.0.1:\(proxy.port)/api/firewall/"
        )
        let tokens = (1...9).map { "pgnfw_\($0)" }.joined(separator: ",")
        let globals = try JSONSerialization.data(withJSONObject: [
            "$argument": "tokens=\(tokens)",
            "$script": ["name": "po0-fw-panel", "type": "generic", "startTime": Date().timeIntervalSince1970, "sessionID": "run9", "binaryBodyMode": false],
            "$network": ["v4": ["primaryInterface": "en0", "primaryAddress": "192.168.1.10"], "v6": ["primaryInterface": NSNull()]],
            "$input": ["purpose": "panel", "panelName": "po0-fw"],
            "$trigger": "button",
        ])

        // 1. Direct ScriptWorker mode
        let directRun = ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(localPo0JS.utf8)), networkEpoch: 1, event: "button")
        let directResult = await supervisor.run(
            source: localPo0JS,
            globals: globals,
            name: "po0-fw-panel",
            timeout: 5,
            context: ScriptHostContext(run: directRun, sourceID: "po0-fw", endpoint: endpoint, policies: ["DIRECT"], mock: false),
            host: host
        )
        #expect(directResult.execution.status == "success")
        #expect(directResult.execution.childReaped)
        let directDone = try JSONSerialization.jsonObject(with: try #require(directResult.execution.value)) as? [String: Any]
        #expect((directDone?["content"] as? String)?.contains("pending-request-limit") == true)

        // 2. NativeScriptOwner.prelude mode
        let prelude = try ModuleScriptTestFixtures.extractNativeScriptOwnerPrelude()
        let replies = LockedBox<[UUID: Data]>([:])
        await host.setControl { data, run in
            let req = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            let ctx = ScriptHostContext(run: run, sourceID: "po0-fw", endpoint: endpoint, policies: ["DIRECT"], mock: false)
            if req["op"] as? String == "tideway.logbook",
               let text = req["content"] as? String,
               text.hasPrefix("TIDEWAY_NATIVE_HOST_V1:"),
               let body = String(text.dropFirst("TIDEWAY_NATIVE_HOST_V1:".count)).data(using: .utf8) {
                let res = await host.call(body, context: ctx)
                replies.withLock { $0[run.runID] = res }
                return Data(#"{"ok":true}"#.utf8)
            }
            if req["op"] as? String == "tideway.groups",
               let res = replies.withLock({ $0.removeValue(forKey: run.runID) }),
               let obj = try? JSONSerialization.jsonObject(with: res) {
                return (try? JSONSerialization.data(withJSONObject: ["value": ["$nativeReply": obj]])) ?? Data()
            }
            if req["op"] as? String == "tideway.retest",
               let text = req["group"] as? String,
               text.hasPrefix("TIDEWAY_NATIVE_HTTP_V1:"),
               let body = String(text.dropFirst("TIDEWAY_NATIVE_HTTP_V1:".count)).data(using: .utf8) {
                let res = await host.call(body, context: ctx)
                let obj = (try? JSONSerialization.jsonObject(with: res)) ?? ["error": "native-http-error"]
                return (try? JSONSerialization.data(withJSONObject: ["value": obj])) ?? Data()
            }
            return Data(#"{"error":"unsupported"}"#.utf8)
        }

        let preludeSource = prelude + "\n" + localPo0JS
        let preludeRun = ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(preludeSource.utf8)), networkEpoch: 2, event: "button")
        let preludeResult = await supervisor.run(
            source: preludeSource,
            globals: globals,
            name: "po0-fw-panel",
            timeout: 5,
            context: ScriptHostContext(run: preludeRun, sourceID: "po0-fw", endpoint: endpoint, policies: ["DIRECT"], mock: false),
            host: host
        )
        #expect(preludeResult.execution.status == "success")
        #expect(preludeResult.execution.childReaped)
        let preludeDone = try JSONSerialization.jsonObject(with: try #require(preludeResult.execution.value)) as? [String: Any]
        #expect((preludeDone?["content"] as? String)?.contains("pending-request-limit") == true)
    }

    @Test("ScriptHost queues >4 concurrent http.start requests cleanly and aborts queued waiters on cancel")
    func scriptHostQueuesHTTPConcurrencyAndCancelsWaiters() async throws {
        let dir = try ModuleScriptTestFixtures.makeIsolatedTempDir("host-http-queue")
        defer { try? FileManager.default.removeItem(at: dir) }

        let activeCount = LockedBox(0)
        let maxActiveCount = LockedBox(0)
        let proxy = try LoopbackConnectProxyServer { _, _, _ in
            activeCount.withLock { cur in
                cur += 1
                maxActiveCount.withLock { maxVal in
                    if cur > maxVal { maxVal = cur }
                }
            }
            defer { activeCount.withLock { $0 -= 1 } }
            Thread.sleep(forTimeInterval: 0.12)
            return (200, #"{"ok":true}"#)
        }
        defer { proxy.stop() }

        let host = try ScriptHost(root: dir, vault: MemoryVault(), notificationPresenter: MockScriptNotificationPresenter())
        let endpoint = BrokerEndpoint(port: proxy.port, username: CoreNetworkHelpers.brokerUsername(for: "DIRECT"), password: "secret")
        let run1 = ScriptRunIdentity(revision: 1, scriptHash: sha256(Data("q1".utf8)), networkEpoch: 1, event: "manual")
        #expect(await host.begin(run1.runID))
        let ctx1 = ScriptHostContext(run: run1, sourceID: "queue-test", endpoint: endpoint, policies: ["DIRECT"], mock: false)

        let reqData = try JSONSerialization.data(withJSONObject: [
            "op": "http.start",
            "method": "get",
            "options": ["url": "http://127.0.0.1:\(proxy.port)/ping", "timeout": 5]
        ])

        // 1. 6 concurrent http.start calls all succeed without failing HTTP concurrency limit, capped at <= 4 in-flight proxy calls
        let results = await withTaskGroup(of: Data.self) { group in
            for _ in 0..<6 {
                group.addTask {
                    await host.call(reqData, context: ctx1)
                }
            }
            var collected: [Data] = []
            for await item in group { collected.append(item) }
            return collected
        }
        #expect(results.count == 6)
        for reply in results {
            let item = (try? JSONSerialization.jsonObject(with: reply)) as? [String: Any]
            let resp = item?["response"] as? [String: Any]
            #expect(resp?["status"] as? Int == 200)
        }
        #expect(maxActiveCount.withLock { $0 } <= 4)
        await host.cancel(run1.runID)
        await host.discardFinished(run1.runID)
        #expect(await host.idle)

        // 2. Cancelling a run aborts any waiters queued behind activeHTTP == 4 and restores host.idle
        let run2 = ScriptRunIdentity(revision: 1, scriptHash: sha256(Data("q2".utf8)), networkEpoch: 1, event: "manual")
        #expect(await host.begin(run2.runID))
        let ctx2 = ScriptHostContext(run: run2, sourceID: "queue-cancel", endpoint: endpoint, policies: ["DIRECT"], mock: false)

        let cancelTasks = (0..<6).map { _ in
            Task { await host.call(reqData, context: ctx2) }
        }
        try await Task.sleep(for: .milliseconds(30))
        await host.cancel(run2.runID)
        for task in cancelTasks {
            _ = await task.value
        }
        await host.discardFinished(run2.runID)
        #expect(await host.idle)
    }

    @Test("$notification.post throws notification-loop on $event.name === 'notification' and console.log handles circular objects safely")
    func notificationLoopAndCircularConsoleLogInDirectAndPreludeModes() async throws {
        let dir = try ModuleScriptTestFixtures.makeIsolatedTempDir("prelude-guards")
        defer { try? FileManager.default.removeItem(at: dir) }

        let entitlements = ModuleScriptTestFixtures.repoRoot.appendingPathComponent("Packaging/ScriptWorker.entitlements")
        let identity = try ModuleScriptTestFixtures.prepareSandboxedWorkerApp(in: dir, entitlements: entitlements)
        let supervisor = try ScriptSupervisor(
            executable: identity.executable,
            sha256: identity.sha256,
            cdhash: identity.cdhash,
            requirement: identity.requirement
        )

        let hostRoot = dir.appendingPathComponent("host", isDirectory: true)
        try FileManager.default.createDirectory(at: hostRoot, withIntermediateDirectories: true)
        let host = try ScriptHost(root: hostRoot, vault: MemoryVault(), notificationPresenter: MockScriptNotificationPresenter())
        let recordedNotifications = LockedBox<[ScriptNotification]>([])
        await host.setNotificationHandler { notification, _ in
            recordedNotifications.withLock { $0.append(notification) }
            return true
        }
        await host.setControl { data, run in
            let req = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            let ctx = ScriptHostContext(run: run, sourceID: "guard", endpoint: nil, policies: ["DIRECT"], mock: false)
            if req["op"] as? String == "tideway.logbook",
               let text = req["content"] as? String,
               text.hasPrefix("TIDEWAY_NATIVE_HOST_V1:"),
               let body = String(text.dropFirst("TIDEWAY_NATIVE_HOST_V1:".count)).data(using: .utf8) {
                _ = await host.call(body, context: ctx)
                return Data(#"{"ok":true}"#.utf8)
            }
            return Data(#"{"ok":true}"#.utf8)
        }

        let probeJS = #"""
        let blocked = false, err = null;
        try {
          $notification.post("t", "s", "b");
        } catch (e) {
          blocked = true;
          err = String((e && e.message) || e);
        }
        const circular = { a: 1 };
        circular.self = circular;
        console.log("circular-check", circular);
        $done({ blocked, err });
        """#
        let globals = try JSONSerialization.data(withJSONObject: [
            "$event": ["name": "notification"],
            "$script": ["name": "notif-guard", "type": "generic"],
            "$trigger": "editor",
        ])

        // 1. Direct ScriptWorker mode (event = "manually" simulating mock/input run)
        let directRun = ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(probeJS.utf8)), networkEpoch: 1, event: "manually")
        let directRes = await supervisor.run(
            source: probeJS,
            globals: globals,
            name: "notif-guard",
            timeout: 5,
            context: ScriptHostContext(run: directRun, sourceID: "guard", endpoint: nil, policies: ["DIRECT"], mock: false),
            host: host
        )
        #expect(directRes.execution.status == "success")
        #expect(directRes.execution.childReaped)
        let directDone = try JSONSerialization.jsonObject(with: try #require(directRes.execution.value)) as? [String: Any]
        #expect(directDone?["blocked"] as? Bool == true)
        #expect(directDone?["err"] as? String == "notification-loop")
        #expect(directRes.execution.logs.contains { $0.contains("circular-check") })

        // 2. NativeScriptOwner.prelude mode (event = "manually" simulating mock/input run)
        let prelude = try ModuleScriptTestFixtures.extractNativeScriptOwnerPrelude()
        let preludeSource = prelude + "\n" + probeJS
        let preludeRun = ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(preludeSource.utf8)), networkEpoch: 2, event: "manually")
        let preludeRes = await supervisor.run(
            source: preludeSource,
            globals: globals,
            name: "notif-guard",
            timeout: 5,
            context: ScriptHostContext(run: preludeRun, sourceID: "guard", endpoint: nil, policies: ["DIRECT"], mock: false),
            host: host
        )
        #expect(preludeRes.execution.status == "success")
        #expect(preludeRes.execution.childReaped)
        let preludeDone = try JSONSerialization.jsonObject(with: try #require(preludeRes.execution.value)) as? [String: Any]
        #expect(preludeDone?["blocked"] as? Bool == true)
        #expect(preludeDone?["err"] as? String == "notification-loop")
        #expect(preludeRes.execution.logs.contains { $0.contains("circular-check") })
        #expect(recordedNotifications.withLock { $0.isEmpty })
    }

    @Test("T5-Module: #!arguments context-aware substitution preserves JSON, escapes quoted breakout, and blocks unquoted injection")
    func moduleArgumentsContextAwareSubstitutionAndInjectionGuards() throws {
        // 1. Valid JSON #!arguments default and runtime JSON inside quoted attribute round-trip cleanly.
        let modWithJSONDefault = #"""
        #!name=JSON Default
        #!arguments=cfg:"{\"a\":1}"
        [Script]
        s = type=generic,script-path=https://example.com/a.js,argument="{{{cfg}}}"
        """#
        let defaultJSONPrepared = try ModuleCompiler.prepare(modWithJSONDefault, source: "json-default.sgmodule")
        #expect(defaultJSONPrepared.enabled)
        #expect(defaultJSONPrepared.parameters["cfg"] == #"{"a":1}"#)
        let defaultJSONEntry = try #require(defaultJSONPrepared.expanded.entries.first { $0.section == "Script" })
        let (_, defaultJSONRhs) = try TidewayLexer.assignment(defaultJSONEntry.text)
        let defaultJSONOpts = try TidewayLexer.options(defaultJSONRhs)
        #expect(defaultJSONOpts["argument"] == #"{"a":1}"#)

        let modWithQuoteTemplate = #"""
        #!name=Quote Guard
        #!arguments=tokens:""
        [Script]
        s = type=generic,script-path=https://example.com/a.js,argument="{{{tokens}}}"
        """#
        let runtimeJSONPrepared = try ModuleCompiler.prepare(
            modWithQuoteTemplate,
            source: "json-runtime.sgmodule",
            arguments: ["tokens": #"{"a":1}"#]
        )
        #expect(runtimeJSONPrepared.enabled)
        let runtimeJSONEntry = try #require(runtimeJSONPrepared.expanded.entries.first { $0.section == "Script" })
        let (_, runtimeJSONRhs) = try TidewayLexer.assignment(runtimeJSONEntry.text)
        let runtimeJSONOpts = try TidewayLexer.options(runtimeJSONRhs)
        #expect(runtimeJSONOpts["argument"] == #"{"a":1}"#)

        // Quoted backslash + quote round-trips cleanly.
        let backslashPrepared = try ModuleCompiler.prepare(
            modWithQuoteTemplate,
            source: "backslash-runtime.sgmodule",
            arguments: ["tokens": #"C:\dir\"quoted\""#]
        )
        #expect(backslashPrepared.enabled)
        let backslashEntry = try #require(backslashPrepared.expanded.entries.first { $0.section == "Script" })
        let (_, backslashRhs) = try TidewayLexer.assignment(backslashEntry.text)
        let backslashOpts = try TidewayLexer.options(backslashRhs)
        #expect(backslashOpts["argument"] == #"C:\dir\"quoted\""#)

        // 2. Quoted injection attempt is safely escaped inside argument and does NOT inject engine="bad".
        let quotedInjectTemplate = #"""
        #!name=Quote Injection Escaped
        #!arguments=tokens:""
        [Script]
        s = type=generic,script-path=https://example.com/a.js,argument="tokens={{{tokens}}}"
        """#
        let escapedInjectPrepared = try ModuleCompiler.prepare(
            quotedInjectTemplate,
            source: "quote-inject.sgmodule",
            arguments: ["tokens": #"a",engine="bad"#]
        )
        #expect(escapedInjectPrepared.enabled)
        #expect(!escapedInjectPrepared.report.issues.contains { $0.reason.contains("WebView engine deferred") })
        let escapedEntry = try #require(escapedInjectPrepared.expanded.entries.first { $0.section == "Script" })
        let (_, escapedRhs) = try TidewayLexer.assignment(escapedEntry.text)
        let escapedOpts = try TidewayLexer.options(escapedRhs)
        #expect(escapedOpts["engine"] == nil)
        #expect(escapedOpts["argument"] == #"tokens=a",engine="bad"#)

        // Single-quoted template escapes single quotes while preserving double quotes verbatim.
        let singleQuotedTemplate = #"""
        #!name=Single Quote Guard
        #!arguments=tokens:""
        [Script]
        s = type=generic,script-path=https://example.com/a.js,argument='{{{tokens}}}'
        """#
        let singleQuotedPrepared = try ModuleCompiler.prepare(
            singleQuotedTemplate,
            source: "single-quote.sgmodule",
            arguments: ["tokens": #"{"a":'b'},engine='bad'"#]
        )
        #expect(singleQuotedPrepared.enabled)
        let singleQuotedEntry = try #require(singleQuotedPrepared.expanded.entries.first { $0.section == "Script" })
        let (_, singleQuotedRhs) = try TidewayLexer.assignment(singleQuotedEntry.text)
        let singleQuotedOpts = try TidewayLexer.options(singleQuotedRhs)
        #expect(singleQuotedOpts["engine"] == nil)
        #expect(singleQuotedOpts["argument"] == #"{"a":'b'},engine='bad'"#)

        // 3. Unquoted option/rule/comment injection throws TidewayError.invalid instead of injecting options.
        let unquotedScriptTemplate = #"""
        #!name=Unquoted Guard
        #!arguments=tokens:""
        [Script]
        s = type=generic,script-path=https://example.com/a.js,argument={{{tokens}}}
        """#
        for badUnquoted in [
            "a,engine=bad",
            "a=b",
            #"a"b"#,
            "a'b",
            #"a\b"#,
            "a b",
            "a#comment",
            "a;comment",
            "//comment",
            "a(",
            "a)(b",
        ] {
            #expect {
                _ = try ModuleCompiler.prepare(
                    unquotedScriptTemplate,
                    source: "unquoted-inject.sgmodule",
                    arguments: ["tokens": badUnquoted]
                )
            } throws: { error in
                if case .invalid = error as? TidewayError { return true }
                return false
            }
        }

        let slashPrefixTemplate = #"""
        #!name=Slash Comment Guard
        #!arguments=path:""
        [Script]
        s = type=generic,script-path= /{{{path}}}
        """#
        #expect {
            _ = try ModuleCompiler.prepare(
                slashPrefixTemplate,
                source: "slash-comment-inject.sgmodule",
                arguments: ["path": "/comment"]
            )
        } throws: { error in
            if case .invalid = error as? TidewayError { return true }
            return false
        }

        let unquotedRuleTemplate = #"""
        #!name=Unquoted Rule Guard
        #!arguments=host:example.com
        [Rule]
        DOMAIN,{{{host}}},DIRECT
        """#
        #expect {
            _ = try ModuleCompiler.prepare(
                unquotedRuleTemplate,
                source: "rule-inject.sgmodule",
                arguments: ["host": "example.com,REJECT"]
            )
        } throws: { error in
            if case .invalid = error as? TidewayError { return true }
            return false
        }

        // 4. Control characters (newline, NUL) and recursive {{{...}}} remain unconditionally rejected.
        for forbidden in ["a\r\nb", "a\nb", "a\0b", "{{{other}}}"] {
            #expect {
                _ = try ModuleCompiler.prepare(
                    quotedInjectTemplate,
                    source: "control-inject.sgmodule",
                    arguments: ["tokens": forbidden]
                )
            } throws: { error in
                if case .invalid = error as? TidewayError { return true }
                return false
            }
        }

        // 5. Unquoted URL placeholder (with https:// and colons) succeeds cleanly.
        let modWithUnquotedURL = #"""
        #!name=URL Default
        #!arguments=url:https://example.com/a.js
        [Script]
        s = type=generic,script-path={{{url}}}
        """#
        let preparedURL = try ModuleCompiler.prepare(modWithUnquotedURL, source: "url-default.sgmodule")
        #expect(preparedURL.parameters["url"] == "https://example.com/a.js")
        #expect(preparedURL.enabled)
        let urlEntry = try #require(preparedURL.expanded.entries.first { $0.section == "Script" })
        let (_, urlRhs) = try TidewayLexer.assignment(urlEntry.text)
        let urlOpts = try TidewayLexer.options(urlRhs)
        #expect(urlOpts["script-path"] == "https://example.com/a.js")
    }

    @Test("ModuleCompiler.prepare trims directive values so #!system = mac passes and #!system = ios blocks")
    func moduleCompilerSystemDirectiveWhitespace() throws {
        let macMod = """
        #!name = TestMod
        #!system = mac
        [Rule]
        DOMAIN,example.com,DIRECT
        """
        let macCandidate = try ModuleCompiler.prepare(macMod, source: "mac.sgmodule")
        #expect(macCandidate.enabled, "issues: \(macCandidate.report.issues)")
        #expect(macCandidate.expanded.metadata["name"] == "TestMod")
        #expect(macCandidate.expanded.metadata["system"] == "mac")

        let iosMod = """
        #!name = TestMod
        #!system = ios
        [Rule]
        DOMAIN,example.com,DIRECT
        """
        let iosCandidate = try ModuleCompiler.prepare(iosMod, source: "ios.sgmodule")
        #expect(!iosCandidate.enabled)
        #expect(iosCandidate.report.issues.contains { $0.severity == .blocking && $0.key == "system" })
    }

    @Test("PrivateFileVault and EncryptedValues persist 0o600 secrets across restarts without Keychain")
    func privateFileVaultAndEncryptedValuesPersistSafelyWithoutKeychain() throws {
        let dir = try ModuleScriptTestFixtures.makeIsolatedTempDir("private-vault")
        defer { try? FileManager.default.removeItem(at: dir) }

        let hostRoot = dir.appendingPathComponent("host", isDirectory: true)
        try FileManager.default.createDirectory(at: hostRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let vaultFile = hostRoot.appendingPathComponent("native-script-vault-v1.json")

        let vault = PrivateFileVault(file: vaultFile)
        let secretA = Data("secret-key-material-A".utf8)
        let refA = try vault.insert(secretA)
        let isValidUUID = UUID(uuidString: refA) != nil
        #expect(isValidUUID)
        let readBackA = try vault.read(refA)
        #expect(readBackA == secretA)

        var st = stat()
        let lstatRes = lstat(vaultFile.path, &st)
        let fileMode = st.st_mode & 0o777
        #expect(lstatRes == 0)
        #expect(fileMode == 0o600)

        let restoredSame = try vault.restore(refA, value: secretA)
        #expect(!restoredSame)
        #expect(throws: (any Error).self) {
            _ = try vault.restore(refA, value: Data("conflicting-secret".utf8))
        }

        let refB = UUID().uuidString
        let secretB = Data("secret-key-material-B".utf8)
        let restoredNew = try vault.restore(refB, value: secretB)
        #expect(restoredNew)
        let readBackB = try vault.read(refB)
        #expect(readBackB == secretB)

        #expect(throws: (any Error).self) {
            try vault.removeRestored(refB, value: Data("wrong-secret".utf8))
        }
        try vault.removeRestored(refB, value: secretB)
        #expect(throws: (any Error).self) {
            _ = try vault.read(refB)
        }

        try vault.removeOwnedReference(refA)
        #expect(throws: (any Error).self) {
            _ = try vault.read(refA)
        }
        #expect(throws: (any Error).self) {
            _ = try vault.read("not-a-uuid")
        }

        let storeFile = hostRoot.appendingPathComponent("script-values.encrypted.json")
        let resultsFile = hostRoot.appendingPathComponent("native-script-results.encrypted.json")
        let valuesStore = EncryptedValues(file: storeFile, vault: vault)
        let resultsStore = EncryptedValues(file: resultsFile, vault: vault)
        let expectedVal = Data("203.0.113.1|1".utf8)
        let expectedRes = Data(#"{"title":"ok","content":"done"}"#.utf8)
        try valuesStore.write(expectedVal, key: "po0_fw_0")
        try resultsStore.write(expectedRes, key: "result-1")

        let reopenedVault = PrivateFileVault(file: vaultFile)
        let reopenedValues = EncryptedValues(file: storeFile, vault: reopenedVault)
        let reopenedResults = EncryptedValues(file: resultsFile, vault: reopenedVault)
        let readVal = try reopenedValues.read("po0_fw_0")
        let readRes = try reopenedResults.read("result-1")
        #expect(readVal == expectedVal)
        #expect(readRes == expectedRes)

        let refPerm = try reopenedVault.insert(Data("perm-check".utf8))
        let chmodRes = chmod(vaultFile.path, 0o644)
        #expect(chmodRes == 0)
        defer { _ = chmod(vaultFile.path, 0o600) }
        #expect(throws: (any Error).self) {
            _ = try reopenedVault.read(refPerm)
        }
    }

    @Test("po0-firewall-whitelist.js completes with default DaemonSuppressedNotificationPresenter and PrivateFileVault without Keychain or UNUserNotificationCenter crash")
    func po0ScriptRunsEndToEndWithPrivateFileVaultAndDefaultSystemNotificationPresenter() async throws {
        let dir = try ModuleScriptTestFixtures.makeIsolatedTempDir("po0-private-vault-e2e")
        defer { try? FileManager.default.removeItem(at: dir) }

        let hostRoot = dir.appendingPathComponent("host", isDirectory: true)
        try FileManager.default.createDirectory(at: hostRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let presenterAuthorized = await DaemonSuppressedNotificationPresenter().authorized()
        #expect(!presenterAuthorized)

        let entitlements = ModuleScriptTestFixtures.repoRoot.appendingPathComponent("Packaging/ScriptWorker.entitlements")
        let identity = try ModuleScriptTestFixtures.prepareSandboxedWorkerApp(in: dir, entitlements: entitlements)
        let supervisor = try ScriptSupervisor(
            executable: identity.executable,
            sha256: identity.sha256,
            cdhash: identity.cdhash,
            requirement: identity.requirement
        )

        let vaultFile = hostRoot.appendingPathComponent("native-script-vault-v1.json")
        let vault = PrivateFileVault(file: vaultFile)
        let host = try ScriptHost(root: hostRoot, vault: vault)

        let recordedNotifications = LockedBox<[ScriptNotification]>([])
        await host.setNotificationHandler { notification, _ in
            recordedNotifications.withLock { $0.append(notification) }
            return true
        }

        let expectedUser = CoreNetworkHelpers.brokerUsername(for: "DIRECT")
        let proxy = try LoopbackConnectProxyServer { _, _, _ in
            return (200, #"{"enabled":true,"whitelist":[{"ip":"203.0.113.0/24","slot":2}],"limit":5,"currentIp":"203.0.113.0/24"}"#)
        }
        defer { proxy.stop() }

        let localPo0JS = ModuleScriptTestFixtures.po0ScriptJS.replacingOccurrences(
            of: "https://124.221.69.228/api/firewall/",
            with: "http://127.0.0.1:\(proxy.port)/api/firewall/"
        )
        let endpoint = BrokerEndpoint(port: proxy.port, username: expectedUser, password: "broker-secret")

        let run1 = ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(localPo0JS.utf8)), networkEpoch: 1, event: "button")
        let globals1 = try JSONSerialization.data(withJSONObject: [
            "$argument": "tokens=pgnfw_tokenA@2",
            "$script": ["name": "po0-fw-panel", "type": "generic", "startTime": Date().timeIntervalSince1970, "sessionID": "pvrun1", "binaryBodyMode": false],
            "$network": ["v4": ["primaryInterface": "en0", "primaryAddress": "192.168.1.10"], "v6": ["primaryInterface": NSNull()]],
            "$input": ["purpose": "panel", "panelName": "po0-fw"],
            "$trigger": "button",
        ])

        let res1 = await supervisor.run(
            source: localPo0JS,
            globals: globals1,
            name: "po0-fw-panel",
            timeout: 10,
            context: ScriptHostContext(run: run1, sourceID: "po0-fw", endpoint: endpoint, policies: ["DIRECT"], mock: false),
            host: host
        )
        let status1 = res1.execution.status
        let reaped1 = res1.execution.childReaped
        let notifCount1 = recordedNotifications.withLock { $0.count }
        #expect(status1 == "success")
        #expect(reaped1)
        #expect(notifCount1 == 1)

        let valuesFile = hostRoot.appendingPathComponent("script-values.encrypted.json")
        let resultsFile = hostRoot.appendingPathComponent("native-script-results.encrypted.json")
        let valuesExists = FileManager.default.fileExists(atPath: valuesFile.path)
        let vaultExists = FileManager.default.fileExists(atPath: vaultFile.path)
        #expect(valuesExists)
        #expect(vaultExists)

        var st = stat()
        let statRes = lstat(vaultFile.path, &st)
        let mode = st.st_mode & 0o777
        #expect(statRes == 0)
        #expect(mode == 0o600)

        let rawOutput1 = try #require(res1.execution.value)
        let resultsWriter = EncryptedValues(file: resultsFile, vault: vault)
        let resultKey = "result-\(run1.runID.uuidString)"
        try resultsWriter.write(rawOutput1, key: resultKey)

        // Simulate XPC restart with a fresh PrivateFileVault + ScriptHost + EncryptedValues instance.
        let restartedVault = PrivateFileVault(file: vaultFile)
        let restartedResults = EncryptedValues(file: resultsFile, vault: restartedVault)
        let savedBytes = try #require(try restartedResults.read(resultKey))
        let doneObj1 = try JSONSerialization.jsonObject(with: savedBytes) as? [String: Any]
        let title1 = doneObj1?["title"] as? String
        let content1 = doneObj1?["content"] as? String
        let icon1 = doneObj1?["icon"] as? String
        let iconColor1 = doneObj1?["icon-color"] as? String
        #expect(title1 == "po0 加白 1/1 · 出口 203.0.113.0/24")
        #expect(content1?.contains("203.0.113.0/24 📌2 ←") == true)
        #expect(icon1 == "checkmark.shield")
        #expect(iconColor1 == "#34C759")

        let restartedHost = try ScriptHost(root: hostRoot, vault: restartedVault)
        await restartedHost.setNotificationHandler { notification, _ in
            recordedNotifications.withLock { $0.append(notification) }
            return true
        }
        let run2 = ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(localPo0JS.utf8)), networkEpoch: 2, event: "button")
        let res2 = await supervisor.run(
            source: localPo0JS,
            globals: globals1,
            name: "po0-fw-panel",
            timeout: 10,
            context: ScriptHostContext(run: run2, sourceID: "po0-fw", endpoint: endpoint, policies: ["DIRECT"], mock: false),
            host: restartedHost
        )
        let status2 = res2.execution.status
        let notifCount2 = recordedNotifications.withLock { $0.count }
        let doneObj2 = try JSONSerialization.jsonObject(with: try #require(res2.execution.value)) as? [String: Any]
        let title2 = doneObj2?["title"] as? String
        let content2 = doneObj2?["content"] as? String
        #expect(status2 == "success")
        #expect(notifCount2 == 1)
        #expect(title2 == "po0 加白 1/1 · 出口 203.0.113.0/24")
        #expect(content2?.contains("203.0.113.0/24 📌2 ←") == true)
    }
}
