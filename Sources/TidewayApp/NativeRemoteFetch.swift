import Foundation
import CFNetwork
import TidewayCore
import TidewayNativeDocument
import TidewayNativeTransport

enum NativeRemoteFetchMode: String, CaseIterable, Identifiable, Sendable {
    case automatic = "自動（優先本地代理）"
    case localProxy = "僅用本地代理"
    case direct = "直連 (DIRECT)"

    var id: String { rawValue }
}

struct NativeRemoteFetchResolution: Equatable, Sendable {
    let endpoint: BrokerEndpoint?
    let description: String
}

enum NativeRemoteFetch {
    static func localHTTPProxyPort(from configBytes: Data) -> Int? {
        guard let jsonData = try? JSONCDocument(configBytes).jsonData(),
              let object = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              let inbounds = object["inbounds"] as? [[String: Any]] else {
            return nil
        }
        let allowedHosts: Set<String> = ["127.0.0.1", "localhost", "::1", "0.0.0.0", "::"]
        for entry in inbounds {
            guard let type = entry["type"] as? String,
                  type == "mixed" || type == "http" else {
                continue
            }
            let listen = (entry["listen"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let localListen = listen == nil || listen == "" || allowedHosts.contains(listen!)
            let usersEmpty = (entry["users"] as? [Any])?.isEmpty != false
            guard localListen,
                  usersEmpty,
                  let port = (entry["listen_port"] as? NSNumber)?.intValue,
                  (1...65535).contains(port) else {
                continue
            }
            return port
        }
        return nil
    }

    static func systemLoopbackHTTPProxyPort(for scheme: String?, settings: [String: Any]?) -> Int? {
        guard let settings else { return nil }
        let normalizedScheme = (scheme ?? "").lowercased()
        let allowedLoopbackHosts: Set<String> = ["127.0.0.1", "localhost", "::1"]

        func enabledFlag(_ key: CFString) -> Bool {
            guard let value = settings[key as String] else { return false }
            if let number = value as? NSNumber { return number.intValue != 0 }
            if let bool = value as? Bool { return bool }
            return false
        }

        func loopbackPort(enableKey: CFString, hostKey: CFString, portKey: CFString) -> Int? {
            guard enabledFlag(enableKey),
                  let rawHost = settings[hostKey as String] as? String else {
                return nil
            }
            let host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard allowedLoopbackHosts.contains(host),
                  let port = (settings[portKey as String] as? NSNumber)?.intValue,
                  (1...65535).contains(port) else {
                return nil
            }
            return port
        }

        if normalizedScheme == "https",
           let httpsPort = loopbackPort(
               enableKey: kCFNetworkProxiesHTTPSEnable,
               hostKey: kCFNetworkProxiesHTTPSProxy,
               portKey: kCFNetworkProxiesHTTPSPort
           ) {
            return httpsPort
        }
        return loopbackPort(
            enableKey: kCFNetworkProxiesHTTPEnable,
            hostKey: kCFNetworkProxiesHTTPProxy,
            portKey: kCFNetworkProxiesHTTPPort
        )
    }

    static func currentSystemProxySettings() -> [String: Any]? {
        CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any]
    }

    static func resolve(
        mode: NativeRemoteFetchMode,
        url: URL,
        runningCoreHTTPPort: Int?,
        systemProxySettings: [String: Any]? = currentSystemProxySettings()
    ) throws -> NativeRemoteFetchResolution {
        switch mode {
        case .direct:
            return NativeRemoteFetchResolution(endpoint: nil, description: "直連 (DIRECT)")
        case .automatic:
            if let port = runningCoreHTTPPort, (1...65535).contains(port) {
                return NativeRemoteFetchResolution(
                    endpoint: BrokerEndpoint(port: port),
                    description: "本地核心代理 127.0.0.1:\(port)"
                )
            }
            if let port = systemLoopbackHTTPProxyPort(for: url.scheme, settings: systemProxySettings) {
                return NativeRemoteFetchResolution(
                    endpoint: BrokerEndpoint(port: port),
                    description: "系統本地代理 127.0.0.1:\(port)"
                )
            }
            return NativeRemoteFetchResolution(endpoint: nil, description: "直連 (DIRECT)")
        case .localProxy:
            if let port = runningCoreHTTPPort, (1...65535).contains(port) {
                return NativeRemoteFetchResolution(
                    endpoint: BrokerEndpoint(port: port),
                    description: "本地核心代理 127.0.0.1:\(port)"
                )
            }
            if let port = systemLoopbackHTTPProxyPort(for: url.scheme, settings: systemProxySettings) {
                return NativeRemoteFetchResolution(
                    endpoint: BrokerEndpoint(port: port),
                    description: "系統本地代理 127.0.0.1:\(port)"
                )
            }
            throw NativeProductFailure.message("目前沒有可用的本地 HTTP 代理入口（請先啟動代理核心或開啟系統本地代理），或改選「直連 (DIRECT)」。")
        }
    }

    @MainActor
    static func runningCoreHTTPPort(in workspace: NativeAppWorkspace) -> Int? {
        let isRunning = (workspace.runtime.receipt?.worker?.alive ?? workspace.runtime.receipt?.currentWorker?.alive) == true
        guard isRunning else { return nil }
        if let manifest = workspace.activeManifest,
           let config = try? workspace.overlays.configuration(manifest: manifest),
           let port = localHTTPProxyPort(from: config.bytes) {
            return port
        }
        if let sourceBytes = workspace.editor.snapshot?.source.bytes {
            return localHTTPProxyPort(from: sourceBytes)
        }
        return nil
    }

    static func wrapTransportError(_ error: Error, route: NativeRemoteFetchResolution) -> Error {
        if error is HTTPTransportError {
            return NativeProductFailure.message(
                "\(NativeProductEnvironment.displayError(error))（路徑：\(route.description)）"
            )
        }
        if let tidewayError = error as? TidewayError,
           case .unavailable(let detail) = tidewayError,
           detail.hasPrefix("HTTP transport error ") {
            return NativeProductFailure.message(
                "\(NativeProductEnvironment.displayError(error))（路徑：\(route.description)）"
            )
        }
        return error
    }
}
