package com.cccece.picharbor

import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp

@Composable
fun LiveLinkScreen(vm: HarborViewModel, data: HarborUiData) {
    val focus = LocalFocusManager.current
    val link = vm.graph.computer
    val progress by link.progress.collectAsState()
    val phase by link.connectionPhase.collectAsState()
    val disconnectedDuringTransfer by link.disconnectedDuringTransfer.collectAsState()
    val bindingBusy by link.bindingBusy.collectAsState()
    val bindingError by link.bindingError.collectAsState()

    var host by rememberSaveable { mutableStateOf("") }
    var port by rememberSaveable { mutableStateOf("") }
    var fingerprint by rememberSaveable { mutableStateOf("") }
    var code by remember { mutableStateOf("") }
    var phoneInput by rememberSaveable { mutableStateOf("") }
    var showBindFormInTemp by rememberSaveable { mutableStateOf(false) }
    var manual by rememberSaveable { mutableStateOf(false) }
    var scopePicker by rememberSaveable { mutableStateOf(false) }
    var changeComputerDialog by rememberSaveable { mutableStateOf(false) }
    var forget by rememberSaveable { mutableStateOf(false) }
    var all by rememberSaveable { mutableStateOf(data.settings.allFolders) }
    var folders by rememberSaveable { mutableStateOf(ArrayList(data.settings.folders)) }

    val scopeSettings = data.settings.copy(allFolders = all, folders = folders.toSet())
    val assets = data.logicalMedia.filter {
        all || LivePhotoPairing.folders(it, data.media).any { key -> key in folders } || scopeSettings.includesFolder(it)
    }
    val saved = remember(phase, progress.busy) { link.savedComputer() }
    val manualTarget = runCatching { LinkWire.target(host, port, fingerprint, code) }.getOrNull()?.takeIf { target ->
        target.code.isNotEmpty() || saved?.let {
            it.host == target.host && it.port == target.port && it.fingerprint.startsWith(target.fingerprint)
        } == true
    }
    val canTransfer = (phase as? LiveLinkConnectionPhase.Connected)?.identity?.canTransfer == true
    val isConnected = phase is LiveLinkConnectionPhase.Connected

    LaunchedEffect(Unit) {
        link.autoConnectIfSaved()
    }
    LaunchedEffect(vm.scanResults) {
        if (vm.scanPurpose == "computer" && vm.scanResults.isNotEmpty()) {
            val target = vm.scanResults.firstNotNullOfOrNull { runCatching { LinkWire.qr(it) }.getOrNull() }
            if (target == null) {
                vm.say("这不是连接电脑的二维码。")
            } else {
                host = target.host; port = target.port.toString(); fingerprint = target.fingerprint; code = target.code; manual = false
                link.connectManualOrScanned(target)
            }
            vm.clearScan()
        }
    }
    DisposableEffect(Unit) { onDispose { link.stopSending() } }

    ProductPage("传输到电脑", vm) {
        ProductSection("第一步 · 连接电脑") {
            when (val current = phase) {
                is LiveLinkConnectionPhase.Connecting -> {
                    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            CircularProgressIndicator(modifier = Modifier.size(24.dp), strokeWidth = 2.5.dp)
                            Column {
                                LText(
                                    if (current.discovering) "正在局域网查找电脑…" else "正在连接电脑…",
                                    style = MaterialTheme.typography.titleMedium
                                )
                                LText(
                                    "${current.name} (${current.host}:${current.port})",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                        }
                        OutlinedButton(onClick = { link.disconnect() }, modifier = Modifier.fillMaxWidth()) {
                            LText("取消连接")
                        }
                    }
                }

                is LiveLinkConnectionPhase.Connected -> {
                    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                LIcon(Icons.Outlined.CheckCircle, null, tint = MaterialTheme.colorScheme.primary)
                                LText("已连接", style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.primary)
                            }
                            IdentityStatusBadge(current.identity)
                        }
                        ProductValue("电脑", current.peer.name, false)
                        ProductValue("地址", "${current.peer.host}:${current.peer.port}", false)

                        when (val identity = current.identity) {
                            is LiveLinkIdentityBinding.Bound -> {
                                if (!identity.isDeterministic) {
                                    Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceVariant)) {
                                        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                            LText(
                                                "当前使用旧版内部标识（${identity.code}）。输入手机号可升级为 6 位固定设备码，重装应用后输入同一手机号即可恢复同一设备码。",
                                                style = MaterialTheme.typography.bodySmall,
                                                color = MaterialTheme.colorScheme.onSurfaceVariant
                                            )
                                            PhoneBindingControls(
                                                phoneInput = phoneInput,
                                                onPhoneChange = { phoneInput = it },
                                                bindingBusy = bindingBusy,
                                                bindingError = bindingError,
                                                enabled = !progress.busy,
                                                onBind = { focus.clearFocus(); link.bindPhoneNumber(phoneInput) }
                                            )
                                        }
                                    }
                                }
                            }

                            is LiveLinkIdentityBinding.Unbound -> {
                                Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceVariant)) {
                                    Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                        if (identity.conflict) {
                                            LText(
                                                "这台手机的身份和电脑上的记录不一致。请确认是不是连错了设备。",
                                                style = MaterialTheme.typography.bodySmall,
                                                color = MaterialTheme.colorScheme.error
                                            )
                                        }
                                        LText(
                                            "手机号仅用作本机唯一标识（结合机型生成 6 位设备码），重装后输入同一手机号即可恢复同一设备码。",
                                            style = MaterialTheme.typography.bodySmall,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant
                                        )
                                        PhoneBindingControls(
                                            phoneInput = phoneInput,
                                            onPhoneChange = { phoneInput = it },
                                            bindingBusy = bindingBusy,
                                            bindingError = bindingError,
                                            enabled = !progress.busy,
                                            onBind = { focus.clearFocus(); link.bindPhoneNumber(phoneInput) }
                                        )
                                        OutlinedButton(
                                            onClick = { focus.clearFocus(); link.continueAsTemporary() },
                                            enabled = !bindingBusy && !progress.busy,
                                            modifier = Modifier.fillMaxWidth()
                                        ) {
                                            LText("以临时设备继续传输")
                                        }
                                    }
                                }
                            }

                            is LiveLinkIdentityBinding.Temporary -> {
                                Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.tertiaryContainer)) {
                                    Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                        LText(
                                            "当前处于临时设备模式，传输的照片将存入临时设备目录。绑定设备身份后将自动切换为已绑定状态。",
                                            style = MaterialTheme.typography.bodySmall,
                                            color = MaterialTheme.colorScheme.onTertiaryContainer
                                        )
                                        if (identity.conflict) {
                                            LText(
                                                "这台手机的身份和电脑上的记录不一致。请确认是不是连错了设备。",
                                                style = MaterialTheme.typography.bodySmall,
                                                color = MaterialTheme.colorScheme.error
                                            )
                                        }
                                        TextButton(onClick = { showBindFormInTemp = !showBindFormInTemp }) {
                                            LText(if (showBindFormInTemp) "收起身份绑定" else "立即绑定设备身份")
                                        }
                                        if (showBindFormInTemp) {
                                            PhoneBindingControls(
                                                phoneInput = phoneInput,
                                                onPhoneChange = { phoneInput = it },
                                                bindingBusy = bindingBusy,
                                                bindingError = bindingError,
                                                enabled = !progress.busy,
                                                onBind = { focus.clearFocus(); link.bindPhoneNumber(phoneInput) }
                                            )
                                        }
                                    }
                                }
                            }
                        }

                        OutlinedButton(
                            onClick = { changeComputerDialog = true },
                            enabled = !progress.busy,
                            modifier = Modifier.fillMaxWidth()
                        ) {
                            LIcon(Icons.Outlined.Sync, null)
                            Spacer(Modifier.width(8.dp))
                            LText("更换电脑 / 断开")
                        }
                    }
                }

                is LiveLinkConnectionPhase.Failed -> {
                    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        if (disconnectedDuringTransfer) {
                            LText(
                                "传输中断开连接，已返回连接步骤。",
                                style = MaterialTheme.typography.bodyMedium,
                                color = MaterialTheme.colorScheme.error
                            )
                        }
                        LText(failureTitle(current.reason), style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.error)
                        LText(failureDetail(current.reason), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        current.saved?.let { comp ->
                            ProductValue("电脑", comp.name, false)
                            ProductValue("地址", "${comp.host}:${comp.port}", false)
                        }
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            if (current.saved != null) {
                                Button(
                                    onClick = { link.retrySavedConnection() },
                                    enabled = !progress.busy,
                                    modifier = Modifier.weight(1f)
                                ) { LText("重试") }
                            }
                            OutlinedButton(
                                onClick = { focus.clearFocus(); vm.scanQr("computer", false) },
                                enabled = !progress.busy,
                                modifier = Modifier.weight(1f)
                            ) { LText("重新扫码") }
                        }
                        if (current.saved != null) {
                            TextButton(onClick = { forget = true }, enabled = !progress.busy) { LText("忘记这台电脑") }
                        }
                    }
                    ManualPairingSection(
                        manual = manual,
                        onToggle = { manual = !manual },
                        host = host, onHost = { host = it },
                        port = port, onPort = { port = it },
                        fingerprint = fingerprint, onFingerprint = { fingerprint = it },
                        code = code, onCode = { code = it },
                        enabled = !progress.busy,
                        canConnect = manualTarget != null,
                        onConnect = { focus.clearFocus(); manualTarget?.let { link.connectManualOrScanned(it) } }
                    )
                }

                LiveLinkConnectionPhase.Unpaired -> {
                    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        LText("打开电脑版的接收页面，让手机和电脑连接同一局域网。", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        Button(
                            onClick = { focus.clearFocus(); vm.scanQr("computer", false) },
                            enabled = !progress.busy,
                            modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)
                        ) { LIcon(Icons.Outlined.QrCodeScanner, null); Spacer(Modifier.width(8.dp)); LText("扫描电脑二维码") }
                        OutlinedButton(
                            onClick = { focus.clearFocus(); vm.scanQr("computer", true) },
                            enabled = !progress.busy,
                            modifier = Modifier.fillMaxWidth()
                        ) { LIcon(Icons.Outlined.Image, null); Spacer(Modifier.width(8.dp)); LText("从图片识别") }
                    }
                    ManualPairingSection(
                        manual = manual,
                        onToggle = { manual = !manual },
                        host = host, onHost = { host = it },
                        port = port, onPort = { port = it },
                        fingerprint = fingerprint, onFingerprint = { fingerprint = it },
                        code = code, onCode = { code = it },
                        enabled = !progress.busy,
                        canConnect = manualTarget != null,
                        onConnect = { focus.clearFocus(); manualTarget?.let { link.connectManualOrScanned(it) } }
                    )
                }
            }
        }

        ProductSection("第二步 · 传输") {
            if (!canTransfer) {
                Helper(
                    if (isConnected) "请先完成设备身份绑定，或选择「以临时设备继续传输」以启用传输。"
                    else "请先完成第一步连接电脑，连接成功后即可选择范围并开始传输。"
                )
            }
            ProductValue("将发送", "${assets.size} 项")
            SettingsRow(
                "选择照片与视频",
                if (all) "全部可访问照片与视频" else "已选择 ${folders.size} 个相册",
                enabled = canTransfer && !progress.busy,
                onClick = { scopePicker = true },
                trailing = { LIcon(Icons.Outlined.KeyboardArrowDown, null) }
            )
            Helper("仅用于本次传输，不改变自动备份。无需 Google 账号。")
            if (assets.isEmpty()) ProductAction("照片访问权限", Icons.Outlined.PhotoLibrary, !progress.busy) { vm.navigate("permissions") }
            Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (progress.busy) {
                    OutlinedButton(onClick = link::stopSending, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) { LText("停止发送") }
                } else {
                    Button(
                        onClick = { focus.clearFocus(); link.sendConnected(assets.map { row -> row.id }.toSet()) },
                        enabled = canTransfer && assets.isNotEmpty(),
                        modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)
                    ) { LIcon(Icons.AutoMirrored.Outlined.Send, null); Spacer(Modifier.width(8.dp)); LText("开始发送") }
                }
                Helper("仅在局域网内直接传输。发送前需电脑确认；请保持应用在前台，锁屏后传输停止。")
            }
        }

        if (progress.busy || progress.status.isNotBlank()) {
            ProductSection("传输状态") {
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    if (progress.status.isNotBlank()) LText(progress.status)
                    if (progress.busy || progress.fraction > 0) LinearProgressIndicator(progress = { progress.fraction }, modifier = Modifier.fillMaxWidth())
                    if (progress.sent + progress.existing + progress.failed > 0) {
                        LText("已发送 ${progress.sent} · 电脑已有 ${progress.existing} · 失败 ${progress.failed}")
                    }
                }
            }
        }
    }

    ProductBottomSheet("发送范围", { scopePicker = false }, visible = scopePicker, description = "仅用于本次传输，不改变自动备份。无需 Google 账号。") {
        ToggleRow("全部可访问照片与视频", "", all, enabled = !progress.busy) { all = it; if (it) folders = arrayListOf() }
        data.media.distinctBy { it.folderKey }.sortedBy { it.folderName }.forEach { folder ->
            val checked = !all && (folder.folderKey in folders || "@camera" in folders && folder.folderName.equals("Camera", true))
            ToggleRow(folder.folderName, "", checked, enabled = !progress.busy) { selected ->
                val previous = if (all) emptyList() else folders.toList()
                val normalized = if (folder.folderName.equals("Camera", true)) previous - "@camera" else previous
                folders = ArrayList(if (selected) normalized + folder.folderKey else normalized - folder.folderKey); all = false
            }
        }
        val dismiss = sheetDismissAction()
        Button(onClick = { dismiss {} }, modifier = Modifier.fillMaxWidth()) { LText("完成") }
    }

    if (changeComputerDialog) {
        AlertDialog(
            onDismissRequest = { changeComputerDialog = false },
            title = { LText("更换电脑或断开连接？") },
            text = { LText("断开后可重新扫码连接其他电脑，已发送的文件会保留。") },
            confirmButton = {
                TextButton(onClick = {
                    changeComputerDialog = false
                    link.disconnect()
                    vm.scanQr("computer", false)
                }) { LText("断开并重新扫码") }
            },
            dismissButton = {
                Row {
                    TextButton(onClick = {
                        changeComputerDialog = false
                        link.disconnect()
                    }) { LText("断开连接") }
                    TextButton(onClick = {
                        changeComputerDialog = false
                        forget = true
                    }) { LText("忘记这台电脑") }
                }
            }
        )
    }

    if (forget) {
        AlertDialog(
            onDismissRequest = { forget = false },
            title = { LText("忘记这台电脑？") },
            text = { LText("下次连接需要重新扫码配对，已发送的文件会保留。") },
            confirmButton = {
                TextButton(onClick = {
                    val old = saved
                    link.forget()
                    if (old != null && host == old.host && port == old.port.toString()) {
                        host = ""; port = ""; fingerprint = ""; code = ""
                    }
                    forget = false
                }) { LText("忘记这台电脑") }
            },
            dismissButton = { TextButton(onClick = { forget = false }) { LText("取消") } }
        )
    }
}

@Composable
private fun IdentityStatusBadge(identity: LiveLinkIdentityBinding) {
    val label = when (identity) {
        is LiveLinkIdentityBinding.Bound -> "已绑定 · ${identity.code}"
        is LiveLinkIdentityBinding.Temporary -> "临时设备"
        is LiveLinkIdentityBinding.Unbound -> "身份未绑定"
    }
    val container = when (identity) {
        is LiveLinkIdentityBinding.Bound -> MaterialTheme.colorScheme.primaryContainer
        is LiveLinkIdentityBinding.Temporary, is LiveLinkIdentityBinding.Unbound -> MaterialTheme.colorScheme.tertiaryContainer
    }
    val content = when (identity) {
        is LiveLinkIdentityBinding.Bound -> MaterialTheme.colorScheme.onPrimaryContainer
        is LiveLinkIdentityBinding.Temporary, is LiveLinkIdentityBinding.Unbound -> MaterialTheme.colorScheme.onTertiaryContainer
    }
    Surface(color = container, shape = MaterialTheme.shapes.small) {
        LText(label, style = MaterialTheme.typography.labelSmall, color = content, modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp))
    }
}

@Composable
private fun PhoneBindingControls(
    phoneInput: String,
    onPhoneChange: (String) -> Unit,
    bindingBusy: Boolean,
    bindingError: String,
    enabled: Boolean,
    onBind: () -> Unit
) {
    OutlinedTextField(
        value = phoneInput,
        onValueChange = onPhoneChange,
        label = { LText("手机号（仅用作本机唯一标识）") },
        singleLine = true,
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Phone, autoCorrectEnabled = false, imeAction = ImeAction.Done),
        keyboardActions = KeyboardActions(onDone = { onBind() }),
        enabled = enabled && !bindingBusy,
        modifier = Modifier.fillMaxWidth()
    )
    if (bindingError.isNotBlank()) {
        LText(bindingError, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
    }
    Button(
        onClick = onBind,
        enabled = enabled && !bindingBusy && phoneInput.isNotBlank(),
        modifier = Modifier.fillMaxWidth()
    ) {
        if (bindingBusy) {
            CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp)
        } else {
            LText("绑定设备身份")
        }
    }
}

@Composable
private fun ManualPairingSection(
    manual: Boolean,
    onToggle: () -> Unit,
    host: String, onHost: (String) -> Unit,
    port: String, onPort: (String) -> Unit,
    fingerprint: String, onFingerprint: (String) -> Unit,
    code: String, onCode: (String) -> Unit,
    enabled: Boolean,
    canConnect: Boolean,
    onConnect: () -> Unit
) {
    val focus = LocalFocusManager.current
    SettingsRow(
        "手动输入连接信息",
        enabled = enabled,
        onClick = onToggle,
        trailing = { LIcon(if (manual) Icons.Outlined.KeyboardArrowUp else Icons.Outlined.KeyboardArrowDown, null) }
    )
    Column(Modifier.animateContentSize()) {
        if (manual) {
            Column(Modifier.padding(start = 16.dp, end = 16.dp, bottom = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                OutlinedTextField(host, onHost, label = { LText("地址") }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false, imeAction = ImeAction.Done), keyboardActions = KeyboardActions(onDone = { focus.clearFocus() }), enabled = enabled, modifier = Modifier.fillMaxWidth())
                OutlinedTextField(port, onPort, label = { LText("端口") }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number, autoCorrectEnabled = false, imeAction = ImeAction.Done), keyboardActions = KeyboardActions(onDone = { focus.clearFocus() }), enabled = enabled, modifier = Modifier.fillMaxWidth())
                OutlinedTextField(fingerprint, onFingerprint, label = { LText("证书前 16 位或完整指纹") }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Ascii, autoCorrectEnabled = false, imeAction = ImeAction.Done), keyboardActions = KeyboardActions(onDone = { focus.clearFocus() }), enabled = enabled, modifier = Modifier.fillMaxWidth())
                OutlinedTextField(code, onCode, label = { LText("配对码") }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Ascii, autoCorrectEnabled = false, imeAction = ImeAction.Done), keyboardActions = KeyboardActions(onDone = { focus.clearFocus() }), enabled = enabled, modifier = Modifier.fillMaxWidth())
                Button(onClick = onConnect, enabled = enabled && canConnect, modifier = Modifier.fillMaxWidth()) { LText("连接电脑") }
                Helper("连接信息可在电脑版的接收页面查看。已配对的电脑无需再次填写配对码。")
            }
        }
    }
}

private fun failureTitle(reason: LiveLinkFailureReason): String = when (reason) {
    LiveLinkFailureReason.OFFLINE -> "电脑不在线"
    LiveLinkFailureReason.IP_CHANGED -> "电脑不在线或 IP 已变更"
    LiveLinkFailureReason.PAIRING_INVALID -> "配对已失效"
    LiveLinkFailureReason.CERTIFICATE_MISMATCH -> "电脑证书不符"
    LiveLinkFailureReason.PROTOCOL_INCOMPATIBLE -> "电脑端版本不兼容"
    LiveLinkFailureReason.NETWORK -> "连接失败"
}

private fun failureDetail(reason: LiveLinkFailureReason): String = when (reason) {
    LiveLinkFailureReason.OFFLINE -> "请确认电脑端 PicHarbor 已打开无线传输页面，且与手机在同一局域网。"
    LiveLinkFailureReason.IP_CHANGED -> "未能通过原地址或局域网发现找到电脑，请重试或重新扫码连接。"
    LiveLinkFailureReason.PAIRING_INVALID -> "电脑已重置配对记录，请重新扫描电脑二维码配对。"
    LiveLinkFailureReason.CERTIFICATE_MISMATCH -> "目标电脑的证书指纹与已保存记录不一致，请重新扫码确认。"
    LiveLinkFailureReason.PROTOCOL_INCOMPATIBLE -> "请将电脑端和手机端 PicHarbor 更新到最新版本。"
    LiveLinkFailureReason.NETWORK -> "网络请求失败，请检查网络后重试。"
}
