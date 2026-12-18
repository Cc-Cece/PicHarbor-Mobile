package com.cccece.picharbor

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector

enum class DestinationAuthStyle {
    QR,
    CREDENTIALS,
    SERVER_KEY
}

enum class DestinationPlatform(
    val id: String,
    val displayName: String,
    val authStyle: DestinationAuthStyle,
    val icon: ImageVector,
    val accentColor: Color,
    val protocol: String,
    val defaultEndpoint: String,
    val authMethodLabel: String,
    val defaultAccount: String,
    val defaultTotalBytes: Long
) {
    GOOGLE_PHOTOS(
        id = "google_photos",
        displayName = "Google 相册",
        authStyle = DestinationAuthStyle.CREDENTIALS,
        icon = Icons.Outlined.PhotoLibrary,
        accentColor = Color(0xFF1A73E8),
        protocol = "Google Photos API (gpmc)",
        defaultEndpoint = "photos.google.com",
        authMethodLabel = "Google 账号凭据",
        defaultAccount = "",
        defaultTotalBytes = 0L
    ),
    ALIYUN_DRIVE(
        id = "aliyun_drive",
        displayName = "阿里云盘",
        authStyle = DestinationAuthStyle.QR,
        icon = Icons.Outlined.CloudCircle,
        accentColor = Color(0xFF5B6EF5),
        protocol = "OpenAPI v2",
        defaultEndpoint = "openapi.alipan.com",
        authMethodLabel = "扫码授权",
        defaultAccount = "lin***@example.com",
        defaultTotalBytes = 2L * 1024 * 1024 * 1024 * 1024
    ),
    QUARK_DRIVE(
        id = "quark_drive",
        displayName = "夸克网盘",
        authStyle = DestinationAuthStyle.QR,
        icon = Icons.Outlined.Bolt,
        accentColor = Color(0xFF007AFF),
        protocol = "Quark Drive API",
        defaultEndpoint = "drive.quark.cn",
        authMethodLabel = "扫码授权",
        defaultAccount = "138****6210",
        defaultTotalBytes = 1L * 1024 * 1024 * 1024 * 1024
    ),
    BAIDU_PAN(
        id = "baidu_pan",
        displayName = "百度网盘",
        authStyle = DestinationAuthStyle.CREDENTIALS,
        icon = Icons.Outlined.CloudQueue,
        accentColor = Color(0xFF2932E1),
        protocol = "Baidu Netdisk API",
        defaultEndpoint = "pan.baidu.com",
        authMethodLabel = "账号密码",
        defaultAccount = "harbor_user",
        defaultTotalBytes = 2L * 1024 * 1024 * 1024 * 1024
    ),
    WEBDAV(
        id = "webdav",
        displayName = "WebDAV",
        authStyle = DestinationAuthStyle.SERVER_KEY,
        icon = Icons.Outlined.Dns,
        accentColor = Color(0xFF00897B),
        protocol = "WebDAV (RFC 4918)",
        defaultEndpoint = "https://dav.example.com/photos",
        authMethodLabel = "服务器地址与密钥",
        defaultAccount = "dav.example.com",
        defaultTotalBytes = 500L * 1024 * 1024 * 1024
    ),
    S3(
        id = "s3",
        displayName = "S3",
        authStyle = DestinationAuthStyle.SERVER_KEY,
        icon = Icons.Outlined.Storage,
        accentColor = Color(0xFFE65100),
        protocol = "S3 Compatible",
        defaultEndpoint = "https://s3.example.com",
        authMethodLabel = "Access Key",
        defaultAccount = "s3://photos-bucket",
        defaultTotalBytes = 1L * 1024 * 1024 * 1024 * 1024
    ),
    IMMICH(
        id = "immich",
        displayName = "Immich",
        authStyle = DestinationAuthStyle.SERVER_KEY,
        icon = Icons.Outlined.Collections,
        accentColor = Color(0xFF4250AF),
        protocol = "Immich REST API",
        defaultEndpoint = "https://immich.home.local",
        authMethodLabel = "API 密钥",
        defaultAccount = "home@nas.local",
        defaultTotalBytes = 1L * 1024 * 1024 * 1024 * 1024
    ),
    ONEDRIVE(
        id = "onedrive",
        displayName = "OneDrive",
        authStyle = DestinationAuthStyle.CREDENTIALS,
        icon = Icons.Outlined.CloudDone,
        accentColor = Color(0xFF0078D4),
        protocol = "Microsoft Graph",
        defaultEndpoint = "graph.microsoft.com",
        authMethodLabel = "账号密码",
        defaultAccount = "photos@outlook.com",
        defaultTotalBytes = 1L * 1024 * 1024 * 1024 * 1024
    );

    val authStyleShortLabel: String
        get() = when (authStyle) {
            DestinationAuthStyle.QR -> "扫码登录"
            DestinationAuthStyle.CREDENTIALS -> "账号登录"
            DestinationAuthStyle.SERVER_KEY -> "服务器连接"
        }

    companion object {
        val addable: List<DestinationPlatform> = listOf(
            ALIYUN_DRIVE,
            QUARK_DRIVE,
            BAIDU_PAN,
            WEBDAV,
            S3,
            IMMICH,
            ONEDRIVE
        )

        fun fromId(id: String): DestinationPlatform =
            entries.firstOrNull { it.id == id } ?: ALIYUN_DRIVE
    }
}

enum class DestinationStatus(val label: String, val color: Color) {
    HEALTHY("正常", Color(0xFF1B7F46)),
    REAUTH_REQUIRED("需重新登录", Color(0xFFD48806)),
    QUOTA_ALMOST_FULL("配额将满", Color(0xFFD48806)),
    DISABLED("未启用", Color(0xFF8E8E93)),
    FAILED("备份失败", Color(0xFFD32F2F));

    val isWarning: Boolean get() = this == REAUTH_REQUIRED || this == QUOTA_ALMOST_FULL
}

enum class PhotoMultiBackupState {
    ALL_BACKED,
    PARTIAL,
    NOT_BACKED
}

data class MockDestination(
    val id: String,
    val platform: DestinationPlatform,
    val account: String,
    val baseStatus: DestinationStatus,
    val enabled: Boolean,
    val usedBytes: Long,
    val totalBytes: Long,
    val lastBackupLabel: String,
    val lastBackupResult: String,
    val endpoint: String = platform.defaultEndpoint,
    val scopeMode: String = "all",
    val albumMapping: String = "folder",
    val wifiOnly: Boolean = true,
    val coveragePermille: Int = 650
) {
    val effectiveStatus: DestinationStatus
        get() = if (!enabled) DestinationStatus.DISABLED else baseStatus
}

data class ResolvedDestination(
    val id: String,
    val platform: DestinationPlatform,
    val name: String,
    val account: String,
    val isRealGoogle: Boolean,
    val enabled: Boolean,
    val status: DestinationStatus,
    val usedBytes: Long,
    val totalBytes: Long,
    val quotaSubtitle: String,
    val lastBackupLabel: String,
    val lastBackupResult: String,
    val endpoint: String,
    val scopeMode: String,
    val albumMapping: String,
    val wifiOnly: Boolean,
    val coveragePermille: Int
) {
    val quotaFraction: Float
        get() = if (totalBytes > 0L) (usedBytes.toDouble() / totalBytes.toDouble()).toFloat().coerceIn(0f, 1f) else 0f

    val isQuotaNearlyFull: Boolean
        get() = totalBytes > 0L && quotaFraction >= 0.85f
}

data class MultiBackupSummary(
    val allBacked: Int,
    val partial: Int,
    val notBacked: Int,
    val perDestinationBacked: Map<String, Int>
)

object DestinationMockData {
    const val GOOGLE_ID = "google_photos"
    private const val GB = 1024L * 1024L * 1024L

    fun defaultMocks(): List<MockDestination> = listOf(
        MockDestination(
            id = "mock_aliyun",
            platform = DestinationPlatform.ALIYUN_DRIVE,
            account = "lin***@example.com",
            baseStatus = DestinationStatus.HEALTHY,
            enabled = true,
            usedBytes = 186L * GB,
            totalBytes = 2048L * GB,
            lastBackupLabel = "今天 14:20",
            lastBackupResult = "今天 14:20 · 已完成",
            coveragePermille = 700
        ),
        MockDestination(
            id = "mock_immich",
            platform = DestinationPlatform.IMMICH,
            account = "home@nas.local",
            baseStatus = DestinationStatus.REAUTH_REQUIRED,
            enabled = true,
            usedBytes = 920L * GB,
            totalBytes = 1024L * GB,
            lastBackupLabel = "昨天 22:10",
            lastBackupResult = "昨天 22:10 · 需重新登录",
            coveragePermille = 450
        ),
        MockDestination(
            id = "mock_quark",
            platform = DestinationPlatform.QUARK_DRIVE,
            account = "138****6210",
            baseStatus = DestinationStatus.HEALTHY,
            enabled = false,
            usedBytes = 42L * GB,
            totalBytes = 1024L * GB,
            lastBackupLabel = "3 天前",
            lastBackupResult = "3 天前 · 已停用",
            coveragePermille = 300
        )
    )

    fun resolve(
        data: HarborUiData,
        loginRequired: Boolean,
        googleEnabled: Boolean,
        mocks: List<MockDestination>,
        googleLastBackupLabel: String
    ): List<ResolvedDestination> {
        val connected = data.settings.account.isNotEmpty()
        val googleStatus = when {
            !connected -> DestinationStatus.DISABLED
            !googleEnabled -> DestinationStatus.DISABLED
            loginRequired || data.latestJob?.state == "auth_required" -> DestinationStatus.REAUTH_REQUIRED
            data.latestJob?.state == "needs_attention" -> DestinationStatus.FAILED
            else -> DestinationStatus.HEALTHY
        }
        val googleResult = when {
            !connected -> "未连接账号"
            data.activeJob.isNotEmpty() -> "正在备份"
            data.latestJob?.state == "needs_attention" -> "有项目需要处理"
            data.latestJob?.state == "auth_required" -> "需重新登录"
            googleLastBackupLabel.isNotEmpty() -> googleLastBackupLabel
            data.doneCount > 0 -> "已备份 ${data.doneCount} 项"
            else -> "暂无备份记录"
        }
        val google = ResolvedDestination(
            id = GOOGLE_ID,
            platform = DestinationPlatform.GOOGLE_PHOTOS,
            name = DestinationPlatform.GOOGLE_PHOTOS.displayName,
            account = data.settings.account,
            isRealGoogle = true,
            enabled = connected && googleEnabled,
            status = googleStatus,
            usedBytes = 0L,
            totalBytes = 0L,
            quotaSubtitle = if (connected) qualityName(data.settings.quality) else "未连接",
            lastBackupLabel = googleLastBackupLabel.ifEmpty { "暂无" },
            lastBackupResult = googleResult,
            endpoint = DestinationPlatform.GOOGLE_PHOTOS.defaultEndpoint,
            scopeMode = if (data.settings.allFolders) "all" else "custom",
            albumMapping = data.settings.albumMode,
            wifiOnly = data.settings.wifi,
            coveragePermille = 1000
        )
        val resolvedMocks = mocks.map { mock ->
            ResolvedDestination(
                id = mock.id,
                platform = mock.platform,
                name = mock.platform.displayName,
                account = mock.account,
                isRealGoogle = false,
                enabled = mock.enabled,
                status = mock.effectiveStatus,
                usedBytes = mock.usedBytes,
                totalBytes = mock.totalBytes,
                quotaSubtitle = "${formatStorageSize(mock.usedBytes)} / ${formatStorageSize(mock.totalBytes)}",
                lastBackupLabel = mock.lastBackupLabel,
                lastBackupResult = mock.lastBackupResult,
                endpoint = mock.endpoint,
                scopeMode = mock.scopeMode,
                albumMapping = mock.albumMapping,
                wifiOnly = mock.wifiOnly,
                coveragePermille = mock.coveragePermille
            )
        }
        return listOf(google) + resolvedMocks
    }

    fun isBackedForDestination(dest: ResolvedDestination, media: MediaEntry, data: HarborUiData): Boolean {
        if (dest.isRealGoogle) return data.backed(media)
        if (!dest.enabled) return false
        val bucket = stableBucket("${dest.id}:${media.id}")
        return bucket < dest.coveragePermille
    }

    fun activeDestinations(destinations: List<ResolvedDestination>): List<ResolvedDestination> {
        val enabled = destinations.filter { it.enabled }
        return if (enabled.isNotEmpty()) enabled else destinations.take(1)
    }

    fun photoState(
        media: MediaEntry,
        data: HarborUiData,
        destinations: List<ResolvedDestination>
    ): PhotoMultiBackupState {
        val active = activeDestinations(destinations)
        if (active.isEmpty()) return PhotoMultiBackupState.NOT_BACKED
        val backedCount = active.count { isBackedForDestination(it, media, data) }
        return when {
            backedCount == 0 -> PhotoMultiBackupState.NOT_BACKED
            backedCount >= active.size -> PhotoMultiBackupState.ALL_BACKED
            else -> PhotoMultiBackupState.PARTIAL
        }
    }

    fun summarize(data: HarborUiData, destinations: List<ResolvedDestination>): MultiBackupSummary {
        var allBacked = 0
        var partial = 0
        var notBacked = 0
        val perDest = destinations.associate { it.id to 0 }.toMutableMap()
        val active = activeDestinations(destinations)

        for (media in data.logicalMedia) {
            var activeBacked = 0
            for (dest in destinations) {
                val backed = isBackedForDestination(dest, media, data)
                if (backed) {
                    perDest[dest.id] = (perDest[dest.id] ?: 0) + 1
                }
                if (dest in active && backed) {
                    activeBacked++
                }
            }
            when {
                active.isEmpty() || activeBacked == 0 -> notBacked++
                activeBacked >= active.size -> allBacked++
                else -> partial++
            }
        }
        return MultiBackupSummary(allBacked, partial, notBacked, perDest)
    }

    fun matchesGalleryFilter(
        media: MediaEntry,
        data: HarborUiData,
        destinations: List<ResolvedDestination>,
        selectedDestIds: Set<String>,
        statusFilter: String
    ): Boolean {
        if (destinations.size <= 1) {
            val backed = data.backed(media)
            return when (statusFilter) {
                "uploaded" -> backed
                "pending" -> !backed
                else -> true
            }
        }
        val selectedDests = if (selectedDestIds.isEmpty()) emptyList() else destinations.filter { it.id in selectedDestIds }
        if (selectedDests.isEmpty()) {
            val state = photoState(media, data, destinations)
            return when (statusFilter) {
                "uploaded" -> state == PhotoMultiBackupState.ALL_BACKED
                "partial" -> state == PhotoMultiBackupState.PARTIAL
                "pending" -> state == PhotoMultiBackupState.NOT_BACKED
                else -> true
            }
        }
        val backedSelected = selectedDests.count { isBackedForDestination(it, media, data) }
        return when (statusFilter) {
            "uploaded" -> backedSelected == selectedDests.size
            "partial" -> {
                if (selectedDests.size > 1) backedSelected in 1 until selectedDests.size
                else backedSelected == 1 && photoState(media, data, destinations) == PhotoMultiBackupState.PARTIAL
            }
            "pending" -> backedSelected == 0
            else -> backedSelected > 0
        }
    }

    fun settingsSummary(destinations: List<ResolvedDestination>, googleAccount: String): String {
        if (destinations.size <= 1) {
            return if (googleAccount.isNotEmpty()) "1 个目的地 · $googleAccount" else "1 个目的地 · 未连接"
        }
        val total = destinations.size
        val failed = destinations.count { it.status == DestinationStatus.FAILED }
        val reauth = destinations.count { it.status == DestinationStatus.REAUTH_REQUIRED }
        val quotaWarn = destinations.count { it.status == DestinationStatus.QUOTA_ALMOST_FULL || (it.enabled && it.isQuotaNearlyFull) }
        return when {
            failed > 0 -> "$total 个目的地 · $failed 个异常"
            reauth > 0 -> "$total 个目的地 · $reauth 个需重新登录"
            quotaWarn > 0 -> "$total 个目的地 · $quotaWarn 个配额将满"
            else -> "$total 个目的地 · 全部正常"
        }
    }

    fun scopeLabel(scopeMode: String): String = when (scopeMode) {
        "camera" -> "仅相机"
        "custom" -> "自定义文件夹"
        else -> "全部可访问项目"
    }

    fun albumMappingLabel(mapping: String): String = when (mapping) {
        "month" -> "按年月归档"
        "none" -> "不分类"
        else -> "按来源文件夹"
    }

    fun formatStorageSize(bytes: Long): String {
        val tb = 1024.0 * 1024.0 * 1024.0 * 1024.0
        val gb = 1024.0 * 1024.0 * 1024.0
        return when {
            bytes >= tb -> {
                val value = bytes / tb
                if (value == value.toLong().toDouble()) "${value.toLong()} TB" else "%.1f TB".format(java.util.Locale.ROOT, value)
            }
            bytes >= gb -> {
                val value = bytes / gb
                if (value == value.toLong().toDouble()) "${value.toLong()} GB" else "%.1f GB".format(java.util.Locale.ROOT, value)
            }
            else -> formatSize(bytes)
        }
    }

    internal fun stableBucket(key: String): Int {
        var h = 2166136261u
        for (ch in key) {
            h = (h xor ch.code.toUInt()) * 16777619u
        }
        return (h % 1000u).toInt()
    }
}
