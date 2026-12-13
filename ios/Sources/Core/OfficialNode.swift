import CryptoKit
import Foundation
import Network
import Security
import UIKit

enum OfficialNodeConstants {
    /// Hardcoded PicHarbor official built-in node API base URL. Not user-editable.
    static let baseURLString = "https://harbor.akihito.dpdns.org:8443/api/picharbor"
    static let baseURL = URL(string: baseURLString)!
    static let maxTelemetryQueueCount = 500
    static let maxTelemetryBatchCount = 100
    static let maxTelemetryBatchBytes = 480 * 1024
}

struct OfficialNodeUsage: Codable, Equatable {
    let username: String
    let enable: Bool
    let status: String
    let up: Int64
    let down: Int64
    let used: Int64
    let quota: Int64
    let remaining: Int64
    let expiryTime: Int64
    let maxConcurrency: Int
    let region: String
    let nodeDisplayName: String

    var resolvedDisplayName: String {
        let explicit = nodeDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !explicit.isEmpty { return explicit }
        let trimmedRegion = region.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedRegion.isEmpty { return L10n.text("内置节点 · {0}", [trimmedRegion]) }
        return L10n.text("内置节点")
    }

    var isUnlimitedQuota: Bool { quota <= 0 }
    var isNeverExpires: Bool { expiryTime <= 0 }
    var isQuotaExhausted: Bool { status == "over_quota" || (quota > 0 && (remaining == 0 || used >= quota)) }
    var isDisabled: Bool { !enable || status == "disabled" }

    func isExpired(at now: Date = Date()) -> Bool {
        if status == "expired" { return true }
        guard expiryTime > 0 else { return false }
        return Int64(now.timeIntervalSince1970 * 1000) >= expiryTime
    }

    func isUsable(at now: Date = Date()) -> Bool {
        enable && status == "active" && !isQuotaExhausted && !isExpired(at: now)
    }

    func unavailableReason(at now: Date = Date()) -> OfficialNodeUnavailableReason? {
        if isQuotaExhausted { return .overQuota }
        if isExpired(at: now) { return .expired }
        if isDisabled { return .disabled }
        if status != "active" { return .unavailable }
        return nil
    }
}

enum OfficialNodeUnavailableReason: String, Equatable {
    case overQuota = "over_quota"
    case expired = "expired"
    case disabled = "disabled"
    case unavailable = "unavailable"

    var fallbackMessage: String {
        switch self {
        case .overQuota:
            return L10n.text("官方节点流量配额已耗尽，已自动切换回您原有的代理设置。")
        case .expired:
            return L10n.text("官方节点账号已到期，已自动切换回您原有的代理设置。")
        case .disabled:
            return L10n.text("官方节点账号已被停用，已自动切换回您原有的代理设置。")
        case .unavailable:
            return L10n.text("官方节点当前不可用，已自动切换回您原有的代理设置。")
        }
    }

    var statusBanner: String {
        switch self {
        case .overQuota:
            return L10n.text("流量配额已耗尽，当前无法启用官方节点。")
        case .expired:
            return L10n.text("账号已到期，当前无法启用官方节点。")
        case .disabled:
            return L10n.text("账号已被停用，当前无法启用官方节点。")
        case .unavailable:
            return L10n.text("官方节点当前不可用，请稍后重试。")
        }
    }
}

struct OfficialNodeAuthData: Codable, Equatable {
    let token: String
    let expiresAt: Int64
    let username: String
    let proxyUserId: Int64
    let usage: OfficialNodeUsage?
}

struct OfficialNodeConfigData: Codable, Equatable {
    let region: String
    let nodeDisplayName: String
    let format: String
    let mihomoYaml: String
    let maxConcurrency: Int
    let updatedAt: Int64

    var resolvedDisplayName: String {
        let explicit = nodeDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !explicit.isEmpty { return explicit }
        let trimmedRegion = region.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedRegion.isEmpty { return L10n.text("内置节点 · {0}", [trimmedRegion]) }
        return L10n.text("内置节点")
    }
}

struct OfficialNodeTelemetryAck: Codable, Equatable {
    let accepted: Int
}

struct OfficialNodeUserProxySnapshot: Codable, Equatable {
    var proxyEnabled: Bool
    var activeProfileID: String?
}

enum OfficialNodeError: LocalizedError, Equatable {
    case invalidInput(String)
    case invalidRedeemCode(String)
    case usernameExists(String)
    case invalidCredentials(String)
    case tokenExpired(String)
    case accountUnavailable(String)
    case rateLimited(retryAfterSeconds: Int?, message: String)
    case serverError(statusCode: Int, message: String)
    case networkError

    var errorDescription: String? {
        switch self {
        case .invalidInput(let text):
            return text.isEmpty ? L10n.text("请检查输入内容后重试。") : text
        case .invalidRedeemCode(let text):
            return text.isEmpty ? L10n.text("兑换码无效、已过期或名额已用完。") : text
        case .usernameExists(let text):
            return text.isEmpty ? L10n.text("用户名已被注册，请更换其他用户名。") : text
        case .invalidCredentials(let text):
            return text.isEmpty ? L10n.text("用户名或密码错误。") : text
        case .tokenExpired:
            return L10n.text("登录令牌已失效，请重新登录以继续同步配额与配置。")
        case .accountUnavailable(let text):
            return text.isEmpty ? L10n.text("账号已停用、已到期或流量配额已耗尽。") : text
        case .rateLimited(let retryAfter, _):
            if let retryAfter, retryAfter > 0 {
                return L10n.text("请求过于频繁，请在 {0} 秒后重试。", [String(retryAfter)])
            }
            return L10n.text("请求过于频繁，请稍后再试。")
        case .serverError(_, let text):
            return text.isEmpty ? L10n.text("官方节点服务暂时不可用，请稍后重试。") : text
        case .networkError:
            return L10n.text("无法连接官方节点服务，请检查网络后重试。")
        }
    }
}

struct OfficialNodeUploadParams: Codable, Equatable {
    let concurrency: Int
    let chunkSize: Int
    let retryCount: Int
}

/// Privacy-redacted upload session telemetry payload matching POST /api/picharbor/telemetry.
/// Never contains raw filenames, raw Google accounts, photo data, tokens, or EXIF locations.
struct OfficialNodeTelemetrySession: Codable, Equatable {
    let bytes: Int64
    let durationMs: Int64
    let success: Bool
    let errorCategory: String
    let latencyMs: Int64
    let uploadParams: OfficialNodeUploadParams
    let mediaFormat: String
    let fileSize: Int64
    let isLivePhoto: Bool
    let fileNameHash: String
    let accountHashShort: String
    let clientVersion: String
    let timestamp: Int64
}

enum OfficialNodePrivacy {
    static func sha256Hex(_ value: String) -> String {
        let digest = SHA256.hash(data: Data(value.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Client-side filename hashing: emits `sha256:<16 hex chars>`. Raw filename never leaves device.
    static func hashFileName(_ rawFilename: String) -> String {
        guard !rawFilename.isEmpty else { return "" }
        return "sha256:" + String(sha256Hex(rawFilename).prefix(16))
    }

    /// Client-side truncated account hashing: emits `<8 hex chars>`. Raw account never leaves device.
    static func hashAccountShort(_ rawAccount: String) -> String {
        let normalized = rawAccount.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return "" }
        return String(sha256Hex(normalized).prefix(8))
    }

    static func sanitizeMediaFormat(fromFilename rawFilename: String) -> String {
        let ext = (rawFilename as NSString).pathExtension.lowercased()
        let filtered = String(ext.unicodeScalars.filter { $0.isASCII && CharacterSet.alphanumerics.contains($0) }.prefix(16))
        return filtered.isEmpty ? "unknown" : filtered
    }

    static func sanitizeErrorCategory(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !trimmed.isEmpty else { return "" }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        return String(trimmed.unicodeScalars.filter { $0.isASCII && allowed.contains($0) }.prefix(64))
    }

    static func buildSession(
        bytes: Int64,
        durationMs: Int64,
        success: Bool,
        errorCategory: String,
        latencyMs: Int64,
        concurrency: Int,
        chunkSize: Int = 1_048_576,
        retryCount: Int,
        rawFilename: String,
        fileSize: Int64,
        isLivePhoto: Bool,
        rawAccount: String,
        clientVersion: String,
        timestamp: Int64 = Int64(Date().timeIntervalSince1970)
    ) -> OfficialNodeTelemetrySession {
        OfficialNodeTelemetrySession(
            bytes: max(0, bytes),
            durationMs: max(0, durationMs),
            success: success,
            errorCategory: success ? "" : sanitizeErrorCategory(errorCategory),
            latencyMs: max(0, latencyMs),
            uploadParams: OfficialNodeUploadParams(
                concurrency: max(1, concurrency),
                chunkSize: max(0, chunkSize),
                retryCount: max(0, retryCount)
            ),
            mediaFormat: sanitizeMediaFormat(fromFilename: rawFilename),
            fileSize: max(0, fileSize),
            isLivePhoto: isLivePhoto,
            fileNameHash: hashFileName(rawFilename),
            accountHashShort: hashAccountShort(rawAccount),
            clientVersion: String(clientVersion.prefix(32)),
            timestamp: max(0, timestamp)
        )
    }
}

enum OfficialNodeSecretStore {
    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "PicHarbor.officialNode",
            kSecAttrAccount as String: "bearer-token-v1",
        ]
    }

    static func loadToken() throws -> String? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data,
              let token = String(data: data, encoding: .utf8) else {
            throw HarborError("KEYCHAIN_ERROR")
        }
        return token
    }

    static func saveToken(_ token: String) throws {
        let data = Data(token.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var entry = query
            entry[kSecValueData as String] = data
            entry[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            guard SecItemAdd(entry as CFDictionary, nil) == errSecSuccess else {
                throw HarborError("KEYCHAIN_ERROR")
            }
        } else if status != errSecSuccess {
            throw HarborError("KEYCHAIN_ERROR")
        }
    }

    static func clearToken() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw HarborError("KEYCHAIN_ERROR")
        }
    }
}

struct OfficialNodeClient {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    private struct Envelope<T: Decodable>: Decodable {
        let success: Bool
        let msg: String?
        let data: T?
    }

    private struct EmptyData: Decodable {}

    let baseURL: URL
    private let transport: Transport

    init(baseURL: URL = OfficialNodeConstants.baseURL, transport: Transport? = nil) {
        self.baseURL = baseURL
        self.transport = transport ?? Self.defaultDirectTransport
    }

    /// Direct HTTPS transport bypassing any active proxy so auth/usage/config recovery works even when proxy is down.
    private static let defaultDirectTransport: Transport = { request in
        let config = URLSessionConfiguration.ephemeral
        config.proxyConfigurations = []
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw OfficialNodeError.networkError
            }
            return (data, http)
        } catch let error as OfficialNodeError {
            throw error
        } catch {
            throw OfficialNodeError.networkError
        }
    }

    func makeRegisterRequest(username: String, password: String, redeemCode: String, deviceLabel: String) throws -> URLRequest {
        var request = URLRequest(url: baseURL.appendingPathComponent("register"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let body: [String: String] = [
            "username": username,
            "password": password,
            "redeemCode": redeemCode,
            "deviceLabel": deviceLabel,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return request
    }

    func makeLoginRequest(username: String, password: String, deviceLabel: String) throws -> URLRequest {
        var request = URLRequest(url: baseURL.appendingPathComponent("login"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let body: [String: String] = [
            "username": username,
            "password": password,
            "deviceLabel": deviceLabel,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return request
    }

    func makeLogoutRequest(token: String) -> URLRequest {
        var request = URLRequest(url: baseURL.appendingPathComponent("logout"))
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    func makeUsageRequest(token: String) -> URLRequest {
        var request = URLRequest(url: baseURL.appendingPathComponent("usage"))
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    func makeConfigRequest(token: String) -> URLRequest {
        var request = URLRequest(url: baseURL.appendingPathComponent("config"))
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    func makeTelemetryRequest(token: String, sessions: [OfficialNodeTelemetrySession]) throws -> URLRequest {
        struct Payload: Encodable {
            let sessions: [OfficialNodeTelemetrySession]
        }
        var request = URLRequest(url: baseURL.appendingPathComponent("telemetry"))
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        request.httpBody = try encoder.encode(Payload(sessions: sessions))
        return request
    }

    func register(username: String, password: String, redeemCode: String, deviceLabel: String) async throws -> OfficialNodeAuthData {
        let request = try makeRegisterRequest(username: username, password: password, redeemCode: redeemCode, deviceLabel: deviceLabel)
        return try await execute(request, endpoint: .register)
    }

    func login(username: String, password: String, deviceLabel: String) async throws -> OfficialNodeAuthData {
        let request = try makeLoginRequest(username: username, password: password, deviceLabel: deviceLabel)
        return try await execute(request, endpoint: .login)
    }

    func logout(token: String) async throws {
        let request = makeLogoutRequest(token: token)
        let _: EmptyData? = try await executeOptional(request, endpoint: .authenticated)
    }

    func fetchUsage(token: String) async throws -> OfficialNodeUsage {
        let request = makeUsageRequest(token: token)
        return try await execute(request, endpoint: .authenticated)
    }

    func fetchConfig(token: String) async throws -> OfficialNodeConfigData {
        let request = makeConfigRequest(token: token)
        return try await execute(request, endpoint: .authenticated)
    }

    func uploadTelemetry(token: String, sessions: [OfficialNodeTelemetrySession]) async throws -> OfficialNodeTelemetryAck {
        let request = try makeTelemetryRequest(token: token, sessions: sessions)
        return try await execute(request, endpoint: .authenticated)
    }

    private enum EndpointKind { case register, login, authenticated }

    private func execute<T: Decodable>(_ request: URLRequest, endpoint: EndpointKind) async throws -> T {
        guard let result: T = try await executeOptional(request, endpoint: endpoint) else {
            throw OfficialNodeError.serverError(statusCode: 200, message: "")
        }
        return result
    }

    private func executeOptional<T: Decodable>(_ request: URLRequest, endpoint: EndpointKind) async throws -> T? {
        let (data, response) = try await transport(request)
        let status = response.statusCode
        let envelope = try? JSONDecoder().decode(Envelope<T>.self, from: data)
        let msg = (envelope?.msg ?? Self.extractMessage(from: data)).trimmingCharacters(in: .whitespacesAndNewlines)

        if status == 429 {
            let retryAfter = Self.parseRetryAfter(response)
            throw OfficialNodeError.rateLimited(retryAfterSeconds: retryAfter, message: msg)
        }
        if status == 409 {
            throw OfficialNodeError.usernameExists(msg)
        }
        if status == 401 {
            switch endpoint {
            case .login:
                throw OfficialNodeError.invalidCredentials(msg)
            case .register, .authenticated:
                throw OfficialNodeError.tokenExpired(msg)
            }
        }
        if status == 403 {
            throw OfficialNodeError.accountUnavailable(msg)
        }
        if status == 400 {
            if endpoint == .register {
                throw OfficialNodeError.invalidRedeemCode(msg)
            }
            throw OfficialNodeError.invalidInput(msg)
        }
        guard (200...299).contains(status) else {
            throw OfficialNodeError.serverError(statusCode: status, message: msg)
        }
        if let envelope {
            guard envelope.success else {
                throw OfficialNodeError.serverError(statusCode: status, message: msg)
            }
            return envelope.data
        }
        throw OfficialNodeError.serverError(statusCode: status, message: msg)
    }

    private static func extractMessage(from data: Data) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "" }
        return object["msg"] as? String ?? ""
    }

    private static func parseRetryAfter(_ response: HTTPURLResponse) -> Int? {
        for (key, value) in response.allHeaderFields {
            if String(describing: key).lowercased() == "retry-after" {
                let text = String(describing: value).trimmingCharacters(in: .whitespacesAndNewlines)
                if let seconds = Int(text), seconds > 0 { return seconds }
            }
        }
        return nil
    }
}

actor OfficialNodeTelemetryQueue {
    private let fileURL: URL
    private let maxQueueCount: Int
    private let maxBatchCount: Int
    private let maxBatchBytes: Int
    private var entries: [OfficialNodeTelemetrySession] = []
    private var loaded = false

    init(
        fileURL: URL? = nil,
        maxQueueCount: Int = OfficialNodeConstants.maxTelemetryQueueCount,
        maxBatchCount: Int = OfficialNodeConstants.maxTelemetryBatchCount,
        maxBatchBytes: Int = OfficialNodeConstants.maxTelemetryBatchBytes
    ) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("PicHarbor", isDirectory: true)
            self.fileURL = dir.appendingPathComponent("official-telemetry-queue.json")
        }
        self.maxQueueCount = max(1, maxQueueCount)
        self.maxBatchCount = max(1, maxBatchCount)
        self.maxBatchBytes = max(1024, maxBatchBytes)
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([OfficialNodeTelemetrySession].self, from: data) else {
            entries = []
            return
        }
        if decoded.count > maxQueueCount {
            entries = Array(decoded.suffix(maxQueueCount))
        } else {
            entries = decoded
        }
    }

    private func persist() {
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: fileURL, options: .atomic)
        var excluded = fileURL
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? excluded.setResourceValues(values)
    }

    func enqueue(_ session: OfficialNodeTelemetrySession) {
        loadIfNeeded()
        entries.append(session)
        if entries.count > maxQueueCount {
            entries.removeFirst(entries.count - maxQueueCount)
        }
        persist()
    }

    func pendingCount() -> Int {
        loadIfNeeded()
        return entries.count
    }

    func snapshot() -> [OfficialNodeTelemetrySession] {
        loadIfNeeded()
        return entries
    }

    func clear() {
        loaded = true
        entries = []
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// Flush queued sessions in batches (max 100 items and <= 480 KB per request).
    /// Retains unsent sessions locally on failure.
    func flush(using client: OfficialNodeClient, token: String) async throws -> Int {
        loadIfNeeded()
        guard !entries.isEmpty, !token.isEmpty else { return 0 }
        var totalSent = 0
        let encoder = JSONEncoder()
        while !entries.isEmpty {
            let batch = nextBatch(using: encoder)
            guard !batch.isEmpty else { break }
            _ = try await client.uploadTelemetry(token: token, sessions: batch)
            entries.removeFirst(min(batch.count, entries.count))
            totalSent += batch.count
            persist()
        }
        return totalSent
    }

    private func nextBatch(using encoder: JSONEncoder) -> [OfficialNodeTelemetrySession] {
        var batch: [OfficialNodeTelemetrySession] = []
        var estimatedBytes = 32
        for session in entries.prefix(maxBatchCount) {
            let itemBytes = (try? encoder.encode(session).count) ?? 256
            if !batch.isEmpty && estimatedBytes + itemBytes + 2 > maxBatchBytes {
                break
            }
            batch.append(session)
            estimatedBytes += itemBytes + 2
        }
        return batch
    }
}

@MainActor
final class OfficialNodeManager: ObservableObject {
    static let shared = OfficialNodeManager()

    private enum Keys {
        static let username = "picharbor.official.username.v1"
        static let usage = "picharbor.official.usage.v1"
        static let enabled = "picharbor.official.enabled.v1"
        static let snapshot = "picharbor.official.user_proxy_snapshot.v1"
        static let configHash = "picharbor.official.config_hash.v1"
        static let consentAccepted = "picharbor.official.consent.v1"
        static let needsReauth = "picharbor.official.needs_reauth.v1"
    }

    @Published private(set) var username: String = ""
    @Published private(set) var usage: OfficialNodeUsage?
    @Published private(set) var isLoggedIn: Bool = false
    @Published private(set) var officialNodeEnabled: Bool = false
    @Published private(set) var needsReauth: Bool = false
    @Published private(set) var busy: Bool = false
    @Published var errorMessage: String = ""
    @Published private(set) var statusBanner: String = ""
    @Published private(set) var fallbackAlert: String = ""
    @Published private(set) var lastRefreshedAt: Date?

    private let client: OfficialNodeClient
    private let proxy: ProxyManager
    let telemetryQueue: OfficialNodeTelemetryQueue
    private let defaults: UserDefaults
    private let readToken: () throws -> String?
    private let saveToken: (String) throws -> Void
    private let clearToken: () throws -> Void
    private let nowProvider: () -> Date
    var onNotice: ((String) -> Void)?

    private var userProxySnapshot: OfficialNodeUserProxySnapshot? {
        get {
            defaults.data(forKey: Keys.snapshot).flatMap { try? JSONDecoder().decode(OfficialNodeUserProxySnapshot.self, from: $0) }
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Keys.snapshot)
            } else {
                defaults.removeObject(forKey: Keys.snapshot)
            }
        }
    }

    private var lastConfigHash: String {
        get { defaults.string(forKey: Keys.configHash) ?? "" }
        set { defaults.set(newValue, forKey: Keys.configHash) }
    }

    var consentAccepted: Bool {
        get { defaults.bool(forKey: Keys.consentAccepted) }
        set { defaults.set(newValue, forKey: Keys.consentAccepted) }
    }

    var displayName: String {
        if let usage { return usage.resolvedDisplayName }
        if let profile = proxy.officialManagedProfile { return profile.name }
        return L10n.text("内置节点")
    }

    var hasBoundManagedProfile: Bool { proxy.hasOfficialManagedProfile }

    var isOfficialNodeActive: Bool {
        officialNodeEnabled && proxy.isOfficialManagedActive && proxy.preferences.enabled
    }

    /// Reasonable usability check when token expires:
    /// Keep bound profile usable if it already exists locally and last known usage was not exhausted/expired/disabled.
    var isBoundProfileUsable: Bool {
        guard hasBoundManagedProfile else { return false }
        if let usage, usage.unavailableReason(at: nowProvider()) != nil {
            return false
        }
        return true
    }

    init(
        client: OfficialNodeClient = OfficialNodeClient(),
        proxy: ProxyManager = .shared,
        telemetryQueue: OfficialNodeTelemetryQueue = OfficialNodeTelemetryQueue(),
        defaults: UserDefaults = .standard,
        readToken: @escaping () throws -> String? = OfficialNodeSecretStore.loadToken,
        saveToken: @escaping (String) throws -> Void = OfficialNodeSecretStore.saveToken,
        clearToken: @escaping () throws -> Void = OfficialNodeSecretStore.clearToken,
        now: @escaping () -> Date = Date.init
    ) {
        self.client = client
        self.proxy = proxy
        self.telemetryQueue = telemetryQueue
        self.defaults = defaults
        self.readToken = readToken
        self.saveToken = saveToken
        self.clearToken = clearToken
        self.nowProvider = now

        username = defaults.string(forKey: Keys.username) ?? ""
        if let data = defaults.data(forKey: Keys.usage) {
            usage = try? JSONDecoder().decode(OfficialNodeUsage.self, from: data)
        }
        let savedToken = (try? readToken()) ?? nil
        isLoggedIn = !(savedToken ?? "").isEmpty || !username.isEmpty
        needsReauth = defaults.bool(forKey: Keys.needsReauth)
        officialNodeEnabled = defaults.bool(forKey: Keys.enabled) && proxy.isOfficialManagedActive

        // Coexistence: switching to a user profile disables Official Node while keeping account logged in.
        proxy.onUserProfileActivated = { [weak self] _ in
            self?.handleUserSwitchedToOwnProfile()
        }
    }

    func handleUserSwitchedToOwnProfile() {
        guard officialNodeEnabled else { return }
        officialNodeEnabled = false
        defaults.set(false, forKey: Keys.enabled)
        userProxySnapshot = nil
    }

    static func validateRegistration(username: String, password: String, redeemCode: String, consentAgreed: Bool) -> String? {
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = redeemCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard consentAgreed else { return L10n.text("请先阅读并同意数据采集说明。") }
        let userPattern = #"^[A-Za-z0-9_.-]{3,32}$"#
        if user.range(of: userPattern, options: .regularExpression) == nil {
            return L10n.text("用户名需为 3–32 位字母、数字、下划线、点或连字符。")
        }
        if password.count < 8 || password.count > 128 {
            return L10n.text("密码长度需为 8–128 位。")
        }
        if code.count != 16 {
            return L10n.text("兑换码需为 16 位字符。")
        }
        return nil
    }

    static func validateLogin(username: String, password: String) -> String? {
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        if user.isEmpty { return L10n.text("请输入用户名。") }
        if password.isEmpty { return L10n.text("请输入密码。") }
        return nil
    }

    private func currentDeviceLabel() -> String {
        let model = UIDevice.current.model
        let version = UIDevice.current.systemVersion
        return "\(model) (iOS \(version))"
    }

    private func persistUsage(_ value: OfficialNodeUsage) {
        usage = value
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: Keys.usage)
        }
    }

    private func captureUserProxySnapshotIfNeeded() {
        guard userProxySnapshot == nil, !proxy.isOfficialManagedActive else { return }
        let currentActive = proxy.library.activeID
        let safeActive = currentActive == ProxyProfile.officialManagedID ? nil : currentActive
        userProxySnapshot = OfficialNodeUserProxySnapshot(
            proxyEnabled: proxy.preferences.enabled,
            activeProfileID: safeActive
        )
    }

    func register(username rawUsername: String, password: String, redeemCode rawCode: String, consentAgreed: Bool) async -> Bool {
        if let validationError = Self.validateRegistration(username: rawUsername, password: password, redeemCode: rawCode, consentAgreed: consentAgreed) {
            errorMessage = validationError
            return false
        }
        guard !busy else { return false }
        busy = true; errorMessage = ""; fallbackAlert = ""; statusBanner = ""
        defer { busy = false }
        do {
            let trimmedUser = rawUsername.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedCode = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
            let auth = try await client.register(
                username: trimmedUser,
                password: password,
                redeemCode: trimmedCode,
                deviceLabel: currentDeviceLabel()
            )
            consentAccepted = true
            try await completeAuthentication(auth, activateNode: true)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func login(username rawUsername: String, password: String) async -> Bool {
        if let validationError = Self.validateLogin(username: rawUsername, password: password) {
            errorMessage = validationError
            return false
        }
        guard !busy else { return false }
        busy = true; errorMessage = ""; fallbackAlert = ""; statusBanner = ""
        defer { busy = false }
        do {
            let trimmedUser = rawUsername.trimmingCharacters(in: .whitespacesAndNewlines)
            let auth = try await client.login(
                username: trimmedUser,
                password: password,
                deviceLabel: currentDeviceLabel()
            )
            try await completeAuthentication(auth, activateNode: true)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    private func completeAuthentication(_ auth: OfficialNodeAuthData, activateNode: Bool) async throws {
        try saveToken(auth.token)
        username = auth.username
        defaults.set(auth.username, forKey: Keys.username)
        isLoggedIn = true
        needsReauth = false
        defaults.set(false, forKey: Keys.needsReauth)
        if let authUsage = auth.usage {
            persistUsage(authUsage)
        }
        if let usage = self.usage, let reason = usage.unavailableReason(at: nowProvider()) {
            statusBanner = reason.statusBanner
            if officialNodeEnabled || proxy.isOfficialManagedActive {
                await fallbackToUserProxy(reason: reason)
            }
            return
        }
        try await pullAndBindConfig(token: auth.token, activate: activateNode)
        lastRefreshedAt = nowProvider()
        await flushTelemetryIfPossible()
    }

    private func pullAndBindConfig(token: String, activate: Bool) async throws {
        let config = try await client.fetchConfig(token: token)
        let targetDisplayName = usage?.resolvedDisplayName ?? config.resolvedDisplayName
        let configHash = OfficialNodePrivacy.sha256Hex(config.mihomoYaml + "\n" + targetDisplayName)
        let shouldUpsert = configHash != lastConfigHash || !proxy.hasOfficialManagedProfile || (activate && !proxy.isOfficialManagedActive)
        if activate {
            captureUserProxySnapshotIfNeeded()
        }
        if shouldUpsert {
            try await proxy.upsertOfficialManagedProfile(yaml: config.mihomoYaml, displayName: targetDisplayName, activate: activate)
            lastConfigHash = configHash
        } else if activate {
            try await proxy.activateOfficialManagedProfile()
        }
        if activate {
            officialNodeEnabled = true
            defaults.set(true, forKey: Keys.enabled)
            statusBanner = ""
        }
    }

    func setOfficialNodeEnabled(_ enabled: Bool) async {
        guard !busy else { return }
        busy = true; errorMessage = ""
        defer { busy = false }
        if enabled {
            if let usage, let reason = usage.unavailableReason(at: nowProvider()) {
                statusBanner = reason.statusBanner
                errorMessage = reason.statusBanner
                return
            }
            captureUserProxySnapshotIfNeeded()
            if proxy.hasOfficialManagedProfile {
                do {
                    try await proxy.activateOfficialManagedProfile()
                    officialNodeEnabled = true
                    defaults.set(true, forKey: Keys.enabled)
                    statusBanner = ""
                    fallbackAlert = ""
                } catch {
                    await fallbackToUserProxy(reason: .unavailable)
                    errorMessage = error.localizedDescription
                    return
                }
            } else if let token = try? readToken(), !token.isEmpty {
                do {
                    try await pullAndBindConfig(token: token, activate: true)
                    fallbackAlert = ""
                } catch OfficialNodeError.tokenExpired {
                    await handleTokenExpired()
                } catch OfficialNodeError.accountUnavailable {
                    await fallbackToUserProxy(reason: usage?.unavailableReason(at: nowProvider()) ?? .unavailable)
                } catch {
                    await fallbackToUserProxy(reason: .unavailable)
                    errorMessage = error.localizedDescription
                }
            } else {
                await handleTokenExpired()
            }
        } else {
            await disableAndRestoreUserProxy(removeManaged: false)
        }
    }

    func refreshOnAppStart() async {
        guard isLoggedIn else { return }
        await refresh(silent: true)
    }

    func refreshOnPageEnter() async {
        guard isLoggedIn else { return }
        await refresh(silent: false)
    }

    func refresh(silent: Bool = false) async {
        guard isLoggedIn, !busy else { return }
        guard let token = try? readToken(), !token.isEmpty else {
            await handleTokenExpired()
            return
        }
        busy = true
        if !silent { errorMessage = "" }
        defer { busy = false }

        do {
            let latestUsage = try await client.fetchUsage(token: token)
            persistUsage(latestUsage)
            needsReauth = false
            defaults.set(false, forKey: Keys.needsReauth)
            lastRefreshedAt = nowProvider()

            if let reason = latestUsage.unavailableReason(at: nowProvider()) {
                statusBanner = reason.statusBanner
                if officialNodeEnabled || proxy.isOfficialManagedActive {
                    await fallbackToUserProxy(reason: reason)
                }
                return
            }

            statusBanner = ""
            let shouldActivate = officialNodeEnabled || proxy.isOfficialManagedActive
            do {
                try await pullAndBindConfig(token: token, activate: shouldActivate)
            } catch OfficialNodeError.tokenExpired {
                await handleTokenExpired()
                return
            } catch OfficialNodeError.accountUnavailable {
                let reason = latestUsage.unavailableReason(at: nowProvider()) ?? .unavailable
                statusBanner = reason.statusBanner
                if shouldActivate {
                    await fallbackToUserProxy(reason: reason)
                }
                return
            } catch {
                if shouldActivate && !proxy.hasOfficialManagedProfile {
                    await fallbackToUserProxy(reason: .unavailable)
                } else if !silent {
                    errorMessage = error.localizedDescription
                }
            }
            await flushTelemetryIfPossible()
        } catch OfficialNodeError.tokenExpired {
            await handleTokenExpired()
        } catch OfficialNodeError.accountUnavailable {
            let reason = usage?.unavailableReason(at: nowProvider()) ?? .unavailable
            statusBanner = reason.statusBanner
            if officialNodeEnabled || proxy.isOfficialManagedActive {
                await fallbackToUserProxy(reason: reason)
            }
        } catch {
            if !silent {
                errorMessage = error.localizedDescription
            }
        }
    }

    func logout() async {
        guard !busy else { return }
        busy = true; errorMessage = ""
        defer { busy = false }

        if let token = try? readToken(), !token.isEmpty {
            _ = try? await client.logout(token: token)
        }
        try? clearToken()
        await disableAndRestoreUserProxy(removeManaged: true)

        username = ""
        usage = nil
        isLoggedIn = false
        needsReauth = false
        statusBanner = ""
        fallbackAlert = ""
        lastRefreshedAt = nil
        defaults.removeObject(forKey: Keys.username)
        defaults.removeObject(forKey: Keys.usage)
        defaults.removeObject(forKey: Keys.configHash)
        defaults.set(false, forKey: Keys.needsReauth)
        defaults.set(false, forKey: Keys.enabled)
    }

    /// Token invalidation: prompt re-login, keep bound managed profile intact, and judge availability reasonably.
    private func handleTokenExpired() async {
        needsReauth = true
        defaults.set(true, forKey: Keys.needsReauth)
        statusBanner = L10n.text("登录令牌已失效，请重新登录以继续同步配额与配置。")
        // Do NOT delete the bound managed profile here.
        // Only fall back if there is no usable bound profile or last known usage was already unavailable.
        if !isBoundProfileUsable && (officialNodeEnabled || proxy.isOfficialManagedActive) {
            await fallbackToUserProxy(reason: usage?.unavailableReason(at: nowProvider()) ?? .unavailable)
        }
    }

    private func fallbackToUserProxy(reason: OfficialNodeUnavailableReason) async {
        statusBanner = reason.statusBanner
        await disableAndRestoreUserProxy(removeManaged: false)
        let message = reason.fallbackMessage
        fallbackAlert = message
        onNotice?(message)
    }

    private func disableAndRestoreUserProxy(removeManaged: Bool) async {
        let snapshot = userProxySnapshot
        let wasActive = officialNodeEnabled || proxy.isOfficialManagedActive
        officialNodeEnabled = false
        defaults.set(false, forKey: Keys.enabled)
        if wasActive || removeManaged {
            if wasActive {
                try? await proxy.restoreUserProxy(
                    activeID: snapshot?.activeProfileID,
                    enabled: snapshot?.proxyEnabled ?? false,
                    removeManaged: removeManaged
                )
            } else if removeManaged {
                // Keep user's current active profile & enabled state untouched while removing unused managed profile.
                let currentActive = proxy.library.activeID == ProxyProfile.officialManagedID ? snapshot?.activeProfileID : proxy.library.activeID
                try? await proxy.restoreUserProxy(
                    activeID: currentActive,
                    enabled: proxy.preferences.enabled,
                    removeManaged: true
                )
            }
        }
        userProxySnapshot = nil
    }

    func recordUploadSession(
        bytes: Int64,
        durationMs: Int64,
        success: Bool,
        errorCategory: String,
        concurrency: Int,
        retryCount: Int,
        rawFilename: String,
        fileSize: Int64,
        isLivePhoto: Bool,
        rawAccount: String
    ) {
        guard isLoggedIn && isOfficialNodeActive else { return }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
        let latencyMs = Int64(proxy.health[proxy.currentNode]?.milliseconds ?? proxy.health[displayName]?.milliseconds ?? 0)
        let session = OfficialNodePrivacy.buildSession(
            bytes: bytes,
            durationMs: durationMs,
            success: success,
            errorCategory: errorCategory,
            latencyMs: latencyMs,
            concurrency: concurrency,
            retryCount: retryCount,
            rawFilename: rawFilename,
            fileSize: fileSize,
            isLivePhoto: isLivePhoto,
            rawAccount: rawAccount,
            clientVersion: version,
            timestamp: Int64(nowProvider().timeIntervalSince1970)
        )
        Task {
            await telemetryQueue.enqueue(session)
            await flushTelemetryIfPossible()
        }
    }

    func flushTelemetryIfPossible() async {
        guard isLoggedIn, !needsReauth, let token = try? readToken(), !token.isEmpty else { return }
        do {
            _ = try await telemetryQueue.flush(using: client, token: token)
        } catch OfficialNodeError.tokenExpired {
            await handleTokenExpired()
        } catch {
            // Keep sessions in local bounded queue for next retry.
        }
    }

    func clearFallbackAlert() {
        fallbackAlert = ""
    }
}
