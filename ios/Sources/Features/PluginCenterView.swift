import SwiftUI
import UniformTypeIdentifiers

struct PluginCenterView: View {
    @ObservedObject private var language = LanguagePreferences.shared
    @ObservedObject private var registry = PluginRegistryManager.shared
    @ObservedObject private var officialNode = OfficialNodeManager.shared
    @ObservedObject private var proxy = ProxyManager.shared
    @EnvironmentObject private var model: HarborModel

    @State private var importing = false
    @State private var importError = ""
    @State private var statusMessage = ""
    @State private var navigateToOfficialNode = false

    private func syncOfficialState() {
        registry.syncOfficialNodeState(
            isLoggedIn: officialNode.isLoggedIn,
            isOfficialNodeActive: officialNode.isOfficialNodeActive,
            unavailableReason: officialNode.usage?.unavailableReason(),
            hasBeenEnabledPreviously: officialNode.officialNodeEnabled || officialNode.isLoggedIn
        )
    }

    var body: some View {
        List {
            Section {
                Button {
                    importing = true
                } label: {
                    Label(L10n.text("导入插件包 (.zip)"), systemImage: "square.and.arrow.down")
                }
                .accessibilityIdentifier("plugins.import")
            } footer: {
                Text(L10n.text("仅支持本地导入经官方 ECDSA 副署验证的 .zip 插件包。移动端支持声明式与服务器遥控层插件，原生进程层与 JS 沙箱层将被拒绝安装。"))
            }

            if !statusMessage.isEmpty {
                Section {
                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section(L10n.text("已安装插件")) {
                ForEach(registry.plugins) { plugin in
                    pluginRow(plugin)
                }
            }
        }
        .navigationTitle(L10n.text("插件中心"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $navigateToOfficialNode) {
            PluginDetailView(pluginID: PluginFrameworkConstants.officialNodePluginID)
        }
        .onAppear { syncOfficialState() }
        .onChange(of: officialNode.isLoggedIn) { _, _ in syncOfficialState() }
        .onChange(of: officialNode.officialNodeEnabled) { _, _ in syncOfficialState() }
        .onChange(of: officialNode.usage) { _, _ in syncOfficialState() }
        .onChange(of: proxy.library.activeID) { _, _ in syncOfficialState() }
        .onChange(of: proxy.preferences.enabled) { _, _ in syncOfficialState() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.zip], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    _ = try registry.prepareImport(zipURL: url)
                    importError = ""
                } catch let error as ModuleFrameworkError {
                    importError = L10n.text("{0}（{1}）", [error.message, error.code])
                } catch {
                    importError = L10n.text("插件导入失败，请确认文件为有效的 .zip 插件包。")
                }
            case .failure:
                importError = L10n.text("未能读取所选插件压缩包。")
            }
        }
        .sheet(item: Binding(
            get: { registry.pendingImport },
            set: { if $0 == nil { registry.cancelPendingImport() } }
        )) { pending in
            PluginImportConfirmationSheet(
                pending: pending,
                onConfirm: {
                    do {
                        let installed = try registry.confirmPendingImport(token: pending.token)
                        let name = installed.manifest.resolveText(key: installed.manifest.nameKey, fallback: installed.manifest.name)
                        statusMessage = L10n.text("插件已安装：{0}", [name])
                    } catch let error as ModuleFrameworkError {
                        importError = L10n.text("{0}（{1}）", [error.message, error.code])
                    } catch {
                        importError = L10n.text("安装插件失败，请重试。")
                    }
                },
                onCancel: {
                    registry.cancelPendingImport()
                }
            )
        }
        .alert(L10n.text("插件操作未完成"), isPresented: Binding(
            get: { !importError.isEmpty },
            set: { if !$0 { importError = "" } }
        )) {
            Button(L10n.text("好")) { importError = "" }
        } message: {
            Text(importError)
        }
    }

    @ViewBuilder
    private func pluginRow(_ plugin: PluginSnapshot) -> some View {
        let resolvedName = plugin.manifest.resolveText(key: plugin.manifest.nameKey, fallback: plugin.manifest.name)
        let toggleDisabled: Bool = {
            if plugin.isOfficialNode {
                if officialNode.busy || proxy.busy || proxy.testing || model.activeCount > 0 { return true }
                if officialNode.isOfficialNodeActive || !officialNode.isLoggedIn { return false }
                if let usage = officialNode.usage, usage.unavailableReason() != nil { return true }
                return officialNode.needsReauth && !officialNode.isBoundProfileUsable
            }
            return plugin.state == .disabled
        }()

        HStack(spacing: 12) {
            NavigationLink {
                PluginDetailView(pluginID: plugin.id)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: plugin.isOfficial ? "checkmark.shield" : "puzzlepiece.extension")
                        .foregroundStyle(.blue)
                        .font(.title3)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(resolvedName)
                                .font(.body)
                                .foregroundStyle(.primary)
                            if plugin.isOfficial {
                                Text(L10n.text("官方"))
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 5))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        Text("v\(plugin.version) · \(plugin.state.displayLabel)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .accessibilityIdentifier("plugins.row.\(plugin.id)")

            Toggle("", isOn: Binding(
                get: { plugin.enabled },
                set: { nextValue in
                    if plugin.isOfficialNode {
                        if !officialNode.isLoggedIn {
                            statusMessage = L10n.text("请先在官方节点详情页登录或注册账号")
                            navigateToOfficialNode = true
                        } else {
                            Task { await officialNode.setOfficialNodeEnabled(nextValue) }
                        }
                    } else {
                        do {
                            let updated = try registry.setPluginEnabled(pluginID: plugin.id, enabled: nextValue)
                            let name = updated.manifest.resolveText(key: updated.manifest.nameKey, fallback: updated.manifest.name)
                            statusMessage = updated.enabled
                                ? L10n.text("插件已启用：{0}", [name])
                                : L10n.text("插件已停用：{0}", [name])
                        } catch let error as ModuleFrameworkError {
                            importError = L10n.text("{0}（{1}）", [error.message, error.code])
                        } catch {
                            importError = L10n.text("插件状态更新失败，请重试。")
                        }
                    }
                }
            ))
            .labelsHidden()
            .disabled(toggleDisabled)
            .accessibilityIdentifier("plugins.toggle.\(plugin.id)")
        }
    }
}

struct PluginImportConfirmationSheet: View {
    @ObservedObject private var language = LanguagePreferences.shared
    let pending: PendingPluginImport
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        let manifest = pending.manifest
        let resolvedName = manifest.resolveText(key: manifest.nameKey, fallback: manifest.name)
        let resolvedDesc = manifest.resolveText(key: manifest.descriptionKey, fallback: manifest.description)

        NavigationStack {
            Form {
                Section(L10n.text("插件信息")) {
                    LabeledContent(L10n.text("插件名称"), value: resolvedName)
                    if !resolvedDesc.isEmpty {
                        Text(resolvedDesc)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent(L10n.text("插件 ID"), value: manifest.id)
                    LabeledContent(L10n.text("版本"), value: manifest.version)
                    LabeledContent(L10n.text("作者"), value: manifest.author)
                    LabeledContent(L10n.text("信任层级"), value: ModuleTrustTiers.label(manifest.trustTier))
                    LabeledContent(L10n.text("执行层"), value: ModuleExecutionLayers.label(manifest.execution.kind))
                    LabeledContent(L10n.text("签名密钥"), value: pending.verification.keyID)
                    LabeledContent(L10n.text("已校验文件数"), value: String(pending.verification.verifiedFileCount))
                }

                if manifest.execution.kind == ModuleExecutionLayers.remoteServer {
                    Section {
                        Text(L10n.text("提示：服务器遥控层插件本轮仅支持注册与状态管理，暂未实现与服务器的遥控协议。"))
                            .font(.footnote)
                            .foregroundStyle(.blue)
                    }
                }

                Section(L10n.text("声明的宿主能力与权限")) {
                    if manifest.declaredCapabilities.isEmpty {
                        Text(L10n.text("该插件未申请任何宿主能力。"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(manifest.declaredCapabilities, id: \.self) { cap in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(ModuleCapabilities.title(cap)) (\(cap))")
                                    .font(.body)
                                Text(ModuleCapabilities.description(cap))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    if let egress = manifest.networkEgress {
                        if let protocols = egress.protocols, !protocols.isEmpty {
                            LabeledContent(L10n.text("网络出口协议"), value: protocols.joined(separator: ", "))
                        }
                        if let hosts = egress.allowedHosts, !hosts.isEmpty {
                            LabeledContent(L10n.text("网络出口主机"), value: hosts.joined(separator: ", "))
                        }
                    }
                }
            }
            .navigationTitle(L10n.text("确认安装插件并授予权限"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.text("取消"), action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.text("确认安装"), action: onConfirm)
                        .accessibilityIdentifier("plugins.import.confirm")
                }
            }
        }
    }
}

struct PluginDetailView: View {
    @ObservedObject private var language = LanguagePreferences.shared
    @ObservedObject private var registry = PluginRegistryManager.shared
    @ObservedObject private var officialNode = OfficialNodeManager.shared
    @ObservedObject private var proxy = ProxyManager.shared
    @Environment(\.dismiss) private var dismiss

    let pluginID: String

    @State private var confirmUninstall = false
    @State private var actionError = ""
    @State private var statusToast = ""

    private var plugin: PluginSnapshot? {
        registry.plugin(id: pluginID)
    }

    private func syncOfficialState() {
        registry.syncOfficialNodeState(
            isLoggedIn: officialNode.isLoggedIn,
            isOfficialNodeActive: officialNode.isOfficialNodeActive,
            unavailableReason: officialNode.usage?.unavailableReason(),
            hasBeenEnabledPreviously: officialNode.officialNodeEnabled || officialNode.isLoggedIn
        )
    }

    var body: some View {
        Group {
            if let plugin {
                if plugin.isOfficialNode {
                    OfficialNodeView {
                        PluginMetadataAndCapabilitiesSections(plugin: plugin)
                    }
                } else {
                    genericPluginDetail(plugin)
                }
            } else {
                Form {
                    Text(L10n.text("插件不存在或已被卸载。"))
                        .foregroundStyle(.secondary)
                }
                .navigationTitle(L10n.text("插件详情"))
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .onAppear { syncOfficialState() }
        .onChange(of: officialNode.isLoggedIn) { _, _ in syncOfficialState() }
        .onChange(of: officialNode.officialNodeEnabled) { _, _ in syncOfficialState() }
        .onChange(of: officialNode.usage) { _, _ in syncOfficialState() }
        .onChange(of: proxy.library.activeID) { _, _ in syncOfficialState() }
        .onChange(of: proxy.preferences.enabled) { _, _ in syncOfficialState() }
    }

    @ViewBuilder
    private func genericPluginDetail(_ plugin: PluginSnapshot) -> some View {
        let resolvedName = plugin.manifest.resolveText(key: plugin.manifest.nameKey, fallback: plugin.manifest.name)
        let resolvedDesc = plugin.manifest.resolveText(key: plugin.manifest.descriptionKey, fallback: plugin.manifest.description)

        Form {
            if !resolvedDesc.isEmpty {
                Section {
                    Text(resolvedDesc)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if let disabledReason = plugin.disabledReason, !disabledReason.isEmpty {
                Section {
                    Label(disabledReason, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .font(.footnote)
                }
            }

            Section(L10n.text("插件状态")) {
                LabeledContent(L10n.text("运行状态"), value: plugin.state.displayLabel)
                Toggle(L10n.text("启用插件"), isOn: Binding(
                    get: { plugin.enabled },
                    set: { nextValue in
                        do {
                            let updated = try registry.setPluginEnabled(pluginID: plugin.id, enabled: nextValue)
                            let name = updated.manifest.resolveText(key: updated.manifest.nameKey, fallback: updated.manifest.name)
                            statusToast = updated.enabled
                                ? L10n.text("插件已启用：{0}", [name])
                                : L10n.text("插件已停用：{0}", [name])
                        } catch let error as ModuleFrameworkError {
                            actionError = L10n.text("{0}（{1}）", [error.message, error.code])
                        } catch {
                            actionError = L10n.text("插件状态更新失败，请重试。")
                        }
                    }
                ))
                .disabled(plugin.state == .disabled)
                if plugin.manifest.execution.kind == ModuleExecutionLayers.remoteServer {
                    Text(L10n.text("服务器遥控层插件本轮仅支持注册与状态管理，暂未实现与服务器的遥控协议。"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if !statusToast.isEmpty {
                Section {
                    Text(statusToast)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if !plugin.manifest.settingItems.isEmpty {
                PluginSchemaSettingsSection(
                    plugin: plugin,
                    onSaved: {
                        statusToast = L10n.text("插件设置已保存")
                    }
                )
            }

            PluginMetadataAndCapabilitiesSections(plugin: plugin)

            if !plugin.manifest.commandItems.isEmpty {
                Section(L10n.text("声明的命令")) {
                    ForEach(plugin.manifest.commandItems) { cmd in
                        let title = plugin.manifest.resolveText(key: cmd.titleKey, fallback: cmd.title ?? cmd.id)
                        LabeledContent(title, value: cmd.id)
                    }
                }
            }

            if plugin.canUninstall {
                Section {
                    Button(L10n.text("卸载插件"), role: .destructive) {
                        confirmUninstall = true
                    }
                    .accessibilityIdentifier("plugins.uninstall")
                }
            }
        }
        .navigationTitle(resolvedName)
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .confirmationDialog(L10n.text("卸载此插件？"), isPresented: $confirmUninstall, titleVisibility: .visible) {
            Button(L10n.text("卸载"), role: .destructive) {
                do {
                    try registry.uninstallPlugin(pluginID: plugin.id)
                    dismiss()
                } catch let error as ModuleFrameworkError {
                    actionError = L10n.text("{0}（{1}）", [error.message, error.code])
                } catch {
                    actionError = L10n.text("卸载插件失败，请重试。")
                }
            }
            Button(L10n.text("取消"), role: .cancel) {}
        } message: {
            Text(L10n.text("将移除插件包文件与本地保存的插件设置。"))
        }
        .alert(L10n.text("插件操作未完成"), isPresented: Binding(
            get: { !actionError.isEmpty },
            set: { if !$0 { actionError = "" } }
        )) {
            Button(L10n.text("好")) { actionError = "" }
        } message: {
            Text(actionError)
        }
    }
}

struct PluginMetadataAndCapabilitiesSections: View {
    @ObservedObject private var language = LanguagePreferences.shared
    let plugin: PluginSnapshot

    var body: some View {
        let manifest = plugin.manifest

        Section(L10n.text("插件信息")) {
            LabeledContent(L10n.text("插件 ID"), value: manifest.id)
            LabeledContent(L10n.text("版本"), value: manifest.version)
            LabeledContent(L10n.text("作者"), value: manifest.author)
            LabeledContent(L10n.text("信任层级"), value: ModuleTrustTiers.label(manifest.trustTier))
            LabeledContent(L10n.text("执行层"), value: ModuleExecutionLayers.label(manifest.execution.kind))
            LabeledContent(L10n.text("最低宿主 API"), value: manifest.minHostApiVersion)
            LabeledContent(L10n.text("签名密钥"), value: plugin.signatureKeyID)
            LabeledContent(L10n.text("框架状态"), value: plugin.state.displayLabel)
        }

        Section(L10n.text("能力与权限声明")) {
            if manifest.declaredCapabilities.isEmpty {
                Text(L10n.text("该插件未申请任何宿主能力。"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(manifest.declaredCapabilities, id: \.self) { cap in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(ModuleCapabilities.title(cap)) (\(cap))")
                            .font(.body)
                        Text(ModuleCapabilities.description(cap))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            }
            if let egress = manifest.networkEgress {
                if let protocols = egress.protocols, !protocols.isEmpty {
                    LabeledContent(L10n.text("网络出口协议"), value: protocols.joined(separator: ", "))
                }
                if let hosts = egress.allowedHosts, !hosts.isEmpty {
                    LabeledContent(L10n.text("网络出口主机"), value: hosts.joined(separator: ", "))
                }
                if let reason = egress.reasonKey, !reason.isEmpty {
                    let resolvedReason = manifest.resolveText(key: reason, fallback: reason)
                    Text(resolvedReason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }

        if !plugin.internalPrivileges.isEmpty {
            Section {
                ForEach(plugin.internalPrivileges) { privilege in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(privilege.title) (\(privilege.id))")
                            .font(.body)
                        Text(privilege.description)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text(L10n.text("官方插件内部能力特权"))
            } footer: {
                Text(L10n.text("官方插件享有上述宿主内部特权，此处如实明示，不隐藏权限边界。"))
            }
        }
    }
}

private struct PluginSchemaSettingsSection: View {
    @ObservedObject private var registry = PluginRegistryManager.shared
    let plugin: PluginSnapshot
    let onSaved: () -> Void

    @State private var textValues: [String: String] = [:]
    @State private var boolValues: [String: Bool] = [:]
    @State private var revealedSecrets: Set<String> = []
    @State private var validationError = ""
    @State private var initialized = false

    private func loadFromSnapshot() {
        var nextText: [String: String] = [:]
        var nextBool: [String: Bool] = [:]
        for item in plugin.manifest.settingItems {
            let val = plugin.settings[item.key]
            if item.type == ModuleSettingTypes.boolean {
                if case .boolean(let b) = val { nextBool[item.key] = b } else { nextBool[item.key] = false }
            } else {
                nextText[item.key] = val?.stringDisplay ?? ""
            }
        }
        textValues = nextText
        boolValues = nextBool
    }

    var body: some View {
        Section(L10n.text("插件设置")) {
            ForEach(plugin.manifest.settingItems) { item in
                let label = plugin.manifest.resolveText(key: item.labelKey, fallback: item.label ?? item.key)
                let desc = plugin.manifest.resolveText(key: item.descriptionKey, fallback: item.description)
                VStack(alignment: .leading, spacing: 6) {
                    switch item.type {
                    case ModuleSettingTypes.boolean:
                        Toggle(label, isOn: Binding(
                            get: { boolValues[item.key] ?? false },
                            set: { boolValues[item.key] = $0 }
                        ))
                    case ModuleSettingTypes.select:
                        Picker(label, selection: Binding(
                            get: { textValues[item.key] ?? "" },
                            set: { textValues[item.key] = $0 }
                        )) {
                            ForEach(item.options ?? [], id: \.value) { opt in
                                let optLabel = plugin.manifest.resolveText(key: opt.labelKey, fallback: opt.label ?? opt.value)
                                Text(optLabel).tag(opt.value)
                            }
                        }
                    default:
                        let isSecret = item.type == ModuleSettingTypes.string && item.isSecret
                        let isRevealed = revealedSecrets.contains(item.key)
                        Text(label).font(.subheadline)
                        HStack {
                            if isSecret && !isRevealed {
                                SecureField(label, text: Binding(
                                    get: { textValues[item.key] ?? "" },
                                    set: { textValues[item.key] = $0 }
                                ))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            } else {
                                TextField(label, text: Binding(
                                    get: { textValues[item.key] ?? "" },
                                    set: { textValues[item.key] = $0 }
                                ))
                                .keyboardType(item.type == ModuleSettingTypes.integer ? .numberPad : item.type == ModuleSettingTypes.number ? .decimalPad : .default)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            }
                            if isSecret {
                                Button {
                                    if isRevealed { revealedSecrets.remove(item.key) } else { revealedSecrets.insert(item.key) }
                                } label: {
                                    Image(systemName: isRevealed ? "eye.slash" : "eye")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel(isRevealed ? L10n.text("隐藏密文") : L10n.text("显示密文"))
                            }
                        }
                    }
                    if !desc.isEmpty {
                        Text(desc)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 2)
            }

            if !validationError.isEmpty {
                Text(validationError)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }

            Button(L10n.text("保存插件设置")) {
                save()
            }
            .accessibilityIdentifier("plugins.settings.save")
        }
        .onAppear {
            if !initialized {
                initialized = true
                loadFromSnapshot()
            }
        }
    }

    private func save() {
        var patch: [String: AnyCodableValue] = [:]
        for item in plugin.manifest.settingItems {
            switch item.type {
            case ModuleSettingTypes.boolean:
                patch[item.key] = .boolean(boolValues[item.key] ?? false)
            case ModuleSettingTypes.integer:
                let raw = (textValues[item.key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard let parsed = Int64(raw) else {
                    validationError = L10n.text("整数设置项必须输入整数。")
                    return
                }
                patch[item.key] = .integer(parsed)
            case ModuleSettingTypes.number:
                let raw = (textValues[item.key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard let parsed = Double(raw), parsed.isFinite else {
                    validationError = L10n.text("数值设置项需要有效数字。")
                    return
                }
                patch[item.key] = .number(parsed)
            default:
                patch[item.key] = .string(textValues[item.key] ?? "")
            }
        }
        do {
            _ = try registry.savePluginSettings(pluginID: plugin.id, patch: patch)
            validationError = ""
            onSaved()
        } catch let error as ModuleFrameworkError {
            validationError = error.message
        } catch {
            validationError = L10n.text("保存插件设置失败，请重试。")
        }
    }
}
