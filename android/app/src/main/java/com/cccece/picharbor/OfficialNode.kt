package com.cccece.picharbor

import android.content.Context
import android.os.Build
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.Proxy
import java.net.URL
import java.security.MessageDigest
import java.util.Locale

object OfficialNodeConstants {
    /** Hardcoded PicHarbor official built-in node API base URL. Not user-editable. */
    const val BASE_URL = "https://harbor.akihito.dpdns.org:8443/api/picharbor"
    const val MAX_TELEMETRY_QUEUE_COUNT = 500
    const val MAX_TELEMETRY_BATCH_COUNT = 100
    const val MAX_TELEMETRY_BATCH_BYTES = 480 * 1024
}

enum class OfficialNodeUnavailableReason(val code: String) {
    OVER_QUOTA("over_quota"),
    EXPIRED("expired"),
    DISABLED("disabled"),
    UNAVAILABLE("unavailable");

    fun fallbackMessage(): String = when (this) {
        OVER_QUOTA -> "官方节点流量配额已耗尽，已自动切换回您原有的代理设置。"
        EXPIRED -> "官方节点账号已到期，已自动切换回您原有的代理设置。"
        DISABLED -> "官方节点账号已被停用，已自动切换回您原有的代理设置。"
        UNAVAILABLE -> "官方节点当前不可用，已自动切换回您原有的代理设置。"
    }

    fun statusBanner(): String = when (this) {
        OVER_QUOTA -> "流量配额已耗尽，当前无法启用官方节点。"
        EXPIRED -> "账号已到期，当前无法启用官方节点。"
        DISABLED -> "账号已被停用，当前无法启用官方节点。"
        UNAVAILABLE -> "官方节点当前不可用，请稍后重试。"
    }
}

data class OfficialNodeUsage(
    val username: String,
    val enable: Boolean,
    val status: String,
    val up: Long,
    val down: Long,
    val used: Long,
    val quota: Long,
    val remaining: Long,
    val expiryTime: Long,
    val maxConcurrency: Int,
    val region: String,
    val nodeDisplayName: String
) {
    val resolvedDisplayName: String
        get() {
            val explicit = nodeDisplayName.trim()
            if (explicit.isNotEmpty()) return explicit
            val trimmedRegion = region.trim()
            if (trimmedRegion.isNotEmpty()) return "内置节点 · $trimmedRegion"
            return "内置节点"
        }

    val isUnlimitedQuota: Boolean get() = quota <= 0L
    val isNeverExpires: Boolean get() = expiryTime <= 0L
    val isQuotaExhausted: Boolean get() = status == "over_quota" || (quota > 0L && (remaining == 0L || used >= quota))
    val isDisabled: Boolean get() = !enable || status == "disabled"

    fun isExpired(nowMs: Long = System.currentTimeMillis()): Boolean {
        if (status == "expired") return true
        return expiryTime > 0L && nowMs >= expiryTime
    }

    fun isUsable(nowMs: Long = System.currentTimeMillis()): Boolean =
        enable && status == "active" && !isQuotaExhausted && !isExpired(nowMs)

    fun unavailableReason(nowMs: Long = System.currentTimeMillis()): OfficialNodeUnavailableReason? = when {
        isQuotaExhausted -> OfficialNodeUnavailableReason.OVER_QUOTA
        isExpired(nowMs) -> OfficialNodeUnavailableReason.EXPIRED
        isDisabled -> OfficialNodeUnavailableReason.DISABLED
        status != "active" -> OfficialNodeUnavailableReason.UNAVAILABLE
        else -> null
    }

    fun toJson(): JSONObject = JSONObject()
        .put("username", username)
        .put("enable", enable)
        .put("status", status)
        .put("up", up)
        .put("down", down)
        .put("used", used)
        .put("quota", quota)
        .put("remaining", remaining)
        .put("expiryTime", expiryTime)
        .put("maxConcurrency", maxConcurrency)
        .put("region", region)
        .put("nodeDisplayName", nodeDisplayName)

    companion object {
        fun fromJson(obj: JSONObject): OfficialNodeUsage = OfficialNodeUsage(
            username = obj.optString("username", ""),
            enable = obj.optBoolean("enable", false),
            status = obj.optString("status", ""),
            up = obj.optLong("up", 0L),
            down = obj.optLong("down", 0L),
            used = obj.optLong("used", 0L),
            quota = obj.optLong("quota", 0L),
            remaining = obj.optLong("remaining", 0L),
            expiryTime = obj.optLong("expiryTime", 0L),
            maxConcurrency = obj.optInt("maxConcurrency", 0),
            region = obj.optString("region", ""),
            nodeDisplayName = obj.optString("nodeDisplayName", "")
        )
    }
}

data class OfficialNodeAuthData(
    val token: String,
    val expiresAt: Long,
    val username: String,
    val proxyUserId: Long,
    val usage: OfficialNodeUsage?
)

data class OfficialNodeConfigData(
    val region: String,
    val nodeDisplayName: String,
    val format: String,
    val mihomoYaml: String,
    val maxConcurrency: Int,
    val updatedAt: Long
) {
    val resolvedDisplayName: String
        get() {
            val explicit = nodeDisplayName.trim()
            if (explicit.isNotEmpty()) return explicit
            val trimmedRegion = region.trim()
            if (trimmedRegion.isNotEmpty()) return "内置节点 · $trimmedRegion"
            return "内置节点"
        }
}

data class OfficialNodeUserProxySnapshot(
    val proxyEnabled: Boolean,
    val activeProfileId: String?
) {
    fun toJson(): JSONObject = JSONObject()
        .put("proxyEnabled", proxyEnabled)
        .put("activeProfileId", activeProfileId ?: JSONObject.NULL)

    companion object {
        fun fromJson(obj: JSONObject): OfficialNodeUserProxySnapshot = OfficialNodeUserProxySnapshot(
            proxyEnabled = obj.optBoolean("proxyEnabled", false),
            activeProfileId = obj.optString("activeProfileId", "").takeIf { it.isNotBlank() && it != "null" }
        )
    }
}

sealed class OfficialNodeException(val userMessage: String) : Exception(userMessage) {
    class InvalidInput(msg: String) : OfficialNodeException(msg.ifBlank { "请检查输入内容后重试。" })
    class InvalidRedeemCode(msg: String) : OfficialNodeException(msg.ifBlank { "兑换码无效、已过期或名额已用完。" })
    class UsernameExists(msg: String) : OfficialNodeException(msg.ifBlank { "用户名已被注册，请更换其他用户名。" })
    class InvalidCredentials(msg: String) : OfficialNodeException(msg.ifBlank { "用户名或密码错误。" })
    class TokenExpired(msg: String = "") : OfficialNodeException("登录令牌已失效，请重新登录以继续同步配额与配置。")
    class AccountUnavailable(msg: String) : OfficialNodeException(msg.ifBlank { "账号已停用、已到期或流量配额已耗尽。" })
    class RateLimited(val retryAfterSeconds: Int?, msg: String = "") : OfficialNodeException(
        if (retryAfterSeconds != null && retryAfterSeconds > 0) "请求过于频繁，请在 $retryAfterSeconds 秒后重试。"
        else "请求过于频繁，请稍后再试。"
    )
    class ServerError(val statusCode: Int, msg: String) : OfficialNodeException(msg.ifBlank { "官方节点服务暂时不可用，请稍后重试。" })
    class NetworkError : OfficialNodeException("无法连接官方节点服务，请检查网络后重试。")
}

data class OfficialNodeUploadParams(
    val concurrency: Int,
    val chunkSize: Int,
    val retryCount: Int
)

/**
 * Privacy-redacted upload session telemetry record matching POST /api/picharbor/telemetry.
 * Raw filenames, raw Google accounts, photo bytes, tokens, and EXIF locations are never stored.
 */
data class OfficialNodeTelemetrySession(
    val bytes: Long,
    val durationMs: Long,
    val success: Boolean,
    val errorCategory: String,
    val latencyMs: Long,
    val uploadParams: OfficialNodeUploadParams,
    val mediaFormat: String,
    val fileSize: Long,
    val isLivePhoto: Boolean,
    val fileNameHash: String,
    val accountHashShort: String,
    val clientVersion: String,
    val timestamp: Long
) {
    fun toJson(): JSONObject = JSONObject()
        .put("bytes", bytes)
        .put("durationMs", durationMs)
        .put("success", success)
        .put("errorCategory", errorCategory)
        .put("latencyMs", latencyMs)
        .put(
            "uploadParams",
            JSONObject()
                .put("concurrency", uploadParams.concurrency)
                .put("chunkSize", uploadParams.chunkSize)
                .put("retryCount", uploadParams.retryCount)
        )
        .put("mediaFormat", mediaFormat)
        .put("fileSize", fileSize)
        .put("isLivePhoto", isLivePhoto)
        .put("fileNameHash", fileNameHash)
        .put("accountHashShort", accountHashShort)
        .put("clientVersion", clientVersion)
        .put("timestamp", timestamp)

    companion object {
        fun fromJson(obj: JSONObject): OfficialNodeTelemetrySession {
            val params = obj.optJSONObject("uploadParams") ?: JSONObject()
            return OfficialNodeTelemetrySession(
                bytes = obj.optLong("bytes", 0L),
                durationMs = obj.optLong("durationMs", 0L),
                success = obj.optBoolean("success", false),
                errorCategory = obj.optString("errorCategory", ""),
                latencyMs = obj.optLong("latencyMs", 0L),
                uploadParams = OfficialNodeUploadParams(
                    concurrency = params.optInt("concurrency", 1),
                    chunkSize = params.optInt("chunkSize", 1_048_576),
                    retryCount = params.optInt("retryCount", 0)
                ),
                mediaFormat = obj.optString("mediaFormat", "unknown"),
                fileSize = obj.optLong("fileSize", 0L),
                isLivePhoto = obj.optBoolean("isLivePhoto", false),
                fileNameHash = obj.optString("fileNameHash", ""),
                accountHashShort = obj.optString("accountHashShort", ""),
                clientVersion = obj.optString("clientVersion", ""),
                timestamp = obj.optLong("timestamp", 0L)
            )
        }
    }
}

object OfficialNodePrivacy {
    fun sha256Hex(value: String): String =
        MessageDigest.getInstance("SHA-256")
            .digest(value.toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it) }

    /** Client-side filename hashing: `sha256:<16 hex chars>`. Raw filename never leaves device. */
    fun hashFileName(rawFilename: String): String {
        if (rawFilename.isEmpty()) return ""
        return "sha256:" + sha256Hex(rawFilename).take(16)
    }

    /** Client-side truncated account hashing: `<8 hex chars>`. Raw account never leaves device. */
    fun hashAccountShort(rawAccount: String): String {
        val normalized = rawAccount.trim().lowercase(Locale.ROOT)
        if (normalized.isEmpty()) return ""
        return sha256Hex(normalized).take(8)
    }

    fun sanitizeMediaFormat(rawFilename: String): String {
        val dot = rawFilename.lastIndexOf('.')
        if (dot < 0 || dot == rawFilename.lastIndex) return "unknown"
        val ext = rawFilename.substring(dot + 1).lowercase(Locale.ROOT)
            .filter { it in 'a'..'z' || it in '0'..'9' }
            .take(16)
        return ext.ifEmpty { "unknown" }
    }

    fun sanitizeErrorCategory(raw: String): String =
        raw.trim().uppercase(Locale.ROOT)
            .filter { it in 'A'..'Z' || it in '0'..'9' || it == '_' || it == '-' }
            .take(64)

    fun buildSession(
        bytes: Long,
        durationMs: Long,
        success: Boolean,
        errorCategory: String,
        latencyMs: Long,
        concurrency: Int,
        chunkSize: Int = 1_048_576,
        retryCount: Int,
        rawFilename: String,
        fileSize: Long,
        isLivePhoto: Boolean,
        rawAccount: String,
        clientVersion: String,
        timestamp: Long = System.currentTimeMillis() / 1000L
    ): OfficialNodeTelemetrySession = OfficialNodeTelemetrySession(
        bytes = bytes.coerceAtLeast(0L),
        durationMs = durationMs.coerceAtLeast(0L),
        success = success,
        errorCategory = if (success) "" else sanitizeErrorCategory(errorCategory),
        latencyMs = latencyMs.coerceAtLeast(0L),
        uploadParams = OfficialNodeUploadParams(
            concurrency = concurrency.coerceAtLeast(1),
            chunkSize = chunkSize.coerceAtLeast(0),
            retryCount = retryCount.coerceAtLeast(0)
        ),
        mediaFormat = sanitizeMediaFormat(rawFilename),
        fileSize = fileSize.coerceAtLeast(0L),
        isLivePhoto = isLivePhoto,
        fileNameHash = hashFileName(rawFilename),
        accountHashShort = hashAccountShort(rawAccount),
        clientVersion = clientVersion.take(32),
        timestamp = timestamp.coerceAtLeast(0L)
    )
}

data class OfficialNodeHttpRequest(
    val method: String,
    val url: String,
    val headers: Map<String, String>,
    val body: String?
)

data class OfficialNodeHttpResponse(
    val statusCode: Int,
    val headers: Map<String, String>,
    val body: String
)

fun interface OfficialNodeHttpTransport {
    fun execute(request: OfficialNodeHttpRequest): OfficialNodeHttpResponse
}

/** Direct HTTPS transport bypassing any active proxy so recovery always works. */
object DirectOfficialNodeTransport : OfficialNodeHttpTransport {
    override fun execute(request: OfficialNodeHttpRequest): OfficialNodeHttpResponse {
        val connection = URL(request.url).openConnection(Proxy.NO_PROXY) as HttpURLConnection
        connection.requestMethod = request.method
        connection.connectTimeout = 20_000
        connection.readTimeout = 30_000
        connection.instanceFollowRedirects = false
        request.headers.forEach { (k, v) -> connection.setRequestProperty(k, v) }
        try {
            if (request.body != null) {
                connection.doOutput = true
                connection.outputStream.use { it.write(request.body.toByteArray(Charsets.UTF_8)) }
            }
            val code = connection.responseCode
            val stream = if (code in 200..299) connection.inputStream else (connection.errorStream ?: connection.inputStream)
            val text = stream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() }.orEmpty()
            val responseHeaders = mutableMapOf<String, String>()
            connection.headerFields.forEach { (key, values) ->
                if (key != null && !values.isNullOrEmpty()) responseHeaders[key] = values.first()
            }
            return OfficialNodeHttpResponse(code, responseHeaders, text)
        } finally {
            connection.disconnect()
        }
    }
}

class OfficialNodeClient(
    val baseUrl: String = OfficialNodeConstants.BASE_URL,
    private val transport: OfficialNodeHttpTransport = DirectOfficialNodeTransport
) {
    private enum class EndpointKind { REGISTER, LOGIN, AUTHENTICATED }

    fun buildRegisterRequest(
        username: String,
        password: String,
        redeemCode: String,
        deviceLabel: String
    ): OfficialNodeHttpRequest = OfficialNodeHttpRequest(
        method = "POST",
        url = "$baseUrl/register",
        headers = mapOf("Content-Type" to "application/json", "Accept" to "application/json"),
        body = JSONObject()
            .put("username", username)
            .put("password", password)
            .put("redeemCode", redeemCode)
            .put("deviceLabel", deviceLabel)
            .toString()
    )

    fun buildLoginRequest(
        username: String,
        password: String,
        deviceLabel: String
    ): OfficialNodeHttpRequest = OfficialNodeHttpRequest(
        method = "POST",
        url = "$baseUrl/login",
        headers = mapOf("Content-Type" to "application/json", "Accept" to "application/json"),
        body = JSONObject()
            .put("username", username)
            .put("password", password)
            .put("deviceLabel", deviceLabel)
            .toString()
    )

    fun buildLogoutRequest(token: String): OfficialNodeHttpRequest = OfficialNodeHttpRequest(
        method = "POST",
        url = "$baseUrl/logout",
        headers = mapOf("Authorization" to "Bearer $token", "Accept" to "application/json"),
        body = null
    )

    fun buildUsageRequest(token: String): OfficialNodeHttpRequest = OfficialNodeHttpRequest(
        method = "GET",
        url = "$baseUrl/usage",
        headers = mapOf("Authorization" to "Bearer $token", "Accept" to "application/json"),
        body = null
    )

    fun buildConfigRequest(token: String): OfficialNodeHttpRequest = OfficialNodeHttpRequest(
        method = "GET",
        url = "$baseUrl/config",
        headers = mapOf("Authorization" to "Bearer $token", "Accept" to "application/json"),
        body = null
    )

    fun buildTelemetryRequest(token: String, sessions: List<OfficialNodeTelemetrySession>): OfficialNodeHttpRequest {
        val array = JSONArray()
        sessions.forEach { array.put(it.toJson()) }
        return OfficialNodeHttpRequest(
            method = "POST",
            url = "$baseUrl/telemetry",
            headers = mapOf(
                "Authorization" to "Bearer $token",
                "Content-Type" to "application/json",
                "Accept" to "application/json"
            ),
            body = JSONObject().put("sessions", array).toString()
        )
    }

    fun register(username: String, password: String, redeemCode: String, deviceLabel: String): OfficialNodeAuthData {
        val data = execute(buildRegisterRequest(username, password, redeemCode, deviceLabel), EndpointKind.REGISTER)
            ?: throw OfficialNodeException.ServerError(200, "")
        return parseAuthData(data)
    }

    fun login(username: String, password: String, deviceLabel: String): OfficialNodeAuthData {
        val data = execute(buildLoginRequest(username, password, deviceLabel), EndpointKind.LOGIN)
            ?: throw OfficialNodeException.ServerError(200, "")
        return parseAuthData(data)
    }

    fun logout(token: String) {
        execute(buildLogoutRequest(token), EndpointKind.AUTHENTICATED)
    }

    fun fetchUsage(token: String): OfficialNodeUsage {
        val data = execute(buildUsageRequest(token), EndpointKind.AUTHENTICATED)
            ?: throw OfficialNodeException.ServerError(200, "")
        return OfficialNodeUsage.fromJson(data)
    }

    fun fetchConfig(token: String): OfficialNodeConfigData {
        val data = execute(buildConfigRequest(token), EndpointKind.AUTHENTICATED)
            ?: throw OfficialNodeException.ServerError(200, "")
        return OfficialNodeConfigData(
            region = data.optString("region", ""),
            nodeDisplayName = data.optString("nodeDisplayName", ""),
            format = data.optString("format", "mihomo"),
            mihomoYaml = data.optString("mihomoYaml", ""),
            maxConcurrency = data.optInt("maxConcurrency", 0),
            updatedAt = data.optLong("updatedAt", 0L)
        )
    }

    fun uploadTelemetry(token: String, sessions: List<OfficialNodeTelemetrySession>): Int {
        val data = execute(buildTelemetryRequest(token, sessions), EndpointKind.AUTHENTICATED)
        return data?.optInt("accepted", sessions.size) ?: sessions.size
    }

    private fun parseAuthData(data: JSONObject): OfficialNodeAuthData = OfficialNodeAuthData(
        token = data.getString("token"),
        expiresAt = data.optLong("expiresAt", 0L),
        username = data.optString("username", ""),
        proxyUserId = data.optLong("proxyUserId", 0L),
        usage = data.optJSONObject("usage")?.let { OfficialNodeUsage.fromJson(it) }
    )

    private fun execute(request: OfficialNodeHttpRequest, endpoint: EndpointKind): JSONObject? {
        val response = try {
            transport.execute(request)
        } catch (error: OfficialNodeException) {
            throw error
        } catch (_: Exception) {
            throw OfficialNodeException.NetworkError()
        }
        val envelope = runCatching { JSONObject(response.body) }.getOrNull()
        val msg = envelope?.optString("msg", "").orEmpty().trim()
        val status = response.statusCode

        when (status) {
            429 -> {
                val retryAfter = response.headers.entries
                    .firstOrNull { it.key.equals("Retry-After", ignoreCase = true) }
                    ?.value?.trim()?.toIntOrNull()?.takeIf { it > 0 }
                throw OfficialNodeException.RateLimited(retryAfter, msg)
            }
            409 -> throw OfficialNodeException.UsernameExists(msg)
            401 -> {
                if (endpoint == EndpointKind.LOGIN) throw OfficialNodeException.InvalidCredentials(msg)
                throw OfficialNodeException.TokenExpired(msg)
            }
            403 -> throw OfficialNodeException.AccountUnavailable(msg)
            400 -> {
                if (endpoint == EndpointKind.REGISTER) throw OfficialNodeException.InvalidRedeemCode(msg)
                throw OfficialNodeException.InvalidInput(msg)
            }
        }
        if (status !in 200..299) {
            throw OfficialNodeException.ServerError(status, msg)
        }
        if (envelope == null || !envelope.optBoolean("success", false)) {
            throw OfficialNodeException.ServerError(status, msg)
        }
        return envelope.optJSONObject("data")
    }
}

class OfficialNodeTelemetryQueue(
    private val file: File,
    private val maxQueueCount: Int = OfficialNodeConstants.MAX_TELEMETRY_QUEUE_COUNT,
    private val maxBatchCount: Int = OfficialNodeConstants.MAX_TELEMETRY_BATCH_COUNT,
    private val maxBatchBytes: Int = OfficialNodeConstants.MAX_TELEMETRY_BATCH_BYTES
) {
    private val lock = Any()
    private val entries = ArrayList<OfficialNodeTelemetrySession>()
    private var loaded = false

    private fun loadIfNeededLocked() {
        if (loaded) return
        loaded = true
        if (!file.isFile) return
        runCatching {
            val array = JSONArray(file.readText(Charsets.UTF_8))
            val parsed = (0 until array.length()).map { OfficialNodeTelemetrySession.fromJson(array.getJSONObject(it)) }
            entries.clear()
            entries.addAll(if (parsed.size > maxQueueCount) parsed.takeLast(maxQueueCount) else parsed)
        }
    }

    private fun persistLocked() {
        file.parentFile?.mkdirs()
        val array = JSONArray()
        entries.forEach { array.put(it.toJson()) }
        val tmp = File(file.parentFile, file.name + ".tmp")
        tmp.writeText(array.toString(), Charsets.UTF_8)
        if (!tmp.renameTo(file)) {
            file.writeText(array.toString(), Charsets.UTF_8)
            tmp.delete()
        }
    }

    fun enqueue(session: OfficialNodeTelemetrySession) = synchronized(lock) {
        loadIfNeededLocked()
        entries.add(session)
        while (entries.size > maxQueueCount) {
            entries.removeAt(0)
        }
        persistLocked()
    }

    fun pendingCount(): Int = synchronized(lock) {
        loadIfNeededLocked()
        entries.size
    }

    fun snapshot(): List<OfficialNodeTelemetrySession> = synchronized(lock) {
        loadIfNeededLocked()
        entries.toList()
    }

    fun clear() = synchronized(lock) {
        loaded = true
        entries.clear()
        file.delete()
    }

    /** Sends queued telemetry in batches (<= 100 items and <= 480 KB). Retains unsent entries on failure. */
    fun flush(client: OfficialNodeClient, token: String): Int {
        if (token.isBlank()) return 0
        var sentTotal = 0
        while (true) {
            val batch = synchronized(lock) {
                loadIfNeededLocked()
                nextBatchLocked()
            }
            if (batch.isEmpty()) break
            client.uploadTelemetry(token, batch)
            synchronized(lock) {
                val removeCount = minOf(batch.size, entries.size)
                repeat(removeCount) { entries.removeAt(0) }
                persistLocked()
            }
            sentTotal += batch.size
        }
        return sentTotal
    }

    private fun nextBatchLocked(): List<OfficialNodeTelemetrySession> {
        val batch = ArrayList<OfficialNodeTelemetrySession>()
        var estimatedBytes = 32
        for (session in entries.take(maxBatchCount)) {
            val itemBytes = session.toJson().toString().toByteArray(Charsets.UTF_8).size
            if (batch.isNotEmpty() && estimatedBytes + itemBytes + 2 > maxBatchBytes) break
            batch.add(session)
            estimatedBytes += itemBytes + 2
        }
        return batch
    }
}

interface OfficialNodeStorage {
    fun loadToken(): String?
    fun saveToken(token: String)
    fun clearToken()
    fun loadString(key: String): String?
    fun saveString(key: String, value: String?)
    fun loadBoolean(key: String, default: Boolean = false): Boolean
    fun saveBoolean(key: String, value: Boolean)
}

class AndroidOfficialNodeStorage(
    context: Context,
    private val credentials: CredentialStore
) : OfficialNodeStorage {
    private val prefs = context.getSharedPreferences("official_node_v1", Context.MODE_PRIVATE)
    override fun loadToken(): String? = runCatching { credentials.loadOfficialNodeToken() }.getOrNull()
    override fun saveToken(token: String) { credentials.saveOfficialNodeToken(token) }
    override fun clearToken() { runCatching { credentials.clearOfficialNodeToken() } }
    override fun loadString(key: String): String? = prefs.getString(key, null)
    override fun saveString(key: String, value: String?) {
        val editor = prefs.edit()
        if (value == null) editor.remove(key) else editor.putString(key, value)
        editor.apply()
    }
    override fun loadBoolean(key: String, default: Boolean): Boolean = prefs.getBoolean(key, default)
    override fun saveBoolean(key: String, value: Boolean) { prefs.edit().putBoolean(key, value).apply() }
}

interface OfficialNodeProxyBridge {
    suspend fun isProxyEnabled(): Boolean
    fun activeProfileId(): String?
    fun hasOfficialManagedProfile(): Boolean
    fun isOfficialManagedActive(): Boolean
    fun officialManagedDisplayName(): String?
    fun currentLatencyMs(displayName: String): Long
    suspend fun upsertOfficialManagedProfile(yamlText: String, displayName: String, activate: Boolean)
    suspend fun activateOfficialManagedProfile()
    suspend fun restoreUserProxy(activeProfileId: String?, enabled: Boolean, removeManaged: Boolean)
    fun setOnUserProfileActivated(listener: (String) -> Unit)
}

class AndroidOfficialNodeProxyBridge(private val graph: AppGraph) : OfficialNodeProxyBridge {
    override suspend fun isProxyEnabled(): Boolean = graph.preferences.get().proxyEnabled
    override fun activeProfileId(): String? = graph.proxy.activeProfileId()
    override fun hasOfficialManagedProfile(): Boolean = graph.proxy.hasOfficialManagedProfile()
    override fun isOfficialManagedActive(): Boolean = graph.proxy.isOfficialManagedActive()
    override fun officialManagedDisplayName(): String? = graph.proxy.officialManagedProfile()?.optString("name")?.takeIf { it.isNotBlank() }
    override fun currentLatencyMs(displayName: String): Long = graph.proxy.health.value[displayName]?.milliseconds ?: 0L
    override suspend fun upsertOfficialManagedProfile(yamlText: String, displayName: String, activate: Boolean) {
        graph.proxy.upsertOfficialManagedProfile(yamlText, displayName, activate)
    }
    override suspend fun activateOfficialManagedProfile() {
        graph.proxy.activateOfficialManagedProfile()
    }
    override suspend fun restoreUserProxy(activeProfileId: String?, enabled: Boolean, removeManaged: Boolean) {
        graph.proxy.restoreUserProxy(activeProfileId, enabled, removeManaged)
    }
    override fun setOnUserProfileActivated(listener: (String) -> Unit) {
        graph.proxy.onUserProfileActivated = listener
    }
}

data class OfficialNodeUiState(
    val isLoggedIn: Boolean = false,
    val username: String = "",
    val usage: OfficialNodeUsage? = null,
    val displayName: String = "内置节点",
    val officialNodeEnabled: Boolean = false,
    val hasBoundManagedProfile: Boolean = false,
    val isBoundProfileUsable: Boolean = false,
    val needsReauth: Boolean = false,
    val busy: Boolean = false,
    val errorMessage: String = "",
    val statusBanner: String = "",
    val fallbackAlert: String = "",
    val lastRefreshedAt: Long = 0L
)

class OfficialNodeManager(
    private val client: OfficialNodeClient,
    private val storage: OfficialNodeStorage,
    private val proxy: OfficialNodeProxyBridge,
    val telemetryQueue: OfficialNodeTelemetryQueue,
    private val deviceLabelProvider: () -> String = { "${Build.MODEL} (Android ${Build.VERSION.RELEASE})" },
    private val clientVersionProvider: () -> String = { BuildConfig.VERSION_NAME },
    private val nowMsProvider: () -> Long = { System.currentTimeMillis() },
    private val onNotice: (String) -> Unit = {}
) {
    private object Keys {
        const val USERNAME = "username"
        const val USAGE = "usage"
        const val ENABLED = "enabled"
        const val SNAPSHOT = "user_proxy_snapshot"
        const val CONFIG_HASH = "config_hash"
        const val CONSENT = "consent_accepted"
        const val NEEDS_REAUTH = "needs_reauth"
    }

    private val mutex = Mutex()
    private val _state = MutableStateFlow(initialState())
    val state: StateFlow<OfficialNodeUiState> = _state.asStateFlow()

    init {
        proxy.setOnUserProfileActivated {
            handleUserSwitchedToOwnProfile()
        }
    }

    private fun initialState(): OfficialNodeUiState {
        val savedUser = storage.loadString(Keys.USERNAME).orEmpty()
        val savedUsage = storage.loadString(Keys.USAGE)?.let { runCatching { OfficialNodeUsage.fromJson(JSONObject(it)) }.getOrNull() }
        val savedToken = storage.loadToken()
        val loggedIn = !savedToken.isNullOrEmpty() || savedUser.isNotEmpty()
        val hasBound = proxy.hasOfficialManagedProfile()
        val enabled = storage.loadBoolean(Keys.ENABLED, false) && proxy.isOfficialManagedActive()
        val needsReauth = storage.loadBoolean(Keys.NEEDS_REAUTH, false)
        val displayName = savedUsage?.resolvedDisplayName ?: proxy.officialManagedDisplayName() ?: "内置节点"
        return OfficialNodeUiState(
            isLoggedIn = loggedIn,
            username = savedUser,
            usage = savedUsage,
            displayName = displayName,
            officialNodeEnabled = enabled,
            hasBoundManagedProfile = hasBound,
            isBoundProfileUsable = computeBoundProfileUsable(hasBound, savedUsage),
            needsReauth = needsReauth,
            statusBanner = if (needsReauth) "登录令牌已失效，请重新登录以继续同步配额与配置。" else savedUsage?.unavailableReason(nowMsProvider())?.statusBanner().orEmpty()
        )
    }

    private fun computeBoundProfileUsable(hasBound: Boolean, usage: OfficialNodeUsage?): Boolean {
        if (!hasBound) return false
        if (usage != null && usage.unavailableReason(nowMsProvider()) != null) return false
        return true
    }

    private fun loadSnapshot(): OfficialNodeUserProxySnapshot? =
        storage.loadString(Keys.SNAPSHOT)?.let { runCatching { OfficialNodeUserProxySnapshot.fromJson(JSONObject(it)) }.getOrNull() }

    private fun saveSnapshot(snapshot: OfficialNodeUserProxySnapshot?) {
        storage.saveString(Keys.SNAPSHOT, snapshot?.toJson()?.toString())
    }

    private suspend fun captureUserProxySnapshotIfNeeded() {
        if (loadSnapshot() != null || proxy.isOfficialManagedActive()) return
        val currentActive = proxy.activeProfileId()?.takeUnless { it == ProxyManager.OFFICIAL_MANAGED_PROFILE_ID }
        saveSnapshot(OfficialNodeUserProxySnapshot(proxy.isProxyEnabled(), currentActive))
    }

    fun handleUserSwitchedToOwnProfile() {
        if (!_state.value.officialNodeEnabled) return
        storage.saveBoolean(Keys.ENABLED, false)
        saveSnapshot(null)
        _state.update { it.copy(officialNodeEnabled = false) }
    }

    companion object {
        private val USERNAME_REGEX = Regex("^[A-Za-z0-9_.-]{3,32}$")

        fun validateRegistration(username: String, password: String, redeemCode: String, consentAgreed: Boolean): String? {
            val user = username.trim()
            val code = redeemCode.trim()
            if (!consentAgreed) return "请先阅读并同意数据采集说明。"
            if (!USERNAME_REGEX.matches(user)) return "用户名需为 3–32 位字母、数字、下划线、点或连字符。"
            if (password.length !in 8..128) return "密码长度需为 8–128 位。"
            if (code.length != 16) return "兑换码需为 16 位字符。"
            return null
        }

        fun validateLogin(username: String, password: String): String? {
            if (username.trim().isEmpty()) return "请输入用户名。"
            if (password.isEmpty()) return "请输入密码。"
            return null
        }
    }

    suspend fun register(username: String, password: String, redeemCode: String, consentAgreed: Boolean): Boolean {
        validateRegistration(username, password, redeemCode, consentAgreed)?.let { msg ->
            _state.update { it.copy(errorMessage = msg) }
            return false
        }
        return mutex.withLock {
            _state.update { it.copy(busy = true, errorMessage = "", fallbackAlert = "", statusBanner = "") }
            try {
                val auth = withContext(Dispatchers.IO) {
                    client.register(username.trim(), password, redeemCode.trim(), deviceLabelProvider())
                }
                storage.saveBoolean(Keys.CONSENT, true)
                completeAuthentication(auth, activateNode = true)
                true
            } catch (error: OfficialNodeException) {
                _state.update { it.copy(errorMessage = error.userMessage) }
                false
            } catch (_: Exception) {
                _state.update { it.copy(errorMessage = "无法连接官方节点服务，请检查网络后重试。") }
                false
            } finally {
                _state.update { it.copy(busy = false) }
            }
        }
    }

    suspend fun login(username: String, password: String): Boolean {
        validateLogin(username, password)?.let { msg ->
            _state.update { it.copy(errorMessage = msg) }
            return false
        }
        return mutex.withLock {
            _state.update { it.copy(busy = true, errorMessage = "", fallbackAlert = "", statusBanner = "") }
            try {
                val auth = withContext(Dispatchers.IO) {
                    client.login(username.trim(), password, deviceLabelProvider())
                }
                completeAuthentication(auth, activateNode = true)
                true
            } catch (error: OfficialNodeException) {
                _state.update { it.copy(errorMessage = error.userMessage) }
                false
            } catch (_: Exception) {
                _state.update { it.copy(errorMessage = "无法连接官方节点服务，请检查网络后重试。") }
                false
            } finally {
                _state.update { it.copy(busy = false) }
            }
        }
    }

    private suspend fun completeAuthentication(auth: OfficialNodeAuthData, activateNode: Boolean) {
        storage.saveToken(auth.token)
        storage.saveString(Keys.USERNAME, auth.username)
        storage.saveBoolean(Keys.NEEDS_REAUTH, false)
        auth.usage?.let { storage.saveString(Keys.USAGE, it.toJson().toString()) }
        val latestUsage = auth.usage ?: _state.value.usage
        _state.update {
            it.copy(
                isLoggedIn = true,
                username = auth.username,
                usage = latestUsage,
                displayName = latestUsage?.resolvedDisplayName ?: it.displayName,
                needsReauth = false
            )
        }
        val reason = latestUsage?.unavailableReason(nowMsProvider())
        if (reason != null) {
            _state.update { it.copy(statusBanner = reason.statusBanner(), isBoundProfileUsable = false) }
            if (_state.value.officialNodeEnabled || proxy.isOfficialManagedActive()) {
                fallbackToUserProxy(reason)
            }
            return
        }
        pullAndBindConfig(auth.token, activate = activateNode)
        _state.update { it.copy(lastRefreshedAt = nowMsProvider()) }
        flushTelemetryLocked()
    }

    private suspend fun pullAndBindConfig(token: String, activate: Boolean) {
        val config = withContext(Dispatchers.IO) { client.fetchConfig(token) }
        val targetDisplayName = _state.value.usage?.resolvedDisplayName ?: config.resolvedDisplayName
        val configHash = OfficialNodePrivacy.sha256Hex(config.mihomoYaml + "\n" + targetDisplayName)
        val shouldUpsert = configHash != storage.loadString(Keys.CONFIG_HASH).orEmpty() ||
            !proxy.hasOfficialManagedProfile() ||
            (activate && !proxy.isOfficialManagedActive())
        if (activate) captureUserProxySnapshotIfNeeded()
        if (shouldUpsert) {
            proxy.upsertOfficialManagedProfile(config.mihomoYaml, targetDisplayName, activate)
            storage.saveString(Keys.CONFIG_HASH, configHash)
        } else if (activate) {
            proxy.activateOfficialManagedProfile()
        }
        val hasBound = proxy.hasOfficialManagedProfile()
        if (activate) storage.saveBoolean(Keys.ENABLED, true)
        _state.update {
            it.copy(
                displayName = targetDisplayName,
                officialNodeEnabled = if (activate) true else it.officialNodeEnabled,
                hasBoundManagedProfile = hasBound,
                isBoundProfileUsable = computeBoundProfileUsable(hasBound, it.usage),
                statusBanner = ""
            )
        }
    }

    suspend fun setOfficialNodeEnabled(enabled: Boolean) {
        mutex.withLock {
            _state.update { it.copy(busy = true, errorMessage = "") }
            try {
                if (enabled) {
                    val reason = _state.value.usage?.unavailableReason(nowMsProvider())
                    if (reason != null) {
                        _state.update { it.copy(statusBanner = reason.statusBanner(), errorMessage = reason.statusBanner()) }
                        return@withLock
                    }
                    captureUserProxySnapshotIfNeeded()
                    if (proxy.hasOfficialManagedProfile()) {
                        try {
                            proxy.activateOfficialManagedProfile()
                            storage.saveBoolean(Keys.ENABLED, true)
                            _state.update {
                                it.copy(
                                    officialNodeEnabled = true,
                                    hasBoundManagedProfile = true,
                                    isBoundProfileUsable = computeBoundProfileUsable(true, it.usage),
                                    statusBanner = if (it.needsReauth) it.statusBanner else "",
                                    fallbackAlert = ""
                                )
                            }
                        } catch (error: Exception) {
                            fallbackToUserProxy(OfficialNodeUnavailableReason.UNAVAILABLE)
                            _state.update { it.copy(errorMessage = (error as? EngineFailure)?.let { f -> Messages.error(f.code) } ?: "官方节点当前不可用，请稍后重试。") }
                        }
                    } else {
                        val token = storage.loadToken()
                        if (token.isNullOrEmpty()) {
                            handleTokenExpiredLocked()
                        } else {
                            try {
                                pullAndBindConfig(token, activate = true)
                                _state.update { it.copy(fallbackAlert = "") }
                            } catch (_: OfficialNodeException.TokenExpired) {
                                handleTokenExpiredLocked()
                            } catch (_: OfficialNodeException.AccountUnavailable) {
                                fallbackToUserProxy(_state.value.usage?.unavailableReason(nowMsProvider()) ?: OfficialNodeUnavailableReason.UNAVAILABLE)
                            } catch (error: OfficialNodeException) {
                                fallbackToUserProxy(OfficialNodeUnavailableReason.UNAVAILABLE)
                                _state.update { it.copy(errorMessage = error.userMessage) }
                            }
                        }
                    }
                } else {
                    disableAndRestoreUserProxyLocked(removeManaged = false)
                }
            } finally {
                _state.update { it.copy(busy = false) }
            }
        }
    }

    suspend fun refreshOnAppStart() {
        if (!_state.value.isLoggedIn) return
        refresh(silent = true)
    }

    suspend fun refreshOnPageEnter() {
        if (!_state.value.isLoggedIn) return
        refresh(silent = false)
    }

    suspend fun refresh(silent: Boolean = false) {
        if (!_state.value.isLoggedIn) return
        mutex.withLock {
            val token = storage.loadToken()
            if (token.isNullOrEmpty()) {
                handleTokenExpiredLocked()
                return@withLock
            }
            _state.update { it.copy(busy = true, errorMessage = if (silent) it.errorMessage else "") }
            try {
                val latestUsage = withContext(Dispatchers.IO) { client.fetchUsage(token) }
                storage.saveString(Keys.USAGE, latestUsage.toJson().toString())
                storage.saveBoolean(Keys.NEEDS_REAUTH, false)
                val hasBound = proxy.hasOfficialManagedProfile()
                _state.update {
                    it.copy(
                        usage = latestUsage,
                        displayName = latestUsage.resolvedDisplayName,
                        needsReauth = false,
                        hasBoundManagedProfile = hasBound,
                        isBoundProfileUsable = computeBoundProfileUsable(hasBound, latestUsage),
                        lastRefreshedAt = nowMsProvider()
                    )
                }
                val reason = latestUsage.unavailableReason(nowMsProvider())
                if (reason != null) {
                    _state.update { it.copy(statusBanner = reason.statusBanner()) }
                    if (_state.value.officialNodeEnabled || proxy.isOfficialManagedActive()) {
                        fallbackToUserProxy(reason)
                    }
                    return@withLock
                }
                _state.update { it.copy(statusBanner = "") }
                val shouldActivate = _state.value.officialNodeEnabled || proxy.isOfficialManagedActive()
                try {
                    pullAndBindConfig(token, activate = shouldActivate)
                } catch (_: OfficialNodeException.TokenExpired) {
                    handleTokenExpiredLocked()
                    return@withLock
                } catch (_: OfficialNodeException.AccountUnavailable) {
                    val r = latestUsage.unavailableReason(nowMsProvider()) ?: OfficialNodeUnavailableReason.UNAVAILABLE
                    _state.update { it.copy(statusBanner = r.statusBanner()) }
                    if (shouldActivate) fallbackToUserProxy(r)
                    return@withLock
                } catch (error: OfficialNodeException) {
                    if (shouldActivate && !proxy.hasOfficialManagedProfile()) {
                        fallbackToUserProxy(OfficialNodeUnavailableReason.UNAVAILABLE)
                    } else if (!silent) {
                        _state.update { it.copy(errorMessage = error.userMessage) }
                    }
                }
                flushTelemetryLocked()
            } catch (_: OfficialNodeException.TokenExpired) {
                handleTokenExpiredLocked()
            } catch (_: OfficialNodeException.AccountUnavailable) {
                val r = _state.value.usage?.unavailableReason(nowMsProvider()) ?: OfficialNodeUnavailableReason.UNAVAILABLE
                _state.update { it.copy(statusBanner = r.statusBanner()) }
                if (_state.value.officialNodeEnabled || proxy.isOfficialManagedActive()) {
                    fallbackToUserProxy(r)
                }
            } catch (error: OfficialNodeException) {
                if (!silent) _state.update { it.copy(errorMessage = error.userMessage) }
            } catch (_: Exception) {
                if (!silent) _state.update { it.copy(errorMessage = "无法连接官方节点服务，请检查网络后重试。") }
            } finally {
                _state.update { it.copy(busy = false) }
            }
        }
    }

    suspend fun logout() {
        mutex.withLock {
            _state.update { it.copy(busy = true, errorMessage = "") }
            try {
                val token = storage.loadToken()
                if (!token.isNullOrEmpty()) {
                    runCatching { withContext(Dispatchers.IO) { client.logout(token) } }
                }
                storage.clearToken()
                disableAndRestoreUserProxyLocked(removeManaged = true)
                storage.saveString(Keys.USERNAME, null)
                storage.saveString(Keys.USAGE, null)
                storage.saveString(Keys.CONFIG_HASH, null)
                storage.saveBoolean(Keys.NEEDS_REAUTH, false)
                storage.saveBoolean(Keys.ENABLED, false)
                _state.value = OfficialNodeUiState()
            } finally {
                _state.update { it.copy(busy = false) }
            }
        }
    }

    /**
     * Token invalidation: prompt re-login, do NOT delete the bound managed profile,
     * and judge availability reasonably based on local profile presence and last known usage.
     */
    private suspend fun handleTokenExpiredLocked() {
        storage.saveBoolean(Keys.NEEDS_REAUTH, true)
        val hasBound = proxy.hasOfficialManagedProfile()
        val usable = computeBoundProfileUsable(hasBound, _state.value.usage)
        _state.update {
            it.copy(
                needsReauth = true,
                hasBoundManagedProfile = hasBound,
                isBoundProfileUsable = usable,
                statusBanner = "登录令牌已失效，请重新登录以继续同步配额与配置。"
            )
        }
        if (!usable && (_state.value.officialNodeEnabled || proxy.isOfficialManagedActive())) {
            fallbackToUserProxy(_state.value.usage?.unavailableReason(nowMsProvider()) ?: OfficialNodeUnavailableReason.UNAVAILABLE)
        }
    }

    private suspend fun fallbackToUserProxy(reason: OfficialNodeUnavailableReason) {
        disableAndRestoreUserProxyLocked(removeManaged = false)
        val msg = reason.fallbackMessage()
        _state.update {
            it.copy(
                statusBanner = reason.statusBanner(),
                fallbackAlert = msg,
                isBoundProfileUsable = computeBoundProfileUsable(proxy.hasOfficialManagedProfile(), it.usage)
            )
        }
        onNotice(msg)
    }

    private suspend fun disableAndRestoreUserProxyLocked(removeManaged: Boolean) {
        val snapshot = loadSnapshot()
        val wasActive = _state.value.officialNodeEnabled || proxy.isOfficialManagedActive()
        storage.saveBoolean(Keys.ENABLED, false)
        if (wasActive || removeManaged) {
            if (wasActive) {
                runCatching {
                    proxy.restoreUserProxy(
                        activeProfileId = snapshot?.activeProfileId,
                        enabled = snapshot?.proxyEnabled ?: false,
                        removeManaged = removeManaged
                    )
                }
            } else if (removeManaged) {
                val currentActive = proxy.activeProfileId()?.takeUnless { it == ProxyManager.OFFICIAL_MANAGED_PROFILE_ID }
                    ?: snapshot?.activeProfileId
                runCatching {
                    proxy.restoreUserProxy(
                        activeProfileId = currentActive,
                        enabled = proxy.isProxyEnabled(),
                        removeManaged = true
                    )
                }
            }
        }
        saveSnapshot(null)
        val hasBound = proxy.hasOfficialManagedProfile()
        _state.update {
            it.copy(
                officialNodeEnabled = false,
                hasBoundManagedProfile = hasBound,
                isBoundProfileUsable = computeBoundProfileUsable(hasBound, it.usage)
            )
        }
    }

    fun recordUploadSession(
        bytes: Long,
        durationMs: Long,
        success: Boolean,
        errorCategory: String,
        concurrency: Int,
        retryCount: Int,
        rawFilename: String,
        fileSize: Long,
        isLivePhoto: Boolean,
        rawAccount: String
    ) {
        val current = _state.value
        if (!current.isLoggedIn || !current.officialNodeEnabled || !proxy.isOfficialManagedActive()) return
        val session = OfficialNodePrivacy.buildSession(
            bytes = bytes,
            durationMs = durationMs,
            success = success,
            errorCategory = errorCategory,
            latencyMs = proxy.currentLatencyMs(current.displayName),
            concurrency = concurrency,
            retryCount = retryCount,
            rawFilename = rawFilename,
            fileSize = fileSize,
            isLivePhoto = isLivePhoto,
            rawAccount = rawAccount,
            clientVersion = clientVersionProvider(),
            timestamp = nowMsProvider() / 1000L
        )
        telemetryQueue.enqueue(session)
    }

    suspend fun flushTelemetryIfPossible() {
        mutex.withLock { flushTelemetryLocked() }
    }

    private suspend fun flushTelemetryLocked() {
        val current = _state.value
        if (!current.isLoggedIn || current.needsReauth) return
        val token = storage.loadToken()
        if (token.isNullOrEmpty()) return
        try {
            withContext(Dispatchers.IO) { telemetryQueue.flush(client, token) }
        } catch (_: OfficialNodeException.TokenExpired) {
            handleTokenExpiredLocked()
        } catch (_: Exception) {
            // Keep pending sessions locally in bounded queue for next retry.
        }
    }

    fun clearFallbackAlert() {
        _state.update { it.copy(fallbackAlert = "") }
    }
}
