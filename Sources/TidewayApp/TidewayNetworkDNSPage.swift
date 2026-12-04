import SwiftUI
import TidewayNativeUI

@MainActor
struct TidewayNetworkDNSPage: View {
    @ObservedObject var workspace: NativeAppWorkspace
    @ObservedObject var tideway: TidewayConfigCoordinator

    @SwiftUI.State private var dnsPreset: TidewayDNSPreset = .cloudflare
    @SwiftUI.State private var customDoHURL: String = ""
    @SwiftUI.State private var directDNSPreset: TidewayDirectDNSPreset = .system
    @SwiftUI.State private var customDirectDNSAddress: String = ""
    @SwiftUI.State private var fakeIPEnabled: Bool = false
    @SwiftUI.State private var fakeIPExclusionsText: String = ""
    @SwiftUI.State private var dnsStrategy: String = "prefer_ipv4"
    @SwiftUI.State private var hosts: [TidewayHostMapping] = []
    @SwiftUI.State private var newHostDomain: String = ""
    @SwiftUI.State private var newHostIPsText: String = ""

    @SwiftUI.State private var mixedPortText: String = "7890"
    @SwiftUI.State private var allowLAN: Bool = false

    @SwiftUI.State private var isTUNExpanded: Bool = false
    @SwiftUI.State private var tunAddress: String = "198.18.0.1/15"
    @SwiftUI.State private var tunMTUText: String = "9000"
    @SwiftUI.State private var tunStack: String = "mixed"
    @SwiftUI.State private var tunStrictRoute: Bool = false
    @SwiftUI.State private var tunRouteExcludeText: String = ""
    @SwiftUI.State private var findProcessEnabled: Bool = true

    @SwiftUI.State private var localValidationMessage: String?

    init(workspace: NativeAppWorkspace, tideway: TidewayConfigCoordinator) {
        self._workspace = ObservedObject(wrappedValue: workspace)
        self._tideway = ObservedObject(wrappedValue: tideway)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerSection
                dnsSettingsCard
                inboundAndAdvancedCard
                TidewayNetworkAwarenessSection(workspace: workspace, tideway: tideway)
            }
            .padding(20)
            .frame(maxWidth: 920)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            syncFromProjection()
        }
        .onChange(of: tideway.projection) { _ in
            syncFromProjection()
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("DNS 與網路設定")
                .font(.title2.weight(.semibold))
            Text("設定加密 DNS 上游、FakeIP 加速、本機代理監聽埠及增強模式虛擬網卡參數。")
                .font(.subheadline)
                .foregroundColor(.secondary)

            if let localValidationMessage, !localValidationMessage.isEmpty {
                Label(localValidationMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundColor(.orange)
                    .padding(.top, 4)
            }
        }
    }

    private var dnsSettingsCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("DNS 解析設定", systemImage: "network.badge.shield.half.filled")
                    .font(.headline)
                Spacer()
                if tideway.isSyncing {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("上游加密 DNS")
                            .font(.subheadline.weight(.medium))
                        Text("供代理流量與預設未命中直連規則的網域解析使用（DoH 或系統原生 DNS）")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Picker("上游加密 DNS", selection: $dnsPreset) {
                        ForEach(TidewayDNSPreset.allCases) { preset in
                            Text(preset.displayName).tag(preset)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 250)
                }

                if dnsPreset == .custom {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("自訂 DoH 伺服器位址")
                            .font(.caption.weight(.medium))
                            .foregroundColor(.secondary)
                        TextField("https://dns.example.com/dns-query", text: $customDoHURL)
                            .textFieldStyle(.roundedBorder)
                    }
                }

                Divider()

                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("直連本地 DNS")
                            .font(.subheadline.weight(.medium))
                        Text("供直連規則、直連模式與預設網域解析使用，避免直連流量誤走遠端 DoH")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Picker("直連本地 DNS", selection: $directDNSPreset) {
                        ForEach(TidewayDirectDNSPreset.allCases) { preset in
                            Text(preset.displayName).tag(preset)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 250)
                }

                if directDNSPreset == .custom {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("自訂直連本地 DNS 位址")
                            .font(.caption.weight(.medium))
                            .foregroundColor(.secondary)
                        TextField("例如：223.5.5.5、192.168.1.1:53、tls://223.5.5.5 或 https://223.5.5.5/dns-query", text: $customDirectDNSAddress)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.body, design: .monospaced))
                        Text("支援純 IP／IP:埠（預設 UDP/53），以及 udp://、tcp://、tls://、https://、quic://、h3://、dhcp:// 格式。")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }

                Divider()

                Toggle(isOn: $fakeIPEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("FakeIP 增強解析")
                            .font(.subheadline.weight(.medium))
                        Text("為網域分配虛擬內網 IP，顯著提升瀏覽與遊戲連線反應速度並降低 DNS 洩漏")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                .toggleStyle(.switch)

                if fakeIPEnabled {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("FakeIP 排除白名單（網域後綴，逗號或換行分隔）")
                                .font(.caption.weight(.medium))
                                .foregroundColor(.secondary)
                            Spacer()
                            Button("一鍵套用遊戲與推播預設排除名單") {
                                applyGameAndPushFakeIPPresets()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        TextField("例如：stun.l.google.com, steampipe.steamcontent.com, push.apple.com", text: $fakeIPExclusionsText, axis: .vertical)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.caption, design: .monospaced))
                            .lineLimit(2...4)
                        Text("列於此處的網域（如遊戲 STUN、Steam/PSN/Nintendo 連線伺服器與 Apple 推播）將略過 FakeIP，改用真實 DNS 解析。")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color(nsColor: .windowBackgroundColor))
                    )
                }

                Divider()

                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("IPv6 解析策略")
                            .font(.subheadline.weight(.medium))
                        Text("控制網域解析回傳 IPv4 與 IPv6 位址的優先順序")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Picker("IPv6 解析策略", selection: $dnsStrategy) {
                        Text("IPv4 優先 (prefer_ipv4)").tag("prefer_ipv4")
                        Text("IPv6 優先 (prefer_ipv6)").tag("prefer_ipv6")
                        Text("僅 IPv4 (ipv4_only)").tag("ipv4_only")
                        Text("僅 IPv6 (ipv6_only)").tag("ipv6_only")
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 250)
                }

                Divider()

                VStack(alignment: .leading, spacing: 10) {
                    Text("本機 Hosts 映射列表")
                        .font(.subheadline.weight(.medium))

                    if hosts.isEmpty {
                        Text("尚未設定自訂 Hosts 映射，可在下方新增網域與對應 IP。")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    } else {
                        VStack(spacing: 6) {
                            ForEach(hosts) { host in
                                HStack(spacing: 10) {
                                    Text(host.domain)
                                        .font(.system(.callout, design: .monospaced))
                                        .frame(minWidth: 160, alignment: .leading)
                                    Image(systemName: "arrow.right")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                    Text(host.ips.joined(separator: ", "))
                                        .font(.system(.callout, design: .monospaced))
                                        .foregroundColor(.secondary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Button(role: .destructive) {
                                        hosts.removeAll { $0.domain == host.domain }
                                    } label: {
                                        Image(systemName: "trash")
                                            .foregroundColor(.red.opacity(0.85))
                                    }
                                    .buttonStyle(.borderless)
                                    .help("移除此 Host 映射")
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(Color(nsColor: .windowBackgroundColor))
                                )
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        TextField("網域名稱（例如：nas.local）", text: $newHostDomain)
                            .textFieldStyle(.roundedBorder)
                            .frame(minWidth: 170)

                        TextField("對應 IP（多筆以逗號分隔）", text: $newHostIPsText)
                            .textFieldStyle(.roundedBorder)

                        Button("新增 Host") {
                            addHostMapping()
                        }
                        .buttonStyle(.bordered)
                        .disabled(
                            newHostDomain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || newHostIPsText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        )
                    }
                }
            }

            HStack {
                Spacer()
                Button("儲存並套用 DNS 設定") {
                    saveDNSAction()
                }
                .buttonStyle(.borderedProminent)
                .disabled(tideway.isSyncing || !isDNSFormValid)
            }
        }
        .padding(18)
        .background(cardBackground)
    }

    private var inboundAndAdvancedCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("本機網路入口與進階", systemImage: "slider.horizontal.3")
                .font(.headline)

            Divider()

            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("本機混合代理埠 (HTTP / SOCKS5)")
                            .font(.subheadline.weight(.medium))
                        Text("供瀏覽器、終端機與其他本機應用程式連接的共用埠號（預設 7890）")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    HStack(spacing: 6) {
                        TextField("7890", text: $mixedPortText)
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .font(.system(.body, design: .monospaced))
                            .frame(width: 84)

                        Stepper(
                            "",
                            value: Binding(
                                get: { parsedMixedPort ?? 7890 },
                                set: { mixedPortText = String(min(max($0, 1), 65535)) }
                            ),
                            in: 1...65535
                        )
                        .labelsHidden()
                    }
                }

                Toggle(isOn: $allowLAN) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("允許區域網連線 (Allow LAN)")
                            .font(.subheadline.weight(.medium))
                        Text("開啟後監聽 0.0.0.0，允許區網內其他裝置經由本機 IP 使用代理服務")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                .toggleStyle(.switch)
                .onChange(of: allowLAN) { newValue in
                    guard newValue != tideway.projection.networkDNS.allowLAN else { return }
                    guard let port = parsedMixedPort else { return }
                    localValidationMessage = nil
                    Task {
                        await tideway.saveInboundSettings(mixedPort: port, allowLAN: newValue)
                    }
                }

                HStack {
                    Spacer()
                    Button("套用監聽設定") {
                        applyInboundSettingsAction()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(tideway.isSyncing || parsedMixedPort == nil)
                }

                Divider()

                Toggle(isOn: $tideway.showSpeedInMenuBar) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("在狀態列即時顯示上下行網速")
                            .font(.subheadline.weight(.medium))
                        Text("於 macOS 頂部選單列旁同步顯示即時上傳與下載速度")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                .toggleStyle(.switch)

                Divider()

                Toggle(isOn: $findProcessEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("連線來源程序辨識 (find_process)")
                            .font(.subheadline.weight(.medium))
                        Text("辨識每條連線所屬應用程式以供「即時連線」與「流量統計」顯示。未設定程序分流規則時自動使用低開銷快速觀測路徑；存在程序分流規則時自動切換為嚴格防冒用驗證模式（受 macOS 同 UID 邊界限制，不含 UID 0 系統常駐程序）")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                .toggleStyle(.switch)
                .disabled(tideway.isSyncing)
                .onChange(of: findProcessEnabled) { newValue in
                    guard newValue != tideway.projection.networkDNS.findProcess else { return }
                    Task {
                        await tideway.setFindProcess(newValue)
                        findProcessEnabled = tideway.projection.networkDNS.findProcess
                    }
                }

                Divider()

                DisclosureGroup("TUN 虛擬網卡進階參數", isExpanded: $isTUNExpanded) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("TUN 網段 (CIDR)")
                                .frame(width: 140, alignment: .leading)
                            TextField("198.18.0.1/15", text: $tunAddress)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(.body, design: .monospaced))
                        }

                        HStack {
                            Text("MTU 大小")
                                .frame(width: 140, alignment: .leading)
                            TextField("9000", text: $tunMTUText)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(.body, design: .monospaced))
                                .frame(width: 120)
                            Text("有效範圍：576 – 65535（預設 9000）")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Spacer()
                        }

                        HStack {
                            Text("協定棧 (stack)")
                                .frame(width: 140, alignment: .leading)
                            Picker("協定棧", selection: $tunStack) {
                                Text("mixed（混合棧，預設·遊戲 UDP 推薦）").tag("mixed")
                                Text("system（系統原生，高吞吐對比）").tag("system")
                                Text("gvisor（純使用者態）").tag("gvisor")
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .frame(width: 260)
                            Spacer()
                        }

                        Toggle(isOn: $tunStrictRoute) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("嚴格路由 (strict_route)")
                                    .font(.callout.weight(.medium))
                                Text("自動將預設路由導向 TUN 介面並防止繞過，遊戲與全流量接管建議視環境選用")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                        }
                        .toggleStyle(.switch)

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("排除網段 (route_exclude_address)")
                                    .font(.caption.weight(.medium))
                                    .foregroundColor(.secondary)
                                Spacer()
                                Button("加入常用區域網段") {
                                    applyLANExcludePreset()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                            TextField("CIDR 列表，逗號分隔，例：192.168.0.0/16, 10.0.0.0/8", text: $tunRouteExcludeText)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(.caption, design: .monospaced))
                        }

                        HStack {
                            if !tideway.projection.networkDNS.enhancedTUNEnabled {
                                Text("增強模式 (TUN) 目前為關閉狀態；啟用增強模式後即可套用自訂網段、協定棧與路由參數。")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            } else {
                                Text("增強模式已啟用，修改後點擊右側按鈕即可重載虛擬網卡參數。")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Button("套用 TUN 參數") {
                                applyTUNAdvancedSettings()
                            }
                            .buttonStyle(.bordered)
                            .disabled(
                                tideway.isSyncing
                                    || !tideway.projection.networkDNS.enhancedTUNEnabled
                                    || tunAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    || parsedTUNMTU == nil
                            )
                        }
                    }
                    .padding(.top, 10)
                }
                .font(.subheadline.weight(.medium))
            }
        }
        .padding(18)
        .background(cardBackground)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.primary.opacity(0.06), lineWidth: 1)
            )
    }

    private var parsedMixedPort: Int? {
        guard let value = Int(mixedPortText.trimmingCharacters(in: .whitespacesAndNewlines)),
              (1...65535).contains(value) else {
            return nil
        }
        return value
    }

    private var parsedTUNMTU: Int? {
        guard let value = Int(tunMTUText.trimmingCharacters(in: .whitespacesAndNewlines)),
              (576...65535).contains(value) else {
            return nil
        }
        return value
    }

    private var isDNSFormValid: Bool {
        if dnsPreset == .custom && customDoHURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return false
        }
        if directDNSPreset == .custom && customDirectDNSAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return false
        }
        return true
    }

    private func syncFromProjection() {
        let state = tideway.projection.networkDNS
        dnsPreset = state.dnsPreset
        customDoHURL = state.customDoHURL
        directDNSPreset = state.directDNSPreset
        customDirectDNSAddress = state.customDirectDNSAddress
        fakeIPEnabled = state.fakeIPEnabled
        fakeIPExclusionsText = state.fakeIPExcludeDomains.joined(separator: ", ")
        dnsStrategy = state.dnsStrategy
        hosts = state.hosts
        mixedPortText = String(state.mixedPort)
        allowLAN = state.allowLAN
        tunAddress = state.tunAddress
        tunMTUText = String(state.tunMTU)
        tunStack = ["system", "mixed", "gvisor"].contains(state.tunStack) ? state.tunStack : "mixed"
        tunStrictRoute = state.tunStrictRoute
        tunRouteExcludeText = state.tunRouteExcludeAddress.joined(separator: ", ")
        findProcessEnabled = state.findProcess
    }

    private func parsedCommaOrNewlineList(_ raw: String) -> [String] {
        raw.components(separatedBy: CharacterSet(charactersIn: ",\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func applyGameAndPushFakeIPPresets() {
        let presets = [
            "stun.l.google.com",
            "stun.qq.com",
            "stun.miwifi.com",
            "steampipe.steamcontent.com",
            "steamserver.net",
            "blizzard.com",
            "battle.net",
            "battlenet.com.cn",
            "playstation.net",
            "playstation.com",
            "nintendowifi.net",
            "nintendo.net",
            "push.apple.com",
            "courier.push.apple.com",
            "local",
            "localhost"
        ]
        var merged = parsedCommaOrNewlineList(fakeIPExclusionsText)
        for item in presets where !merged.contains(where: { $0.caseInsensitiveCompare(item) == .orderedSame }) {
            merged.append(item)
        }
        fakeIPExclusionsText = merged.joined(separator: ", ")
    }

    private func applyLANExcludePreset() {
        let presets = ["192.168.0.0/16", "10.0.0.0/8", "172.16.0.0/12", "fc00::/7"]
        var merged = parsedCommaOrNewlineList(tunRouteExcludeText)
        for cidr in presets where !merged.contains(cidr) {
            merged.append(cidr)
        }
        tunRouteExcludeText = merged.joined(separator: ", ")
    }

    private func addHostMapping() {
        let domain = newHostDomain.trimmingCharacters(in: .whitespacesAndNewlines)
        let ips = newHostIPsText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !domain.isEmpty, !ips.isEmpty else {
            localValidationMessage = "請輸入有效的網域名稱與至少一個 IP 位址。"
            return
        }
        localValidationMessage = nil
        if let idx = hosts.firstIndex(where: { $0.domain.caseInsensitiveCompare(domain) == .orderedSame }) {
            hosts[idx] = TidewayHostMapping(domain: domain, ips: ips)
        } else {
            hosts.append(TidewayHostMapping(domain: domain, ips: ips))
        }
        newHostDomain = ""
        newHostIPsText = ""
    }

    private func saveDNSAction() {
        let cleanURL = customDoHURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if dnsPreset == .custom && cleanURL.isEmpty {
            localValidationMessage = "選擇自訂 DoH 時請輸入伺服器 URL。"
            return
        }
        let cleanDirectDNS = customDirectDNSAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        if directDNSPreset == .custom && cleanDirectDNS.isEmpty {
            localValidationMessage = "選擇自訂直連本地 DNS 時請輸入伺服器位址。"
            return
        }
        localValidationMessage = nil
        let exclusions = parsedCommaOrNewlineList(fakeIPExclusionsText)
        Task {
            await tideway.saveDNSSettings(
                preset: dnsPreset,
                customDoHURL: cleanURL,
                directPreset: directDNSPreset,
                customDirectDNS: cleanDirectDNS,
                fakeIP: fakeIPEnabled,
                strategy: dnsStrategy,
                hosts: hosts,
                fakeIPExclusions: exclusions
            )
        }
    }

    private func applyInboundSettingsAction() {
        guard let port = parsedMixedPort else {
            localValidationMessage = "混合代理埠號必須介於 1 到 65535 之間。"
            return
        }
        localValidationMessage = nil
        Task {
            await tideway.saveInboundSettings(mixedPort: port, allowLAN: allowLAN)
        }
    }

    private func applyTUNAdvancedSettings() {
        let cleanAddress = tunAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanAddress.isEmpty, let validMTU = parsedTUNMTU else {
            localValidationMessage = "請輸入有效的 TUN 網段（例如 198.18.0.1/15）與 MTU（576 – 65535）。"
            return
        }
        let excludeList = parsedCommaOrNewlineList(tunRouteExcludeText)
        localValidationMessage = nil
        Task {
            let committed = await tideway.setEnhancedTUN(
                tideway.projection.networkDNS.enhancedTUNEnabled,
                address: cleanAddress,
                mtu: validMTU,
                stack: tunStack,
                strictRoute: tunStrictRoute,
                routeExcludeAddress: excludeList,
                applyToRunningCore: tideway.isEngineRunning
            )
            if !committed {
                localValidationMessage = tideway.bannerMessage
                syncFromProjection()
            }
        }
    }
}
