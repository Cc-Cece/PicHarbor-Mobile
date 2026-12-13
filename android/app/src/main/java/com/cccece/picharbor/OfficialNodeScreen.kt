@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package com.cccece.picharbor

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

@Composable
fun OfficialNodeScreen(
    vm: HarborViewModel,
    data: HarborUiData,
    footerContent: (@Composable ColumnScope.() -> Unit)? = null
) {
    val officialNode = vm.graph.officialNode
    val state by officialNode.state.collectAsState()
    val library by vm.graph.proxy.library.collectAsState()
    val testing by vm.graph.proxy.testing.collectAsState()
    val scope = rememberCoroutineScope()
    val focus = LocalFocusManager.current
    val locale = androidx.compose.ui.platform.LocalConfiguration.current.locales[0]
    val dateFormatter = remember(locale) {
        DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT)
            .withLocale(locale)
            .withZone(ZoneId.systemDefault())
    }

    var mode by rememberSaveable { mutableStateOf("register") }
    var username by rememberSaveable { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var redeemCode by rememberSaveable { mutableStateOf("") }
    var consentAgreed by rememberSaveable { mutableStateOf(false) }
    var reauthPassword by remember { mutableStateOf("") }
    var confirmLogout by remember { mutableStateOf(false) }

    LaunchedEffect(Unit) {
        officialNode.refreshOnPageEnter()
    }

    val isManagedActive = library.optString("active") == ProxyManager.OFFICIAL_MANAGED_PROFILE_ID
    val isOfficialNodeActive = state.officialNodeEnabled && isManagedActive && data.settings.proxyEnabled
    val backupRunning = data.activeJob.isNotEmpty()
    val canToggle = !state.busy && !vm.busy && !testing && !backupRunning && (
        isOfficialNodeActive ||
            (state.usage?.unavailableReason() == null && (!state.needsReauth || state.isBoundProfileUsable))
    )

    ProductPage("官方节点", vm) {
        if (!state.isLoggedIn) {
            ProductSection {
                Box(Modifier.padding(vertical = 8.dp)) {
                    ProductSegments(mode, listOf("register" to "注册", "login" to "登录")) { mode = it }
                }
            }
            ProductSection(if (mode == "register") "注册官方节点账号" else "登录官方节点账号") {
                OutlinedTextField(
                    value = username,
                    onValueChange = { username = it },
                    label = { LText("用户名") },
                    singleLine = true,
                    enabled = !state.busy,
                    keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, imeAction = ImeAction.Next),
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp)
                )
                OutlinedTextField(
                    value = password,
                    onValueChange = { password = it },
                    label = { LText("密码") },
                    singleLine = true,
                    enabled = !state.busy,
                    visualTransformation = PasswordVisualTransformation(),
                    keyboardOptions = KeyboardOptions(
                        keyboardType = KeyboardType.Password,
                        autoCorrectEnabled = false,
                        imeAction = if (mode == "register") ImeAction.Next else ImeAction.Done
                    ),
                    keyboardActions = KeyboardActions(onDone = { focus.clearFocus() }),
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp)
                )
                if (mode == "register") {
                    OutlinedTextField(
                        value = redeemCode,
                        onValueChange = { redeemCode = it },
                        label = { LText("16 位兑换码") },
                        singleLine = true,
                        enabled = !state.busy,
                        keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, imeAction = ImeAction.Done),
                        keyboardActions = KeyboardActions(onDone = { focus.clearFocus() }),
                        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp)
                    )
                }
                Spacer(Modifier.height(6.dp))
            }

            if (mode == "register") {
                ProductSection("数据采集说明") {
                    Column(
                        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        LText(
                            "为优化备份连接稳定性，使用官方节点将采集以下非敏感统计数据：",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                        LText(
                            "采集项目：域名、字节数、成功/失败类别、延迟、上传参数、格式/大小/实况标记、文件名哈希、账号截断哈希。",
                            style = MaterialTheme.typography.bodySmall
                        )
                        LText(
                            "永不采集：照片本体与内容、令牌、EXIF 地点信息。文件名与账号均在设备本地哈希打码，原始值不会离开设备。",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                    NativeCheckRow("我已阅读并同意上述数据采集说明", consentAgreed, enabled = !state.busy) {
                        consentAgreed = it
                    }
                }
            }

            ProductSection(footer = "官方节点配置由应用自动托管，不展示底层节点地址、凭据或原始配置内容，且不影响您自有的代理配置。") {
                if (state.busy) {
                    LinearProgressIndicator(Modifier.fillMaxWidth())
                }
                Button(
                    onClick = {
                        focus.clearFocus()
                        val u = username
                        val p = password
                        val code = redeemCode
                        val agreed = consentAgreed
                        scope.launch {
                            val ok = if (mode == "register") {
                                officialNode.register(u, p, code, agreed)
                            } else {
                                officialNode.login(u, p)
                            }
                            if (ok) {
                                password = ""
                                redeemCode = ""
                            }
                        }
                    },
                    enabled = !state.busy && (mode == "login" || consentAgreed),
                    modifier = Modifier.fillMaxWidth().padding(16.dp)
                ) {
                    LText(if (mode == "register") "注册并启用官方节点" else "登录并启用官方节点")
                }
                if (state.errorMessage.isNotEmpty()) {
                    LText(
                        state.errorMessage,
                        color = MaterialTheme.colorScheme.error,
                        style = MaterialTheme.typography.bodySmall,
                        modifier = Modifier.padding(start = 16.dp, end = 16.dp, bottom = 14.dp)
                    )
                }
            }
        } else {
            if (state.needsReauth) {
                ProductSection("需要重新验证") {
                    LText(
                        "登录令牌已失效，请重新登录以继续同步配额与配置。",
                        color = MaterialTheme.colorScheme.error,
                        style = MaterialTheme.typography.bodySmall,
                        modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp)
                    )
                    OutlinedTextField(
                        value = reauthPassword,
                        onValueChange = { reauthPassword = it },
                        label = { LText("输入密码重新登录") },
                        singleLine = true,
                        enabled = !state.busy,
                        visualTransformation = PasswordVisualTransformation(),
                        keyboardOptions = KeyboardOptions(
                            keyboardType = KeyboardType.Password,
                            autoCorrectEnabled = false,
                            imeAction = ImeAction.Done
                        ),
                        keyboardActions = KeyboardActions(onDone = { focus.clearFocus() }),
                        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp)
                    )
                    ProductAction("重新登录", enabled = !state.busy && reauthPassword.isNotEmpty()) {
                        focus.clearFocus()
                        val pwd = reauthPassword
                        scope.launch {
                            if (officialNode.login(state.username, pwd)) reauthPassword = ""
                        }
                    }
                }
            }

            if (state.statusBanner.isNotEmpty() && !state.needsReauth) {
                ProductSection {
                    LText(
                        state.statusBanner,
                        color = MaterialTheme.colorScheme.error,
                        style = MaterialTheme.typography.bodyMedium,
                        modifier = Modifier.padding(16.dp)
                    )
                }
            }

            ProductSection("节点状态") {
                ProductValue("当前节点", state.displayName, localized = false)
                ProductValue("账号", state.username, localized = false)
                val statusLabel = when {
                    state.needsReauth && state.isBoundProfileUsable -> "令牌已失效（本地节点可用）"
                    state.needsReauth -> "令牌已失效"
                    state.usage == null -> "待刷新"
                    else -> when (state.usage?.unavailableReason()) {
                        null -> "正常"
                        OfficialNodeUnavailableReason.OVER_QUOTA -> "配额已耗尽"
                        OfficialNodeUnavailableReason.EXPIRED -> "已到期"
                        OfficialNodeUnavailableReason.DISABLED -> "已停用"
                        OfficialNodeUnavailableReason.UNAVAILABLE -> "不可用"
                    }
                }
                ProductValue("账号状态", statusLabel)
                ToggleRow("启用官方节点", "", isOfficialNodeActive, enabled = canToggle) { enabled ->
                    vm.proxyAction { officialNode.setOfficialNodeEnabled(enabled) }
                }
                if (backupRunning) {
                    LText(
                        "请先暂停备份，再切换官方节点。",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp)
                    )
                }
            }

            ProductSection("配额与有效期", footer = "切换到自有代理配置时，官方节点会自动停用但保留登录状态；随时可在此重新启用。") {
                val usage = state.usage
                if (usage != null) {
                    if (usage.isUnlimitedQuota) {
                        ProductValue("已用流量", formatSize(usage.used), localized = false)
                        ProductValue("流量配额", "不限流量")
                    } else {
                        ProductValue("已用 / 配额", "${formatSize(usage.used)} / ${formatSize(usage.quota)}", localized = false)
                        val progress = (usage.used.toFloat() / usage.quota.coerceAtLeast(1L).toFloat()).coerceIn(0f, 1f)
                        LinearProgressIndicator(
                            progress = { progress },
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp)
                        )
                    }
                    if (usage.isNeverExpires) {
                        ProductValue("到期时间", "永不过期")
                    } else {
                        ProductValue("到期时间", dateFormatter.format(Instant.ofEpochMilli(usage.expiryTime)), localized = false)
                    }
                } else {
                    LText("正在获取配额信息…", style = MaterialTheme.typography.bodySmall, modifier = Modifier.padding(16.dp))
                }
                if (state.busy) {
                    LinearProgressIndicator(Modifier.fillMaxWidth())
                }
                ProductAction("刷新状态与配置", icon = Icons.Outlined.Refresh, enabled = !state.busy) {
                    scope.launch { officialNode.refresh(silent = false) }
                }
                if (state.errorMessage.isNotEmpty()) {
                    LText(
                        state.errorMessage,
                        color = MaterialTheme.colorScheme.error,
                        style = MaterialTheme.typography.bodySmall,
                        modifier = Modifier.padding(start = 16.dp, end = 16.dp, bottom = 14.dp)
                    )
                }
            }

            ProductSection {
                ProductAction("退出登录", enabled = !state.busy && !backupRunning, destructive = true) {
                    confirmLogout = true
                }
            }
        }
        footerContent?.invoke(this)
    }

    if (state.fallbackAlert.isNotEmpty()) {
        AlertDialog(
            onDismissRequest = { officialNode.clearFallbackAlert() },
            title = { LText("官方节点提示") },
            text = { LText(state.fallbackAlert) },
            confirmButton = {
                TextButton(onClick = { officialNode.clearFallbackAlert() }) { LText("好") }
            }
        )
    }

    if (confirmLogout) {
        AlertDialog(
            onDismissRequest = { confirmLogout = false },
            title = { LText("退出官方节点账号？") },
            text = { LText("仅注销当前设备令牌，并恢复您原有的代理设置。") },
            confirmButton = {
                TextButton(onClick = {
                    confirmLogout = false
                    vm.proxyAction { officialNode.logout() }
                }) { LText("退出登录") }
            },
            dismissButton = {
                TextButton(onClick = { confirmLogout = false }) { LText("取消") }
            }
        )
    }
}
