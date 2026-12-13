@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package com.cccece.picharbor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

@Composable
fun PluginCenterScreen(vm: HarborViewModel, data: HarborUiData) {
    val plugins by vm.graph.plugins.visiblePlugins.collectAsState()
    var showingUnlockDialog by remember { mutableStateOf(false) }
    var menuExpanded by remember { mutableStateOf(false) }
    val pendingImport by vm.graph.plugins.pendingImport.collectAsState()
    val officialState by vm.graph.officialNode.state.collectAsState()
    val library by vm.graph.proxy.library.collectAsState()
    val testing by vm.graph.proxy.testing.collectAsState()
    val locale = androidx.compose.ui.platform.LocalConfiguration.current.locales[0]
    val localeTag = locale.toLanguageTag()
    val translator = rememberLocalizer()

    val isManagedActive = library.optString("active") == ProxyManager.OFFICIAL_MANAGED_PROFILE_ID
    val isOfficialNodeActive = officialState.officialNodeEnabled && isManagedActive && data.settings.proxyEnabled
    val backupRunning = data.activeJob.isNotEmpty()

    LaunchedEffect(officialState, isOfficialNodeActive) {
        vm.graph.plugins.syncOfficialNodeState(
            isLoggedIn = officialState.isLoggedIn,
            isOfficialNodeActive = isOfficialNodeActive,
            unavailableReason = officialState.usage?.unavailableReason(),
            hasBeenEnabledPreviously = officialState.officialNodeEnabled || officialState.isLoggedIn
        )
    }

    ProductPage(
        title = "插件中心",
        vm = vm,
        actions = {
            Box {
                IconButton(onClick = { menuExpanded = true }) {
                    LIcon(Icons.Outlined.MoreVert, "更多")
                }
                DropdownMenu(
                    expanded = menuExpanded,
                    onDismissRequest = { menuExpanded = false }
                ) {
                    DropdownMenuItem(
                        text = { LText("输入兑换码") },
                        leadingIcon = { LIcon(Icons.Outlined.Key, null) },
                        onClick = {
                            menuExpanded = false
                            showingUnlockDialog = true
                        }
                    )
                }
            }
        }
    ) {
        ProductSection(footer = "仅支持本地导入经官方 ECDSA 副署验证的 .zip 插件包。移动端支持声明式与服务器遥控层插件，原生进程层与 JS 沙箱层将被拒绝安装。") {
            ProductAction(
                label = "导入插件包 (.zip)",
                icon = Icons.Outlined.FileOpen,
                enabled = !vm.busy
            ) {
                vm.pluginFilePicker()
            }
        }

        ProductSection("已安装插件") {
            if (plugins.isEmpty()) {
                LText(
                    "暂无已安装插件",
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 12.dp)
                )
            } else {
                plugins.forEach { plugin ->
                    val resolvedName = plugin.manifest.resolveText(
                        plugin.manifest.nameKey,
                        plugin.manifest.name,
                        localeTag,
                        translator
                    )
                    val toggleEnabled = if (plugin.isOfficialNode) {
                        !officialState.busy && !vm.busy && !testing && !backupRunning && (
                            isOfficialNodeActive ||
                                !officialState.isLoggedIn ||
                                (officialState.usage?.unavailableReason() == null && (!officialState.needsReauth || officialState.isBoundProfileUsable))
                            )
                    } else {
                        !vm.busy && plugin.state != ModuleLifecycleState.DISABLED
                    }

                    PluginListRow(
                        title = resolvedName,
                        version = plugin.version,
                        isOfficial = plugin.isOfficial,
                        stateLabel = plugin.state.displayLabel(),
                        checked = plugin.enabled,
                        toggleEnabled = toggleEnabled,
                        onClick = { vm.showPlugin(plugin.id) },
                        onToggle = { nextChecked ->
                            if (plugin.isOfficialNode) {
                                if (!officialState.isLoggedIn) {
                                    vm.say("请先在官方节点详情页登录或注册账号")
                                    vm.showPlugin(plugin.id)
                                } else {
                                    vm.proxyAction { vm.graph.officialNode.setOfficialNodeEnabled(nextChecked) }
                                }
                            } else {
                                vm.setPluginEnabled(plugin.id, nextChecked)
                            }
                        }
                    )
                }
            }
        }
    }

    if (showingUnlockDialog) {
        PluginUnlockDialog(
            busy = vm.busy,
            onDismiss = { showingUnlockDialog = false },
            onSubmit = { code, onError ->
                vm.unlockPlugin(code) { err ->
                    if (err == null) {
                        showingUnlockDialog = false
                    } else {
                        onError(err)
                    }
                }
            }
        )
    }

    pendingImport?.let { pending ->
        PluginImportConfirmationDialog(
            pending = pending,
            localeTag = localeTag,
            translator = translator,
            busy = vm.busy,
            onConfirm = { vm.confirmPluginImport(pending.token) },
            onCancel = { vm.cancelPluginImport() }
        )
    }

    if (vm.pluginImportError.isNotEmpty()) {
        AlertDialog(
            onDismissRequest = { vm.clearPluginImportError() },
            title = { LText("插件操作未完成") },
            text = { LText(vm.pluginImportError, localize = false) },
            confirmButton = {
                TextButton(onClick = { vm.clearPluginImportError() }) { LText("好") }
            }
        )
    }
}

@Composable
private fun PluginListRow(
    title: String,
    version: String,
    isOfficial: Boolean,
    stateLabel: String,
    checked: Boolean,
    toggleEnabled: Boolean,
    onClick: () -> Unit,
    onToggle: (Boolean) -> Unit
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .background(MaterialTheme.colorScheme.surfaceContainerLow)
            .clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        LIcon(
            imageVector = if (isOfficial) Icons.Outlined.VerifiedUser else Icons.Outlined.Extension,
            contentDescription = null,
            tint = MaterialTheme.colorScheme.primary,
            modifier = Modifier.size(24.dp)
        )
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                LText(title, localize = false, style = MaterialTheme.typography.bodyLarge)
                if (isOfficial) {
                    Box(
                        modifier = Modifier
                            .clip(RoundedCornerShape(6.dp))
                            .background(MaterialTheme.colorScheme.primaryContainer)
                            .padding(horizontal = 6.dp, vertical = 2.dp)
                    ) {
                        LText(
                            "官方",
                            style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.onPrimaryContainer
                        )
                    }
                }
            }
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                LText(
                    "v$version",
                    localize = false,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
                LText(
                    "·",
                    localize = false,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
                LText(
                    stateLabel,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }
        Switch(
            checked = checked,
            onCheckedChange = onToggle,
            enabled = toggleEnabled
        )
    }
}

@Composable
private fun PluginImportConfirmationDialog(
    pending: PendingPluginImport,
    localeTag: String,
    translator: (String) -> String,
    busy: Boolean,
    onConfirm: () -> Unit,
    onCancel: () -> Unit
) {
    val manifest = pending.manifest
    val resolvedName = manifest.resolveText(manifest.nameKey, manifest.name, localeTag, translator)

    AlertDialog(
        onDismissRequest = { if (!busy) onCancel() },
        title = { LText("确认安装插件并授予权限") },
        text = {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(max = 380.dp)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                LText(resolvedName, localize = false, style = MaterialTheme.typography.titleMedium)
                LText("版本：${manifest.version}", style = MaterialTheme.typography.bodySmall)
                LText("作者：${manifest.author}", style = MaterialTheme.typography.bodySmall)
                LText("来源：${translator(ModuleTrustTiers.label(manifest.trustTier))}", style = MaterialTheme.typography.bodySmall)
                LText("执行方式：${translator(ModuleExecutionLayers.label(manifest.execution.kind))}", style = MaterialTheme.typography.bodySmall)

                if (manifest.execution.kind == ModuleExecutionLayers.REMOTE_SERVER) {
                    LText(
                        "提示：服务器遥控层插件本轮仅支持注册与状态管理，暂未实现与服务器的遥控协议。",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.primary
                    )
                }

                HorizontalDivider(modifier = Modifier.padding(vertical = 4.dp))
                LText("能力权限", style = MaterialTheme.typography.titleSmall)
                if (manifest.capabilities.isEmpty()) {
                    LText("未申请权限", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                } else {
                    manifest.capabilities.forEach { cap ->
                        LText("• ${translator(ModuleCapabilities.title(cap))}", localize = false, style = MaterialTheme.typography.bodyMedium)
                    }
                }
                if (manifest.trustTier == ModuleTrustTiers.OFFICIAL) {
                    LText(
                        "官方插件，可使用内部接口",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            }
        },
        confirmButton = {
            TextButton(enabled = !busy, onClick = onConfirm) { LText("确认安装") }
        },
        dismissButton = {
            TextButton(enabled = !busy, onClick = onCancel) { LText("取消") }
        }
    )
}

@Composable
fun PluginDetailScreen(vm: HarborViewModel, data: HarborUiData) {
    val plugins by vm.graph.plugins.plugins.collectAsState()
    val officialState by vm.graph.officialNode.state.collectAsState()
    val library by vm.graph.proxy.library.collectAsState()
    val locale = androidx.compose.ui.platform.LocalConfiguration.current.locales[0]
    val localeTag = locale.toLanguageTag()
    val translator = rememberLocalizer()
    val scope = rememberCoroutineScope()

    val isManagedActive = library.optString("active") == ProxyManager.OFFICIAL_MANAGED_PROFILE_ID
    val isOfficialNodeActive = officialState.officialNodeEnabled && isManagedActive && data.settings.proxyEnabled

    LaunchedEffect(officialState, isOfficialNodeActive) {
        vm.graph.plugins.syncOfficialNodeState(
            isLoggedIn = officialState.isLoggedIn,
            isOfficialNodeActive = isOfficialNodeActive,
            unavailableReason = officialState.usage?.unavailableReason(),
            hasBeenEnabledPreviously = officialState.officialNodeEnabled || officialState.isLoggedIn
        )
    }

    val plugin = plugins.firstOrNull { it.id == vm.inspectedPlugin }
    if (plugin == null || !plugin.isVisibleInCenter) {
        ProductPage("插件详情", vm) {
            Helper("插件不存在或已被卸载。")
        }
        return
    }

    if (plugin.isOfficialNode) {
        OfficialNodeScreen(
            vm = vm,
            data = data,
            footerContent = {
                PluginAboutEntrySection { vm.showPluginAbout(plugin.id) }
            }
        )
        return
    }

    val resolvedName = plugin.manifest.resolveText(plugin.manifest.nameKey, plugin.manifest.name, localeTag, translator)
    var confirmUninstall by remember { mutableStateOf(false) }

    ProductPage(resolvedName, vm) {
        if (!plugin.disabledReason.isNullOrBlank()) {
            ProductSection {
                LText(
                    plugin.disabledReason,
                    localize = false,
                    color = MaterialTheme.colorScheme.error,
                    style = MaterialTheme.typography.bodyMedium,
                    modifier = Modifier.padding(16.dp)
                )
            }
        }

        ProductSection("插件状态") {
            ProductValue("运行状态", plugin.state.displayLabel())
            ToggleRow(
                title = "启用插件",
                subtitle = "",
                checked = plugin.enabled,
                enabled = !vm.busy && plugin.state != ModuleLifecycleState.DISABLED
            ) { nextEnabled ->
                vm.setPluginEnabled(plugin.id, nextEnabled)
            }
            if (plugin.manifest.execution.kind == ModuleExecutionLayers.REMOTE_SERVER) {
                LText(
                    "服务器遥控层插件本轮仅支持注册与状态管理，暂未实现与服务器的遥控协议。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 10.dp)
                )
            }
        }

        if (plugin.manifest.contributions.settings.isNotEmpty()) {
            PluginSchemaSettingsSection(
                plugin = plugin,
                localeTag = localeTag,
                translator = translator,
                busy = vm.busy,
                onSave = { patch, onResult ->
                    scope.launch {
                        try {
                            withContext(Dispatchers.IO) {
                                vm.graph.plugins.savePluginSettings(plugin.id, patch)
                            }
                            vm.say("插件设置已保存")
                            onResult(null)
                        } catch (error: ModuleFrameworkException) {
                            onResult(error.message)
                        } catch (_: Exception) {
                            onResult("保存插件设置失败，请重试。")
                        }
                    }
                }
            )
        }

        PluginAboutEntrySection { vm.showPluginAbout(plugin.id) }

        if (plugin.canUninstall) {
            ProductSection {
                ProductAction("卸载插件", enabled = !vm.busy, destructive = true) {
                    confirmUninstall = true
                }
            }
        }
    }

    if (confirmUninstall) {
        val origin = vm.pageKey
        AlertDialog(
            onDismissRequest = { confirmUninstall = false },
            title = { LText("卸载此插件？") },
            text = { LText("将移除插件包文件与本地保存的插件设置。") },
            confirmButton = {
                TextButton(onClick = {
                    confirmUninstall = false
                    vm.uninstallPlugin(plugin.id, origin)
                }) { LText("卸载") }
            },
            dismissButton = {
                TextButton(onClick = { confirmUninstall = false }) { LText("取消") }
            }
        )
    }

    if (vm.pluginImportError.isNotEmpty()) {
        AlertDialog(
            onDismissRequest = { vm.clearPluginImportError() },
            title = { LText("插件操作未完成") },
            text = { LText(vm.pluginImportError, localize = false) },
            confirmButton = {
                TextButton(onClick = { vm.clearPluginImportError() }) { LText("好") }
            }
        )
    }
}

@Composable
private fun PluginAboutEntrySection(onClick: () -> Unit) {
    ProductSection {
        SettingsRow("关于此插件", icon = Icons.Outlined.Info, onClick = onClick)
    }
}

@Composable
fun PluginAboutScreen(vm: HarborViewModel) {
    val plugins by vm.graph.plugins.plugins.collectAsState()
    val plugin = plugins.firstOrNull { it.id == vm.inspectedPlugin }
    if (plugin == null) {
        ProductPage("关于此插件", vm) {
            Helper("插件不存在或已被卸载。")
        }
        return
    }

    val manifest = plugin.manifest
    var confirmRehide by remember { mutableStateOf(false) }

    ProductPage("关于此插件", vm) {
        ProductSection("插件信息") {
            ProductValue("版本", manifest.version, localized = false)
            ProductValue("作者", manifest.author, localized = false)
            ProductValue("来源", ModuleTrustTiers.label(manifest.trustTier))
            ProductValue("执行方式", ModuleExecutionLayers.label(manifest.execution.kind))
        }

        ProductSection(
            title = "能力权限",
            footer = if (plugin.isOfficial) "官方插件，可使用内部接口" else ""
        ) {
            if (manifest.capabilities.isEmpty()) {
                LText(
                    "未申请权限",
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 12.dp)
                )
            } else {
                manifest.capabilities.forEach { cap ->
                    LText(
                        ModuleCapabilities.title(cap),
                        style = MaterialTheme.typography.bodyLarge,
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp, vertical = 12.dp)
                    )
                }
            }
        }

        if (plugin.canRehide) {
            ProductSection {
                ProductAction("重新隐藏", enabled = !vm.busy, destructive = true) {
                    confirmRehide = true
                }
            }
        }
    }

    if (confirmRehide) {
        val origin = vm.pageKey
        AlertDialog(
            onDismissRequest = { confirmRehide = false },
            title = { LText("重新隐藏此插件？") },
            text = { LText("隐藏后需重新输入兑换码才能在插件中心显示。") },
            confirmButton = {
                TextButton(onClick = {
                    confirmRehide = false
                    vm.rehidePlugin(plugin.id, origin)
                }) { LText("重新隐藏") }
            },
            dismissButton = {
                TextButton(onClick = { confirmRehide = false }) { LText("取消") }
            }
        )
    }

    if (vm.pluginImportError.isNotEmpty()) {
        AlertDialog(
            onDismissRequest = { vm.clearPluginImportError() },
            title = { LText("插件操作未完成") },
            text = { LText(vm.pluginImportError, localize = false) },
            confirmButton = {
                TextButton(onClick = { vm.clearPluginImportError() }) { LText("好") }
            }
        )
    }
}

@Composable
private fun PluginSchemaSettingsSection(
    plugin: PluginSnapshot,
    localeTag: String,
    translator: (String) -> String,
    busy: Boolean,
    onSave: (JSONObject, (String?) -> Unit) -> Unit
) {
    val schemaItems = plugin.manifest.contributions.settings
    val textValues = remember(plugin.id, plugin.settings.toString()) {
        mutableStateMapOf<String, String>().apply {
            schemaItems.forEach { item ->
                if (item.type != ModuleSettingTypes.BOOLEAN) {
                    val v = if (plugin.settings.has(item.key) && !plugin.settings.isNull(item.key)) {
                        plugin.settings.get(item.key).toString()
                    } else ""
                    put(item.key, v)
                }
            }
        }
    }
    val boolValues = remember(plugin.id, plugin.settings.toString()) {
        mutableStateMapOf<String, Boolean>().apply {
            schemaItems.forEach { item ->
                if (item.type == ModuleSettingTypes.BOOLEAN) {
                    put(item.key, plugin.settings.optBoolean(item.key, false))
                }
            }
        }
    }
    val revealedSecrets = remember(plugin.id) { mutableStateMapOf<String, Boolean>() }
    var validationError by remember(plugin.id) { mutableStateOf("") }

    ProductSection("插件设置") {
        schemaItems.forEach { item ->
            val label = plugin.manifest.resolveText(item.labelKey, item.label ?: item.key, localeTag, translator)
            val desc = plugin.manifest.resolveText(item.descriptionKey, item.description, localeTag, translator)
            when (item.type) {
                ModuleSettingTypes.BOOLEAN -> {
                    ToggleRow(
                        title = label,
                        subtitle = desc,
                        checked = boolValues[item.key] == true,
                        enabled = !busy
                    ) { boolValues[item.key] = it }
                }

                ModuleSettingTypes.SELECT -> {
                    val options = item.options.orEmpty().map { opt ->
                        opt.value to plugin.manifest.resolveText(opt.labelKey, opt.label ?: opt.value, localeTag, translator)
                    }
                    ProductPicker(
                        label = label,
                        value = textValues[item.key].orEmpty(),
                        options = options,
                        enabled = !busy,
                        description = desc
                    ) { textValues[item.key] = it }
                }

                else -> {
                    val isSecret = item.type == ModuleSettingTypes.STRING && item.secret
                    val revealed = revealedSecrets[item.key] == true
                    val kbType = when (item.type) {
                        ModuleSettingTypes.INTEGER -> KeyboardType.Number
                        ModuleSettingTypes.NUMBER -> KeyboardType.Decimal
                        else -> if (isSecret) KeyboardType.Password else KeyboardType.Text
                    }
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .background(MaterialTheme.colorScheme.surfaceContainerLow)
                            .padding(horizontal = 16.dp, vertical = 8.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp)
                    ) {
                        OutlinedTextField(
                            value = textValues[item.key].orEmpty(),
                            onValueChange = { textValues[item.key] = it },
                            label = { LText(label, localize = false) },
                            singleLine = true,
                            enabled = !busy,
                            visualTransformation = if (isSecret && !revealed) PasswordVisualTransformation() else VisualTransformation.None,
                            keyboardOptions = KeyboardOptions(keyboardType = kbType, autoCorrectEnabled = false),
                            trailingIcon = if (isSecret) {
                                {
                                    IconButton(onClick = { revealedSecrets[item.key] = !revealed }) {
                                        LIcon(
                                            if (revealed) Icons.Outlined.VisibilityOff else Icons.Outlined.Visibility,
                                            if (revealed) "隐藏密文" else "显示密文"
                                        )
                                    }
                                }
                            } else null,
                            modifier = Modifier.fillMaxWidth()
                        )
                        if (desc.isNotBlank()) {
                            LText(desc, localize = false, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                }
            }
        }

        if (validationError.isNotEmpty()) {
            LText(
                validationError,
                color = MaterialTheme.colorScheme.error,
                style = MaterialTheme.typography.bodySmall,
                modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp)
            )
        }

        ProductAction("保存插件设置", icon = Icons.Outlined.Save, enabled = !busy) {
            val patch = JSONObject()
            var localError: String? = null
            for (item in schemaItems) {
                when (item.type) {
                    ModuleSettingTypes.BOOLEAN -> patch.put(item.key, boolValues[item.key] == true)
                    ModuleSettingTypes.INTEGER -> {
                        val raw = textValues[item.key].orEmpty().trim()
                        val parsed = raw.toLongOrNull()
                        if (parsed == null) {
                            localError = "整数设置项必须输入整数。"
                            break
                        }
                        patch.put(item.key, parsed)
                    }
                    ModuleSettingTypes.NUMBER -> {
                        val raw = textValues[item.key].orEmpty().trim()
                        val parsed = raw.toDoubleOrNull()
                        if (parsed == null || !parsed.isFinite()) {
                            localError = "数值设置项需要有效数字。"
                            break
                        }
                        patch.put(item.key, parsed)
                    }
                    else -> patch.put(item.key, textValues[item.key].orEmpty())
                }
            }
            if (localError != null) {
                validationError = localError
            } else {
                validationError = ""
                onSave(patch) { err -> validationError = err.orEmpty() }
            }
        }
    }
}

@Composable
private fun PluginUnlockDialog(
    busy: Boolean,
    onDismiss: () -> Unit,
    onSubmit: (String, (String) -> Unit) -> Unit
) {
    var codeInput by remember { mutableStateOf("") }
    var errorMessage by remember { mutableStateOf("") }

    AlertDialog(
        onDismissRequest = { if (!busy) onDismiss() },
        title = { LText("解锁隐藏插件") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(
                    value = codeInput,
                    onValueChange = {
                        codeInput = it
                        if (errorMessage.isNotEmpty()) errorMessage = ""
                    },
                    label = { LText("兑换码") },
                    singleLine = true,
                    enabled = !busy,
                    keyboardOptions = KeyboardOptions(
                        capitalization = KeyboardCapitalization.Characters,
                        autoCorrectEnabled = false
                    ),
                    modifier = Modifier.fillMaxWidth()
                )
                LText(
                    "8 位字母数字（含 4–6 位数字），不区分大小写",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
                if (errorMessage.isNotEmpty()) {
                    LText(
                        errorMessage,
                        color = MaterialTheme.colorScheme.error,
                        style = MaterialTheme.typography.bodySmall
                    )
                }
            }
        },
        confirmButton = {
            TextButton(
                enabled = !busy && PluginUnlockCode.normalize(codeInput).isNotEmpty(),
                onClick = {
                    if (!PluginUnlockCode.isValidFormat(codeInput)) {
                        errorMessage = "请输入 8 位字母数字兑换码（含 4–6 位数字）。"
                    } else {
                        onSubmit(codeInput) { err -> errorMessage = err }
                    }
                }
            ) { LText("解锁") }
        },
        dismissButton = {
            TextButton(enabled = !busy, onClick = onDismiss) { LText("取消") }
        }
    )
}
