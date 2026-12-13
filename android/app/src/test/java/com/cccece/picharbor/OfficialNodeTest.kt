package com.cccece.picharbor

import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.io.File

class OfficialNodeTest {
    private class MemoryStorage : OfficialNodeStorage {
        var token: String? = null
        val strings = mutableMapOf<String, String>()
        val booleans = mutableMapOf<String, Boolean>()
        override fun loadToken(): String? = token
        override fun saveToken(token: String) { this.token = token }
        override fun clearToken() { token = null }
        override fun loadString(key: String): String? = strings[key]
        override fun saveString(key: String, value: String?) {
            if (value == null) strings.remove(key) else strings[key] = value
        }
        override fun loadBoolean(key: String, default: Boolean): Boolean = booleans[key] ?: default
        override fun saveBoolean(key: String, value: Boolean) { booleans[key] = value }
    }

    private class FakeProxyBridge(
        var enabled: Boolean = false,
        var activeId: String? = null,
        val userProfileIds: MutableSet<String> = mutableSetOf()
    ) : OfficialNodeProxyBridge {
        var managedYaml: String? = null
        var managedDisplayName: String? = null
        var listener: ((String) -> Unit)? = null

        override suspend fun isProxyEnabled(): Boolean = enabled
        override fun activeProfileId(): String? = activeId
        override fun hasOfficialManagedProfile(): Boolean = managedYaml != null
        override fun isOfficialManagedActive(): Boolean =
            activeId == ProxyManager.OFFICIAL_MANAGED_PROFILE_ID && managedYaml != null
        override fun officialManagedDisplayName(): String? = managedDisplayName
        override fun currentLatencyMs(displayName: String): Long = 88L
        override suspend fun upsertOfficialManagedProfile(yamlText: String, displayName: String, activate: Boolean) {
            managedYaml = yamlText
            managedDisplayName = displayName
            if (activate) {
                activeId = ProxyManager.OFFICIAL_MANAGED_PROFILE_ID
                enabled = true
            }
        }
        override suspend fun activateOfficialManagedProfile() {
            require(managedYaml != null)
            activeId = ProxyManager.OFFICIAL_MANAGED_PROFILE_ID
            enabled = true
        }
        override suspend fun restoreUserProxy(activeProfileId: String?, enabled: Boolean, removeManaged: Boolean) {
            if (removeManaged) {
                managedYaml = null
                managedDisplayName = null
            }
            val valid = activeProfileId?.takeIf { it in userProfileIds }
            activeId = valid
            this.enabled = if (valid != null) enabled else false
        }
        override fun setOnUserProfileActivated(listener: (String) -> Unit) {
            this.listener = listener
        }
        fun simulateUserActivate(id: String) {
            activeId = id
            listener?.invoke(id)
        }
    }

    private fun usageJson(
        status: String = "active",
        enable: Boolean = true,
        used: Long = 125_829_120L,
        quota: Long = 32_212_254_720L,
        remaining: Long = 32_086_425_600L,
        expiryTime: Long = 1_799_739_200_000L,
        region: String = "韩国",
        nodeDisplayName: String = "内置节点 · 韩国"
    ): JSONObject = JSONObject()
        .put("username", "alice_01")
        .put("enable", enable)
        .put("status", status)
        .put("up", 104_857_600L)
        .put("down", 20_971_520L)
        .put("used", used)
        .put("quota", quota)
        .put("remaining", remaining)
        .put("expiryTime", expiryTime)
        .put("maxConcurrency", 0)
        .put("region", region)
        .put("nodeDisplayName", nodeDisplayName)

    @Test fun registerAndLoginRequestsMatchServerContract() {
        val client = OfficialNodeClient()
        assertEquals("https://harbor.akihito.dpdns.org:8443/api/picharbor", client.baseUrl)

        val reg = client.buildRegisterRequest("alice_01", "StrongPassword123", "AbCdEfGh12345678", "Pixel 9")
        assertEquals("POST", reg.method)
        assertEquals("https://harbor.akihito.dpdns.org:8443/api/picharbor/register", reg.url)
        val regJson = JSONObject(reg.body!!)
        assertEquals("alice_01", regJson.getString("username"))
        assertEquals("StrongPassword123", regJson.getString("password"))
        assertEquals("AbCdEfGh12345678", regJson.getString("redeemCode"))
        assertEquals("Pixel 9", regJson.getString("deviceLabel"))

        val login = client.buildLoginRequest("alice_01", "StrongPassword123", "Pixel 9")
        assertEquals("POST", login.method)
        assertEquals("https://harbor.akihito.dpdns.org:8443/api/picharbor/login", login.url)
        val loginJson = JSONObject(login.body!!)
        assertEquals("alice_01", loginJson.getString("username"))
        assertFalse(loginJson.has("redeemCode"))
    }

    @Test fun errorHandlingCoversInvalidCodeDuplicateUsernameRateLimitAndExpiredToken() {
        // 400 invalid redeem code
        val badCode = OfficialNodeClient(transport = {
            OfficialNodeHttpResponse(400, emptyMap(), JSONObject().put("success", false).put("msg", "兑换码无效").toString())
        })
        try {
            badCode.register("alice_01", "StrongPassword123", "0000000000000000", "Pixel 9")
            fail("Expected InvalidRedeemCode")
        } catch (e: OfficialNodeException.InvalidRedeemCode) {
            assertEquals("兑换码无效", e.userMessage)
        }

        // 409 username duplicate
        val duplicate = OfficialNodeClient(transport = {
            OfficialNodeHttpResponse(409, emptyMap(), JSONObject().put("success", false).put("msg", "用户名已存在").toString())
        })
        try {
            duplicate.register("alice_01", "StrongPassword123", "AbCdEfGh12345678", "Pixel 9")
            fail("Expected UsernameExists")
        } catch (e: OfficialNodeException.UsernameExists) {
            assertEquals("用户名已存在", e.userMessage)
        }

        // 429 rate limited with Retry-After
        val limited = OfficialNodeClient(transport = {
            OfficialNodeHttpResponse(429, mapOf("Retry-After" to "90"), JSONObject().put("success", false).put("msg", "限频").toString())
        })
        try {
            limited.login("alice_01", "StrongPassword123", "Pixel 9")
            fail("Expected RateLimited")
        } catch (e: OfficialNodeException.RateLimited) {
            assertEquals(90, e.retryAfterSeconds)
            assertTrue(e.userMessage.contains("90"))
        }

        // 401 token expired on authenticated endpoint
        val expired = OfficialNodeClient(transport = { req ->
            assertEquals("Bearer ph_old", req.headers["Authorization"])
            OfficialNodeHttpResponse(401, emptyMap(), JSONObject().put("success", false).put("msg", "未授权").toString())
        })
        try {
            expired.fetchUsage("ph_old")
            fail("Expected TokenExpired")
        } catch (_: OfficialNodeException.TokenExpired) {
            // expected
        }
    }

    @Test fun usageParsingAndRegionDisplay() {
        val client = OfficialNodeClient(transport = {
            OfficialNodeHttpResponse(
                200,
                emptyMap(),
                JSONObject().put("success", true).put("msg", "").put("data", usageJson(region = "韩国", nodeDisplayName = "内置节点 · 韩国")).toString()
            )
        })
        val usage = client.fetchUsage("ph_ok")
        assertEquals("alice_01", usage.username)
        assertEquals("韩国", usage.region)
        assertEquals("内置节点 · 韩国", usage.resolvedDisplayName)
        assertTrue(usage.isUsable(1_790_000_000_000L))
        assertFalse(usage.isUnlimitedQuota)
        assertFalse(usage.isNeverExpires)

        val fallback = OfficialNodeUsage.fromJson(usageJson(quota = 0L, remaining = -1L, expiryTime = 0L, region = "新加坡", nodeDisplayName = ""))
        assertTrue(fallback.isUnlimitedQuota)
        assertTrue(fallback.isNeverExpires)
        assertEquals("测试节点 · 新加坡", fallback.resolvedDisplayName)
    }

    @Test fun telemetryRedactsRawFilenameAndAccountAndBoundsQueue() {
        val rawFilename = "PXL_2026_PRIVATE_HOME_GPS.HEIC"
        val rawAccount = "Private.User@Gmail.com"
        val session = OfficialNodePrivacy.buildSession(
            bytes = 4_194_304L,
            durationMs = 2350L,
            success = true,
            errorCategory = "",
            latencyMs = 92L,
            concurrency = 3,
            chunkSize = 1_048_576,
            retryCount = 0,
            rawFilename = rawFilename,
            fileSize = 4_194_304L,
            isLivePhoto = true,
            rawAccount = rawAccount,
            clientVersion = "2.0.3",
            timestamp = 1_797_148_000L
        )
        assertEquals("heic", session.mediaFormat)
        assertTrue(session.isLivePhoto)
        assertTrue(session.fileNameHash.startsWith("sha256:"))
        assertEquals("sha256:".length + 16, session.fileNameHash.length)
        assertEquals(8, session.accountHashShort.length)

        val client = OfficialNodeClient()
        val req = client.buildTelemetryRequest("ph_secret_token", listOf(session))
        val body = req.body!!
        assertFalse("Raw filename must never appear in telemetry payload", body.contains(rawFilename))
        assertFalse("Partial raw filename must never appear", body.contains("PRIVATE_HOME"))
        assertFalse("Raw account must never appear in telemetry payload", body.contains(rawAccount))
        assertFalse("Lowercased raw account must never appear", body.contains("private.user@gmail.com"))
        assertFalse("Bearer token must never appear in telemetry body", body.contains("ph_secret_token"))
        assertTrue(body.contains(session.fileNameHash))
        assertTrue(body.contains(session.accountHashShort))

        // Bounded local retry queue
        val tempFile = File.createTempFile("official-telemetry", ".json")
        tempFile.deleteOnExit()
        tempFile.delete()
        val queue = OfficialNodeTelemetryQueue(tempFile, maxQueueCount = 3, maxBatchCount = 2)
        for (i in 0 until 5) {
            queue.enqueue(
                OfficialNodePrivacy.buildSession(
                    bytes = (i + 1).toLong(), durationMs = 10L, success = true, errorCategory = "", latencyMs = 10L,
                    concurrency = 1, retryCount = 0, rawFilename = "img_$i.jpg", fileSize = (i + 1).toLong(),
                    isLivePhoto = false, rawAccount = rawAccount, clientVersion = "2.0.3", timestamp = 1000L + i
                )
            )
        }
        assertEquals(3, queue.pendingCount())
        assertEquals(listOf(1002L, 1003L, 1004L), queue.snapshot().map { it.timestamp })

        // Failed flush retains queue
        val failingClient = OfficialNodeClient(transport = { throw RuntimeException("offline") })
        try {
            queue.flush(failingClient, "ph_ok")
            fail("Expected NetworkError")
        } catch (_: OfficialNodeException.NetworkError) {
            // expected
        }
        assertEquals(3, queue.pendingCount())

        // Successful batch flush sends 2 then 1
        val batchSizes = mutableListOf<Int>()
        val okClient = OfficialNodeClient(transport = { r ->
            val count = JSONObject(r.body!!).getJSONArray("sessions").length()
            batchSizes.add(count)
            OfficialNodeHttpResponse(200, emptyMap(), JSONObject().put("success", true).put("data", JSONObject().put("accepted", count)).toString())
        })
        assertEquals(3, queue.flush(okClient, "ph_ok"))
        assertEquals(listOf(2, 1), batchSizes)
        assertEquals(0, queue.pendingCount())
    }

    @Test fun configPullManagedProfileCoexistenceTokenExpiryAndQuotaExhaustionFallback() = runBlocking {
        val storage = MemoryStorage()
        val proxy = FakeProxyBridge(enabled = true, activeId = "user-sub-1", userProfileIds = mutableSetOf("user-sub-1"))
        val notices = mutableListOf<String>()

        var currentUsage = usageJson(status = "active", region = "韩国", nodeDisplayName = "内置节点 · 韩国")
        var currentYaml = "proxies:\n  - name: raw-kr\n    type: vless\n    server: 198.51.100.1\n    port: 443\n"
        var usageStatus = 200

        val client = OfficialNodeClient(transport = { req ->
            when {
                req.url.endsWith("/register") -> OfficialNodeHttpResponse(
                    200,
                    emptyMap(),
                    JSONObject().put("success", true).put(
                        "data",
                        JSONObject()
                            .put("token", "ph_token_1")
                            .put("expiresAt", 1_804_923_200_000L)
                            .put("username", "alice_01")
                            .put("proxyUserId", 12L)
                            .put("usage", currentUsage)
                    ).toString()
                )
                req.url.endsWith("/usage") -> if (usageStatus != 200) {
                    OfficialNodeHttpResponse(usageStatus, emptyMap(), JSONObject().put("success", false).put("msg", "令牌失效").toString())
                } else {
                    OfficialNodeHttpResponse(200, emptyMap(), JSONObject().put("success", true).put("data", currentUsage).toString())
                }
                req.url.endsWith("/config") -> OfficialNodeHttpResponse(
                    200,
                    emptyMap(),
                    JSONObject().put("success", true).put(
                        "data",
                        JSONObject()
                            .put("region", currentUsage.getString("region"))
                            .put("nodeDisplayName", currentUsage.getString("nodeDisplayName"))
                            .put("format", "mihomo")
                            .put("mihomoYaml", currentYaml)
                            .put("maxConcurrency", 0)
                            .put("updatedAt", 1_797_148_000L)
                    ).toString()
                )
                else -> OfficialNodeHttpResponse(200, emptyMap(), JSONObject().put("success", true).toString())
            }
        })

        val tempQueue = File.createTempFile("mgr-telemetry", ".json")
        tempQueue.deleteOnExit()
        tempQueue.delete()

        val manager = OfficialNodeManager(
            client = client,
            storage = storage,
            proxy = proxy,
            telemetryQueue = OfficialNodeTelemetryQueue(tempQueue),
            deviceLabelProvider = { "Pixel 9" },
            clientVersionProvider = { "2.0.3" },
            nowMsProvider = { 1_790_000_000_000L },
            onNotice = { notices.add(it) }
        )

        // Registration blocked without consent
        assertFalse(manager.register("alice_01", "StrongPassword123", "AbCdEfGh12345678", consentAgreed = false))

        // Register pulls config and activates managed profile
        assertTrue(manager.register("alice_01", "StrongPassword123", "AbCdEfGh12345678", consentAgreed = true))
        assertEquals("ph_token_1", storage.token)
        assertEquals(ProxyManager.OFFICIAL_MANAGED_PROFILE_ID, proxy.activeId)
        assertTrue(proxy.enabled)
        assertEquals("内置节点 · 韩国", manager.state.value.displayName)
        assertEquals("内置节点 · 韩国", proxy.managedDisplayName)

        // Region update refreshes display name automatically
        currentUsage = usageJson(status = "active", region = "日本", nodeDisplayName = "内置节点 · 日本")
        currentYaml = "proxies:\n  - name: raw-jp\n    type: vless\n    server: 198.51.100.2\n    port: 443\n"
        manager.refresh()
        assertEquals("内置节点 · 日本", manager.state.value.displayName)
        assertEquals("内置节点 · 日本", proxy.managedDisplayName)

        // Token expiry prompts re-login WITHOUT clearing bound managed profile
        usageStatus = 401
        manager.refresh()
        assertTrue(manager.state.value.needsReauth)
        assertTrue(proxy.hasOfficialManagedProfile())
        assertTrue(manager.state.value.isBoundProfileUsable)
        assertTrue(manager.state.value.officialNodeEnabled)

        // User switches to own profile -> official node deactivates, account stays logged in
        proxy.simulateUserActivate("user-sub-1")
        assertFalse(manager.state.value.officialNodeEnabled)
        assertTrue(manager.state.value.isLoggedIn)

        // User switches back to official node -> restores official managed profile
        usageStatus = 200
        manager.setOfficialNodeEnabled(true)
        assertTrue(manager.state.value.officialNodeEnabled)
        assertEquals(ProxyManager.OFFICIAL_MANAGED_PROFILE_ID, proxy.activeId)

        // Quota exhaustion falls back explicitly to user's original proxy setting
        currentUsage = usageJson(status = "over_quota", used = 32_212_254_720L, quota = 32_212_254_720L, remaining = 0L)
        manager.refresh()
        assertFalse(manager.state.value.officialNodeEnabled)
        assertEquals("user-sub-1", proxy.activeId)
        assertTrue(proxy.enabled)
        assertTrue(manager.state.value.fallbackAlert.isNotEmpty())
        assertTrue(notices.isNotEmpty())
    }

    @Test
    fun loginWebViewProxyRuleParsingAndStatusMessaging() {
        val local = LoginWebViewProxy.parseRule("http://127.0.0.1:24500")
        assertNotNull(local)
        assertEquals("http://127.0.0.1:24500", local!!.proxyRule)
        assertEquals("127.0.0.1", local.host)
        assertEquals(24500, local.port)
        assertNull(local.username)

        val auth = LoginWebViewProxy.parseRule("http://alice:s%3Aecret@10.0.0.2:8080")
        assertNotNull(auth)
        assertEquals("http://10.0.0.2:8080", auth!!.proxyRule)
        assertEquals("10.0.0.2", auth.host)
        assertEquals(8080, auth.port)
        assertEquals("alice", auth.username)
        assertEquals("s:ecret", auth.password)

        assertNull(LoginWebViewProxy.parseRule(""))
        assertNull(LoginWebViewProxy.parseRule("ftp://127.0.0.1:21"))
        assertNull(LoginWebViewProxy.parseRule("http://127.0.0.1"))

        assertTrue(LoginWebViewProxy.isProxied(LoginWebViewProxy.Status.PROXIED_OFFICIAL))
        assertTrue(LoginWebViewProxy.isProxied(LoginWebViewProxy.Status.PROXIED_USER))
        assertTrue(LoginWebViewProxy.isWarning(LoginWebViewProxy.Status.DIRECT_PROXY_FAILED))
        assertTrue(LoginWebViewProxy.isWarning(LoginWebViewProxy.Status.DIRECT_UNSUPPORTED))
        assertFalse(LoginWebViewProxy.isWarning(LoginWebViewProxy.Status.DIRECT_DISABLED))
        assertTrue(LoginWebViewProxy.bannerMessage(LoginWebViewProxy.Status.DIRECT_DISABLED).isNotEmpty())
        assertTrue(LoginWebViewProxy.bannerMessage(LoginWebViewProxy.Status.DIRECT_PROXY_FAILED).isNotEmpty())
        assertTrue(LoginWebViewProxy.bannerMessage(LoginWebViewProxy.Status.DIRECT_UNSUPPORTED).isNotEmpty())
    }
}
