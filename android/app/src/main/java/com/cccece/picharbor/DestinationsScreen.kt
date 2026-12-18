@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package com.cccece.picharbor

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

@Composable
fun rememberResolvedDestinations(vm: HarborViewModel, data: HarborUiData): List<ResolvedDestination> {
    val locale = LocalConfiguration.current.locales[0]
    val formatter = remember(locale) {
        DateTimeFormatter.ofLocalizedDateTime(FormatStyle.SHORT)
            .withLocale(locale)
            .withZone(ZoneId.systemDefault())
    }
    val latestCompleted = remember(data.jobs) {
        data.jobs.filter { it.state == "completed" }.maxOfOrNull { it.created } ?: 0L
    }
    val googleLastBackup = remember(latestCompleted, formatter) {
        if (latestCompleted > 0L) formatter.format(Instant.ofEpochMilli(latestCompleted)) else ""
    }
    return remember(data, vm.loginRequired, vm.googleDestinationEnabled, vm.mockDestinations, googleLastBackup) {
        vm.resolveDestinations(data, googleLastBackup)
    }
}

@Composable
fun DestinationStatusDot(color: Color, size: Dp = 8.dp) {
    Box(
        modifier = Modifier
            .size(size)
            .clip(CircleShape)
            .background(color)
    )
}

@Composable
fun DestinationPlatformIcon(
    platform: DestinationPlatform,
    enabled: Boolean,
    size: Dp = 40.dp
) {
    val tint = if (enabled) platform.accentColor else DestinationStatus.DISABLED.color
    val container = if (enabled) platform.accentColor.copy(alpha = 0.14f) else MaterialTheme.colorScheme.surfaceContainerHighest
    Box(
        modifier = Modifier
            .size(size)
            .clip(RoundedCornerShape(12.dp))
            .background(container),
        contentAlignment = Alignment.Center
    ) {
        LIcon(
            imageVector = platform.icon,
            contentDescription = null,
            tint = tint,
            modifier = Modifier.size(size * 0.55f)
        )
    }
}

@Composable
fun DestinationMockTag() {
    Box(
        modifier = Modifier
            .clip(RoundedCornerShape(6.dp))
            .background(MaterialTheme.colorScheme.surfaceContainerHighest)
            .padding(horizontal = 6.dp, vertical = 2.dp)
    ) {
        LText(
            "示例",
            style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
    }
}

@Composable
fun PartialBackupBadge(modifier: Modifier = Modifier) {
    val desc = localize("部分备份")
    Surface(
        modifier = modifier
            .size(28.dp)
            .semantics { contentDescription = desc },
        shape = CircleShape,
        shadowElevation = 1.dp,
        color = Color(0xFF2B2418).copy(alpha = 0.82f)
    ) {
        Canvas(modifier = Modifier.fillMaxSize().padding(5.dp)) {
            val strokeWidth = 2.dp.toPx()
            val inset = strokeWidth / 2f
            val arcSize = Size(size.width - strokeWidth, size.height - strokeWidth)
            val topLeft = Offset(inset, inset)
            val yellow = Color(0xFFF5B400)
            drawArc(
                color = yellow,
                startAngle = 90f,
                sweepAngle = 180f,
                useCenter = true,
                topLeft = topLeft,
                size = arcSize
            )
            drawArc(
                color = yellow,
                startAngle = 0f,
                sweepAngle = 360f,
                useCenter = false,
                topLeft = topLeft,
                size = arcSize,
                style = Stroke(width = strokeWidth)
            )
        }
    }
}

private fun quotaBarColor(dest: ResolvedDestination): Color = when {
    !dest.enabled -> DestinationStatus.DISABLED.color
    dest.status == DestinationStatus.FAILED -> DestinationStatus.FAILED.color
    dest.isQuotaNearlyFull || dest.status.isWarning -> DestinationStatus.QUOTA_ALMOST_FULL.color
    else -> DestinationStatus.HEALTHY.color
}

@Composable
fun DestinationsScreen(vm: HarborViewModel, data: HarborUiData) {
    val destinations = rememberResolvedDestinations(vm, data)

    Column(Modifier.fillMaxSize()) {
        PageTitle("备份目的地", vm)
        Column(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            destinations.forEach { dest ->
                DestinationCard(
                    dest = dest,
                    onClick = { vm.showDestination(dest.id) },
                    onToggle = { enabled -> vm.toggleDestinationEnabled(dest.id, enabled) }
                )
            }
            Spacer(Modifier.height(8.dp))
        }
        Surface(
            color = MaterialTheme.colorScheme.background,
            tonalElevation = 0.dp
        ) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 12.dp)
            ) {
                Button(
                    onClick = { vm.navigate("destination-add") },
                    modifier = Modifier.fillMaxWidth()
                ) {
                    LIcon(Icons.Outlined.Add, null)
                    Spacer(Modifier.width(8.dp))
                    LText("添加目的地")
                }
            }
        }
    }

    if (vm.pendingBackfillDestination.isNotEmpty()) {
        AlertDialog(
            onDismissRequest = { vm.dismissBackfillPrompt() },
            title = { LText("补备份已有照片？") },
            text = { LText("把已有照片也补备份到这里吗？") },
            confirmButton = {
                TextButton(onClick = {
                    vm.dismissBackfillPrompt()
                    vm.say("已加入补备份队列（示例）")
                }) { LText("是") }
            },
            dismissButton = {
                TextButton(onClick = {
                    vm.dismissBackfillPrompt()
                    vm.say("仅备份后续新增照片")
                }) { LText("否") }
            }
        )
    }
}

@Composable
private fun DestinationCard(
    dest: ResolvedDestination,
    onClick: () -> Unit,
    onToggle: (Boolean) -> Unit
) {
    val contentAlpha = if (dest.enabled) 1f else 0.6f
    Surface(
        shape = MaterialTheme.shapes.medium,
        color = MaterialTheme.colorScheme.surfaceContainerLow,
        modifier = Modifier
            .fillMaxWidth()
            .clip(MaterialTheme.shapes.medium)
            .clickable(role = Role.Button, onClick = onClick)
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                DestinationPlatformIcon(dest.platform, dest.enabled)
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(2.dp)
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        LText(
                            dest.name,
                            style = MaterialTheme.typography.titleMedium,
                            color = MaterialTheme.colorScheme.onSurface.copy(alpha = contentAlpha),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                        if (!dest.isRealGoogle) DestinationMockTag()
                    }
                    LText(
                        dest.account.ifEmpty { "未连接账号" },
                        localize = dest.account.isEmpty(),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = contentAlpha),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
                Switch(
                    checked = dest.enabled,
                    onCheckedChange = onToggle
                )
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp)
                ) {
                    DestinationStatusDot(dest.status.color)
                    LText(
                        dest.status.label,
                        style = MaterialTheme.typography.labelMedium,
                        color = dest.status.color
                    )
                    if (dest.isQuotaNearlyFull && dest.status != DestinationStatus.QUOTA_ALMOST_FULL && dest.enabled) {
                        LText(
                            "· 配额将满",
                            style = MaterialTheme.typography.labelMedium,
                            color = DestinationStatus.QUOTA_ALMOST_FULL.color
                        )
                    }
                }
                LText(
                    "最近备份：${localize(dest.lastBackupLabel)}",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }

            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    LText(
                        if (dest.isRealGoogle) "存储方式" else "存储配额",
                        style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                    LText(
                        dest.quotaSubtitle,
                        localize = dest.isRealGoogle,
                        style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
                if (!dest.isRealGoogle && dest.totalBytes > 0L) {
                    LinearProgressIndicator(
                        progress = { dest.quotaFraction },
                        color = quotaBarColor(dest),
                        trackColor = MaterialTheme.colorScheme.surfaceContainerHighest,
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(6.dp)
                            .clip(RoundedCornerShape(3.dp))
                    )
                } else {
                    LinearProgressIndicator(
                        progress = { if (dest.enabled) 0.08f else 0f },
                        color = if (dest.enabled) dest.status.color else DestinationStatus.DISABLED.color,
                        trackColor = MaterialTheme.colorScheme.surfaceContainerHighest,
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(6.dp)
                            .clip(RoundedCornerShape(3.dp))
                    )
                }
            }
        }
    }
}

@Composable
fun AddDestinationScreen(vm: HarborViewModel) {
    val platforms = DestinationPlatform.addable
    ProductPage("添加目的地", vm) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            platforms.chunked(2).forEach { rowItems ->
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    rowItems.forEach { platform ->
                        Surface(
                            onClick = { vm.openDestinationConnect(platform) },
                            shape = MaterialTheme.shapes.medium,
                            color = MaterialTheme.colorScheme.surfaceContainerLow,
                            modifier = Modifier.weight(1f)
                        ) {
                            Column(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(16.dp),
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(10.dp)
                            ) {
                                DestinationPlatformIcon(platform, enabled = true, size = 48.dp)
                                LText(
                                    platform.displayName,
                                    style = MaterialTheme.typography.titleSmall,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                                LText(
                                    platform.authStyleShortLabel,
                                    style = MaterialTheme.typography.labelSmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                        }
                    }
                    if (rowItems.size == 1) {
                        Spacer(Modifier.weight(1f))
                    }
                }
            }
        }
    }
}

@Composable
fun ConnectDestinationScreen(vm: HarborViewModel) {
    val platform = vm.connectingPlatform
    val context = LocalContext.current
    val focus = LocalFocusManager.current
    var showGuide by rememberSaveable(platform.id) { mutableStateOf(true) }
    var account by rememberSaveable(platform.id) { mutableStateOf("") }
    var password by remember(platform.id) { mutableStateOf("") }
    var showPassword by remember(platform.id) { mutableStateOf(false) }
    var serverUrl by rememberSaveable(platform.id) { mutableStateOf(platform.defaultEndpoint) }
    var bucket by rememberSaveable(platform.id) { mutableStateOf("photos") }
    var accessKey by rememberSaveable(platform.id) { mutableStateOf("") }
    var secretKey by remember(platform.id) { mutableStateOf("") }

    ProductPage(
        platform.displayName,
        vm,
        actions = {
            IconButton(onClick = { showGuide = true }) {
                LIcon(Icons.Outlined.HelpOutline, "添加说明")
            }
        }
    ) {
        ProductSection {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(16.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(14.dp)
            ) {
                DestinationPlatformIcon(platform, enabled = true, size = 44.dp)
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    LText(platform.displayName, style = MaterialTheme.typography.titleMedium)
                    LText(
                        platform.authStyleShortLabel,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
                DestinationMockTag()
            }
        }

        when (platform.authStyle) {
            DestinationAuthStyle.QR -> {
                ProductSection("扫码授权") {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(20.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(14.dp)
                    ) {
                        Surface(
                            shape = MaterialTheme.shapes.medium,
                            color = MaterialTheme.colorScheme.surfaceContainerHigh,
                            modifier = Modifier.size(180.dp)
                        ) {
                            Box(contentAlignment = Alignment.Center) {
                                LIcon(
                                    Icons.Outlined.QrCode2,
                                    "登录二维码",
                                    tint = MaterialTheme.colorScheme.onSurface,
                                    modifier = Modifier.size(132.dp)
                                )
                            }
                        }
                        LText(
                            "打开对应客户端扫码登录",
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                        OutlinedButton(onClick = { vm.say("二维码已刷新") }) {
                            LIcon(Icons.Outlined.Refresh, null)
                            Spacer(Modifier.width(6.dp))
                            LText("刷新二维码")
                        }
                    }
                }
                ProductSection {
                    Button(
                        onClick = { vm.addMockDestination(platform) },
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(16.dp)
                    ) {
                        LText("模拟扫码并添加")
                    }
                }
            }

            DestinationAuthStyle.CREDENTIALS -> {
                ProductSection("账号登录") {
                    OutlinedTextField(
                        value = account,
                        onValueChange = { account = it },
                        label = { LText("账号或邮箱") },
                        placeholder = { LText(platform.defaultAccount, localize = false) },
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(
                            keyboardType = KeyboardType.Email,
                            autoCorrectEnabled = false,
                            imeAction = ImeAction.Next
                        ),
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp, vertical = 6.dp)
                    )
                    OutlinedTextField(
                        value = password,
                        onValueChange = { password = it },
                        label = { LText("密码") },
                        singleLine = true,
                        visualTransformation = if (showPassword) VisualTransformation.None else PasswordVisualTransformation(),
                        keyboardOptions = KeyboardOptions(
                            keyboardType = KeyboardType.Password,
                            autoCorrectEnabled = false,
                            imeAction = ImeAction.Done
                        ),
                        keyboardActions = KeyboardActions(onDone = { focus.clearFocus() }),
                        trailingIcon = {
                            IconButton(onClick = { showPassword = !showPassword }) {
                                LIcon(
                                    if (showPassword) Icons.Outlined.VisibilityOff else Icons.Outlined.Visibility,
                                    if (showPassword) "隐藏密码" else "显示密码"
                                )
                            }
                        },
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp, vertical = 6.dp)
                    )
                    Spacer(Modifier.height(6.dp))
                }
                ProductSection {
                    Button(
                        onClick = {
                            focus.clearFocus()
                            vm.addMockDestination(platform, accountInput = account)
                        },
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(16.dp)
                    ) {
                        LText("登录并添加")
                    }
                }
            }

            DestinationAuthStyle.SERVER_KEY -> {
                ProductSection("服务器连接") {
                    OutlinedTextField(
                        value = serverUrl,
                        onValueChange = { serverUrl = it },
                        label = { LText(if (platform == DestinationPlatform.S3) "端点地址" else "服务器地址") },
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(
                            keyboardType = KeyboardType.Uri,
                            autoCorrectEnabled = false,
                            imeAction = ImeAction.Next
                        ),
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp, vertical = 6.dp)
                    )
                    if (platform == DestinationPlatform.S3) {
                        OutlinedTextField(
                            value = bucket,
                            onValueChange = { bucket = it },
                            label = { LText("存储桶") },
                            singleLine = true,
                            keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, imeAction = ImeAction.Next),
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp, vertical = 6.dp)
                        )
                        OutlinedTextField(
                            value = accessKey,
                            onValueChange = { accessKey = it },
                            label = { LText("Access Key", localize = false) },
                            singleLine = true,
                            keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, imeAction = ImeAction.Next),
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp, vertical = 6.dp)
                        )
                    } else if (platform == DestinationPlatform.WEBDAV) {
                        OutlinedTextField(
                            value = account,
                            onValueChange = { account = it },
                            label = { LText("用户名") },
                            singleLine = true,
                            keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, imeAction = ImeAction.Next),
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp, vertical = 6.dp)
                        )
                    }
                    OutlinedTextField(
                        value = secretKey,
                        onValueChange = { secretKey = it },
                        label = {
                            LText(
                                when (platform) {
                                    DestinationPlatform.S3 -> "Secret Key"
                                    DestinationPlatform.IMMICH -> "API 密钥"
                                    else -> "密码或密钥"
                                },
                                localize = platform != DestinationPlatform.S3
                            )
                        },
                        singleLine = true,
                        visualTransformation = if (showPassword) VisualTransformation.None else PasswordVisualTransformation(),
                        keyboardOptions = KeyboardOptions(
                            keyboardType = KeyboardType.Password,
                            autoCorrectEnabled = false,
                            imeAction = ImeAction.Done
                        ),
                        keyboardActions = KeyboardActions(onDone = { focus.clearFocus() }),
                        trailingIcon = {
                            IconButton(onClick = { showPassword = !showPassword }) {
                                LIcon(
                                    if (showPassword) Icons.Outlined.VisibilityOff else Icons.Outlined.Visibility,
                                    if (showPassword) "隐藏密文" else "显示密文"
                                )
                            }
                        },
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp, vertical = 6.dp)
                    )
                    Spacer(Modifier.height(6.dp))
                }
                ProductSection {
                    Button(
                        onClick = {
                            focus.clearFocus()
                            val displayAccount = when (platform) {
                                DestinationPlatform.S3 -> if (bucket.isNotBlank()) "s3://${bucket.trim()}" else platform.defaultAccount
                                DestinationPlatform.WEBDAV -> account.trim().ifEmpty { serverUrl.removePrefix("https://").removePrefix("http://").substringBefore('/').ifEmpty { platform.defaultAccount } }
                                else -> serverUrl.removePrefix("https://").removePrefix("http://").substringBefore('/').ifEmpty { platform.defaultAccount }
                            }
                            vm.addMockDestination(platform, accountInput = displayAccount, endpointInput = serverUrl)
                        },
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(16.dp)
                    ) {
                        LText("连接并添加")
                    }
                }
            }
        }
    }

    if (showGuide) {
        val steps = DestinationMockData.setupGuideSteps(platform)
        AlertDialog(
            onDismissRequest = { showGuide = false },
            title = { LText("如何添加 ${localize(platform.displayName)}") },
            text = {
                Column(
                    modifier = Modifier.verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    steps.forEachIndexed { index, step ->
                        Row(
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            verticalAlignment = Alignment.Top
                        ) {
                            LText(
                                "${index + 1}.",
                                localize = false,
                                style = MaterialTheme.typography.bodyMedium,
                                color = MaterialTheme.colorScheme.primary
                            )
                            LText(
                                step,
                                style = MaterialTheme.typography.bodyMedium,
                                modifier = Modifier.weight(1f)
                            )
                        }
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = { showGuide = false }) { LText("我知道了") }
            },
            dismissButton = {
                TextButton(onClick = {
                    if (!context.openProductIntent(Intent(Intent.ACTION_VIEW, Uri.parse(DestinationMockData.DOCS_URL)))) {
                        vm.say("暂时无法打开此页面")
                    }
                }) { LText("查看文档") }
            }
        )
    }
}

@Composable
fun DestinationDetailScreen(vm: HarborViewModel, data: HarborUiData) {
    val destinations = rememberResolvedDestinations(vm, data)
    val dest = destinations.firstOrNull { it.id == vm.inspectedDestination }
    if (dest == null) {
        ProductPage("目的地详情", vm) {
            Helper("目的地不存在或已被移除。")
        }
        return
    }

    var confirmRemove by remember { mutableStateOf(false) }
    var scopePickerOpen by rememberSaveable(dest.id) { mutableStateOf(false) }
    var mediaPolicyPickerOpen by rememberSaveable(dest.id) { mutableStateOf(false) }
    var albumPickerOpen by rememberSaveable(dest.id) { mutableStateOf(false) }
    var matchModePickerOpen by rememberSaveable(dest.id) { mutableStateOf(false) }
    val overrides = remember(dest, data.settings) {
        DestinationMockData.globalOverrides(dest, data.settings)
    }
    val showSaverNotice = DestinationMockData.showsSaverCompressionNotice(dest)
    val scopeSubtitle = if (dest.isRealGoogle) {
        if (data.settings.allFolders) "全部照片" else "指定相册"
    } else {
        when (dest.scopeMode) {
            "albums" -> if (dest.selectedAlbums.isNotEmpty()) "指定相册（${dest.selectedAlbums.size} 个）" else "指定相册"
            "date_range" -> "时间范围 · ${localize(DestinationMockData.dateRangeLabel(dest.dateRange))}"
            else -> "全部照片"
        }
    }

    ProductPage(dest.name, vm) {
        ProductSection("连接状态") {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(16.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                DestinationPlatformIcon(dest.platform, dest.enabled, size = 44.dp)
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        DestinationStatusDot(dest.status.color)
                        LText(dest.status.label, style = MaterialTheme.typography.titleMedium, color = dest.status.color)
                        if (!dest.isRealGoogle) DestinationMockTag()
                    }
                    LText(
                        dest.account.ifEmpty { "未连接账号" },
                        localize = dest.account.isEmpty(),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
                Switch(
                    checked = dest.enabled,
                    onCheckedChange = { vm.toggleDestinationEnabled(dest.id, it) }
                )
            }
            if (!dest.isRealGoogle && dest.totalBytes > 0L) {
                ProductValue("存储配额", dest.quotaSubtitle, localized = false)
                LinearProgressIndicator(
                    progress = { dest.quotaFraction },
                    color = quotaBarColor(dest),
                    trackColor = MaterialTheme.colorScheme.surfaceContainerHighest,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(start = 16.dp, end = 16.dp, bottom = 10.dp)
                        .height(6.dp)
                        .clip(RoundedCornerShape(3.dp))
                )
            } else {
                ProductValue("存储方式", dest.quotaSubtitle)
            }
            ProductValue("最近备份", dest.lastBackupResult)
        }

        if (dest.isRealGoogle) {
            ProductSection("Google 账号") {
                SettingsRow(
                    title = "切换或管理账号",
                    subtitle = data.settings.account.ifEmpty { "连接 Google 账号" },
                    icon = Icons.Outlined.PersonOutline,
                    onClick = { vm.navigate("accounts") }
                )
                SettingsRow(
                    title = "登录状态与凭据",
                    subtitle = when {
                        vm.loginRequired -> "需要重新登录"
                        data.settings.account.isNotEmpty() -> "已连接"
                        else -> "未连接"
                    },
                    icon = Icons.Outlined.Key,
                    onClick = { vm.navigate("connection") }
                )
                if (data.settings.account.isNotEmpty()) {
                    ProductAction(
                        label = "检查当前账号连接",
                        icon = Icons.Outlined.VerifiedUser,
                        enabled = !vm.busy
                    ) { vm.checkAccount() }
                }
            }
        }

        ProductSection("操作") {
            SettingsRow(
                title = "立即备份",
                icon = Icons.Outlined.CloudUpload,
                enabled = if (dest.isRealGoogle) data.settings.account.isNotEmpty() && !vm.busy && vm.engineReady else dest.enabled,
                onClick = {
                    if (dest.isRealGoogle) vm.start()
                    else vm.say("已触发示例备份")
                }
            )
            SettingsRow(
                title = "拉取照片",
                subtitle = "即将推出",
                icon = Icons.Outlined.CloudDownload,
                onClick = { vm.say("拉取照片即将推出") }
            )
            SettingsRow(
                title = "重新登录",
                icon = Icons.Outlined.Refresh,
                onClick = {
                    if (dest.isRealGoogle) vm.navigate("connection")
                    else vm.reauthMockDestination(dest.id)
                }
            )
            ProductAction(
                label = "移除目的地",
                icon = Icons.Outlined.DeleteOutline,
                destructive = true
            ) { confirmRemove = true }
        }

        ProductSection(
            title = "此目的地设置",
            footer = if (dest.isRealGoogle) "当前与全局默认同步" else "仅影响此目的地"
        ) {
            SettingsRow(
                title = "备份范围",
                subtitle = scopeSubtitle,
                icon = Icons.Outlined.Folder,
                onClick = {
                    if (dest.isRealGoogle) vm.navigate("folders")
                    else scopePickerOpen = true
                },
                trailing = { DestinationRowTrailing(overrides.scope) }
            )
            SettingsRow(
                title = "媒体策略",
                subtitle = if (dest.isRealGoogle) qualityName(data.settings.quality) else DestinationMockData.mediaPolicyLabel(dest.mediaPolicy),
                icon = Icons.Outlined.Tune,
                onClick = {
                    if (dest.isRealGoogle) vm.navigate("preferences")
                    else mediaPolicyPickerOpen = true
                },
                trailing = { DestinationRowTrailing(overrides.mediaPolicy) }
            )
            if (showSaverNotice) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(start = 54.dp, end = 16.dp, bottom = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp)
                ) {
                    LIcon(
                        Icons.Outlined.Info,
                        null,
                        tint = DestinationStatus.QUOTA_ALMOST_FULL.color,
                        modifier = Modifier.size(16.dp)
                    )
                    LText(
                        "将压缩后上传，该目的地不保留原图",
                        style = MaterialTheme.typography.bodySmall,
                        color = DestinationStatus.QUOTA_ALMOST_FULL.color
                    )
                }
            }
            ToggleRow(
                title = "保留相册分类",
                subtitle = if (overrides.keepAlbumOrganization) "已单独设置" else "",
                checked = dest.keepAlbumOrganization,
                icon = Icons.Outlined.PhotoLibrary,
                enabled = if (dest.isRealGoogle) !vm.busy else true
            ) { checked ->
                if (dest.isRealGoogle) vm.setAlbumSync(checked)
                else vm.updateMockDestinationSettings(dest.id, keepAlbumOrganization = checked)
            }
            SettingsRow(
                title = "相册映射",
                subtitle = if (!dest.keepAlbumOrganization) "不分类"
                else if (dest.isRealGoogle) albumLabel(data.settings)
                else DestinationMockData.albumMappingLabel(dest.albumMapping),
                icon = Icons.Outlined.Collections,
                enabled = dest.keepAlbumOrganization,
                onClick = {
                    if (dest.isRealGoogle) vm.navigate("preferences")
                    else albumPickerOpen = true
                },
                trailing = { DestinationRowTrailing(overrides.albumMapping) }
            )
            ToggleRow(
                title = "仅通过 Wi-Fi 备份",
                subtitle = if (overrides.wifiOnly) "已单独设置" else "",
                checked = dest.wifiOnly,
                icon = Icons.Outlined.Wifi,
                enabled = if (dest.isRealGoogle) !vm.busy else true
            ) { checked ->
                if (dest.isRealGoogle) vm.setMobile(if (checked) "none" else "all")
                else vm.updateMockDestinationSettings(dest.id, wifiOnly = checked)
            }
            ToggleRow(
                title = "自动备份",
                subtitle = if (overrides.autoBackup) "已单独设置" else "",
                checked = dest.autoBackup,
                icon = Icons.Outlined.Sync,
                enabled = if (dest.isRealGoogle) !vm.busy else true
            ) { checked ->
                if (dest.isRealGoogle) {
                    if (checked && !data.settings.onboarded) vm.navigate("folders")
                    else vm.setBoolean("auto", checked)
                } else {
                    vm.updateMockDestinationSettings(dest.id, autoBackup = checked)
                }
            }
            SettingsRow(
                title = "已备份判定模式",
                subtitle = DestinationMockData.matchModeLabel(dest.matchMode),
                icon = Icons.Outlined.VerifiedUser,
                onClick = {
                    if (dest.isRealGoogle) vm.navigate("checks")
                    else matchModePickerOpen = true
                },
                trailing = { DestinationRowTrailing(overrides.matchMode) }
            )
            HorizontalDivider()
            ProductAction(
                label = "恢复跟随全局默认",
                icon = Icons.Outlined.Refresh,
                enabled = !dest.isRealGoogle && overrides.hasAny
            ) {
                vm.resetMockDestinationToGlobalDefaults(dest.id)
            }
        }

        ProductSection {
            SettingsRow(
                title = "关于此目的地",
                icon = Icons.Outlined.Info,
                onClick = { vm.showDestinationAbout(dest.id) }
            )
        }
    }

    if (confirmRemove) {
        val origin = vm.pageKey
        AlertDialog(
            onDismissRequest = { confirmRemove = false },
            title = { LText("移除此目的地？") },
            text = {
                LText(
                    if (dest.isRealGoogle) "前往账号管理可退出或移除 Google 账号，云端与本地照片均保留。"
                    else "仅移除此目的地配置，不会删除本地或云端照片。"
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmRemove = false
                        if (dest.isRealGoogle) vm.navigate("accounts")
                        else vm.removeMockDestination(dest.id, origin)
                    },
                    colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error)
                ) { LText(if (dest.isRealGoogle) "前往账号管理" else "移除") }
            },
            dismissButton = {
                TextButton(onClick = { confirmRemove = false }) { LText("取消") }
            }
        )
    }

    val deviceFolderNames = remember(data.media) {
        data.media.map { it.folderName }.filter { it.isNotBlank() }.toSet()
    }
    val albumCandidates = remember(deviceFolderNames) {
        deviceFolderNames.sorted().ifEmpty { DestinationMockData.sampleAlbums }
    }

    ProductBottomSheet("备份范围", { scopePickerOpen = false }, visible = scopePickerOpen) {
        val dismiss = sheetDismissAction()
        listOf("all" to "全部照片", "albums" to "指定相册", "date_range" to "时间范围").forEach { (key, label) ->
            Choice(label, dest.scopeMode == key) {
                if (key == "all") {
                    dismiss {
                        scopePickerOpen = false
                        vm.updateMockDestinationSettings(dest.id, scopeMode = "all")
                    }
                } else {
                    vm.updateMockDestinationSettings(dest.id, scopeMode = key)
                }
            }
        }
        if (dest.scopeMode == "albums") {
            HorizontalDivider()
            LText("选择相册", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
            albumCandidates.forEach { albumName ->
                NativeCheckRow(
                    title = albumName,
                    checked = albumName in dest.selectedAlbums,
                    localized = albumName !in deviceFolderNames
                ) { isChecked ->
                    val next = if (isChecked) dest.selectedAlbums + albumName else dest.selectedAlbums - albumName
                    vm.updateMockDestinationSettings(dest.id, scopeMode = "albums", selectedAlbums = next)
                }
            }
        } else if (dest.scopeMode == "date_range") {
            HorizontalDivider()
            LText("选择时间范围", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
            listOf("30d" to "最近 30 天", "90d" to "最近 90 天", "365d" to "最近 1 年").forEach { (rangeKey, rangeLabel) ->
                Choice(rangeLabel, dest.dateRange == rangeKey) {
                    vm.updateMockDestinationSettings(dest.id, scopeMode = "date_range", dateRange = rangeKey)
                }
            }
        }
        if (dest.scopeMode != "all") {
            Button(
                onClick = { dismiss { scopePickerOpen = false } },
                modifier = Modifier.fillMaxWidth()
            ) { LText("完成") }
        }
    }

    ProductBottomSheet("媒体策略", { mediaPolicyPickerOpen = false }, visible = mediaPolicyPickerOpen) {
        val dismiss = sheetDismissAction()
        listOf("original" to "原图", "saver" to "节省空间").forEach { (key, label) ->
            Choice(
                label = label,
                checked = dest.mediaPolicy == key,
                description = if (key == "saver") "将压缩后上传，该目的地不保留原图" else ""
            ) {
                dismiss {
                    mediaPolicyPickerOpen = false
                    vm.updateMockDestinationSettings(dest.id, mediaPolicy = key)
                }
            }
        }
    }

    ProductBottomSheet("相册映射", { albumPickerOpen = false }, visible = albumPickerOpen) {
        val dismiss = sheetDismissAction()
        listOf("folder" to "按来源文件夹", "month" to "按年月归档").forEach { (key, label) ->
            Choice(label, dest.albumMapping == key) {
                dismiss {
                    albumPickerOpen = false
                    vm.updateMockDestinationSettings(dest.id, albumMapping = key)
                }
            }
        }
    }

    ProductBottomSheet("已备份判定模式", { matchModePickerOpen = false }, visible = matchModePickerOpen) {
        val dismiss = sheetDismissAction()
        listOf(BackupPolicy.MODE_RELAXED to "宽松（默认）", BackupPolicy.MODE_STRICT to "严格").forEach { (key, label) ->
            Choice(label, dest.matchMode == key) {
                dismiss {
                    matchModePickerOpen = false
                    vm.updateMockDestinationSettings(dest.id, matchMode = key)
                }
            }
        }
    }
}

@Composable
private fun DestinationRowTrailing(overridden: Boolean) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp)
    ) {
        if (overridden) {
            LText(
                "已单独设置",
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.primary
            )
        }
        LIcon(Icons.Outlined.ChevronRight, null, modifier = Modifier.size(20.dp))
    }
}

@Composable
fun DestinationAboutScreen(vm: HarborViewModel, data: HarborUiData) {
    val destinations = rememberResolvedDestinations(vm, data)
    val dest = destinations.firstOrNull { it.id == vm.inspectedDestination }
    if (dest == null) {
        ProductPage("关于此目的地", vm) {
            Helper("目的地不存在或已被移除。")
        }
        return
    }

    ProductPage("关于此目的地", vm) {
        ProductSection("技术信息") {
            ProductValue("平台", dest.platform.displayName)
            ProductValue("协议", dest.platform.protocol, localized = false)
            ProductValue("服务端点", dest.endpoint, localized = false)
            ProductValue("认证方式", dest.platform.authMethodLabel)
            ProductValue("数据来源", if (dest.isRealGoogle) "真实连接" else "示例数据")
            ProductValue("本地标识", dest.id, localized = false)
        }
    }
}
