import Foundation
import TidewayCore

package struct NativeAPIGroupItem: Identifiable, Sendable {
    package let tag: String, type: String, time: UInt64, delay: UInt64
    package var id: String { tag }
    package init(tag:String,type:String,time:UInt64,delay:UInt64){self.tag=tag;self.type=type;self.time=time;self.delay=delay}
}
package struct NativeAPIGroup: Identifiable, Sendable {
    package let tag: String, type: String, selectable: Bool, selected: String, expanded: Bool, items: [NativeAPIGroupItem], pinned: String, pinSupported: Bool
    package var id: String { tag }
    package init(
        tag: String,
        type: String,
        selectable: Bool,
        selected: String,
        expanded: Bool,
        items: [NativeAPIGroupItem],
        pinned: String = "",
        pinSupported: Bool = false
    ) {
        self.tag = tag
        self.type = type
        self.selectable = selectable
        self.selected = selected
        self.expanded = expanded
        self.items = items
        self.pinned = pinned
        self.pinSupported = pinSupported
    }
    package static func read(_ data: Data) throws -> [Self] {
        try ProtoMessage(data).bytes(1).map { bytes in
            let value = try ProtoMessage(bytes)
            return .init(
                tag: value.string(1),
                type: value.string(2),
                selectable: value.number(3) != 0,
                selected: value.string(4),
                expanded: value.number(5) != 0,
                items: try value.bytes(6).map { let item = try ProtoMessage($0); return .init(tag: item.string(1), type: item.string(2), time: item.number(3), delay: item.number(4)) },
                pinned: value.string(7),
                pinSupported: value.number(8) != 0
            )
        }
    }
}
package enum NativeProcessAttributionKind: String, Equatable, Hashable, Sendable {
    case application
    case executable
    case systemBoundary
    case package
    case unattributed
}

package struct NativeProcessIdentity: Equatable, Hashable, Sendable {
    package let kind: NativeProcessAttributionKind
    package let displayName: String
    package let executableName: String?
    package let appBundlePath: String?
    package let bundleID: String?
    package let userID: Int32?
    package let userName: String?
    package let isSystemBoundary: Bool

    package init(
        kind: NativeProcessAttributionKind,
        displayName: String,
        executableName: String? = nil,
        appBundlePath: String? = nil,
        bundleID: String? = nil,
        userID: Int32? = nil,
        userName: String? = nil,
        isSystemBoundary: Bool = false
    ) {
        self.kind = kind
        self.displayName = displayName
        self.executableName = executableName
        self.appBundlePath = appBundlePath
        self.bundleID = bundleID
        self.userID = userID
        self.userName = userName
        self.isSystemBoundary = isSystemBoundary
    }
}

package enum NativeProcessIdentityResolver {
    package static func normalizeUserID(_ raw: UInt64?) -> Int32? {
        guard let raw, raw <= UInt64(UInt32.max) else { return nil }
        let signed = Int32(truncatingIfNeeded: raw)
        if raw > UInt64(Int32.max) {
            return signed < 0 ? nil : signed
        }
        return signed
    }

    package static func extractAppBundlePath(from path: String?) -> String? {
        guard let raw = path?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if let range = raw.range(of: ".app/") {
            let bundle = String(raw[..<range.upperBound].dropLast())
            if bundle.count > 4, URL(fileURLWithPath: bundle).lastPathComponent != ".app" {
                return bundle
            }
        }
        if raw.hasSuffix(".app"), raw.count > 4, URL(fileURLWithPath: raw).lastPathComponent != ".app" {
            return raw
        }
        return nil
    }

    package static func resolve(connection: NativeAPIConnection) -> NativeProcessIdentity {
        resolve(
            processPath: connection.processPath,
            userID: connection.userID,
            userName: connection.userName,
            packages: connection.packages
        )
    }

    package static func resolve(
        processPath: String?,
        userID: UInt64? = nil,
        userName: String? = nil,
        packages: [String] = []
    ) -> NativeProcessIdentity {
        let uid = normalizeUserID(userID)
        let cleanUserName = trimmedNonEmpty(userName)
        let cleanPath = trimmedNonEmpty(processPath)
        let cleanPackages = packages
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let isRootUser = (uid == 0) || (cleanUserName?.lowercased() == "root")

        let executableName: String?
        if let cleanPath {
            let last = URL(fileURLWithPath: cleanPath).lastPathComponent
            executableName = last.isEmpty ? cleanPath : last
        } else {
            executableName = nil
        }

        if let bundlePath = extractAppBundlePath(from: cleanPath) {
            let bundleURL = URL(fileURLWithPath: bundlePath)
            let bundle = Bundle(url: bundleURL)
            let bundleID = trimmedNonEmpty(bundle?.bundleIdentifier)
            let infoName = trimmedNonEmpty(bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? trimmedNonEmpty(bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            let fsName: String? = FileManager.default.fileExists(atPath: bundlePath)
                ? stripAppExtension(FileManager.default.displayName(atPath: bundlePath))
                : nil
            let stemName = trimmedNonEmpty(bundleURL.deletingPathExtension().lastPathComponent)
            let appName = infoName ?? fsName ?? stemName ?? executableName ?? bundlePath

            if isRootUser {
                return NativeProcessIdentity(
                    kind: .systemBoundary,
                    displayName: "\(appName) (系統 UID 0)",
                    executableName: executableName,
                    appBundlePath: bundlePath,
                    bundleID: bundleID,
                    userID: uid,
                    userName: cleanUserName,
                    isSystemBoundary: true
                )
            }
            return NativeProcessIdentity(
                kind: .application,
                displayName: appName,
                executableName: executableName,
                appBundlePath: bundlePath,
                bundleID: bundleID,
                userID: uid,
                userName: cleanUserName,
                isSystemBoundary: false
            )
        }

        if let executableName {
            if isRootUser {
                return NativeProcessIdentity(
                    kind: .systemBoundary,
                    displayName: "\(executableName) (系統 UID 0)",
                    executableName: executableName,
                    appBundlePath: nil,
                    bundleID: nil,
                    userID: uid,
                    userName: cleanUserName,
                    isSystemBoundary: true
                )
            }
            return NativeProcessIdentity(
                kind: .executable,
                displayName: executableName,
                executableName: executableName,
                appBundlePath: nil,
                bundleID: nil,
                userID: uid,
                userName: cleanUserName,
                isSystemBoundary: false
            )
        }

        if let firstPackage = cleanPackages.first {
            return NativeProcessIdentity(
                kind: isRootUser ? .systemBoundary : .package,
                displayName: firstPackage,
                executableName: nil,
                appBundlePath: nil,
                bundleID: nil,
                userID: uid,
                userName: cleanUserName,
                isSystemBoundary: isRootUser
            )
        }

        if isRootUser {
            return NativeProcessIdentity(
                kind: .systemBoundary,
                displayName: "系統程序 (root / UID 0)",
                executableName: nil,
                appBundlePath: nil,
                bundleID: nil,
                userID: uid,
                userName: cleanUserName,
                isSystemBoundary: true
            )
        }

        return NativeProcessIdentity(
            kind: .unattributed,
            displayName: "系統 / 未歸屬行程",
            executableName: nil,
            appBundlePath: nil,
            bundleID: nil,
            userID: uid,
            userName: cleanUserName,
            isSystemBoundary: true
        )
    }

    private static func trimmedNonEmpty(_ text: String?) -> String? {
        guard let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func stripAppExtension(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasSuffix(".app") {
            let stripped = String(trimmed.dropLast(4)).trimmingCharacters(in: .whitespacesAndNewlines)
            return stripped.isEmpty ? nil : stripped
        }
        return trimmed
    }
}

package struct NativeAPIConnection: Identifiable, Sendable {
    package let id: String, inbound: String, network: String, source: String, destination: String, domain: String
    package var createdAt: UInt64, closedAt: UInt64, uplink: UInt64, downlink: UInt64, rule: String, outbound: String, chain: [String]
    package var inboundType = "", outboundType = "", protocolName = "", user = "", fromOutbound = ""
    package var ipVersion: UInt64 = 0
    package var processID: UInt64?, userID: UInt64?, processPath: String?, userName: String?
    package var packages: [String] = []
    package var upRate: UInt64?, downRate: UInt64?, rateAt: Date?
    package var processIdentity: NativeProcessIdentity {
        NativeProcessIdentityResolver.resolve(connection: self)
    }
    package static func read(_ bytes: Data, at: Date = Date()) throws -> Self {
        let p = try ProtoMessage(bytes)
        var value = Self(id: p.string(1), inbound: p.string(2), network: p.string(5), source: p.string(6), destination: p.string(7), domain: p.string(8), createdAt: p.number(12), closedAt: p.number(13), uplink: p.number(16), downlink: p.number(17), rule: p.string(18), outbound: p.string(19), chain: p.bytes(21).map { String(decoding: $0, as: UTF8.self) })
        value.inboundType = p.string(3); value.outboundType = p.string(20); value.ipVersion = p.number(4)
        value.protocolName = p.string(9); value.user = p.string(10); value.fromOutbound = p.string(11)
        if p.fields[14] != nil || p.fields[15] != nil { value.upRate = p.number(14); value.downRate = p.number(15); value.rateAt = at }
        if let raw = p.bytes(22).first {
            let process = try ProtoMessage(raw)
            value.processID = process.number(1) == 0 ? nil : process.number(1); value.userID = process.fields[2] == nil ? nil : process.number(2)
            value.userName = process.string(3).isEmpty ? nil : process.string(3); value.processPath = process.string(4).isEmpty ? nil : process.string(4)
            value.packages = process.bytes(5).map { String(decoding: $0, as: UTF8.self) }
        }
        return value
    }
    private static func saturatingAdd(_ lhs: UInt64, _ rhs: UInt64) -> UInt64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? UInt64.max : sum
    }

    package func update(up: UInt64, down: UInt64, closed: UInt64 = 0, at: Date = Date()) -> Self {
        var value = self
        value.uplink = Self.saturatingAdd(value.uplink, up)
        value.downlink = Self.saturatingAdd(value.downlink, down)
        if closed > 0 { value.closedAt = closed }
        value.upRate = up; value.downRate = down; value.rateAt = at
        return value
    }
}
