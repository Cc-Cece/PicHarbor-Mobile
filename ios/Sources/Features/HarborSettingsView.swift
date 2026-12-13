import SwiftUI
import Photos
import SelfRefreshKit

struct HarborSettingsView: View {
    @ObservedObject private var language = LanguagePreferences.shared
    @EnvironmentObject private var model: HarborModel
    @State private var restore = false
    var body: some View {
        List {
            Section {
                NavigationLink { AccountListView() } label: {
                    HStack(spacing: 14) {
                        AccountAvatarView(account: model.account)
                        VStack(alignment: .leading, spacing: 5) { Text(model.account.isEmpty ? L10n.text("连接 Google 账号") : model.account).font(.headline).lineLimit(1); Text(L10n.text("凭据仅保存在本机钥匙串")).font(.caption).foregroundStyle(.secondary) }
                    }.padding(.vertical, 8)
                }.accessibilityIdentifier("settings.account")
            }
            Section(L10n.text("备份")) {
                NavigationLink { BackupPreferencesView() } label: { Label(L10n.text("备份偏好"), systemImage: "icloud.and.arrow.up") }
                NavigationLink { BackupScopeView() } label: { Label(L10n.text("备份范围"), systemImage: "rectangle.stack") }
                NavigationLink { NetworkPreferencesView() } label: { Label(L10n.text("网络与后台"), systemImage: "wifi") }
                NavigationLink { ProxyPreferencesView() } label: { Label(L10n.text("应用内代理"), systemImage: "network") }.accessibilityIdentifier("settings.proxy")
                NavigationLink { PluginCenterView() } label: { Label(L10n.text("插件中心"), systemImage: "puzzlepiece.extension") }.accessibilityIdentifier("settings.pluginCenter")
                NavigationLink { ActivityArchiveSettingsView() } label: { Label(L10n.text("活动记录"), systemImage: "archivebox") }
                NavigationLink { LiveLinkView() } label: { Label(L10n.text("传输到电脑"), systemImage: "desktopcomputer") }.accessibilityIdentifier("link.open")
            }
            Section(L10n.text("设备")) {
                NavigationLink { InterfacePreferencesView() } label: { Label(L10n.text("界面"), systemImage: "paintpalette") }.accessibilityIdentifier("settings.interface")
                NavigationLink { PermissionView() } label: { Label(L10n.text("相册访问"), systemImage: "photo.badge.checkmark") }
                SelfRefreshSection()
            }
            Section {
                Button(L10n.text("恢复备份默认设置")) { restore = true }
                    .disabled(!model.initialized || model.switching || model.updatingNetwork || model.storageFailed)
                    .accessibilityIdentifier("settings.restore")
            }
            Section {
                NavigationLink { RemoteMoreView() } label: { Label(L10n.text("更多"), systemImage: "ellipsis.circle") }
                NavigationLink { AboutView() } label: { Label(L10n.text("关于 PicHarbor"), systemImage: "info.circle") }
            }
        }.navigationTitle(L10n.text("设置")).task(id: model.account) { await AccountAvatars.shared.refresh(model.engine, account: model.account) }
        .alert(L10n.text("恢复默认设置？"), isPresented: $restore) {
            Button(L10n.text("恢复默认设置"), role: .destructive) { Task { await model.restorePreferenceDefaults() } }
            Button(L10n.text("取消"), role: .cancel) {}
        } message: { Text(L10n.text("重置当前账号的备份和网络偏好。自动备份将关闭，范围需要重新确认。账号、照片、历史任务、语言及外观会保留，不会重新上传照片。")) }
    }
}

struct BackupPreferencesView: View {
    @ObservedObject private var language = LanguagePreferences.shared
    @EnvironmentObject private var model: HarborModel
    var body: some View {
        Form {
            Section {
                Picker(L10n.text("并发模式"), selection: Binding(get: { model.settings.pipelineMode ?? .automatic }, set: { value in
                    if value == .custom && model.settings.pipelineOverrides == nil { model.settings.pipelineOverrides = PipelineProfiles.recommended(model.pipelineDevice) }
                    model.settings.pipelineMode = value
                })) { ForEach(PipelineMode.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.menu).remoteSetting("pipelineMode")
                if model.settings.pipelineMode == .custom {
                    NavigationLink(L10n.text("高级配置")) { PipelineAdvancedView() }.remoteSetting("pipelineOverrides").remoteSetting("executionOverrides")
                }
            }
            Section {
                Picker(L10n.text("上传画质"), selection: $model.settings.quality) { ForEach(UploadQuality.allCases) { Text($0.title).tag($0) } }.pickerStyle(.menu).accessibilityIdentifier("preferences.quality").remoteSetting("quality")
            } header: { Text(L10n.text("上传画质")) } footer: { Text(L10n.text("元信息会随文件上传，云端处理可能调整部分信息。节省空间由设备或 Google 相册处理，不使用第三方图片处理服务。此处仅选择上传方式，实际配额占用以 Google 相册显示为准。大量备份前，建议先少量测试。")) }
            Section {
                Picker(L10n.text("备份方式"), selection: Binding(get: { model.settings.live == .automatic ? "automatic" : "manual" }, set: { value in
                    if value == "automatic" { model.settings.live = .automatic }
                    else if model.settings.live == .automatic { model.settings.live = .applePair }
                })) { Text(L10n.text("自动（推荐）")).tag("automatic"); Text(L10n.text("手动")).tag("manual") }.pickerStyle(.menu).accessibilityIdentifier("preferences.live").remoteSetting("live")
                if model.settings.live != .automatic { NavigationLink(L10n.text("高级实况设置")) { LivePhotoAdvancedView() }.remoteSetting("live") }
            } header: { Text(L10n.text("Live Photo 备份方式")) } footer: {
                Text(L10n.text("逐项识别并保留原有形式；不会自动转换格式。切换只影响新任务。"))
            }
            Section {
                Picker(L10n.text("版本保留"), selection: $model.settings.edits) { ForEach(EditPolicy.allCases) { Text($0.title).tag($0) } }.remoteSetting("edits")
            } header: { Text(L10n.text("编辑过的照片与视频")) } footer: { Text(L10n.text("同时保留修改前后的内容；内容相同只备份一份。不保留撤销编辑的记录。")) }
            Section {
                Toggle(L10n.text("保留相册分类"), isOn: $model.settings.syncAlbums).remoteSetting("syncAlbums")
            } footer: { Text(L10n.text("备份时，按手机里的相簿名称整理到 Google 相册。例如，“旅行”里的照片会放进云端的“旅行”相册，后续备份继续放进同一个相册，不会每次新建。手机上删除照片或修改相簿名称，不会改变云端内容。只对开启后的新备份任务生效。")) }
            Section { NavigationLink(L10n.text("高级备份检查")) { AdvancedBackupChecksView() } }
        }.navigationTitle(L10n.text("备份偏好")).navigationBarTitleDisplayMode(.inline)
        .onChange(of: model.settings) { _, _ in Task { await model.saveSettings() } }
    }
}

struct AdvancedBackupChecksView: View {
    @ObservedObject private var language = LanguagePreferences.shared
    @EnvironmentObject private var model: HarborModel
    var body: some View {
        Form {
            Section {
                Picker(L10n.text("已备份判定模式"), selection: Binding(get: { model.settings.effectiveBackedUpMatchMode }, set: { value in
                    model.settings.backedUpMatchMode = value; Task { await model.saveSettings() }
                })) {
                    ForEach(BackedUpMatchMode.allCases) { Text($0.title).tag($0) }
                }.pickerStyle(.menu).accessibilityIdentifier("backup.matchMode")
            } header: {
                Text(L10n.text("已备份判定"))
            } footer: {
                Text(L10n.text("宽松模式：同一照片内容未变时，任一策略下备份过即跳过。严格模式：仅当前画质与策略下备份过才算已备份，修改策略后增量与自动备份会按新策略补传。"))
            }
            Section {
                Toggle(L10n.text("等待云端完成动态处理"), isOn: Binding(get: { model.settings.requiresStrictConfirmation }, set: { value in
                    model.settings.strictLiveConfirmation = value; Task { await model.saveSettings() }
                })).accessibilityIdentifier("backup.strict")
            } footer: {
                Text(L10n.text("默认关闭。开启后，照片和视频保存成功后还会等待动态处理完成。蓝色对勾表示已保存，仍在等待处理。"))
            }
            Section {
                Button(L10n.text("对等待确认的任务使用此设置")) { Task { await model.applyConfirmationPolicyToPending() } }
                    .disabled(!model.visibleJobs.contains { [.paired, .confirming].contains($0.state) && $0.confirmationOnly })
            } footer: { Text(L10n.text("不会重新上传照片，也不影响已完成的任务。需要释放本机空间时，请前往 Google 相册。")) }
        }.navigationTitle(L10n.text("高级备份检查")).navigationBarTitleDisplayMode(.inline)
    }
}

struct BackupScopeView: View {
    var focusAutomatic = false
    @ObservedObject private var language = LanguagePreferences.shared
    @EnvironmentObject private var model: HarborModel
    @Environment(\.dismiss) private var dismiss
    @State private var selected = Set<String>()
    @State private var all = true
    @State private var promptFirstBackup = false
    var body: some View {
        ScrollViewReader { proxy in
        Form {
            Section {
                Button { selected = []; all = true } label: { HStack { Text(L10n.text("全部可访问照片与视频")); Spacer(); if all { Image(systemName: "checkmark") } } }
                ForEach(model.library.albums) { album in
                    Button {
                        all = false
                        if selected.contains(album.id) { selected.remove(album.id) } else { selected.insert(album.id) }
                    } label: {
                        HStack { Text(album.title).foregroundStyle(.primary); Spacer(); Text(album.count.formatted()).foregroundStyle(.secondary); if selected.contains(album.id) { Image(systemName: "checkmark") } }
                    }
                }
            } header: { Text(L10n.text("备份范围")) } footer: {
                Text(model.library.status == .limited ? L10n.text("有限授权下仅备份你授权的项目，系统可能不提供完整用户相簿。") : L10n.text("照片和视频均包含在范围中。选中相簿按成员合并去重，不重复上传同一个项目。"))
            }
            Section {
                LabeledContent(L10n.text("将备份"), value: L10n.text("{0} 项", [String(describing: scopeCount)]))
                Toggle(L10n.text("开启自动备份"), isOn: Binding(
                    get: { model.settings.automatic },
                    set: { enabled in Task { await model.setAutomaticBackup(enabled) } }
                )).id("automatic-backup").remoteSetting("automatic")
                LabeledContent(L10n.text("上传画质"), value: model.settings.quality.title)
                LabeledContent("Live Photo", value: model.settings.live.title)
                LabeledContent(L10n.text("网络"), value: model.settings.wifiOnly ? L10n.text("仅 Wi-Fi") : L10n.text("Wi-Fi 与蜂窝"))
                Button(L10n.text("保存范围")) { Task {
                    let wasConfirmed = model.settings.scopeConfirmed == true
                    model.settings.selectedAlbums = all ? [] : Array(selected).sorted()
                    model.settings.scopeConfirmed = true
                    if await model.saveSettings(triggerAutomaticScan: false) {
                        if ScopeSavePolicy.shouldPromptIncrementalBackup(wasScopeConfirmed: wasConfirmed) {
                            promptFirstBackup = true
                        } else {
                            model.notice = L10n.text("备份范围已保存")
                            dismiss()
                        }
                    }
                } }.disabled(model.account.isEmpty || (!all && selected.isEmpty))
                .accessibilityIdentifier("scope.save")
                if model.account.isEmpty { NavigationLink(L10n.text("请先连接 Google 账号")) { AccountListView() } }
            } footer: { Text(L10n.text("自动备份会识别范围内新增和修改内容。系统后台安排不保证即时，打开应用可继续。")) }
        }.navigationTitle(L10n.text("备份范围")).navigationBarTitleDisplayMode(.inline)
        .onAppear {
            selected = Set(model.settings.selectedAlbums); all = selected.isEmpty
            if focusAutomatic { DispatchQueue.main.async { withAnimation { proxy.scrollTo("automatic-backup", anchor: .center) } } }
        }
        .alert(L10n.text("范围已保存，是否现在开始增量备份？"), isPresented: $promptFirstBackup) {
            Button(L10n.text("开始增量备份")) {
                dismiss()
                Task { await model.enqueue(model.library.scope(model.settings)) }
            }
            Button(L10n.text("稍后"), role: .cancel) {
                model.notice = L10n.text("备份范围已保存")
                dismiss()
            }
        }
        }
    }
    private var scopeCount: Int {
        if all { return model.library.assets.count }
        if selected.isEmpty { return 0 }
        var draft = model.settings; draft.selectedAlbums = Array(selected)
        return model.library.scope(draft).count
    }
}

struct NetworkPreferencesView: View {
    @ObservedObject private var language = LanguagePreferences.shared
    @EnvironmentObject private var model: HarborModel
    @State private var scope = false
    var body: some View {
        Form {
            Section {
                Toggle(L10n.text("仅通过 Wi-Fi 备份"), isOn: $model.settings.wifiOnly).remoteSetting("wifiOnly")
                Toggle(L10n.text("自动备份"), isOn: Binding(get: { model.settings.automatic }, set: { value in
                    if value && model.settings.scopeConfirmed != true { scope = true }
                    else { Task { await model.setAutomaticBackup(value) } }
                })).remoteSetting("automatic")
                NavigationLink(L10n.text("检查备份范围")) { BackupScopeView() }
                if model.updatingNetwork { ProgressView(L10n.text("正在为未完成任务应用网络设置…")) }
            } footer: { Text(L10n.text("网络设置立即生效，手动暂停的任务保持暂停。正在上传的文件可能需要重传。关闭自动备份不会取消已有任务。")) }
            Section(L10n.text("后台执行")) {
                Text(L10n.text("后台备份由 iPhone 安排，低电量或网络限制时可能延后。打开应用可继续备份。")).foregroundStyle(.secondary)
                LabeledContent(L10n.text("当前网络"), value: !model.network.connected ? L10n.text("未连接") : model.network.wifi ? "Wi-Fi" : L10n.text("蜂窝网络"))
                LabeledContent(L10n.text("低电量模式"), value: ProcessInfo.processInfo.isLowPowerModeEnabled ? L10n.text("已开启") : L10n.text("未开启"))
                LabeledContent(L10n.text("暂存资源"), value: ByteCountFormatter.string(fromByteCount: model.stagedBytes, countStyle: .file))
            }
        }.navigationTitle(L10n.text("网络与后台")).navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $scope) { NavigationStack { BackupScopeView().toolbar { ToolbarItem(placement: .cancellationAction) { Button(L10n.text("关闭")) { scope = false } } } }.presentationDragIndicator(.visible) }
        .onChange(of: model.settings) { _, _ in Task { await model.saveSettings() } }
    }
}

struct AccountListView: View {
    @ObservedObject private var language = LanguagePreferences.shared
    @EnvironmentObject private var model: HarborModel
    @State private var logout = false
    var body: some View {
        List {
            Section(L10n.text("本机账号")) {
                ForEach(model.accounts, id: \.self) { account in
                    Button { Task { await model.switchAccount(account) } } label: { HStack { AccountAvatarView(account: account, size: 32); Text(account).foregroundStyle(.primary); Spacer(); if account == model.account { Image(systemName: "checkmark") } } }
                        .disabled(model.engine.busy)
                }
                NavigationLink { ConnectionView() } label: { Label(L10n.text("添加 Google 账号"), systemImage: "plus") }
                    .accessibilityIdentifier("account.add")
            }
            if model.engine.busy || model.switching { Section { ProgressView(L10n.text("正在连接或切换账号…")) } }
            if !model.account.isEmpty { Section { Button(L10n.text("退出当前账号"), role: .destructive) { logout = true } } footer: { Text(L10n.text("移除本机凭据并暂停任务；历史记录保留并按账号隔离。")) } }
        }.navigationTitle(L10n.text("账号")).navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(L10n.text("退出当前账号？"), isPresented: $logout, titleVisibility: .visible) { Button(L10n.text("退出"), role: .destructive) { Task { await model.logout() } } }
    }
}

struct ConnectionView: View {
    @ObservedObject private var language = LanguagePreferences.shared
    @EnvironmentObject private var model: HarborModel
    @Environment(\.dismiss) private var dismiss
    @State private var web = false
    @State private var credential = ""
    @State private var connecting = false
    @State private var pendingCredential: String?
    @FocusState private var credentialFocused: Bool
    @State private var loginError = ""
    private var unavailable: Bool { connecting || model.engine.busy || model.switching || !model.initialized }
    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 16) {
                    Image(systemName: "icloud.and.arrow.up.fill").font(.system(size: 48)).foregroundStyle(.blue)
                    Text(L10n.text("回忆有处安放")).font(.largeTitle.bold())
                    Text(L10n.text("将 iPhone 照片与视频备份到 Google Photos。原生浏览，持续记录进度；备份完成后可前往 Google 相册释放空间。")).foregroundStyle(.secondary)
                }.padding(.vertical, 20)
                Button(L10n.text("连接 Google 账号")) { loginError = ""; web = true }
                    .disabled(unavailable || !model.engine.ready).accessibilityIdentifier("connection.google")
            }
            Section {
                SecureField(L10n.text("粘贴登录凭据"), text: $credential).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($credentialFocused).submitLabel(.go)
                    .onSubmit { if !credential.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !unavailable && model.engine.ready { login(credential) } }
                Button { login(credential) } label: { if connecting { ProgressView(L10n.text("正在连接")) } else { Text(L10n.text("导入并连接")) } }.disabled(credential.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || unavailable || !model.engine.ready)
            } header: { Text(L10n.text("已有 gpmc 凭据")) } footer: { Text(L10n.text("凭据仅保存在本机钥匙串，不导出到诊断报告。应用内网页登录受 Google 规则影响时，可导入已有凭据。")) }
            Section {
                if connecting || model.engine.busy || model.switching { ProgressView(connecting ? L10n.text("正在连接 Google，请稍候…") : L10n.text("正在准备账号连接…")) }
                else if !model.initialized { Text(L10n.text("应用初始化尚未完成。请检查运行环境后重试。")) }
                if !loginError.isEmpty { Text(loginError).foregroundStyle(.red).accessibilityIdentifier("connection.error") }
                Text(L10n.message(model.engine.message)).font(.footnote).foregroundStyle(.secondary)
                if !model.initialized && !model.engine.busy { Button(L10n.text("重新检查运行环境")) { Task { await model.boot() } } }
            }
        }.scrollDismissesKeyboard(.interactively).navigationTitle(L10n.text("欢迎使用 PicHarbor")).navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L10n.text("稍后")) { dismiss() }.disabled(connecting) } }
        .interactiveDismissDisabled(connecting)
        .sheet(isPresented: $web, onDismiss: {
            // Finish dismissing WebKit before connecting/dismissing this screen.
            if let value = pendingCredential { pendingCredential = nil; login(value) }
        }) { GoogleLoginView(token: { pendingCredential = $0 }) }
    }
    private func login(_ value: String) {
        credentialFocused = false
        connecting = true
        loginError = ""
        Task {
            let success = await model.connect(value)
            connecting = false; credential = ""
            if success { dismiss() } else { loginError = model.connectionError }
        }
    }
}

struct PermissionView: View {
    @ObservedObject private var language = LanguagePreferences.shared
    @EnvironmentObject private var model: HarborModel
    var body: some View {
        Form {
            Section {
                LabeledContent(L10n.text("照片访问"), value: model.library.status == .authorized ? L10n.text("完整访问") : model.library.status == .limited ? L10n.text("有限访问") : model.library.status == .denied ? L10n.text("已拒绝，请到系统设置修改") : model.library.status == .restricted ? L10n.text("受系统限制") : L10n.text("尚未请求"))
                if model.library.status == .notDetermined { Button(L10n.text("请求相册访问")) { Task { await model.library.authorize() } } }
                if model.library.status == .limited { Button(L10n.text("管理授权内容")) { model.library.manageLimited() } }
                Button(L10n.text("打开系统设置")) { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
            } footer: { Text(L10n.text("有限授权仅显示和备份已授权内容。权限减少不会被视为照片已经删除。原件位于 iCloud 时需联网读取。")) }
        }.navigationTitle(L10n.text("相册访问")).navigationBarTitleDisplayMode(.inline)
    }
}

struct InterfacePreferencesView: View {
    @ObservedObject private var language = LanguagePreferences.shared
    @EnvironmentObject private var model: HarborModel
    var body: some View {
        Form {
            Section(L10n.text("语言")) {
                Picker(L10n.text("语言"), selection: $language.selection) {
                    ForEach(AppLanguage.allCases) { Text($0.title).tag($0.rawValue).accessibilityIdentifier("language.\($0.rawValue)") }
                }.pickerStyle(.inline).labelsHidden().remoteSetting("language")
            }
            Section(L10n.text("外观")) {
                Picker(L10n.text("外观"), selection: $model.settings.appearance) { Text(L10n.text("跟随系统")).tag("system"); Text(L10n.text("浅色")).tag("light"); Text(L10n.text("深色")).tag("dark") }.pickerStyle(.inline).labelsHidden().remoteSetting("appearance")
            }
        }
            .navigationTitle(L10n.text("界面")).navigationBarTitleDisplayMode(.inline)
            .onChange(of: model.settings.appearance) { _, _ in Task { await model.saveSettings() } }
    }
}

struct ActivityArchiveSettingsView: View {
    @ObservedObject private var language = LanguagePreferences.shared
    @ObservedObject private var prefs = ActivityArchivePreferences.shared
    @EnvironmentObject private var model: HarborModel
    @State private var days = ""
    @State private var invalid = false
    @FocusState private var editingDays: Bool
    var body: some View {
        Form {
            Section {
                Toggle(L10n.text("自动归档"), isOn: $prefs.enabled).remoteSetting("archiveEnabled")
                HStack {
                    Text(L10n.text("归档天数"))
                    Spacer()
                    TextField(L10n.text("归档天数"), text: $days).keyboardType(.numberPad).focused($editingDays).multilineTextAlignment(.trailing).frame(width: 80).accessibilityIdentifier("archive.days").remoteSetting("archiveDays")
                }
                // Do NOT wrap this row in LabeledContent and do NOT add a
                // tap gesture on it: LabeledContent merges the field into
                // one accessibility element spanning the whole row, so a
                // tap on the field's centre lands on the label side and
                // never focuses it; a parent tap gesture swallows the
                // field's native tap. The field must be its own element
                // with its own frame.
                Button(L10n.text("保存")) {
                    editingDays = false
                    invalid = !prefs.setDays(days)
                    if !invalid { Task { await model.autoArchive(force: true) }; days = String(prefs.days) }
                }.accessibilityIdentifier("archive.save")
                if invalid { Text(L10n.text("请输入 1–90 的整数。")).foregroundStyle(.red) }
            } footer: { Text(L10n.text("默认收起 14 天前已完成的记录，照片和备份状态会保留。取消归档后，会重新等待设定天数。此设置适用于本机所有账号。")) }
            NavigationLink(L10n.text("归档记录")) { ActivityView(archived: true) }
        }.navigationTitle(L10n.text("活动记录"))
        .onAppear { days = String(prefs.days) }
        .onChange(of: prefs.enabled) { _, _ in Task { await model.autoArchive(force: true) } }
    }
}

struct DiagnosticsView: View {
    @ObservedObject private var language = LanguagePreferences.shared
    @EnvironmentObject private var model: HarborModel
    var body: some View {
        List {
            Section { ShareLink(item: model.diagnostics) { Label(L10n.text("导出脱敏诊断"), systemImage: "square.and.arrow.up") } } footer: { Text(L10n.text("包含运行环境、任务状态与错误码；不包含凭据、签名地址、照片、文件名或账号。")) }
            Section { Text(model.diagnostics).font(.system(.caption, design: .monospaced)).textSelection(.enabled) }
        }.navigationTitle(L10n.text("诊断")).navigationBarTitleDisplayMode(.inline)
    }
}

enum AppVersionInfo {
    static func versionDisplay(info: [String: Any]? = Bundle.main.infoDictionary) -> String {
        let shortVersion = (info?["CFBundleShortVersionString"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let buildNumber = (info?["CFBundleVersion"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if shortVersion.isEmpty { return buildNumber }
        if buildNumber.isEmpty { return shortVersion }
        return "\(shortVersion) (\(buildNumber))"
    }

    static func buildMetadataLine(info: [String: Any]? = Bundle.main.infoDictionary) -> String? {
        let commit = sanitizedBuildValue(info?["PicHarborBuildCommit"] as? String)
        let date = sanitizedBuildValue(info?["PicHarborBuildDate"] as? String)
        let parts = [commit, date].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func sanitizedBuildValue(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("$(") && trimmed.hasSuffix(")") { return nil }
        return trimmed
    }
}

private struct AboutView: View {
    @EnvironmentObject private var model: HarborModel
    @ObservedObject private var remote = RemoteServices.shared
    @ObservedObject private var language = LanguagePreferences.shared
    var body: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    Image("PicHarborBrand").resizable().scaledToFit().frame(width: 64, height: 64).accessibilityHidden(true)
                    Text("PicHarbor").font(.largeTitle.bold())
                    VStack(spacing: 4) {
                        Text(L10n.text("开发版 {0}", [AppVersionInfo.versionDisplay()])).foregroundStyle(.secondary)
                        if let buildMeta = AppVersionInfo.buildMetadataLine() {
                            Text(buildMeta).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if let update = remote.update, (update["build"] as? Int ?? 0) > (Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0") ?? 0),
                       let address = update["url"] as? String, address.hasPrefix("https://"), let url = URL(string: address) { Link(L10n.text("发现新版本"), destination: url) }
                }.frame(maxWidth: .infinity).padding(.vertical, 24)
            }
            Section { Text(L10n.text("面向 iPhone 的照片与视频备份。取回内容请使用谷歌相册官方客户端。")) }
            Section { NavigationLink { MobileDiagnosticsView() } label: { Label(L10n.text("诊断"), systemImage: "stethoscope") } }
            Section(L10n.text("开源组件")) {
                Text(L10n.text("gpmc · GPL-3.0\nCPython · Python Software Foundation License\nblackboxprotobuf · MIT\nRequests 及依赖许可证随应用分发。"))
                Link(L10n.text("项目源码与许可证"), destination: URL(string: "https://github.com/Cc-Cece/PicHarbor-Mobile")!)
                Text("Clash · GPL-3.0")
                if let url = Bundle.main.url(forResource: "THIRD_PARTY_LICENSES", withExtension: "zip", subdirectory: "ProxyNotices") {
                    ShareLink(item: url) { Text(L10n.text("代理组件开源许可")) }
                }
            }
        }.navigationTitle(L10n.text("关于")).navigationBarTitleDisplayMode(.inline)
        .task { await remote.refresh(model, force: true) }
    }
}

struct LivePhotoAdvancedView: View {
    @EnvironmentObject private var model: HarborModel
    var body: some View {
        Form {
            Section {
                Picker(L10n.text("处理方式"), selection: Binding(get: { model.settings.live == .motion ? "motion" : "pair" }, set: { model.settings.live = $0 == "motion" ? .motion : .applePair })) {
                    Text(L10n.text("原始照片配对")).tag("pair")
                    Text(L10n.text("动态照片封装（兼容模式）")).tag("motion")
                }
                if model.settings.live != .motion {
                    Toggle(L10n.text("分步上传（兼容模式）"), isOn: Binding(get: { model.settings.live == .appleReconcile }, set: { model.settings.live = $0 ? .appleReconcile : .applePair }))
                }
            } footer: { Text(L10n.text("仅在需要兼容特定照片时手动调整。分步上传只改变提交顺序，不改变照片与视频的配对。切换只影响新任务。")) }
        }.navigationTitle(L10n.text("高级实况设置")).navigationBarTitleDisplayMode(.inline)
        .onChange(of: model.settings) { _, _ in Task { await model.saveSettings() } }
    }
}
