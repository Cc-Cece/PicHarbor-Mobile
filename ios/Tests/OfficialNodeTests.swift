import XCTest
@testable import PicHarbor

final class OfficialNodeTests: XCTestCase {
    private func makeResponse(url: URL, status: Int, headers: [String: String] = [:], body: [String: Any]) throws -> (Data, HTTPURLResponse) {
        let data = try JSONSerialization.data(withJSONObject: body)
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        return (data, response)
    }

    private func sampleMihomoJSON(name: String = "raw-internal-server") throws -> String {
        let doc: [String: Any] = [
            "proxies": [
                [
                    "name": name,
                    "type": "socks5",
                    "server": "198.51.100.10",
                    "port": 443,
                    "uuid": "11111111-2222-3333-4444-555555555555",
                ]
            ]
        ]
        return String(decoding: try JSONSerialization.data(withJSONObject: doc), as: UTF8.self)
    }

    private func sampleUsageJSON(
        status: String = "active",
        enable: Bool = true,
        used: Int64 = 125_829_120,
        quota: Int64 = 32_212_254_720,
        remaining: Int64 = 32_086_425_600,
        expiryTime: Int64 = 1_799_739_200_000,
        region: String = "韩国",
        nodeDisplayName: String = "内置节点 · 韩国"
    ) -> [String: Any] {
        [
            "username": "alice_01",
            "enable": enable,
            "status": status,
            "up": 104_857_600,
            "down": 20_971_520,
            "used": used,
            "quota": quota,
            "remaining": remaining,
            "expiryTime": expiryTime,
            "maxConcurrency": 0,
            "region": region,
            "nodeDisplayName": nodeDisplayName,
        ]
    }

    func testRegisterAndLoginRequestConstruction() throws {
        let client = OfficialNodeClient()
        XCTAssertEqual(client.baseURL.absoluteString, "https://harbor.akihito.dpdns.org:8443/api/picharbor")

        let registerReq = try client.makeRegisterRequest(
            username: "alice_01",
            password: "StrongPassword123",
            redeemCode: "AbCdEfGh12345678",
            deviceLabel: "iPhone 15 Pro"
        )
        XCTAssertEqual(registerReq.httpMethod, "POST")
        XCTAssertEqual(registerReq.url?.absoluteString, "https://harbor.akihito.dpdns.org:8443/api/picharbor/register")
        XCTAssertEqual(registerReq.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let regBody = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(registerReq.httpBody)) as? [String: String])
        XCTAssertEqual(regBody["username"], "alice_01")
        XCTAssertEqual(regBody["password"], "StrongPassword123")
        XCTAssertEqual(regBody["redeemCode"], "AbCdEfGh12345678")
        XCTAssertEqual(regBody["deviceLabel"], "iPhone 15 Pro")

        let loginReq = try client.makeLoginRequest(
            username: "alice_01",
            password: "StrongPassword123",
            deviceLabel: "iPhone 15 Pro"
        )
        XCTAssertEqual(loginReq.httpMethod, "POST")
        XCTAssertEqual(loginReq.url?.absoluteString, "https://harbor.akihito.dpdns.org:8443/api/picharbor/login")
        let loginBody = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(loginReq.httpBody)) as? [String: String])
        XCTAssertEqual(loginBody["username"], "alice_01")
        XCTAssertEqual(loginBody["password"], "StrongPassword123")
        XCTAssertNil(loginBody["redeemCode"])
    }

    func testErrorHandlingForInvalidCodeDuplicateUsernameRateLimitAndExpiredToken() async throws {
        // 400 invalid redeem code
        let invalidCodeClient = OfficialNodeClient { req in
            try self.makeResponse(url: req.url!, status: 400, body: ["success": false, "msg": "兑换码无效或已耗尽"])
        }
        do {
            _ = try await invalidCodeClient.register(username: "alice_01", password: "StrongPassword123", redeemCode: "0000000000000000", deviceLabel: "iPhone")
            XCTFail("Expected invalidRedeemCode")
        } catch let error as OfficialNodeError {
            XCTAssertEqual(error, .invalidRedeemCode("兑换码无效或已耗尽"))
        }

        // 409 username exists
        let duplicateClient = OfficialNodeClient { req in
            try self.makeResponse(url: req.url!, status: 409, body: ["success": false, "msg": "用户名已存在"])
        }
        do {
            _ = try await duplicateClient.register(username: "alice_01", password: "StrongPassword123", redeemCode: "AbCdEfGh12345678", deviceLabel: "iPhone")
            XCTFail("Expected usernameExists")
        } catch let error as OfficialNodeError {
            XCTAssertEqual(error, .usernameExists("用户名已存在"))
        }

        // 429 rate limited with Retry-After
        let rateLimitedClient = OfficialNodeClient { req in
            try self.makeResponse(url: req.url!, status: 429, headers: ["Retry-After": "120"], body: ["success": false, "msg": "请求过于频繁"])
        }
        do {
            _ = try await rateLimitedClient.login(username: "alice_01", password: "StrongPassword123", deviceLabel: "iPhone")
            XCTFail("Expected rateLimited")
        } catch let error as OfficialNodeError {
            XCTAssertEqual(error, .rateLimited(retryAfterSeconds: 120, message: "请求过于频繁"))
        }

        // 401 token expired on authenticated endpoint
        let expiredTokenClient = OfficialNodeClient { req in
            XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer ph_expired")
            return try self.makeResponse(url: req.url!, status: 401, body: ["success": false, "msg": "未授权"])
        }
        do {
            _ = try await expiredTokenClient.fetchUsage(token: "ph_expired")
            XCTFail("Expected tokenExpired")
        } catch let error as OfficialNodeError {
            XCTAssertEqual(error, .tokenExpired("未授权"))
        }
    }

    func testUsageParsingAndRegionDisplayFallback() async throws {
        let client = OfficialNodeClient { req in
            try self.makeResponse(url: req.url!, status: 200, body: [
                "success": true,
                "msg": "",
                "data": self.sampleUsageJSON(region: "韩国", nodeDisplayName: "内置节点 · 韩国"),
            ])
        }
        let usage = try await client.fetchUsage(token: "ph_valid")
        XCTAssertEqual(usage.username, "alice_01")
        XCTAssertEqual(usage.region, "韩国")
        XCTAssertEqual(usage.resolvedDisplayName, "内置节点 · 韩国")
        XCTAssertTrue(usage.isUsable(at: Date(timeIntervalSince1970: 1_790_000_000)))
        XCTAssertFalse(usage.isUnlimitedQuota)
        XCTAssertFalse(usage.isNeverExpires)

        let fallbackUsage = OfficialNodeUsage(
            username: "bob",
            enable: true,
            status: "active",
            up: 0,
            down: 0,
            used: 0,
            quota: 0,
            remaining: -1,
            expiryTime: 0,
            maxConcurrency: 0,
            region: "日本",
            nodeDisplayName: ""
        )
        XCTAssertTrue(fallbackUsage.isUnlimitedQuota)
        XCTAssertTrue(fallbackUsage.isNeverExpires)
        XCTAssertTrue(fallbackUsage.resolvedDisplayName.contains("日本"))
    }

    func testTelemetryRedactionNeverContainsRawFilenameOrAccountAndQueueIsBounded() async throws {
        let rawFilename = "IMG_2026_SECRET_VACATION_GPS.HEIC"
        let rawAccount = "sensitive.user@gmail.com"
        let session = OfficialNodePrivacy.buildSession(
            bytes: 4_194_304,
            durationMs: 2350,
            success: true,
            errorCategory: "",
            latencyMs: 92,
            concurrency: 3,
            chunkSize: 1_048_576,
            retryCount: 0,
            rawFilename: rawFilename,
            fileSize: 4_194_304,
            isLivePhoto: true,
            rawAccount: rawAccount,
            clientVersion: "2.0.3",
            timestamp: 1_797_148_000
        )

        XCTAssertEqual(session.mediaFormat, "heic")
        XCTAssertTrue(session.isLivePhoto)
        XCTAssertTrue(session.fileNameHash.hasPrefix("sha256:"))
        XCTAssertEqual(session.fileNameHash.count, "sha256:".count + 16)
        XCTAssertEqual(session.accountHashShort.count, 8)

        let client = OfficialNodeClient()
        let request = try client.makeTelemetryRequest(token: "ph_secret_token", sessions: [session])
        let payloadText = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
        XCTAssertFalse(payloadText.contains(rawFilename), "Raw filename must never appear in telemetry payload")
        XCTAssertFalse(payloadText.contains("SECRET_VACATION"), "Partial raw filename must never appear in telemetry payload")
        XCTAssertFalse(payloadText.contains(rawAccount), "Raw Google account must never appear in telemetry payload")
        XCTAssertFalse(payloadText.contains("sensitive.user"), "Partial raw account must never appear in telemetry payload")
        XCTAssertFalse(payloadText.contains("ph_secret_token"), "Auth token must never appear in telemetry body")
        XCTAssertTrue(payloadText.contains(session.fileNameHash))
        XCTAssertTrue(payloadText.contains(session.accountHashShort))

        // Bounded queue cap & retry on failure
        let tempFile = FileManager.default.temporaryDirectory.appendingPathComponent("official-telemetry-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempFile) }
        let queue = OfficialNodeTelemetryQueue(fileURL: tempFile, maxQueueCount: 3, maxBatchCount: 2)
        for index in 0..<5 {
            await queue.enqueue(OfficialNodePrivacy.buildSession(
                bytes: Int64(index + 1), durationMs: 10, success: true, errorCategory: "", latencyMs: 10,
                concurrency: 1, retryCount: 0, rawFilename: "file_\(index).jpg", fileSize: Int64(index + 1),
                isLivePhoto: false, rawAccount: rawAccount, clientVersion: "2.0.3", timestamp: Int64(1000 + index)
            ))
        }
        let cappedCount = await queue.pendingCount()
        XCTAssertEqual(cappedCount, 3)
        let keptTimestamps = await queue.snapshot().map(\.timestamp)
        XCTAssertEqual(keptTimestamps, [1002, 1003, 1004])

        // Failed upload retains entries
        let failingClient = OfficialNodeClient { _ in throw OfficialNodeError.networkError }
        do {
            _ = try await queue.flush(using: failingClient, token: "ph_valid")
            XCTFail("Expected network error")
        } catch {}
        let retainedCount = await queue.pendingCount()
        XCTAssertEqual(retainedCount, 3)

        // Successful upload drains in batches of 2 then 1
        var uploadedBatchSizes: [Int] = []
        let okClient = OfficialNodeClient { req in
            let obj = try JSONSerialization.jsonObject(with: try XCTUnwrap(req.httpBody)) as! [String: Any]
            let list = obj["sessions"] as! [[String: Any]]
            uploadedBatchSizes.append(list.count)
            return try self.makeResponse(url: req.url!, status: 200, body: ["success": true, "msg": "上报成功", "data": ["accepted": list.count]])
        }
        let sent = try await queue.flush(using: okClient, token: "ph_valid")
        XCTAssertEqual(sent, 3)
        XCTAssertEqual(uploadedBatchSizes, [2, 1])
        let afterDrain = await queue.pendingCount()
        XCTAssertEqual(afterDrain, 0)
    }

    @MainActor
    func testConfigPullCreatesHiddenManagedProfileQuotaExhaustionRestoresUserProxyAndTokenExpiryPreservesBoundProfile() async throws {
        let suite = "OfficialNodeTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        var storedProxyData: Data?
        let proxy = ProxyManager(
            read: { storedProxyData },
            save: { storedProxyData = $0 },
            start: { _ in true },
            stop: {},
            defaults: defaults
        )

        // User already has their own proxy profile enabled before trying Official Node.
        let userDoc = try sampleMihomoJSON(name: "My Own HK Node")
        try await proxy.importText(userDoc, name: "My Own Subscription")
        let userProfileID = try XCTUnwrap(proxy.library.activeID)
        proxy.preferences.enabled = true

        var currentUsage = sampleUsageJSON(status: "active", region: "韩国", nodeDisplayName: "内置节点 · 韩国")
        var currentYaml = try sampleMihomoJSON(name: "internal-kr-host-01")
        var usageHTTPStatus = 200
        var storedToken: String?
        var notices: [String] = []

        let client = OfficialNodeClient { req in
            let path = req.url?.path ?? ""
            if path.hasSuffix("/register") {
                return try self.makeResponse(url: req.url!, status: 200, body: [
                    "success": true,
                    "msg": "注册成功",
                    "data": [
                        "token": "ph_live_token",
                        "expiresAt": 1_804_923_200_000,
                        "username": "alice_01",
                        "proxyUserId": 12,
                        "usage": currentUsage,
                    ],
                ])
            }
            if path.hasSuffix("/usage") {
                if usageHTTPStatus != 200 {
                    return try self.makeResponse(url: req.url!, status: usageHTTPStatus, body: ["success": false, "msg": "令牌失效"])
                }
                return try self.makeResponse(url: req.url!, status: 200, body: ["success": true, "msg": "", "data": currentUsage])
            }
            if path.hasSuffix("/config") {
                return try self.makeResponse(url: req.url!, status: 200, body: [
                    "success": true,
                    "msg": "",
                    "data": [
                        "region": currentUsage["region"] ?? "韩国",
                        "nodeDisplayName": currentUsage["nodeDisplayName"] ?? "内置节点 · 韩国",
                        "format": "mihomo",
                        "mihomoYaml": currentYaml,
                        "maxConcurrency": 0,
                        "updatedAt": 1_797_148_000,
                    ],
                ])
            }
            return try self.makeResponse(url: req.url!, status: 200, body: ["success": true, "msg": "ok"])
        }

        let tempQueue = FileManager.default.temporaryDirectory.appendingPathComponent("mgr-telemetry-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempQueue) }

        let manager = OfficialNodeManager(
            client: client,
            proxy: proxy,
            telemetryQueue: OfficialNodeTelemetryQueue(fileURL: tempQueue),
            defaults: defaults,
            readToken: { storedToken },
            saveToken: { storedToken = $0 },
            clearToken: { storedToken = nil },
            now: { Date(timeIntervalSince1970: 1_790_000_000) }
        )
        manager.onNotice = { notices.append($0) }

        // Consent required before registration
        let blocked = await manager.register(username: "alice_01", password: "StrongPassword123", redeemCode: "AbCdEfGh12345678", consentAgreed: false)
        XCTAssertFalse(blocked)

        // Register succeeds -> saves token, pulls config, creates managed profile hidden from userProfiles
        let ok = await manager.register(username: "alice_01", password: "StrongPassword123", redeemCode: "AbCdEfGh12345678", consentAgreed: true)
        XCTAssertTrue(ok)
        XCTAssertEqual(storedToken, "ph_live_token")
        XCTAssertTrue(manager.isOfficialNodeActive)
        XCTAssertEqual(manager.displayName, "内置节点 · 韩国")
        XCTAssertEqual(proxy.library.activeID, ProxyProfile.officialManagedID)
        XCTAssertEqual(proxy.userProfiles.map(\.id), [userProfileID])
        XCTAssertNil(proxy.officialManagedProfile?.subscriptionURL)
        XCTAssertEqual(proxy.names, ["内置节点 · 韩国"])

        // Region update on refresh automatically updates display name
        currentUsage = sampleUsageJSON(status: "active", region: "日本", nodeDisplayName: "内置节点 · 日本")
        currentYaml = try sampleMihomoJSON(name: "internal-jp-host-02")
        await manager.refresh()
        XCTAssertEqual(manager.displayName, "内置节点 · 日本")
        XCTAssertEqual(proxy.names, ["内置节点 · 日本"])

        // Token expiry (401) prompts re-login WITHOUT deleting bound managed profile
        usageHTTPStatus = 401
        await manager.refresh()
        XCTAssertTrue(manager.needsReauth)
        XCTAssertTrue(proxy.hasOfficialManagedProfile)
        XCTAssertTrue(manager.isBoundProfileUsable)
        XCTAssertTrue(manager.isOfficialNodeActive)

        // User switching to own profile deactivates Official Node while preserving account
        try await proxy.activateProfile(userProfileID)
        XCTAssertFalse(manager.isOfficialNodeActive)
        XCTAssertTrue(manager.isLoggedIn)

        // Switching back restores Official Node
        usageHTTPStatus = 200
        await manager.setOfficialNodeEnabled(true)
        XCTAssertTrue(manager.isOfficialNodeActive)
        XCTAssertEqual(proxy.library.activeID, ProxyProfile.officialManagedID)

        // Quota exhaustion falls back explicitly to user's original proxy without losing it
        currentUsage = sampleUsageJSON(status: "over_quota", used: 32_212_254_720, quota: 32_212_254_720, remaining: 0)
        await manager.refresh()
        XCTAssertFalse(manager.isOfficialNodeActive)
        XCTAssertEqual(proxy.library.activeID, userProfileID)
        XCTAssertTrue(proxy.preferences.enabled)
        XCTAssertFalse(manager.fallbackAlert.isEmpty)
        XCTAssertFalse(notices.isEmpty)
    }

    func testGoogleLoginProxyStateResolutionCoversOfficialUserDirectFailureAndLowerOS() {
        let official = GoogleLoginProxyState.resolve(enabled: true, officialManaged: true, supportsWebViewProxy: true, routePort: 24500, failed: false)
        XCTAssertEqual(official, .proxiedOfficial(port: 24500))
        XCTAssertEqual(official.port, 24500)
        XCTAssertTrue(official.isProxied)
        XCTAssertFalse(official.isWarning)

        let user = GoogleLoginProxyState.resolve(enabled: true, officialManaged: false, supportsWebViewProxy: true, routePort: 24501, failed: false)
        XCTAssertEqual(user, .proxiedUser(port: 24501))
        XCTAssertEqual(user.port, 24501)
        XCTAssertTrue(user.isProxied)

        let disabled = GoogleLoginProxyState.resolve(enabled: false, officialManaged: false, supportsWebViewProxy: true, routePort: nil, failed: false)
        XCTAssertEqual(disabled, .directDisabled)
        XCTAssertNil(disabled.port)
        XCTAssertFalse(disabled.isWarning)
        XCTAssertFalse(disabled.bannerMessage.isEmpty)

        let failed = GoogleLoginProxyState.resolve(enabled: true, officialManaged: true, supportsWebViewProxy: true, routePort: nil, failed: true)
        XCTAssertEqual(failed, .directProxyFailed)
        XCTAssertNil(failed.port)
        XCTAssertTrue(failed.isWarning)
        XCTAssertFalse(failed.bannerMessage.isEmpty)

        let lowerOS = GoogleLoginProxyState.resolve(enabled: true, officialManaged: true, supportsWebViewProxy: false, routePort: 24500, failed: false)
        XCTAssertEqual(lowerOS, .directUnsupported)
        XCTAssertNil(lowerOS.port)
        XCTAssertTrue(lowerOS.isWarning)
        XCTAssertFalse(lowerOS.bannerMessage.isEmpty)
    }
}
