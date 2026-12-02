import AppKit
import SwiftUI
import TidewayNativeUI

private typealias NodeEditorViewState<Value> = SwiftUI.State<Value>

@MainActor
struct TidewayNodeEditorSheet: View {
    @ObservedObject var tideway: TidewayConfigCoordinator
    let isNew: Bool
    let onClose: () -> Void

    @NodeEditorViewState private var draft: TidewayProxyNodeDraft
    @NodeEditorViewState private var addToDefaultGroup: Bool = true
    @NodeEditorViewState private var upMbpsText: String = ""
    @NodeEditorViewState private var downMbpsText: String = ""
    @NodeEditorViewState private var aetherMaxConnText: String = ""
    @NodeEditorViewState private var aetherMinStreamsText: String = ""
    @NodeEditorViewState private var aetherMaxStreamsText: String = ""
    @NodeEditorViewState private var brutalUpMbpsText: String = ""
    @NodeEditorViewState private var brutalDownMbpsText: String = ""
    @NodeEditorViewState private var generatedAetherPrivateKey: String? = nil
    @NodeEditorViewState private var validationError: String? = nil
    @NodeEditorViewState private var isSaving: Bool = false
    @NodeEditorViewState private var revealSecret: Bool = false
    @NodeEditorViewState private var advancedExpanded: Bool = false
    @NodeEditorViewState private var preferAetherKeyField: Bool
    @NodeEditorViewState private var previousProto: TidewayNodeProtocol

    init(
        tideway: TidewayConfigCoordinator,
        initialDraft: TidewayProxyNodeDraft,
        isNew: Bool,
        onClose: @escaping () -> Void
    ) {
        self.tideway = tideway
        self.isNew = isNew
        self.onClose = onClose
        var normalizedDraft = initialDraft
        if normalizedDraft.aetherNetwork == "udp,tcp" {
            normalizedDraft.aetherNetwork = "tcp,udp"
        }
        if normalizedDraft.proto == .anytls {
            normalizedDraft.tcpFastOpen = false
        }
        _draft = NodeEditorViewState(initialValue: normalizedDraft)
        _previousProto = NodeEditorViewState(initialValue: normalizedDraft.proto)
        _preferAetherKeyField = NodeEditorViewState(initialValue: Self.shouldPreferAetherKeyField(for: normalizedDraft))
        _upMbpsText = NodeEditorViewState(initialValue: initialDraft.upMbps.map(String.init) ?? "")
        _downMbpsText = NodeEditorViewState(initialValue: initialDraft.downMbps.map(String.init) ?? "")
        _aetherMaxConnText = NodeEditorViewState(initialValue: initialDraft.aetherMultiplexMaxConnections.map(String.init) ?? "")
        _aetherMinStreamsText = NodeEditorViewState(initialValue: initialDraft.aetherMultiplexMinStreams.map(String.init) ?? "")
        _aetherMaxStreamsText = NodeEditorViewState(initialValue: initialDraft.aetherMultiplexMaxStreams.map(String.init) ?? "")
        _brutalUpMbpsText = NodeEditorViewState(initialValue: initialDraft.multiplexBrutalUpMbps.map(String.init) ?? "")
        _brutalDownMbpsText = NodeEditorViewState(initialValue: initialDraft.multiplexBrutalDownMbps.map(String.init) ?? "")
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let validationError {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text(validationError)
                                .font(.callout)
                                .foregroundStyle(.primary)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }

                    coreSection
                    protocolSpecificSection
                    if supportsTLS {
                        tlsSection
                    }
                    if supportsTransport {
                        transportSection
                    }
                    advancedSection
                }
                .padding(20)
            }
            Divider()
            footer
        }
        .frame(width: 560, height: 640)
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: draft.proto) { newProto in
            let oldProto = previousProto
            previousProto = newProto
            applyProtocolDefaults(for: newProto, from: oldProto)
        }
        .onChange(of: draft.snellVersion) { _ in
            if draft.proto == .snell {
                Self.sanitizeIncompatibleProtocolFields(in: &draft, for: .snell)
            }
        }
        .onChange(of: draft.obfsMode) { newMode in
            if draft.proto == .hysteria2 && newMode.isEmpty {
                draft.obfsPassword = ""
            }
        }
        .onChange(of: draft.password) { newValue in
            Self.sanitizeAetherPasswordChange(in: &draft, newPassword: newValue, preferAetherKeyField: preferAetherKeyField)
        }
        .onChange(of: draft.realityEnabled) { newValue in
            if newValue && draft.proto == .vless && draft.utlsFingerprint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                draft.utlsFingerprint = "chrome"
            }
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(isNew ? "新增代理節點" : "編輯代理節點")
                    .font(.title3.bold())
                Text("依據協定顯示必要欄位，其餘原生參數將自動保留。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("取消") {
                onClose()
            }
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var footer: some View {
        HStack {
            if isNew {
                Toggle("自動加入「Proxy」策略組", isOn: $addToDefaultGroup)
                    .toggleStyle(.checkbox)
            }
            Spacer()
            if isSaving {
                ProgressView()
                    .controlSize(.small)
                    .padding(.trailing, 6)
            }
            Button("取消") {
                onClose()
            }
            Button("完成") {
                saveNode()
            }
            .buttonStyle(.borderedProminent)
            .disabled(isSaving)
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private var coreSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("基本連線")
                .font(.headline)

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    fieldLabel("協定類型")
                    Picker("", selection: $draft.proto) {
                        ForEach(TidewayNodeProtocol.allCases) { proto in
                            Text(proto.displayName).tag(proto)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                GridRow {
                    fieldLabel("節點名稱")
                    TextField("例如：香港 01", text: $draft.tag)
                        .textFieldStyle(.roundedBorder)
                }
                GridRow {
                    fieldLabel(draft.proto == .wireguard ? "對端伺服器" : "伺服器位址")
                    TextField("網域或 IP 位址", text: $draft.server)
                        .textFieldStyle(.roundedBorder)
                }
                GridRow {
                    fieldLabel(draft.proto == .wireguard ? "對端埠號" : "連接埠")
                    TextField(
                        "1 - 65535",
                        value: $draft.serverPort,
                        format: .number.grouping(.never)
                    )
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 140, alignment: .leading)
                }
            }
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private var protocolSpecificSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(draft.proto.displayName) 認證與參數")
                .font(.headline)

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                switch draft.proto {
                case .shadowsocks:
                    GridRow {
                        fieldLabel("加密方式")
                        Picker("", selection: $draft.method) {
                            ForEach(Self.shadowsocksPickerMethods, id: \.self) { cipher in
                                Text(cipher).tag(cipher)
                            }
                            if !draft.method.isEmpty,
                               !Self.shadowsocksPickerMethods.contains(draft.method),
                               Self.validShadowsocksSaveCiphers.contains(draft.method) {
                                Text(draft.method).tag(draft.method)
                            }
                        }
                        .labelsHidden()
                    }
                    GridRow {
                        fieldLabel("密碼")
                        secretField("輸入密碼", text: $draft.password)
                    }

                case .vmess:
                    GridRow {
                        fieldLabel("UUID")
                        TextField("例如：xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx", text: $draft.uuid)
                            .textFieldStyle(.roundedBorder)
                    }
                    GridRow {
                        fieldLabel("加密方式")
                        Picker("", selection: $draft.method) {
                            ForEach(Self.vmessPickerMethods, id: \.self) { sec in
                                Text(sec).tag(sec)
                            }
                            if !draft.method.isEmpty,
                               !Self.vmessPickerMethods.contains(draft.method),
                               Self.validVMessCiphers.contains(draft.method) {
                                Text(draft.method).tag(draft.method)
                            }
                        }
                        .labelsHidden()
                    }

                case .vless:
                    GridRow {
                        fieldLabel("UUID")
                        TextField("例如：xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx", text: $draft.uuid)
                            .textFieldStyle(.roundedBorder)
                    }
                    GridRow {
                        fieldLabel("流控 (Flow)")
                        Picker("", selection: $draft.flow) {
                            Text("無").tag("")
                            Text("xtls-rprx-vision").tag("xtls-rprx-vision")
                        }
                        .labelsHidden()
                    }

                case .trojan, .anytls:
                    GridRow {
                        fieldLabel("密碼")
                        secretField("輸入密碼", text: $draft.password)
                    }

                case .hysteria2:
                    GridRow {
                        fieldLabel("密碼")
                        secretField("輸入驗證密碼", text: $draft.password)
                    }
                    GridRow {
                        fieldLabel("上行 / 下行頻寬")
                        HStack(spacing: 8) {
                            TextField("上行 Mbps（選填）", text: $upMbpsText)
                                .textFieldStyle(.roundedBorder)
                            TextField("下行 Mbps（選填）", text: $downMbpsText)
                                .textFieldStyle(.roundedBorder)
                        }
                    }
                    GridRow {
                        fieldLabel("埠號跳躍")
                        HStack(spacing: 8) {
                            TextField("server_ports，例：20000:50000", text: $draft.serverPorts)
                                .textFieldStyle(.roundedBorder)
                            TextField("間隔，例：30s", text: $draft.hopInterval)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 110)
                        }
                    }
                    GridRow {
                        fieldLabel("混淆模式")
                        Picker("", selection: $draft.obfsMode) {
                            Text("關閉").tag("")
                            Text("salamander").tag("salamander")
                            if draft.obfsMode == "gecko" {
                                Text("gecko").tag("gecko")
                            }
                        }
                        .labelsHidden()
                    }
                    if !draft.obfsMode.isEmpty {
                        GridRow {
                            fieldLabel("混淆密碼")
                            secretField(
                                draft.obfsMode == "gecko" ? "輸入 Gecko 混淆密碼" : "輸入 Salamander 混淆密碼",
                                text: $draft.obfsPassword
                            )
                        }
                    }

                case .tuic:
                    GridRow {
                        fieldLabel("UUID")
                        TextField("UUID", text: $draft.uuid)
                            .textFieldStyle(.roundedBorder)
                    }
                    GridRow {
                        fieldLabel("密碼")
                        secretField("輸入密碼（選填）", text: $draft.password)
                    }
                    GridRow {
                        fieldLabel("擁塞控制")
                        Picker("", selection: $draft.congestionControl) {
                            Text("bbr").tag("bbr")
                            Text("cubic").tag("cubic")
                            Text("new_reno").tag("new_reno")
                        }
                        .labelsHidden()
                    }
                    GridRow {
                        fieldLabel("UDP 轉發模式")
                        Picker("", selection: $draft.udpRelayMode) {
                            Text("native").tag("native")
                            Text("quic").tag("quic")
                        }
                        .labelsHidden()
                    }

                case .snell:
                    GridRow {
                        fieldLabel("協定版本")
                        Picker("", selection: $draft.snellVersion) {
                            Text("v4").tag(4)
                            Text("v6").tag(6)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 140, alignment: .leading)
                    }
                    GridRow {
                        fieldLabel("PSK 金鑰")
                        secretField("輸入 PSK", text: $draft.psk)
                    }
                    GridRow {
                        fieldLabel(draft.snellVersion >= 6 ? "傳輸模式" : "混淆模式")
                        Picker("", selection: $draft.obfsMode) {
                            Text("預設").tag("")
                            if draft.snellVersion >= 6 {
                                Text("default").tag("default")
                                Text("unshaped").tag("unshaped")
                                Text("unsafe-raw").tag("unsafe-raw")
                            } else {
                                Text("http").tag("http")
                                Text("tls").tag("tls")
                                if draft.obfsMode == "none" {
                                    Text("none").tag("none")
                                }
                            }
                        }
                        .labelsHidden()
                    }

                case .wireguard:
                    GridRow {
                        fieldLabel("內網位址")
                        TextField("例如：10.0.0.2/32", text: $draft.wgLocalAddress)
                            .textFieldStyle(.roundedBorder)
                    }
                    GridRow {
                        fieldLabel("本機私鑰")
                        secretField("Private Key (Base64)", text: $draft.wgPrivateKey)
                    }
                    GridRow {
                        fieldLabel("對端公鑰")
                        TextField("Peer Public Key (Base64)", text: $draft.wgPeerPublicKey)
                            .textFieldStyle(.roundedBorder)
                    }
                    GridRow {
                        fieldLabel("MTU")
                        TextField(
                            "1408",
                            value: $draft.wgMTU,
                            format: .number.grouping(.never)
                        )
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 120, alignment: .leading)
                    }

                case .socks, .http:
                    GridRow {
                        fieldLabel("使用者名稱")
                        TextField("選填", text: $draft.username)
                            .textFieldStyle(.roundedBorder)
                    }
                    GridRow {
                        fieldLabel("密碼")
                        secretField("選填", text: $draft.password)
                    }

                case .aether:
                    GridRow {
                        fieldLabel("密碼 / 金鑰")
                        HStack(spacing: 6) {
                            secretField(
                                "至少 16 字元密碼、32-byte Base64 或 iPSK:uPSK",
                                text: preferAetherKeyField ? $draft.aetherKey : $draft.password
                            )
                            Button("生成金鑰") {
                                do {
                                    let generated = try TidewayCSTModel.generateAetherKey()
                                    if preferAetherKeyField {
                                        draft.aetherKey = generated
                                        if !draft.password.isEmpty {
                                            draft.password = generated
                                        }
                                    } else {
                                        draft.password = generated
                                        if !draft.aetherKey.isEmpty {
                                            draft.aetherKey = generated
                                        }
                                    }
                                    validationError = nil
                                } catch {
                                    validationError = error.localizedDescription
                                }
                            }
                            .controlSize(.small)
                        }
                    }
                    if !preferAetherKeyField && !draft.aetherKey.isEmpty {
                        GridRow {
                            fieldLabel("別名金鑰 (key)")
                            secretField("選填，須與 password 一致", text: $draft.aetherKey)
                        }
                    } else if preferAetherKeyField && !draft.password.isEmpty {
                        GridRow {
                            fieldLabel("密碼 (password)")
                            secretField("選填，須與 key 一致", text: $draft.password)
                        }
                    }
                    GridRow {
                        fieldLabel("加密演算法")
                        Picker("", selection: $draft.aetherCipher) {
                            Text("自動 (auto)").tag("auto")
                            Text("aes-256-gcm").tag("aes-256-gcm")
                            Text("chacha20-poly1305").tag("chacha20-poly1305")
                        }
                        .labelsHidden()
                    }
                    GridRow {
                        fieldLabel("伺服器公鑰")
                        HStack(spacing: 6) {
                            TextField("選填，32-byte Base64 X25519 公鑰（PFS）", text: $draft.aetherPublicKey)
                                .textFieldStyle(.roundedBorder)
                            Button("生成金鑰對") {
                                let pair = TidewayCSTModel.generateAetherKeyPair()
                                draft.aetherPublicKey = pair.publicKey
                                generatedAetherPrivateKey = pair.privateKey
                                validationError = nil
                            }
                            .controlSize(.small)
                        }
                    }
                    if let privateKey = generatedAetherPrivateKey {
                        GridRow {
                            fieldLabel("對應私鑰")
                            HStack(spacing: 6) {
                                Text(privateKey)
                                    .font(.system(.caption, design: .monospaced))
                                    .textSelection(.enabled)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: 4)
                                Button("複製私鑰") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(privateKey, forType: .string)
                                }
                                .controlSize(.mini)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.05))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                    }
                    GridRow {
                        fieldLabel("承載網路")
                        Picker("", selection: $draft.aetherNetwork) {
                            Text("預設 (TCP + UDP)").tag("")
                            Text("TCP + UDP").tag("tcp,udp")
                            Text("僅 TCP").tag("tcp")
                            Text("僅 UDP").tag("udp")
                        }
                        .labelsHidden()
                    }
                    GridRow {
                        fieldLabel("心跳間隔")
                        TextField("選填，預設 30s（負值如 -1s 停用）", text: $draft.aetherHeartbeatInterval)
                            .textFieldStyle(.roundedBorder)
                    }
                    GridRow {
                        fieldLabel("流量整形")
                        Toggle("停用流量整形 (Disable Shaping)", isOn: $draft.aetherDisableShaping)
                            .toggleStyle(.checkbox)
                    }
                }
            }
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    static func supportsTLS(for proto: TidewayNodeProtocol) -> Bool {
        [.vmess, .vless, .trojan, .hysteria2, .tuic, .http, .anytls].contains(proto)
    }

    static func requiresTLS(for proto: TidewayNodeProtocol) -> Bool {
        [.hysteria2, .tuic, .anytls].contains(proto)
    }

    private var supportsTLS: Bool {
        Self.supportsTLS(for: draft.proto)
    }

    private var requiresTLS: Bool {
        Self.requiresTLS(for: draft.proto)
    }

    private var supportsTransport: Bool {
        [.vmess, .vless, .trojan].contains(draft.proto)
    }

    private var tlsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("TLS / Reality 安全連線")
                    .font(.headline)
                Spacer()
                if !requiresTLS {
                    Toggle("啟用 TLS", isOn: $draft.tlsEnabled)
                        .toggleStyle(.switch)
                } else {
                    Text("此協定強制啟用 TLS")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if requiresTLS || draft.tlsEnabled || (draft.proto == .vless && draft.realityEnabled) {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                    GridRow {
                        fieldLabel("SNI 伺服器名稱")
                        TextField("例如：example.com（選填）", text: $draft.tlsServerName)
                            .textFieldStyle(.roundedBorder)
                    }
                    GridRow {
                        fieldLabel("憑證驗證")
                        Toggle("略過伺服器憑證驗證 (Insecure)", isOn: $draft.tlsInsecure)
                            .toggleStyle(.checkbox)
                    }

                    if draft.proto == .vless {
                        GridRow {
                            fieldLabel("Reality")
                            Toggle("啟用 Reality 驗證", isOn: $draft.realityEnabled)
                                .toggleStyle(.switch)
                        }
                        if draft.realityEnabled {
                            GridRow {
                                fieldLabel("Reality 公鑰")
                                TextField("Public Key", text: $draft.realityPublicKey)
                                    .textFieldStyle(.roundedBorder)
                            }
                            GridRow {
                                fieldLabel("Short ID")
                                TextField("選填，例如：01ab", text: $draft.realityShortID)
                                    .textFieldStyle(.roundedBorder)
                            }
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private var transportSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("傳輸層協定 (Transport)")
                .font(.headline)

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    fieldLabel("傳輸方式")
                    Picker("", selection: $draft.transportType) {
                        Text("預設 (TCP)").tag("")
                        Text("WebSocket (ws)").tag("ws")
                        Text("gRPC (grpc)").tag("grpc")
                        Text("HTTP (http)").tag("http")
                        Text("HTTPUpgrade").tag("httpupgrade")
                        if !draft.transportType.isEmpty,
                           !["ws", "grpc", "http", "httpupgrade"].contains(draft.transportType) {
                            Text(draft.transportType).tag(draft.transportType)
                        }
                    }
                    .labelsHidden()
                }
                if !draft.transportType.isEmpty {
                    GridRow {
                        fieldLabel(draft.transportType == "grpc" ? "Service Name" : "請求路徑 (Path)")
                        TextField(draft.transportType == "grpc" ? "gRPC service name" : "例如：/ws", text: $draft.transportPath)
                            .textFieldStyle(.roundedBorder)
                    }
                    if draft.transportType != "grpc" {
                        GridRow {
                            fieldLabel("Host 標頭")
                            TextField("選填，例如：cdn.example.com", text: $draft.transportHost)
                                .textFieldStyle(.roundedBorder)
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private var advancedSection: some View {
        DisclosureGroup("進階選項", isExpanded: $advancedExpanded) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                if [.vmess, .vless].contains(draft.proto) {
                    GridRow {
                        fieldLabel("UDP 封包編碼")
                        Picker("", selection: $draft.packetEncoding) {
                            Text("xudp").tag("xudp")
                            Text("packetaddr").tag("packetaddr")
                            Text("未指定").tag("")
                        }
                        .labelsHidden()
                    }
                }
                if supportsTLS {
                    GridRow {
                        fieldLabel("uTLS 指紋")
                        Picker("", selection: $draft.utlsFingerprint) {
                            Text("未指定").tag("")
                            Text("chrome").tag("chrome")
                            Text("firefox").tag("firefox")
                            Text("safari").tag("safari")
                            Text("ios").tag("ios")
                            Text("edge").tag("edge")
                            Text("random").tag("random")
                            if !draft.utlsFingerprint.isEmpty,
                               !["chrome", "firefox", "safari", "ios", "edge", "random"].contains(draft.utlsFingerprint) {
                                Text(draft.utlsFingerprint).tag(draft.utlsFingerprint)
                            }
                        }
                        .labelsHidden()
                    }
                    GridRow {
                        fieldLabel("Custom ALPN")
                        TextField("逗號分隔，例如：h2, http/1.1", text: $draft.tlsALPN)
                            .textFieldStyle(.roundedBorder)
                    }
                }
                if TidewayCSTModel.udpOverTCPSupportedProtocols.contains(draft.proto) {
                    GridRow {
                        fieldLabel("UDP over TCP")
                        Toggle("啟用 UDP over TCP", isOn: $draft.aetherUDPOverTCPEnabled)
                            .toggleStyle(.checkbox)
                    }
                    if draft.aetherUDPOverTCPEnabled {
                        GridRow {
                            fieldLabel("UoT 版本")
                            Picker("", selection: $draft.aetherUDPOverTCPVersion) {
                                Text("自動 (boolean)").tag(Int?.none)
                                Text("v1").tag(Int?.some(1))
                                Text("v2").tag(Int?.some(2))
                            }
                            .labelsHidden()
                        }
                    }
                }
                if TidewayCSTModel.multiplexSupportedProtocols.contains(draft.proto) {
                    GridRow {
                        fieldLabel("多路複用")
                        Toggle("啟用多路複用 (Multiplex)", isOn: $draft.aetherMultiplexEnabled)
                            .toggleStyle(.checkbox)
                    }
                    if draft.aetherMultiplexEnabled {
                        GridRow {
                            fieldLabel("Multiplex 協定")
                            Picker("", selection: $draft.aetherMultiplexProtocol) {
                                Text("h2mux").tag("h2mux")
                                Text("smux").tag("smux")
                                Text("yamux").tag("yamux")
                            }
                            .labelsHidden()
                        }
                        GridRow {
                            fieldLabel("連線／串流數")
                            HStack(spacing: 8) {
                                TextField("max_connections", text: $aetherMaxConnText)
                                    .textFieldStyle(.roundedBorder)
                                TextField("min_streams", text: $aetherMinStreamsText)
                                    .textFieldStyle(.roundedBorder)
                                TextField("max_streams", text: $aetherMaxStreamsText)
                                    .textFieldStyle(.roundedBorder)
                            }
                        }
                        GridRow {
                            fieldLabel("流量填充")
                            Toggle("啟用 Padding", isOn: $draft.aetherMultiplexPadding)
                                .toggleStyle(.checkbox)
                        }
                        GridRow {
                            fieldLabel("Brutal 擁塞控制")
                            Toggle("啟用 Brutal 頻寬控制", isOn: $draft.multiplexBrutalEnabled)
                                .toggleStyle(.checkbox)
                        }
                        if draft.multiplexBrutalEnabled {
                            GridRow {
                                fieldLabel("Brutal 上／下行")
                                HStack(spacing: 8) {
                                    TextField("up_mbps（必填）", text: $brutalUpMbpsText)
                                        .textFieldStyle(.roundedBorder)
                                    TextField("down_mbps（必填）", text: $brutalDownMbpsText)
                                        .textFieldStyle(.roundedBorder)
                                }
                            }
                        }
                    }
                }
                GridRow {
                    fieldLabel("前置代理 (Detour)")
                    HStack(spacing: 8) {
                        Picker("", selection: detourPickerBinding) {
                            Text("無（直連出口）").tag("")
                            ForEach(detourOutboundChoices(), id: \.self) { tag in
                                Text(tag).tag(tag)
                            }
                            if !draft.detour.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                               !detourOutboundChoices().contains(draft.detour.trimmingCharacters(in: .whitespacesAndNewlines)) {
                                Text("自訂：\(draft.detour)").tag(draft.detour)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 180)
                        TextField("或手動輸入標籤", text: $draft.detour)
                            .textFieldStyle(.roundedBorder)
                    }
                }
                GridRow {
                    fieldLabel("連線最佳化")
                    HStack(spacing: 16) {
                        if draft.proto != .anytls {
                            Toggle("TCP Fast Open", isOn: $draft.tcpFastOpen)
                                .toggleStyle(.checkbox)
                        }
                        Toggle("UDP Fragment", isOn: $draft.udpFragment)
                            .toggleStyle(.checkbox)
                    }
                }
            }
            .padding(.top, 10)
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private var detourPickerBinding: Binding<String> {
        Binding(
            get: { draft.detour.trimmingCharacters(in: .whitespacesAndNewlines) },
            set: { draft.detour = $0 }
        )
    }

    private func detourOutboundChoices() -> [String] {
        let selfTag = draft.tag.trimmingCharacters(in: .whitespacesAndNewlines)
        let origTag = draft.originalTag?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var list: [String] = []
        func appendUnique(_ tag: String) {
            let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed != selfTag, trimmed != origTag, !list.contains(trimmed) else { return }
            list.append(trimmed)
        }
        appendUnique("DIRECT")
        for g in tideway.projection.policyGroups { appendUnique(g.tag) }
        for n in tideway.projection.nodes { appendUnique(n.tag) }
        return list
    }

    private func fieldLabel(_ title: String) -> some View {
        Text(title)
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(width: 120, alignment: .leading)
    }

    private func secretField(_ placeholder: String, text: Binding<String>) -> some View {
        HStack(spacing: 6) {
            if revealSecret {
                TextField(placeholder, text: text)
                    .textFieldStyle(.roundedBorder)
            } else {
                SecureField(placeholder, text: text)
                    .textFieldStyle(.roundedBorder)
            }
            Button {
                revealSecret.toggle()
            } label: {
                Image(systemName: revealSecret ? "eye.slash" : "eye")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(revealSecret ? "隱藏內容" : "顯示內容")
        }
    }

    private func applyProtocolDefaults(for proto: TidewayNodeProtocol, from oldProto: TidewayNodeProtocol? = nil) {
        Self.applyProtocolDefaults(to: &draft, for: proto, from: oldProto, isNew: isNew)
        if proto == .aether {
            preferAetherKeyField = Self.shouldPreferAetherKeyField(for: draft)
        }
    }

    static func shouldPreferAetherKeyField(for draft: TidewayProxyNodeDraft) -> Bool {
        draft.password.isEmpty && !draft.aetherKey.isEmpty
    }

    static func applyProtocolDefaults(
        to draft: inout TidewayProxyNodeDraft,
        for proto: TidewayNodeProtocol,
        from oldProto: TidewayNodeProtocol? = nil,
        isNew: Bool
    ) {
        if proto != .vless {
            draft.realityEnabled = false
            draft.realityPublicKey = ""
            draft.realityShortID = ""
        }
        if !supportsTLS(for: proto) {
            draft.tlsEnabled = false
        }
        if proto == .aether {
            draft.transportType = ""
            if draft.aetherCipher.isEmpty {
                draft.aetherCipher = "auto"
            }
            if draft.aetherMultiplexProtocol.isEmpty {
                draft.aetherMultiplexProtocol = "h2mux"
            }
        }
        if proto == .vless && draft.realityEnabled && draft.utlsFingerprint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            draft.utlsFingerprint = "chrome"
        }
        let isProtocolSwitch = oldProto.map { $0 != proto } ?? true
        sanitizeIncompatibleProtocolFields(in: &draft, for: proto, isProtocolSwitch: isProtocolSwitch)
        guard isNew else { return }
        switch proto {
        case .wireguard:
            if draft.serverPort == 443 { draft.serverPort = 51820 }
        case .socks:
            if draft.serverPort == 443 { draft.serverPort = 1080 }
        case .snell:
            if draft.serverPort == 443 { draft.serverPort = 6160 }
        case .shadowsocks, .vmess, .vless, .http, .aether:
            draft.tlsEnabled = false
        case .hysteria2, .tuic, .anytls, .trojan:
            draft.tlsEnabled = true
        }
    }

    private static let shadowsocksPickerMethods: [String] = [
        "2022-blake3-aes-128-gcm",
        "2022-blake3-aes-256-gcm",
        "2022-blake3-chacha20-poly1305",
        "aes-256-gcm",
        "aes-128-gcm",
        "chacha20-ietf-poly1305"
    ]

    private static let vmessPickerMethods: [String] = [
        "auto",
        "aes-128-gcm",
        "chacha20-poly1305",
        "zero",
        "aes-128-cfb"
    ]

    // All 18 Shadowsocks outbound ciphers from Resources/Catalog/sing-box.schema.json:12131-12150.
    private static let validShadowsocksSaveCiphers: Set<String> = [
        "none",
        "aes-128-gcm",
        "aes-192-gcm",
        "aes-256-gcm",
        "chacha20-ietf-poly1305",
        "xchacha20-ietf-poly1305",
        "2022-blake3-aes-128-gcm",
        "2022-blake3-aes-256-gcm",
        "2022-blake3-chacha20-poly1305",
        "aes-128-ctr",
        "aes-192-ctr",
        "aes-256-ctr",
        "aes-128-cfb",
        "aes-192-cfb",
        "aes-256-cfb",
        "rc4-md5",
        "chacha20-ietf",
        "xchacha20"
    ]

    // Exclude VMess-crossover ciphers ("aes-128-cfb", "none") when switching into Shadowsocks from another protocol.
    private static let validShadowsocksSwitchCiphers: Set<String> =
        validShadowsocksSaveCiphers.subtracting(["aes-128-cfb", "none"])

    private static let validVMessCiphers: Set<String> = [
        "auto",
        "aes-128-gcm",
        "chacha20-poly1305",
        "zero",
        "aes-128-cfb",
        "none"
    ]

    static func sanitizeIncompatibleProtocolFields(
        in draft: inout TidewayProxyNodeDraft,
        for proto: TidewayNodeProtocol,
        isProtocolSwitch: Bool = false
    ) {
        if proto != .hysteria2 {
            draft.obfsPassword = ""
            draft.serverPorts = ""
            draft.hopInterval = ""
        }
        if !TidewayCSTModel.multiplexSupportedProtocols.contains(proto) {
            draft.aetherMultiplexEnabled = false
            draft.multiplexBrutalEnabled = false
            draft.multiplexBrutalUpMbps = nil
            draft.multiplexBrutalDownMbps = nil
        } else {
            if !["h2mux", "smux", "yamux"].contains(draft.aetherMultiplexProtocol) {
                draft.aetherMultiplexProtocol = "h2mux"
            }
        }
        if !TidewayCSTModel.udpOverTCPSupportedProtocols.contains(proto) {
            draft.aetherUDPOverTCPEnabled = false
            draft.aetherUDPOverTCPVersion = nil
        } else if let uotVersion = draft.aetherUDPOverTCPVersion, ![1, 2].contains(uotVersion) {
            draft.aetherUDPOverTCPVersion = nil
        }
        switch proto {
        case .shadowsocks:
            let allowedCiphers = isProtocolSwitch ? validShadowsocksSwitchCiphers : validShadowsocksSaveCiphers
            if !allowedCiphers.contains(draft.method) {
                draft.method = "2022-blake3-aes-128-gcm"
            }
            draft.obfsMode = ""
        case .vmess:
            if !validVMessCiphers.contains(draft.method) {
                draft.method = "auto"
            }
            if !["", "xudp", "packetaddr"].contains(draft.packetEncoding) {
                draft.packetEncoding = "xudp"
            }
            draft.obfsMode = ""
        case .vless:
            if !draft.flow.isEmpty && draft.flow != "xtls-rprx-vision" {
                draft.flow = ""
            }
            if !["", "xudp", "packetaddr"].contains(draft.packetEncoding) {
                draft.packetEncoding = "xudp"
            }
            draft.obfsMode = ""
        case .hysteria2:
            if !["", "salamander", "gecko"].contains(draft.obfsMode) {
                draft.obfsMode = ""
            }
            if draft.obfsMode.isEmpty {
                draft.obfsPassword = ""
            }
        case .tuic:
            if !["bbr", "cubic", "new_reno"].contains(draft.congestionControl) {
                draft.congestionControl = "bbr"
            }
            if !["native", "quic"].contains(draft.udpRelayMode) {
                draft.udpRelayMode = "native"
            }
            draft.obfsMode = ""
        case .snell:
            if ![4, 6].contains(draft.snellVersion) {
                draft.snellVersion = draft.snellVersion >= 6 ? 6 : 4
            }
            let validModes = draft.snellVersion >= 6 ? ["default", "unshaped", "unsafe-raw"] : ["none", "http", "tls"]
            let trimmedObfs = draft.obfsMode.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedObfs.isEmpty && !validModes.contains(trimmedObfs) {
                draft.obfsMode = ""
            } else {
                draft.obfsMode = trimmedObfs
            }
        case .aether:
            if !["auto", "aes-256-gcm", "chacha20-poly1305"].contains(draft.aetherCipher) {
                draft.aetherCipher = "auto"
            }
            if draft.aetherNetwork == "udp,tcp" {
                draft.aetherNetwork = "tcp,udp"
            } else if !["", "tcp,udp", "tcp", "udp"].contains(draft.aetherNetwork) {
                draft.aetherNetwork = ""
            }
            if !["h2mux", "smux", "yamux"].contains(draft.aetherMultiplexProtocol) {
                draft.aetherMultiplexProtocol = "h2mux"
            }
            if let uotVersion = draft.aetherUDPOverTCPVersion, ![1, 2].contains(uotVersion) {
                draft.aetherUDPOverTCPVersion = nil
            }
            draft.obfsMode = ""
        case .anytls:
            draft.tcpFastOpen = false
            draft.obfsMode = ""
        default:
            draft.obfsMode = ""
        }
    }

    static func normalizeDraftForSave(_ draft: inout TidewayProxyNodeDraft) {
        if draft.proto != .vless {
            draft.realityEnabled = false
            draft.realityPublicKey = ""
            draft.realityShortID = ""
        }
        if !supportsTLS(for: draft.proto) {
            draft.tlsEnabled = false
        }
        if draft.proto == .aether {
            draft.transportType = ""
        }
        if draft.proto != .hysteria2 || draft.obfsMode.isEmpty {
            draft.obfsPassword = ""
        }
        sanitizeIncompatibleProtocolFields(in: &draft, for: draft.proto, isProtocolSwitch: false)
        if requiresTLS(for: draft.proto) || (draft.proto == .vless && draft.realityEnabled) {
            draft.tlsEnabled = true
        }
    }

    static func sanitizeAetherPasswordChange(in draft: inout TidewayProxyNodeDraft, newPassword: String, preferAetherKeyField: Bool) {
        if draft.proto == .aether && !preferAetherKeyField && newPassword.isEmpty {
            draft.aetherKey = ""
        }
    }

    static func parseOptionalPositiveInt(_ raw: String, label: String) -> (value: Int?, error: String?) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return (nil, nil) }
        guard let value = Int(trimmed), value > 0 else {
            return (nil, "\(label) 必須為大於 0 的整數。")
        }
        return (value, nil)
    }

    static func validateDraftForSave(_ draft: TidewayProxyNodeDraft) -> String? {
        let trimmedTag = draft.tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTag.isEmpty else {
            return "請輸入節點名稱。"
        }
        let trimmedServer = draft.server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedServer.isEmpty else {
            return "請輸入伺服器位址。"
        }
        guard (1...65535).contains(draft.serverPort) else {
            return "連接埠必須介於 1 到 65535 之間。"
        }
        switch draft.proto {
        case .wireguard:
            let localAddresses = draft.wgLocalAddress
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard !localAddresses.isEmpty else {
                return "請輸入 WireGuard 內網位址（例如 10.0.0.2/32）。"
            }
            for addr in localAddresses {
                guard TidewayCSTModel.isValidCIDRPrefix(addr) else {
                    return "WireGuard 內網位址必須為有效的 IPv4 或 IPv6 CIDR（例如 10.0.0.2/32）：\(addr)"
                }
            }
            if let privErr = TidewayCSTModel.validateWireGuardKey32(draft.wgPrivateKey, role: "私鑰 (private_key)") {
                return privErr
            }
            if let pubErr = TidewayCSTModel.validateWireGuardKey32(draft.wgPeerPublicKey, role: "對端公鑰 (public_key)") {
                return pubErr
            }
        case .shadowsocks:
            let trimmedMethod = draft.method.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedMethod = trimmedMethod.isEmpty ? "2022-blake3-aes-128-gcm" : trimmedMethod
            guard TidewayCSTModel.supportedShadowsocksCiphers.contains(resolvedMethod) else {
                return "不支援的 Shadowsocks 加密方式：\(resolvedMethod)"
            }
            if resolvedMethod.hasPrefix("2022-blake3-") {
                if let pskErr = TidewayCSTModel.validateShadowsocks2022Password(draft.password, method: resolvedMethod) {
                    return pskErr
                }
            } else if resolvedMethod != "none" && draft.password.isEmpty {
                return "請輸入 Shadowsocks 密碼。"
            }
        case .vmess:
            if let uuidErr = TidewayCSTModel.validateStandardUUID(draft.uuid, protocolName: "VMess") {
                return uuidErr
            }
        case .vless:
            if let uuidErr = TidewayCSTModel.validateStandardUUID(draft.uuid, protocolName: "VLESS") {
                return uuidErr
            }
            if draft.realityEnabled {
                let fp = draft.utlsFingerprint.trimmingCharacters(in: .whitespacesAndNewlines)
                if fp.isEmpty {
                    return "啟用 VLESS Reality 時必須選擇 uTLS 指紋（例如 chrome）。"
                }
                if !TidewayCSTModel.supportedUTLSFingerprints.contains(fp) {
                    return "不支援的 uTLS 指紋：\(fp)"
                }
                if let pkErr = TidewayCSTModel.validateRealityPublicKey(draft.realityPublicKey) {
                    return pkErr
                }
                if let sidErr = TidewayCSTModel.validateRealityShortID(draft.realityShortID) {
                    return sidErr
                }
            }
        case .hysteria2:
            if !draft.serverPorts.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                do {
                    _ = try TidewayCSTModel.normalizeHysteria2ServerPorts(draft.serverPorts)
                } catch {
                    return NativeProductEnvironment.displayError(error)
                }
            }
            if let hopErr = TidewayCSTModel.validatePositiveGoDuration(draft.hopInterval, fieldLabel: "Hysteria2 跳躍間隔 (hop_interval)") {
                return hopErr
            }
            let obfsMode = draft.obfsMode.trimmingCharacters(in: .whitespacesAndNewlines)
            guard obfsMode.isEmpty || ["salamander", "gecko"].contains(obfsMode) else {
                return "不支援的 Hysteria2 混淆模式：\(obfsMode)"
            }
            if !obfsMode.isEmpty && draft.obfsPassword.isEmpty {
                return "啟用 Hysteria2 混淆時請輸入混淆密碼。"
            }
        case .snell:
            if draft.psk.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return "請輸入 Snell PSK 金鑰。"
            }
        case .tuic:
            if let uuidErr = TidewayCSTModel.validateTUICUUID(draft.uuid) {
                return uuidErr
            }
        default:
            break
        }
        if Self.requiresTLS(for: draft.proto) || (Self.supportsTLS(for: draft.proto) && draft.tlsEnabled) || (draft.proto == .vless && draft.realityEnabled) {
            let fp = draft.utlsFingerprint.trimmingCharacters(in: .whitespacesAndNewlines)
            if !fp.isEmpty && !TidewayCSTModel.supportedUTLSFingerprints.contains(fp) {
                return "不支援的 uTLS 指紋：\(fp)"
            }
        }
        if TidewayCSTModel.multiplexSupportedProtocols.contains(draft.proto),
           draft.aetherMultiplexEnabled,
           draft.multiplexBrutalEnabled {
            guard let up = draft.multiplexBrutalUpMbps, up > 0,
                  let down = draft.multiplexBrutalDownMbps, down > 0 else {
                return "啟用 Multiplex Brutal 時，up_mbps 與 down_mbps 必須為大於 0 的整數。"
            }
        }
        return nil
    }

    private func saveNode() {
        func parseNonNegativeInt(_ raw: String, label: String) -> Int?? {
            let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { return .some(nil) }
            guard let v = Int(t), v >= 0 else {
                validationError = "\(label) 必須為非負整數。"
                return nil
            }
            return .some(v)
        }

        if TidewayCSTModel.multiplexSupportedProtocols.contains(draft.proto) && draft.aetherMultiplexEnabled {
            guard let maxConn = parseNonNegativeInt(aetherMaxConnText, label: "Multiplex max_connections"),
                  let minStreams = parseNonNegativeInt(aetherMinStreamsText, label: "Multiplex min_streams"),
                  let maxStreams = parseNonNegativeInt(aetherMaxStreamsText, label: "Multiplex max_streams") else {
                return
            }
            draft.aetherMultiplexMaxConnections = maxConn
            draft.aetherMultiplexMinStreams = minStreams
            draft.aetherMultiplexMaxStreams = maxStreams

            if draft.multiplexBrutalEnabled {
                let upParsed = Self.parseOptionalPositiveInt(brutalUpMbpsText, label: "Brutal up_mbps")
                if let err = upParsed.error {
                    validationError = err
                    return
                }
                let downParsed = Self.parseOptionalPositiveInt(brutalDownMbpsText, label: "Brutal down_mbps")
                if let err = downParsed.error {
                    validationError = err
                    return
                }
                draft.multiplexBrutalUpMbps = upParsed.value
                draft.multiplexBrutalDownMbps = downParsed.value
            }
        }

        if let err = Self.validateDraftForSave(draft) {
            validationError = err
            return
        }

        if draft.proto == .hysteria2 {
            let upParsed = Self.parseOptionalPositiveInt(upMbpsText, label: "上行頻寬 (up_mbps)")
            if let err = upParsed.error {
                validationError = err
                return
            }
            let downParsed = Self.parseOptionalPositiveInt(downMbpsText, label: "下行頻寬 (down_mbps)")
            if let err = downParsed.error {
                validationError = err
                return
            }
            draft.upMbps = upParsed.value
            draft.downMbps = downParsed.value
        }
        if draft.proto == .aether {
            draft.tlsEnabled = false
            draft.realityEnabled = false
            draft.transportType = ""

            if !draft.password.isEmpty && !draft.aetherKey.isEmpty && draft.password != draft.aetherKey {
                validationError = "Aether 的 password 與 key 欄位不可同時設定且內容不一致。"
                return
            }
            let effectiveSecret = !draft.password.isEmpty ? draft.password : draft.aetherKey
            if let err = TidewayCSTModel.validateAetherSecret(effectiveSecret) {
                validationError = err
                return
            }
            let pubKey = draft.aetherPublicKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if !pubKey.isEmpty, let pubErr = TidewayCSTModel.validateAetherPublicKey(pubKey) {
                validationError = pubErr
                return
            }
            if let hbErr = TidewayCSTModel.validateAetherHeartbeatInterval(draft.aetherHeartbeatInterval) {
                validationError = hbErr
                return
            }
        }
        Self.normalizeDraftForSave(&draft)

        validationError = nil
        isSaving = true
        tideway.bannerMessage = nil

        let shouldAttach = isNew && addToDefaultGroup
        let draftToSave = draft
        Task {
            await tideway.saveProxyNode(draftToSave, addToDefaultGroup: shouldAttach)
            isSaving = false
            if let err = tideway.bannerMessage {
                validationError = err
            } else {
                onClose()
            }
        }
    }
}

// MARK: - Policy Group Editor Sheet

@MainActor
struct TidewayPolicyGroupEditorSheet: View {
    @ObservedObject var tideway: TidewayConfigCoordinator
    let isNew: Bool
    let onClose: () -> Void

    @NodeEditorViewState private var draft: TidewayPolicyGroupDraft
    @NodeEditorViewState private var filterMode: TidewayGroupFilterMode
    @NodeEditorViewState private var includePattern: String
    @NodeEditorViewState private var excludePattern: String
    @NodeEditorViewState private var showFallbackAdvanced: Bool
    @NodeEditorViewState private var validationError: String? = nil
    @NodeEditorViewState private var isSaving: Bool = false

    init(
        tideway: TidewayConfigCoordinator,
        initialDraft: TidewayPolicyGroupDraft,
        isNew: Bool,
        onClose: @escaping () -> Void
    ) {
        self.tideway = tideway
        self.isNew = isNew
        self.onClose = onClose
        _draft = NodeEditorViewState(initialValue: initialDraft)
        let lookupKey = initialDraft.originalTag ?? initialDraft.tag
        let existingRule = lookupKey.isEmpty ? nil : tideway.filterRule(for: lookupKey)
        _filterMode = NodeEditorViewState(initialValue: existingRule?.mode ?? .manual)
        _includePattern = NodeEditorViewState(initialValue: existingRule?.includePattern ?? "")
        _excludePattern = NodeEditorViewState(initialValue: existingRule?.excludePattern ?? "")
        let hasCustomFallbackAdvanced = initialDraft.kind == .fallback && (
            initialDraft.failTimes != 2
                || initialDraft.recoverTimes != 2
                || !initialDraft.interruptExistConnections
                || !initialDraft.idleTimeout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        )
        _showFallbackAdvanced = NodeEditorViewState(initialValue: hasCustomFallbackAdvanced)
    }

    private var currentFilterRule: TidewayPolicyGroupFilterRule {
        TidewayPolicyGroupFilterRule(
            groupTag: draft.tag.trimmingCharacters(in: .whitespacesAndNewlines),
            mode: filterMode,
            includePattern: includePattern,
            excludePattern: excludePattern
        )
    }

    private var liveDynamicPreview: (matches: [String], error: String?) {
        guard filterMode != .manual else { return ([], nil) }
        let rule = currentFilterRule
        if let err = TidewayPolicyGroupMatcher.validate(rule: rule) {
            return ([], err)
        }
        do {
            let matches = try TidewayPolicyGroupMatcher.matchingTags(
                rule: rule,
                candidateNodeTags: tideway.projection.nodes.map(\.tag)
            )
            return (matches, nil)
        } catch {
            return ([], error.localizedDescription)
        }
    }

    private var candidateMembers: [String] {
        let currentName = draft.tag.trimmingCharacters(in: .whitespacesAndNewlines)
        let originalName = draft.originalTag?.trimmingCharacters(in: .whitespacesAndNewlines)
        var list: [String] = []
        for node in tideway.projection.nodes {
            if !list.contains(node.tag) { list.append(node.tag) }
        }
        for group in tideway.projection.policyGroups where group.tag != currentName && group.tag != originalName {
            if !list.contains(group.tag) { list.append(group.tag) }
        }
        for builtin in ["DIRECT", "REJECT"] where !list.contains(builtin) {
            list.append(builtin)
        }
        for existing in draft.members where !list.contains(existing) {
            list.append(existing)
        }
        return list
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(isNew ? "新增策略組" : "編輯策略組")
                        .font(.title3.bold())
                    Text("設定策略組名稱、分流模式與包含的節點成員。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("取消") {
                    onClose()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let validationError {
                        Text(validationError)
                            .font(.callout)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.orange.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("策略組設定")
                            .font(.headline)

                        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                            GridRow {
                                Text("群組名稱")
                                    .foregroundStyle(.secondary)
                                    .frame(width: 100, alignment: .leading)
                                TextField("例如：香港自動", text: $draft.tag)
                                    .textFieldStyle(.roundedBorder)
                            }
                            GridRow {
                                Text("策略類型")
                                    .foregroundStyle(.secondary)
                                    .frame(width: 100, alignment: .leading)
                                Picker(
                                    "",
                                    selection: Binding(
                                        get: { draft.kind },
                                        set: { newKind in
                                            let oldKind = draft.kind
                                            draft.kind = newKind
                                            if newKind == .fallback && oldKind != .fallback {
                                                let trimmedInterval = draft.interval.trimmingCharacters(in: .whitespacesAndNewlines)
                                                if trimmedInterval.isEmpty || trimmedInterval == "300s" {
                                                    draft.interval = "180s"
                                                }
                                                draft.interruptExistConnections = true
                                            } else if newKind == .urltest && oldKind != .urltest {
                                                let trimmedInterval = draft.interval.trimmingCharacters(in: .whitespacesAndNewlines)
                                                if trimmedInterval.isEmpty || trimmedInterval == "180s" {
                                                    draft.interval = "300s"
                                                }
                                            }
                                        }
                                    )
                                ) {
                                    ForEach(TidewayPolicyGroupKind.allCases) { kind in
                                        Text(kind.displayName).tag(kind)
                                    }
                                }
                                .pickerStyle(.segmented)
                                .labelsHidden()
                                .frame(width: 280, alignment: .leading)
                            }

                            if draft.kind == .urltest {
                                GridRow {
                                    Text("測速網址")
                                        .foregroundStyle(.secondary)
                                        .frame(width: 100, alignment: .leading)
                                    TextField("https://www.gstatic.com/generate_204", text: $draft.testURL)
                                        .textFieldStyle(.roundedBorder)
                                }
                                GridRow {
                                    Text("測速間隔")
                                        .foregroundStyle(.secondary)
                                        .frame(width: 100, alignment: .leading)
                                    HStack(spacing: 12) {
                                        TextField("300s", text: $draft.interval)
                                            .textFieldStyle(.roundedBorder)
                                            .frame(width: 100)
                                        Text("容差 (ms)")
                                            .foregroundStyle(.secondary)
                                        TextField("50", value: $draft.tolerance, format: .number.grouping(.never))
                                            .textFieldStyle(.roundedBorder)
                                            .frame(width: 80)
                                    }
                                }
                            } else if draft.kind == .fallback {
                                GridRow {
                                    Text("檢測網址")
                                        .foregroundStyle(.secondary)
                                        .frame(width: 100, alignment: .leading)
                                    TextField("https://www.gstatic.com/generate_204", text: $draft.testURL)
                                        .textFieldStyle(.roundedBorder)
                                }
                                GridRow {
                                    Text("檢測間隔")
                                        .foregroundStyle(.secondary)
                                        .frame(width: 100, alignment: .leading)
                                    HStack(spacing: 10) {
                                        TextField("180s", text: $draft.interval)
                                            .textFieldStyle(.roundedBorder)
                                            .frame(width: 100)
                                        Text("預設 180s")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                GridRow {
                                    Text("最高延遲上限")
                                        .foregroundStyle(.secondary)
                                        .frame(width: 100, alignment: .leading)
                                    HStack(spacing: 10) {
                                        TextField("0", value: $draft.maxDelay, format: .number.grouping(.never))
                                            .textFieldStyle(.roundedBorder)
                                            .frame(width: 100)
                                        Text("ms（0 為不限延遲，只要連通即維持主節點）")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            } else if !draft.members.isEmpty {
                                GridRow {
                                    Text("預設節點")
                                        .foregroundStyle(.secondary)
                                        .frame(width: 100, alignment: .leading)
                                    Picker("", selection: $draft.defaultMember) {
                                        ForEach(draft.members, id: \.self) { member in
                                            Text(member).tag(member)
                                        }
                                    }
                                    .labelsHidden()
                                }
                            }
                        }

                        if draft.kind == .fallback {
                            DisclosureGroup("進階容災參數", isExpanded: $showFallbackAdvanced) {
                                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                                    GridRow {
                                        Text("連續失敗觸發次數")
                                            .foregroundStyle(.secondary)
                                            .frame(width: 130, alignment: .leading)
                                        HStack(spacing: 8) {
                                            TextField("2", value: $draft.failTimes, format: .number.grouping(.never))
                                                .textFieldStyle(.roundedBorder)
                                                .frame(width: 64)
                                            Stepper("", value: $draft.failTimes, in: 1...10)
                                                .labelsHidden()
                                            Text("次（1–10，預設 2）")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    GridRow {
                                        Text("連續恢復確認次數")
                                            .foregroundStyle(.secondary)
                                            .frame(width: 130, alignment: .leading)
                                        HStack(spacing: 8) {
                                            TextField("2", value: $draft.recoverTimes, format: .number.grouping(.never))
                                                .textFieldStyle(.roundedBorder)
                                                .frame(width: 64)
                                            Stepper("", value: $draft.recoverTimes, in: 1...10)
                                                .labelsHidden()
                                            Text("次（1–10，預設 2）")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    GridRow {
                                        Text("切換時強制斷開既有連線")
                                            .foregroundStyle(.secondary)
                                            .frame(width: 130, alignment: .leading)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Toggle("啟用（建議開啟，確保主備切換出口 IP 立即一致）", isOn: $draft.interruptExistConnections)
                                                .toggleStyle(.checkbox)
                                        }
                                    }
                                    GridRow {
                                        Text("閒置逾時")
                                            .foregroundStyle(.secondary)
                                            .frame(width: 130, alignment: .leading)
                                        HStack(spacing: 8) {
                                            TextField("30m", text: $draft.idleTimeout)
                                                .textFieldStyle(.roundedBorder)
                                                .frame(width: 100)
                                            Text("選填，留空預設 30m")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                .padding(.top, 8)
                            }
                            .font(.subheadline.weight(.medium))
                            .padding(.top, 4)
                        }
                    }
                    .padding(14)
                    .background(Color(nsColor: .controlBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("分流成員來源")
                                .font(.headline)
                            Spacer()
                            Picker("", selection: $filterMode) {
                                ForEach(TidewayGroupFilterMode.allCases) { mode in
                                    Text(mode.displayName).tag(mode)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 280)
                        }

                        if filterMode != .manual {
                            let preview = liveDynamicPreview
                            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                                GridRow {
                                    Text("包含條件")
                                        .foregroundStyle(.secondary)
                                        .frame(width: 100, alignment: .leading)
                                    TextField(
                                        filterMode == .regex ? "例如：(?i)(香港|HK|Hong\\s*Kong)" : "例如：香港, HK, Hong Kong",
                                        text: $includePattern
                                    )
                                    .textFieldStyle(.roundedBorder)
                                }
                                GridRow {
                                    Text("排除條件")
                                        .foregroundStyle(.secondary)
                                        .frame(width: 100, alignment: .leading)
                                    TextField(
                                        filterMode == .regex ? "選填，例如：實驗|倍率" : "選填，例如：實驗, 倍率",
                                        text: $excludePattern
                                    )
                                    .textFieldStyle(.roundedBorder)
                                }
                            }

                            if let regexErr = preview.error {
                                Text(regexErr)
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            } else {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("已即時匹配 \(preview.matches.count) 個節點（訂閱更新或新增節點時自動歸組）")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.secondary)
                                    if !preview.matches.isEmpty {
                                        Text(preview.matches.joined(separator: "、"))
                                            .font(.caption)
                                            .foregroundStyle(.primary)
                                            .lineLimit(3)
                                    }
                                }
                            }
                        } else {
                            if draft.kind == .fallback {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        Text("主備優先順序 (\(draft.members.count))")
                                            .font(.subheadline.weight(.medium))
                                        Spacer()
                                        Text("由上至下依序接管")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }

                                    if draft.members.isEmpty {
                                        Text("請於下方勾選候選成員以排定 #1 主節點與備援順位。")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .padding(.vertical, 4)
                                    } else {
                                        VStack(spacing: 6) {
                                            ForEach(Array(draft.members.enumerated()), id: \.element) { idx, member in
                                                HStack(spacing: 8) {
                                                    Text(idx == 0 ? "#1 主節點" : "#\(idx + 1)")
                                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                                        .padding(.horizontal, 7)
                                                        .padding(.vertical, 3)
                                                        .background((idx == 0 ? Color.orange : Color.secondary).opacity(0.16))
                                                        .foregroundStyle(idx == 0 ? Color.orange : Color.secondary)
                                                        .clipShape(Capsule())
                                                        .frame(minWidth: 62, alignment: .leading)

                                                    Text(member)
                                                        .font(.callout)
                                                        .lineLimit(1)
                                                        .truncationMode(.tail)

                                                    Spacer(minLength: 4)

                                                    Button {
                                                        guard idx > 0 else { return }
                                                        draft.members.swapAt(idx, idx - 1)
                                                    } label: {
                                                        Image(systemName: "chevron.up")
                                                            .font(.caption)
                                                    }
                                                    .buttonStyle(.bordered)
                                                    .controlSize(.mini)
                                                    .disabled(idx == 0)
                                                    .help("上移優先級")

                                                    Button {
                                                        guard idx < draft.members.count - 1 else { return }
                                                        draft.members.swapAt(idx, idx + 1)
                                                    } label: {
                                                        Image(systemName: "chevron.down")
                                                            .font(.caption)
                                                    }
                                                    .buttonStyle(.bordered)
                                                    .controlSize(.mini)
                                                    .disabled(idx == draft.members.count - 1)
                                                    .help("下移優先級")

                                                    Button {
                                                        guard idx > 0 else { return }
                                                        let item = draft.members.remove(at: idx)
                                                        draft.members.insert(item, at: 0)
                                                    } label: {
                                                        Image(systemName: "arrow.up.to.line")
                                                            .font(.caption)
                                                    }
                                                    .buttonStyle(.bordered)
                                                    .controlSize(.mini)
                                                    .disabled(idx == 0)
                                                    .help("置頂為 #1 主節點")

                                                    Button {
                                                        draft.members.remove(at: idx)
                                                    } label: {
                                                        Image(systemName: "xmark")
                                                            .font(.caption)
                                                            .foregroundStyle(.secondary)
                                                    }
                                                    .buttonStyle(.bordered)
                                                    .controlSize(.mini)
                                                    .help("從優先清單移除")
                                                }
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 6)
                                                .background(Color(nsColor: .windowBackgroundColor).opacity(0.75))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 8)
                                                        .stroke(idx == 0 ? Color.orange.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: 1)
                                                )
                                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                            }
                                        }
                                    }
                                }
                                Divider()
                                    .padding(.vertical, 4)
                            }

                            HStack {
                                Text("勾選成員節點 (\(draft.members.count))")
                                    .font(.subheadline.weight(.medium))
                                Spacer()
                                Button("全選節點") {
                                    let allNodeTags = tideway.projection.nodes.map(\.tag)
                                    if !allNodeTags.isEmpty {
                                        draft.members = allNodeTags
                                        if draft.defaultMember.isEmpty {
                                            draft.defaultMember = allNodeTags.first ?? ""
                                        }
                                    }
                                }
                                .controlSize(.small)
                            }

                            if candidateMembers.isEmpty {
                                Text("尚無可選成員。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                VStack(spacing: 6) {
                                    ForEach(candidateMembers, id: \.self) { member in
                                        let isIncluded = draft.members.contains(member)
                                        Toggle(
                                            isOn: Binding(
                                                get: { isIncluded },
                                                set: { selected in
                                                    if selected {
                                                        if !draft.members.contains(member) {
                                                            draft.members.append(member)
                                                        }
                                                        if draft.defaultMember.isEmpty {
                                                            draft.defaultMember = member
                                                        }
                                                    } else {
                                                        draft.members.removeAll { $0 == member }
                                                        if draft.defaultMember == member {
                                                            draft.defaultMember = draft.members.first ?? ""
                                                        }
                                                    }
                                                }
                                            )
                                        ) {
                                            Text(member)
                                                .font(.callout)
                                        }
                                        .toggleStyle(.checkbox)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.vertical, 2)
                                    }
                                }
                            }
                        }
                    }
                    .padding(14)
                    .background(Color(nsColor: .controlBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .padding(20)
            }

            Divider()

            HStack {
                if draft.members.isEmpty {
                    Text("未選成員時將暫時填入 DIRECT")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if isSaving {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.trailing, 6)
                }
                Button("取消") {
                    onClose()
                }
                Button("完成") {
                    savePolicyGroup()
                }
                .buttonStyle(.borderedProminent)
                .disabled(isSaving)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 560, height: 620)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    static func validateDraftForSave(_ draft: TidewayPolicyGroupDraft, existingIdleTimeout: String? = nil) -> String? {
        let trimmedTag = draft.tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTag.isEmpty else {
            return "請輸入策略組名稱。"
        }
        if draft.kind == .urltest {
            if let idleErr = TidewayCSTModel.validateURLTestIdleTimeout(draft.idleTimeout) {
                return idleErr
            }
            let trimmedIdle = draft.idleTimeout.trimmingCharacters(in: .whitespacesAndNewlines)
            let effectiveIdle = trimmedIdle.isEmpty ? existingIdleTimeout : trimmedIdle
            if let intervalErr = TidewayCSTModel.validateURLTestInterval(draft.interval, idleTimeout: effectiveIdle) {
                return intervalErr
            }
            if let tolErr = TidewayCSTModel.validateURLTestTolerance(draft.tolerance) {
                return tolErr
            }
        } else if draft.kind == .fallback {
            if let idleErr = TidewayCSTModel.validateURLTestIdleTimeout(draft.idleTimeout) {
                return idleErr
            }
            let trimmedIdle = draft.idleTimeout.trimmingCharacters(in: .whitespacesAndNewlines)
            let effectiveIdle = trimmedIdle.isEmpty ? existingIdleTimeout : trimmedIdle
            let trimmedInterval = draft.interval.trimmingCharacters(in: .whitespacesAndNewlines)
            let intervalForCheck = trimmedInterval.isEmpty ? "180s" : trimmedInterval
            if let intervalErr = TidewayCSTModel.validateURLTestInterval(intervalForCheck, idleTimeout: effectiveIdle) {
                return intervalErr
            }
            if let maxDelayErr = TidewayCSTModel.validateFallbackMaxDelay(draft.maxDelay) {
                return maxDelayErr
            }
            if let failErr = TidewayCSTModel.validateFallbackFailTimes(draft.failTimes) {
                return failErr
            }
            if let recoverErr = TidewayCSTModel.validateFallbackRecoverTimes(draft.recoverTimes) {
                return recoverErr
            }
        }
        return nil
    }

    private func savePolicyGroup() {
        let existingIdle = draft.originalTag.flatMap { origTag in
            tideway.projection.policyGroups.first(where: { $0.tag == origTag })?.draft.idleTimeout
        }
        if let err = Self.validateDraftForSave(draft, existingIdleTimeout: existingIdle) {
            validationError = err
            return
        }
        let ruleToSave = currentFilterRule
        if ruleToSave.mode != .manual, let filterErr = TidewayPolicyGroupMatcher.validate(rule: ruleToSave) {
            validationError = filterErr
            return
        }

        validationError = nil
        isSaving = true
        tideway.bannerMessage = nil

        let draftToSave = draft
        Task {
            await tideway.savePolicyGroup(draftToSave, filterRule: ruleToSave)
            isSaving = false
            if let err = tideway.bannerMessage {
                validationError = err
            } else {
                onClose()
            }
        }
    }
}
