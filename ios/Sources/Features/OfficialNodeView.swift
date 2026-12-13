import SwiftUI

struct OfficialNodeView<PluginFooter: View>: View {
    @ObservedObject private var language = LanguagePreferences.shared
    @ObservedObject private var officialNode = OfficialNodeManager.shared
    @ObservedObject private var proxy = ProxyManager.shared
    @EnvironmentObject private var model: HarborModel
    private let pluginFooter: PluginFooter

    init(@ViewBuilder pluginFooter: () -> PluginFooter) {
        self.pluginFooter = pluginFooter()
    }

    private enum AuthMode: String, CaseIterable, Identifiable {
        case register, login
        var id: String { rawValue }
    }

    @State private var mode: AuthMode = .register
    @State private var username = ""
    @State private var password = ""
    @State private var redeemCode = ""
    @State private var consentAgreed = false
    @State private var reauthPassword = ""
    @State private var confirmLogout = false

    private var canToggleNode: Bool {
        guard !officialNode.busy, !proxy.busy, !proxy.testing, model.activeCount == 0 else { return false }
        if officialNode.isOfficialNodeActive { return true }
        if let usage = officialNode.usage, usage.unavailableReason() != nil { return false }
        return !officialNode.needsReauth || officialNode.isBoundProfileUsable
    }

    var body: some View {
        Form {
            if officialNode.isLoggedIn {
                statusSections
            } else {
                authSections
            }
            pluginFooter
        }
        .navigationTitle(L10n.text("官方节点"))
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .task {
            await officialNode.refreshOnPageEnter()
        }
        .alert(L10n.text("官方节点提示"), isPresented: Binding(
            get: { !officialNode.fallbackAlert.isEmpty },
            set: { if !$0 { officialNode.clearFallbackAlert() } }
        )) {
            Button(L10n.text("好")) { officialNode.clearFallbackAlert() }
        } message: {
            Text(officialNode.fallbackAlert)
        }
        .confirmationDialog(L10n.text("退出官方节点账号？"), isPresented: $confirmLogout, titleVisibility: .visible) {
            Button(L10n.text("退出登录"), role: .destructive) {
                Task { await officialNode.logout() }
            }
            Button(L10n.text("取消"), role: .cancel) {}
        } message: {
            Text(L10n.text("仅注销当前设备令牌，并恢复您原有的代理设置。"))
        }
    }

    @ViewBuilder
    private var authSections: some View {
        Section {
            Picker(L10n.text("操作方式"), selection: $mode) {
                Text(L10n.text("注册")).tag(AuthMode.register)
                Text(L10n.text("登录")).tag(AuthMode.login)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("officialNode.mode")
        }

        Section(header: Text(mode == .register ? L10n.text("注册官方节点账号") : L10n.text("登录官方节点账号"))) {
            TextField(L10n.text("用户名"), text: $username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("officialNode.username")
            SecureField(L10n.text("密码"), text: $password)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("officialNode.password")
            if mode == .register {
                TextField(L10n.text("16 位兑换码"), text: $redeemCode)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("officialNode.redeemCode")
            }
        }

        if mode == .register {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.text("为优化备份连接稳定性，使用官方节点将采集以下非敏感统计数据："))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text(L10n.text("采集项目：域名、字节数、成功/失败类别、延迟、上传参数、格式/大小/实况标记、文件名哈希、账号截断哈希。"))
                        .font(.footnote)
                    Text(L10n.text("永不采集：照片本体与内容、令牌、EXIF 地点信息。文件名与账号均在设备本地哈希打码，原始值不会离开设备。"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                Toggle(L10n.text("我已阅读并同意上述数据采集说明"), isOn: $consentAgreed)
                    .accessibilityIdentifier("officialNode.consent")
            } header: {
                Text(L10n.text("数据采集说明"))
            }
        }

        Section {
            Button {
                Task {
                    if mode == .register {
                        let ok = await officialNode.register(
                            username: username,
                            password: password,
                            redeemCode: redeemCode,
                            consentAgreed: consentAgreed
                        )
                        if ok { password = ""; redeemCode = "" }
                    } else {
                        let ok = await officialNode.login(username: username, password: password)
                        if ok { password = "" }
                    }
                }
            } label: {
                if officialNode.busy {
                    ProgressView(mode == .register ? L10n.text("正在注册并配置节点…") : L10n.text("正在登录并配置节点…"))
                } else {
                    Text(mode == .register ? L10n.text("注册并启用官方节点") : L10n.text("登录并启用官方节点"))
                }
            }
            .disabled(officialNode.busy || (mode == .register && !consentAgreed))
            .accessibilityIdentifier("officialNode.submit")

            if !officialNode.errorMessage.isEmpty {
                Text(officialNode.errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("officialNode.error")
            }
        } footer: {
            Text(L10n.text("官方节点配置由应用自动托管，不展示底层节点地址、凭据或原始配置内容，且不影响您自有的代理配置。"))
        }
    }

    @ViewBuilder
    private var statusSections: some View {
        if officialNode.needsReauth {
            Section {
                Label(L10n.text("登录令牌已失效，请重新登录以继续同步配额与配置。"), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.footnote)
                SecureField(L10n.text("输入密码重新登录"), text: $reauthPassword)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button(L10n.text("重新登录")) {
                    Task {
                        let ok = await officialNode.login(username: officialNode.username, password: reauthPassword)
                        if ok { reauthPassword = "" }
                    }
                }
                .disabled(officialNode.busy || reauthPassword.isEmpty)
            } header: {
                Text(L10n.text("需要重新验证"))
            }
        }

        if !officialNode.statusBanner.isEmpty && !officialNode.needsReauth {
            Section {
                Label(officialNode.statusBanner, systemImage: "exclamationmark.circle.fill")
                    .foregroundStyle(.red)
                    .font(.footnote)
            }
        }

        Section(header: Text(L10n.text("节点状态"))) {
            LabeledContent(L10n.text("当前节点"), value: officialNode.displayName)
                .accessibilityIdentifier("officialNode.displayName")
            LabeledContent(L10n.text("账号"), value: officialNode.username)
                .accessibilityIdentifier("officialNode.account")
            LabeledContent(L10n.text("账号状态"), value: accountStatusLabel)
            Toggle(L10n.text("启用官方节点"), isOn: Binding(
                get: { officialNode.isOfficialNodeActive },
                set: { enabled in Task { await officialNode.setOfficialNodeEnabled(enabled) } }
            ))
            .disabled(!canToggleNode)
            .accessibilityIdentifier("officialNode.toggle")
            if model.activeCount > 0 {
                Text(L10n.text("请先暂停备份，再切换官方节点。"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }

        Section {
            if let usage = officialNode.usage {
                if usage.isUnlimitedQuota {
                    LabeledContent(L10n.text("已用流量"), value: formatBytes(usage.used))
                    LabeledContent(L10n.text("流量配额"), value: L10n.text("不限流量"))
                } else {
                    LabeledContent(L10n.text("已用 / 配额"), value: "\(formatBytes(usage.used)) / \(formatBytes(usage.quota))")
                    ProgressView(value: Double(min(usage.used, usage.quota)), total: Double(max(1, usage.quota)))
                }
                LabeledContent(L10n.text("到期时间"), value: expiryLabel(usage))
            } else {
                Text(L10n.text("正在获取配额信息…"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Button {
                Task { await officialNode.refresh(silent: false) }
            } label: {
                if officialNode.busy {
                    ProgressView(L10n.text("正在刷新…"))
                } else {
                    Label(L10n.text("刷新状态与配置"), systemImage: "arrow.clockwise")
                }
            }
            .disabled(officialNode.busy)
            if !officialNode.errorMessage.isEmpty {
                Text(officialNode.errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        } header: {
            Text(L10n.text("配额与有效期"))
        } footer: {
            Text(L10n.text("切换到自有代理配置时，官方节点会自动停用但保留登录状态；随时可在此重新启用。"))
        }

        Section {
            Button(L10n.text("退出登录"), role: .destructive) {
                confirmLogout = true
            }
            .disabled(officialNode.busy || model.activeCount > 0)
            .accessibilityIdentifier("officialNode.logout")
        }
    }

    private var accountStatusLabel: String {
        if officialNode.needsReauth {
            return officialNode.isBoundProfileUsable ? L10n.text("令牌已失效（本地节点可用）") : L10n.text("令牌已失效")
        }
        guard let usage = officialNode.usage else { return L10n.text("待刷新") }
        switch usage.unavailableReason() {
        case nil: return L10n.text("正常")
        case .overQuota: return L10n.text("配额已耗尽")
        case .expired: return L10n.text("已到期")
        case .disabled: return L10n.text("已停用")
        case .unavailable: return L10n.text("不可用")
        }
    }

    private func formatBytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, value), countStyle: .binary)
    }

    private func expiryLabel(_ usage: OfficialNodeUsage) -> String {
        if usage.isNeverExpires { return L10n.text("永不过期") }
        let date = Date(timeIntervalSince1970: Double(usage.expiryTime) / 1000.0)
        return L10n.date(date, date: .medium, time: .short)
    }
}

extension OfficialNodeView where PluginFooter == EmptyView {
    init() {
        self.pluginFooter = EmptyView()
    }
}
