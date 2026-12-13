import Compression
import CryptoKit
import Foundation

enum PluginFrameworkConstants {
    static let hostApiVersion = "1.0"
    static let protocolVersion = "1.0"
    static let manifestSchemaVersion = 1
    static let manifestFileName = "module.json"
    static let signatureFileName = "signature.json"
    static let maxManifestBytes = 256 * 1024
    static let maxSignaturePayloadBytes = 256 * 1024
    static let maxArchiveEntries = 512
    static let maxPackageUncompressedBytes: Int64 = 64 * 1024 * 1024

    static let officialNodePluginID = "picharbor.official.node"
    static let officialNodePluginVersion = "1.0.0"
    /// SHA-256 (lowercase hex) of the normalized unlock code for Official Node (plaintext is never stored in code).
    static let officialNodeUnlockCodeSha256 = "623e18d25c041cd49463286fbab6264980836d3e99914a5b15b3944513e415e2"

    /// Official ECDSA P-256 signing key shared with desktop ModuleSignatureVerifier & harbor_remote.py.
    static let officialSigningKeyID = "picharbor-2026"
    static let officialPublicKeyX = "iuedfHRaV44kApnWvkzd4I8845b5jR3fF-J4ZhT-4d8"
    static let officialPublicKeyY = "VnI6wfaBJwEcODfDuEm8Hw1ck7ucrVV6xfMRma3YH2U"
}

enum ModuleCapabilities {
    static let logging = "logging"
    static let settingsRead = "settings.read"
    static let settingsWrite = "settings.write"
    static let statusReport = "status.report"
    static let eventsSubscribe = "events.subscribe"
    static let commandsRegister = "commands.register"
    static let networkEgress = "network.egress"

    static let allKnown: Set<String> = [
        logging,
        settingsRead,
        settingsWrite,
        statusReport,
        eventsSubscribe,
        commandsRegister,
        networkEgress,
    ]

    static func title(_ capability: String) -> String {
        switch capability {
        case logging: return L10n.text("日志上报")
        case settingsRead: return L10n.text("读取设置")
        case settingsWrite: return L10n.text("写入设置")
        case statusReport: return L10n.text("状态上报")
        case eventsSubscribe: return L10n.text("事件订阅")
        case commandsRegister: return L10n.text("命令注册")
        case networkEgress: return L10n.text("网络出口")
        default: return capability
        }
    }
}

enum ModuleExecutionLayers {
    static let declarative = "declarative"
    static let jsSandbox = "js_sandbox"
    static let remoteServer = "remote_server"
    static let nativeProcess = "native_process"

    static let allKnown: Set<String> = [
        declarative,
        jsSandbox,
        remoteServer,
        nativeProcess,
    ]

    /// Mobile host accepts only declarative and remote_server layers in this round.
    static let supportedMobile: Set<String> = [
        declarative,
        remoteServer,
    ]

    static func label(_ layer: String) -> String {
        switch layer {
        case declarative: return L10n.text("声明式")
        case jsSandbox: return L10n.text("JS 沙箱")
        case remoteServer: return L10n.text("服务器遥控")
        case nativeProcess: return L10n.text("原生进程")
        default: return layer
        }
    }
}

enum ModuleTrustTiers {
    static let official = "official"
    static let thirdParty = "third_party"

    static let allKnown: Set<String> = [official, thirdParty]

    static func label(_ tier: String) -> String {
        switch tier {
        case official: return L10n.text("官方插件")
        case thirdParty: return L10n.text("第三方插件")
        default: return tier
        }
    }
}

enum ModuleSettingTypes {
    static let string = "string"
    static let integer = "integer"
    static let number = "number"
    static let boolean = "boolean"
    static let select = "select"

    static let allKnown: Set<String> = [string, integer, number, boolean, select]
}

enum ModuleErrorCodes {
    static let manifestMissing = "MODULE_MANIFEST_MISSING"
    static let manifestInvalid = "MODULE_MANIFEST_INVALID"
    static let incompatibleHostApi = "MODULE_INCOMPATIBLE_HOST_API"
    static let unsupportedExecutionLayer = "MODULE_UNSUPPORTED_EXECUTION_LAYER"
    static let signatureMissing = "MODULE_SIGNATURE_MISSING"
    static let signatureKey = "MODULE_SIGNATURE_KEY"
    static let signatureFormat = "MODULE_SIGNATURE_FORMAT"
    static let signatureInvalid = "MODULE_SIGNATURE_INVALID"
    static let signaturePayloadMismatch = "MODULE_SIGNATURE_PAYLOAD_MISMATCH"
    static let packageIntegrityFailed = "MODULE_PACKAGE_INTEGRITY_FAILED"
    static let thirdPartyNotSupported = "MODULE_THIRD_PARTY_NOT_SUPPORTED"
    static let moduleBlacklisted = "MODULE_BLACKLISTED"
    static let moduleNotFound = "MODULE_NOT_FOUND"
    static let moduleAlreadyInstalled = "MODULE_ALREADY_INSTALLED"
    static let settingsInvalid = "MODULE_SETTINGS_INVALID"
    static let archiveInvalid = "MODULE_ARCHIVE_INVALID"
    static let unlockCodeInvalidFormat = "MODULE_UNLOCK_CODE_INVALID_FORMAT"
    static let unlockCodeMismatch = "MODULE_UNLOCK_CODE_MISMATCH"
}

struct ModuleFrameworkError: LocalizedError, Equatable {
    let code: String
    let message: String

    var errorDescription: String? { message }
}

enum ModuleLifecycleState: String, Codable, Equatable {
    case notEnabled = "NotEnabled"
    case running = "Running"
    case stopped = "Stopped"
    case crashed = "Crashed"
    case disabled = "Disabled"

    var displayLabel: String {
        switch self {
        case .notEnabled: return L10n.text("未启用")
        case .running: return L10n.text("运行中")
        case .stopped: return L10n.text("已停止")
        case .crashed: return L10n.text("异常")
        case .disabled: return L10n.text("被禁用")
        }
    }
}

struct ModuleApiVersion: Comparable, Equatable {
    let major: Int
    let minor: Int

    static func < (lhs: ModuleApiVersion, rhs: ModuleApiVersion) -> Bool {
        lhs.major != rhs.major ? lhs.major < rhs.major : lhs.minor < rhs.minor
    }

    static func parse(_ raw: String?) -> ModuleApiVersion? {
        guard let raw else { return nil }
        let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let major = Int(parts[0]), major >= 0,
              let minor = Int(parts[1]), minor >= 0 else { return nil }
        return ModuleApiVersion(major: major, minor: minor)
    }

    static func isHostCompatible(hostVersion: ModuleApiVersion, minRequiredVersion: ModuleApiVersion) -> Bool {
        hostVersion.major == minRequiredVersion.major && hostVersion.minor >= minRequiredVersion.minor
    }
}

enum AnyCodableValue: Codable, Equatable {
    case string(String)
    case integer(Int64)
    case number(Double)
    case boolean(Bool)
    case object([String: AnyCodableValue])
    case array([AnyCodableValue])
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let boolVal = try? container.decode(Bool.self) {
            self = .boolean(boolVal)
        } else if let intVal = try? container.decode(Int64.self) {
            self = .integer(intVal)
        } else if let doubleVal = try? container.decode(Double.self) {
            self = .number(doubleVal)
        } else if let stringVal = try? container.decode(String.self) {
            self = .string(stringVal)
        } else if let objVal = try? container.decode([String: AnyCodableValue].self) {
            self = .object(objVal)
        } else if let arrVal = try? container.decode([AnyCodableValue].self) {
            self = .array(arrVal)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let v): try container.encode(v)
        case .integer(let v): try container.encode(v)
        case .number(let v): try container.encode(v)
        case .boolean(let v): try container.encode(v)
        case .object(let v): try container.encode(v)
        case .array(let v): try container.encode(v)
        case .null: try container.encodeNil()
        }
    }

    var stringDisplay: String {
        switch self {
        case .string(let v): return v
        case .integer(let v): return String(v)
        case .number(let v): return String(v)
        case .boolean(let v): return v ? "true" : "false"
        case .null: return ""
        case .object, .array: return ""
        }
    }
}

struct ModuleProcessEntry: Codable, Equatable {
    let command: String
    let args: [String]?
    let workingDirectory: String?
    let env: [String: String]?
    let platformOverrides: [String: ModuleProcessEntry]?
}

struct ModuleExecutionSpec: Codable, Equatable {
    let kind: String
    let supportedLayers: [String]?
    let entry: ModuleProcessEntry?
    let script: String?
    let declarative: [String: AnyCodableValue]?
    let remote: [String: AnyCodableValue]?

    func effectiveLayers() -> [String] {
        var layers: [String] = []
        let trimmedKind = kind.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedKind.isEmpty { layers.append(trimmedKind) }
        for layer in supportedLayers ?? [] {
            let trimmed = layer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && !layers.contains(trimmed) {
                layers.append(trimmed)
            }
        }
        return layers
    }
}

struct ModuleNetworkEgressDeclaration: Codable, Equatable {
    let protocols: [String]?
    let allowedHosts: [String]?
    let reasonKey: String?

    func validate() throws {
        let allowedProtocols: Set<String> = ["http", "https", "socks5", "tcp"]
        for proto in protocols ?? [] {
            if proto.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !allowedProtocols.contains(proto.lowercased()) {
                throw ModuleFrameworkError(
                    code: ModuleErrorCodes.manifestInvalid,
                    message: L10n.text("不支持的网络出口协议。")
                )
            }
        }
    }
}

struct ModuleSettingOption: Codable, Equatable {
    let value: String
    let labelKey: String?
    let label: String?
}

struct ModuleSettingSchemaItem: Codable, Equatable, Identifiable {
    let key: String
    let type: String
    let `default`: AnyCodableValue?
    let labelKey: String?
    let label: String?
    let descriptionKey: String?
    let description: String?
    let required: Bool?
    let secret: Bool?
    let min: Double?
    let max: Double?
    let minLength: Int?
    let maxLength: Int?
    let options: [ModuleSettingOption]?

    var id: String { key }
    var isRequired: Bool { required ?? false }
    var isSecret: Bool { secret ?? false }
}

struct ModuleCommandContribution: Codable, Equatable, Identifiable {
    let id: String
    let title: String?
    let titleKey: String?
    let description: String?
    let descriptionKey: String?
}

struct ModuleContributions: Codable, Equatable {
    let settings: [ModuleSettingSchemaItem]?
    let commands: [ModuleCommandContribution]?
    let events: [String]?
    let ui: [String: AnyCodableValue]?

    init(
        settings: [ModuleSettingSchemaItem]? = [],
        commands: [ModuleCommandContribution]? = [],
        events: [String]? = [],
        ui: [String: AnyCodableValue]? = nil
    ) {
        self.settings = settings
        self.commands = commands
        self.events = events
        self.ui = ui
    }
}

/// Shared PicHarbor module manifest aligned 1:1 with desktop-framework's module.json schemaVersion 1.
struct ModuleManifest: Codable, Equatable {
    let schemaVersion: Int
    let id: String
    let name: String
    let nameKey: String?
    let description: String?
    let descriptionKey: String?
    let version: String
    let author: String
    let trustTier: String
    let minHostApiVersion: String
    let execution: ModuleExecutionSpec
    let capabilities: [String]?
    let networkEgress: ModuleNetworkEgressDeclaration?
    let contributions: ModuleContributions?
    let i18n: [String: [String: String]]?
    // 免责声明：隐藏插件的解锁码仅为可见性门槛，本地校验可被逆向提取；通过逆向、提取解锁码等方式显示或使用隐藏插件，属使用者自行行为，由此产生的任何后果由使用者自行承担，作者不承担责任。
    // Disclaimer: Hidden-plugin unlock codes are strictly a visibility gate and local verification can be reverse-engineered or extracted; revealing or using a hidden plugin via reverse engineering, code extraction, or similar means is solely the user's own act, and the user assumes all resulting consequences with no liability to the author.
    let hiddenByDefault: Bool?
    let unlockCodeSha256: String?

    var isHiddenByDefault: Bool { hiddenByDefault ?? false }
    var declaredCapabilities: [String] { capabilities ?? [] }
    var settingItems: [ModuleSettingSchemaItem] { contributions?.settings ?? [] }
    var commandItems: [ModuleCommandContribution] { contributions?.commands ?? [] }
    var eventTopics: [String] { contributions?.events ?? [] }

    func resolveText(key: String?, fallback: String?, language: AppLanguage = L10n.language) -> String {
        let candidates: [String]
        switch language {
        case .english:
            candidates = ["en-US", "en"]
        case .cantonese:
            candidates = ["zh-HK", "yue-Hant-HK", "zh-Hant-HK"]
        case .simplified, .system:
            candidates = ["zh-CN", "zh-Hans"]
        }
        if let key, !key.isEmpty {
            for loc in candidates {
                if let inline = i18n?[loc]?[key], !inline.isEmpty {
                    return inline
                }
            }
            let hostTranslated = L10n.text(key, [], language: language)
            if hostTranslated != key && !hostTranslated.isEmpty {
                return hostTranslated
            }
            if let enFallback = i18n?["en-US"]?[key] ?? i18n?["en"]?[key], !enFallback.isEmpty {
                return enFallback
            }
            if let zhFallback = i18n?["zh-CN"]?[key] ?? i18n?["zh-Hans"]?[key], !zhFallback.isEmpty {
                return zhFallback
            }
        }
        if let fallback, !fallback.isEmpty {
            let hostFallback = L10n.text(fallback, [], language: language)
            return hostFallback.isEmpty ? fallback : hostFallback
        }
        return key ?? ""
    }
}

struct PluginInternalPrivilege: Equatable, Identifiable {
    let id: String
    let title: String
    let description: String
}

enum ModuleManifestParser {
    private static let moduleIdRegex = try! NSRegularExpression(pattern: "^[a-z][a-z0-9]*(?:[._-][a-z0-9]+)*$")
    private static let semVerRegex = try! NSRegularExpression(pattern: #"^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?$"#)
    private static let identifierRegex = try! NSRegularExpression(pattern: "^[a-zA-Z][a-zA-Z0-9._-]{0,63}$")
    private static let sha256HexRegex = try! NSRegularExpression(pattern: "^[0-9a-f]{64}$")

    static func loadFromDirectory(
        _ packageDirectory: URL,
        hostApiVersion: String = PluginFrameworkConstants.hostApiVersion
    ) throws -> ModuleManifest {
        let manifestURL = packageDirectory.appendingPathComponent(PluginFrameworkConstants.manifestFileName)
        guard FileManager.default.fileExists(atPath: manifestURL.path) else {
            throw ModuleFrameworkError(
                code: ModuleErrorCodes.manifestMissing,
                message: L10n.text("插件包缺少 module.json 清单文件。")
            )
        }
        let size = (try? manifestURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if size > PluginFrameworkConstants.maxManifestBytes {
            throw ModuleFrameworkError(
                code: ModuleErrorCodes.manifestInvalid,
                message: L10n.text("插件清单 module.json 体积超过上限。")
            )
        }
        guard let data = try? Data(contentsOf: manifestURL) else {
            throw ModuleFrameworkError(
                code: ModuleErrorCodes.manifestInvalid,
                message: L10n.text("无法读取插件清单 module.json。")
            )
        }
        return try parseAndValidate(data, hostApiVersion: hostApiVersion)
    }

    static func parseAndValidate(
        _ data: Data,
        hostApiVersion: String = PluginFrameworkConstants.hostApiVersion
    ) throws -> ModuleManifest {
        guard !data.isEmpty else {
            throw ModuleFrameworkError(
                code: ModuleErrorCodes.manifestInvalid,
                message: L10n.text("插件清单内容为空。")
            )
        }
        let manifest: ModuleManifest
        do {
            manifest = try JSONDecoder().decode(ModuleManifest.self, from: data)
        } catch {
            throw ModuleFrameworkError(
                code: ModuleErrorCodes.manifestInvalid,
                message: L10n.text("插件清单 JSON 格式无效。")
            )
        }
        try validate(manifest, hostApiVersion: hostApiVersion)
        return manifest
    }

    static func validate(
        _ manifest: ModuleManifest,
        hostApiVersion: String = PluginFrameworkConstants.hostApiVersion
    ) throws {
        guard manifest.schemaVersion == PluginFrameworkConstants.manifestSchemaVersion else {
            throw ModuleFrameworkError(code: ModuleErrorCodes.manifestInvalid, message: L10n.text("不支持的插件清单版本。"))
        }
        guard manifest.id.count >= 3, manifest.id.count <= 80, matches(moduleIdRegex, manifest.id) else {
            throw ModuleFrameworkError(code: ModuleErrorCodes.manifestInvalid, message: L10n.text("插件 ID 格式无效。"))
        }
        guard !manifest.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, manifest.name.count <= 120 else {
            throw ModuleFrameworkError(code: ModuleErrorCodes.manifestInvalid, message: L10n.text("插件名称缺失或超过长度限制。"))
        }
        guard matches(semVerRegex, manifest.version) else {
            throw ModuleFrameworkError(code: ModuleErrorCodes.manifestInvalid, message: L10n.text("插件版本号不符合语义化版本规范。"))
        }
        guard !manifest.author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, manifest.author.count <= 120 else {
            throw ModuleFrameworkError(code: ModuleErrorCodes.manifestInvalid, message: L10n.text("插件作者信息缺失或超过长度限制。"))
        }
        guard ModuleTrustTiers.allKnown.contains(manifest.trustTier) else {
            throw ModuleFrameworkError(code: ModuleErrorCodes.manifestInvalid, message: L10n.text("插件信任层级无效。"))
        }
        guard let minRequired = ModuleApiVersion.parse(manifest.minHostApiVersion) else {
            throw ModuleFrameworkError(code: ModuleErrorCodes.manifestInvalid, message: L10n.text("插件最低宿主 API 版本格式无效。"))
        }
        if let currentHost = ModuleApiVersion.parse(hostApiVersion),
           !ModuleApiVersion.isHostCompatible(hostVersion: currentHost, minRequiredVersion: minRequired) {
            throw ModuleFrameworkError(
                code: ModuleErrorCodes.incompatibleHostApi,
                message: L10n.text("该插件需要更高的宿主 API 版本，当前移动端版本不兼容。")
            )
        }
        try validateExecution(manifest.execution)
        try validateCapabilities(manifest.declaredCapabilities, egress: manifest.networkEgress)
        try validateContributions(manifest.contributions)
        try validateHiddenPolicy(manifest)
    }

    private static func validateHiddenPolicy(_ manifest: ModuleManifest) throws {
        let rawHash = manifest.unlockCodeSha256?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if manifest.isHiddenByDefault {
            guard !rawHash.isEmpty, matches(sha256HexRegex, rawHash) else {
                throw ModuleFrameworkError(
                    code: ModuleErrorCodes.manifestInvalid,
                    message: L10n.text("隐藏插件缺少有效的解锁码 SHA-256 哈希。")
                )
            }
        } else if !rawHash.isEmpty {
            guard matches(sha256HexRegex, rawHash) else {
                throw ModuleFrameworkError(
                    code: ModuleErrorCodes.manifestInvalid,
                    message: L10n.text("插件解锁码 SHA-256 哈希格式无效。")
                )
            }
        }
    }

    static func validateMobileExecutionLayerPolicy(_ manifest: ModuleManifest) throws {
        let layers = manifest.execution.effectiveLayers()
        if manifest.execution.kind == ModuleExecutionLayers.nativeProcess || layers.contains(ModuleExecutionLayers.nativeProcess) {
            throw ModuleFrameworkError(
                code: ModuleErrorCodes.unsupportedExecutionLayer,
                message: L10n.text("移动端不支持原生进程层插件，无法安装。")
            )
        }
        if manifest.execution.kind == ModuleExecutionLayers.jsSandbox || layers.contains(ModuleExecutionLayers.jsSandbox) {
            throw ModuleFrameworkError(
                code: ModuleErrorCodes.unsupportedExecutionLayer,
                message: L10n.text("移动端本轮暂不支持 JS 沙箱层插件，无法安装。")
            )
        }
        guard ModuleExecutionLayers.supportedMobile.contains(manifest.execution.kind) else {
            throw ModuleFrameworkError(
                code: ModuleErrorCodes.unsupportedExecutionLayer,
                message: L10n.text("移动端仅支持声明式与服务器遥控层插件。")
            )
        }
    }

    private static func validateExecution(_ execution: ModuleExecutionSpec) throws {
        guard ModuleExecutionLayers.allKnown.contains(execution.kind) else {
            throw ModuleFrameworkError(code: ModuleErrorCodes.manifestInvalid, message: L10n.text("插件执行层声明无效。"))
        }
        for layer in execution.supportedLayers ?? [] {
            guard ModuleExecutionLayers.allKnown.contains(layer) else {
                throw ModuleFrameworkError(code: ModuleErrorCodes.manifestInvalid, message: L10n.text("插件支持的执行层列表中存在未知项。"))
            }
        }
    }

    private static func validateCapabilities(_ capabilities: [String], egress: ModuleNetworkEgressDeclaration?) throws {
        var seen = Set<String>()
        for cap in capabilities {
            guard ModuleCapabilities.allKnown.contains(cap) else {
                throw ModuleFrameworkError(code: ModuleErrorCodes.manifestInvalid, message: L10n.text("插件声明了未知的宿主能力。"))
            }
            guard seen.insert(cap).inserted else {
                throw ModuleFrameworkError(code: ModuleErrorCodes.manifestInvalid, message: L10n.text("插件能力声明存在重复项。"))
            }
        }
        if let egress {
            guard seen.contains(ModuleCapabilities.networkEgress) else {
                throw ModuleFrameworkError(
                    code: ModuleErrorCodes.manifestInvalid,
                    message: L10n.text("声明了 networkEgress 但未请求 network.egress 能力。")
                )
            }
            try egress.validate()
        }
    }

    private static func validateContributions(_ contributions: ModuleContributions?) throws {
        guard let contributions else { return }
        var settingKeys = Set<String>()
        for item in contributions.settings ?? [] {
            guard matches(identifierRegex, item.key) else {
                throw ModuleFrameworkError(code: ModuleErrorCodes.manifestInvalid, message: L10n.text("插件设置键名格式无效。"))
            }
            guard settingKeys.insert(item.key).inserted else {
                throw ModuleFrameworkError(code: ModuleErrorCodes.manifestInvalid, message: L10n.text("插件设置键名重复。"))
            }
            guard ModuleSettingTypes.allKnown.contains(item.type) else {
                throw ModuleFrameworkError(code: ModuleErrorCodes.manifestInvalid, message: L10n.text("插件设置字段类型不受支持。"))
            }
            let hasLabel = !(item.labelKey?.isEmpty ?? true) || !(item.label?.isEmpty ?? true)
            guard hasLabel else {
                throw ModuleFrameworkError(code: ModuleErrorCodes.manifestInvalid, message: L10n.text("插件设置字段缺少显示标签。"))
            }
            if let min = item.min, let max = item.max, min > max {
                throw ModuleFrameworkError(code: ModuleErrorCodes.manifestInvalid, message: L10n.text("插件设置数值范围无效。"))
            }
            if let minLen = item.minLength, let maxLen = item.maxLength, minLen > maxLen {
                throw ModuleFrameworkError(code: ModuleErrorCodes.manifestInvalid, message: L10n.text("插件设置文本长度范围无效。"))
            }
            if item.type == ModuleSettingTypes.select {
                guard let opts = item.options, !opts.isEmpty else {
                    throw ModuleFrameworkError(code: ModuleErrorCodes.manifestInvalid, message: L10n.text("下拉设置项至少需要一个选项。"))
                }
                var seenOpts = Set<String>()
                for opt in opts {
                    guard !opt.value.isEmpty, seenOpts.insert(opt.value).inserted else {
                        throw ModuleFrameworkError(code: ModuleErrorCodes.manifestInvalid, message: L10n.text("下拉选项值缺失或重复。"))
                    }
                    let optHasLabel = !(opt.labelKey?.isEmpty ?? true) || !(opt.label?.isEmpty ?? true)
                    guard optHasLabel else {
                        throw ModuleFrameworkError(code: ModuleErrorCodes.manifestInvalid, message: L10n.text("下拉选项缺少显示标签。"))
                    }
                }
            }
            if let def = item.default {
                _ = try ModuleSettingsValidator.validateSingleValue(schema: item, value: def)
            }
        }
        var cmdIds = Set<String>()
        for cmd in contributions.commands ?? [] {
            guard matches(identifierRegex, cmd.id) else {
                throw ModuleFrameworkError(code: ModuleErrorCodes.manifestInvalid, message: L10n.text("命令贡献 ID 格式无效。"))
            }
            guard cmdIds.insert(cmd.id).inserted else {
                throw ModuleFrameworkError(code: ModuleErrorCodes.manifestInvalid, message: L10n.text("命令贡献 ID 重复。"))
            }
        }
        for topic in contributions.events ?? [] {
            guard !topic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, topic.count <= 100 else {
                throw ModuleFrameworkError(code: ModuleErrorCodes.manifestInvalid, message: L10n.text("事件订阅主题无效。"))
            }
        }
    }

    private static func matches(_ regex: NSRegularExpression, _ value: String) -> Bool {
        let range = NSRange(value.startIndex..., in: value)
        return regex.firstMatch(in: value, range: range) != nil
    }
}

struct ModuleTrustedPublicKey: Equatable {
    let keyID: String
    let xBase64Url: String
    let yBase64Url: String
    let trustTier: String

    init(keyID: String, xBase64Url: String, yBase64Url: String, trustTier: String = ModuleTrustTiers.official) {
        self.keyID = keyID
        self.xBase64Url = xBase64Url
        self.yBase64Url = yBase64Url
        self.trustTier = trustTier
    }

    func createPublicKey() throws -> P256.Signing.PublicKey {
        guard let x = Self.decodeBase64Url(xBase64Url),
              let y = Self.decodeBase64Url(yBase64Url),
              x.count == 32, y.count == 32 else {
            throw ModuleFrameworkError(code: ModuleErrorCodes.signatureKey, message: L10n.text("受信任公钥坐标长度无效。"))
        }
        var raw = Data(capacity: 64)
        raw.append(x)
        raw.append(y)
        do {
            return try P256.Signing.PublicKey(rawRepresentation: raw)
        } catch {
            throw ModuleFrameworkError(code: ModuleErrorCodes.signatureKey, message: L10n.text("受信任公钥坐标长度无效。"))
        }
    }

    static func fromP256(
        keyID: String,
        publicKey: P256.Signing.PublicKey,
        trustTier: String = ModuleTrustTiers.official
    ) -> ModuleTrustedPublicKey {
        let raw = publicKey.rawRepresentation
        let x = raw.prefix(32)
        let y = raw.suffix(32)
        return ModuleTrustedPublicKey(
            keyID: keyID,
            xBase64Url: encodeBase64Url(x),
            yBase64Url: encodeBase64Url(y),
            trustTier: trustTier
        )
    }

    static func decodeBase64Url(_ value: String) -> Data? {
        var normalized = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let mod = normalized.count % 4
        if mod == 2 { normalized += "==" }
        else if mod == 3 { normalized += "=" }
        else if mod != 0 { return nil }
        return Data(base64Encoded: normalized)
    }

    static func encodeBase64Url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

final class ModuleTrustKeyRing {
    private let keys: [String: ModuleTrustedPublicKey]

    static let officialDefault = ModuleTrustKeyRing(trustedKeys: [
        ModuleTrustedPublicKey(
            keyID: PluginFrameworkConstants.officialSigningKeyID,
            xBase64Url: PluginFrameworkConstants.officialPublicKeyX,
            yBase64Url: PluginFrameworkConstants.officialPublicKeyY,
            trustTier: ModuleTrustTiers.official
        ),
    ])

    init(trustedKeys: [ModuleTrustedPublicKey]) {
        var map: [String: ModuleTrustedPublicKey] = [:]
        for key in trustedKeys where !key.keyID.isEmpty {
            map[key.keyID] = key
        }
        self.keys = map
    }

    func key(for keyID: String?) -> ModuleTrustedPublicKey? {
        guard let keyID, !keyID.isEmpty else { return nil }
        return keys[keyID]
    }
}

struct ModuleSignatureEnvelope: Codable, Equatable {
    let keyId: String
    let payload: String
    let signature: String

    enum CodingKeys: String, CodingKey {
        case keyId = "key_id"
        case payload
        case signature
    }
}

struct ModuleSignaturePayload: Codable, Equatable {
    let schema: Int
    let app: String
    let kind: String
    let moduleId: String
    let version: String
    let trustTier: String
    let files: [String: String]

    enum CodingKeys: String, CodingKey {
        case schema
        case app
        case kind
        case moduleId = "module_id"
        case version
        case trustTier = "trust_tier"
        case files
    }
}

struct ModuleSignatureVerificationResult: Equatable {
    let keyID: String
    let trustTier: String
    let verifiedFileCount: Int
}

/// Verifies official ECDSA/SHA-256 countersignatures (NIST P-256 strict ASN.1 DER)
/// and complete SHA-256 package file integrity, matching desktop ModuleSignatureVerifier & harbor_remote.py.
final class ModuleSignatureVerifier {
    private let keyRing: ModuleTrustKeyRing

    init(keyRing: ModuleTrustKeyRing = .officialDefault) {
        self.keyRing = keyRing
    }

    func verifyPackageDirectory(_ packageDirectory: URL, manifest: ModuleManifest) throws -> ModuleSignatureVerificationResult {
        guard manifest.trustTier == ModuleTrustTiers.official else {
            throw ModuleFrameworkError(
                code: ModuleErrorCodes.thirdPartyNotSupported,
                message: L10n.text("当前仅允许安装通过官方副署验证的插件包。")
            )
        }

        let sigURL = packageDirectory.appendingPathComponent(PluginFrameworkConstants.signatureFileName)
        guard FileManager.default.fileExists(atPath: sigURL.path) else {
            throw ModuleFrameworkError(
                code: ModuleErrorCodes.signatureMissing,
                message: L10n.text("插件包缺少官方副署文件 signature.json，已拒绝安装。")
            )
        }

        let envelope: ModuleSignatureEnvelope
        do {
            let data = try Data(contentsOf: sigURL)
            envelope = try JSONDecoder().decode(ModuleSignatureEnvelope.self, from: data)
        } catch {
            throw ModuleFrameworkError(
                code: ModuleErrorCodes.signatureFormat,
                message: L10n.text("签名文件 signature.json 格式无效，已拒绝安装。")
            )
        }

        guard !envelope.keyId.isEmpty, !envelope.payload.isEmpty, !envelope.signature.isEmpty else {
            throw ModuleFrameworkError(
                code: ModuleErrorCodes.signatureFormat,
                message: L10n.text("签名信封缺少 key_id、payload 或 signature 字段。")
            )
        }

        guard let trustedKey = keyRing.key(for: envelope.keyId) else {
            throw ModuleFrameworkError(
                code: ModuleErrorCodes.signatureKey,
                message: L10n.text("签名密钥未受官方信任，已拒绝安装。")
            )
        }

        guard trustedKey.trustTier == ModuleTrustTiers.official else {
            throw ModuleFrameworkError(
                code: ModuleErrorCodes.thirdPartyNotSupported,
                message: L10n.text("签名密钥无权签发官方插件，已拒绝安装。")
            )
        }

        guard let rawPayload = Data(base64Encoded: envelope.payload) else {
            throw ModuleFrameworkError(code: ModuleErrorCodes.signatureFormat, message: L10n.text("签名载荷 Base64 解码失败。"))
        }
        guard let rawSig = Data(base64Encoded: envelope.signature) else {
            throw ModuleFrameworkError(code: ModuleErrorCodes.signatureFormat, message: L10n.text("签名数据 Base64 解码失败。"))
        }

        guard !rawPayload.isEmpty,
              rawPayload.count <= PluginFrameworkConstants.maxSignaturePayloadBytes,
              Self.isStrictDerEcdsaSignature(rawSig) else {
            throw ModuleFrameworkError(
                code: ModuleErrorCodes.signatureFormat,
                message: L10n.text("签名不符合严格的 DER ECDSA/SHA-256 格式规范。")
            )
        }

        let publicKey = try trustedKey.createPublicKey()
        let ecdsaSig: P256.Signing.ECDSASignature
        do {
            ecdsaSig = try P256.Signing.ECDSASignature(derRepresentation: rawSig)
        } catch {
            throw ModuleFrameworkError(
                code: ModuleErrorCodes.signatureFormat,
                message: L10n.text("签名不符合严格的 DER ECDSA/SHA-256 格式规范。")
            )
        }

        guard publicKey.isValidSignature(ecdsaSig, for: rawPayload) else {
            throw ModuleFrameworkError(
                code: ModuleErrorCodes.signatureInvalid,
                message: L10n.text("官方 ECDSA 副署验签失败，插件包可能已被篡改。")
            )
        }

        let payload: ModuleSignaturePayload
        do {
            payload = try JSONDecoder().decode(ModuleSignaturePayload.self, from: rawPayload)
        } catch {
            throw ModuleFrameworkError(
                code: ModuleErrorCodes.signatureFormat,
                message: L10n.text("已签名的载荷不是合法 JSON。")
            )
        }

        guard payload.schema == 1,
              payload.app == "picharbor",
              payload.kind == "module",
              payload.moduleId == manifest.id,
              payload.version == manifest.version,
              payload.trustTier == ModuleTrustTiers.official else {
            throw ModuleFrameworkError(
                code: ModuleErrorCodes.signaturePayloadMismatch,
                message: L10n.text("签名载荷元数据与插件清单不一致，已拒绝安装。")
            )
        }

        guard !payload.files.isEmpty, payload.files[PluginFrameworkConstants.manifestFileName] != nil else {
            throw ModuleFrameworkError(
                code: ModuleErrorCodes.packageIntegrityFailed,
                message: L10n.text("签名文件哈希清单必须覆盖 module.json 及全部包内文件。")
            )
        }

        let actualHashes = try Self.computePackageFileHashes(packageDirectory)
        guard actualHashes.count == payload.files.count else {
            throw ModuleFrameworkError(
                code: ModuleErrorCodes.packageIntegrityFailed,
                message: L10n.text("插件包文件数量与签名清单不匹配，存在缺失或未签名文件。")
            )
        }

        for (relPath, expectedSha256) in payload.files {
            guard let actualSha256 = actualHashes[relPath],
                  actualSha256.caseInsensitiveCompare(expectedSha256) == .orderedSame else {
                throw ModuleFrameworkError(
                    code: ModuleErrorCodes.packageIntegrityFailed,
                    message: L10n.text("插件包文件完整性校验失败，文件内容已被篡改。")
                )
            }
        }

        return ModuleSignatureVerificationResult(
            keyID: trustedKey.keyID,
            trustTier: trustedKey.trustTier,
            verifiedFileCount: actualHashes.count
        )
    }

    static func computePackageFileHashes(_ packageDirectory: URL) throws -> [String: String] {
        let root = packageDirectory.standardizedFileURL.resolvingSymlinksInPath()
        let rootPrefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        var hashes: [String: String] = [:]
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey]
        ) else {
            return hashes
        }
        for case let fileURL as URL in enumerator {
            let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if values.isSymbolicLink == true {
                throw ModuleFrameworkError(code: ModuleErrorCodes.archiveInvalid, message: L10n.text("插件包不允许包含符号链接。"))
            }
            guard values.isRegularFile == true else { continue }
            let resolved = fileURL.standardizedFileURL.resolvingSymlinksInPath().path
            guard resolved.hasPrefix(rootPrefix) else { continue }
            let rel = String(resolved.dropFirst(rootPrefix.count))
            if rel == PluginFrameworkConstants.signatureFileName { continue }
            let data = try Data(contentsOf: fileURL)
            hashes[rel] = sha256Hex(data)
        }
        return hashes
    }

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Strict ASN.1 DER sequence encoding of two canonical positive integers (r, s),
    /// matching desktop ModuleSignatureVerifier.IsStrictDerEcdsaSignature & harbor_remote.py.
    static func isStrictDerEcdsaSignature(_ sig: Data) -> Bool {
        let bytes = [UInt8](sig)
        guard bytes.count >= 8, bytes[0] == 0x30, Int(bytes[1]) == bytes.count - 2 else { return false }
        guard let next = readDerIntegerEnd(bytes, offset: 2) else { return false }
        guard let end = readDerIntegerEnd(bytes, offset: next) else { return false }
        return end == bytes.count
    }

    private static func readDerIntegerEnd(_ bytes: [UInt8], offset: Int) -> Int? {
        guard offset + 2 <= bytes.count, bytes[offset] == 0x02 else { return nil }
        let size = Int(bytes[offset + 1])
        let end = offset + 2 + size
        guard size > 0, size <= 33, end <= bytes.count else { return nil }
        let first = bytes[offset + 2]
        if (first & 0x80) != 0 { return nil }
        if size > 1 && first == 0x00 && (bytes[offset + 3] & 0x80) == 0 { return nil }
        var anyNonZero = false
        for idx in (offset + 2)..<end where bytes[idx] != 0 {
            anyNonZero = true
            break
        }
        return anyNonZero ? end : nil
    }

    /// Signs a package directory and writes `signature.json` (used by unit tests).
    static func signPackageDirectory(
        _ packageDirectory: URL,
        privateKey: P256.Signing.PrivateKey,
        keyID: String,
        trustTier: String = ModuleTrustTiers.official
    ) throws -> ModuleSignatureEnvelope {
        let manifest = try ModuleManifestParser.loadFromDirectory(packageDirectory)
        let files = try computePackageFileHashes(packageDirectory)
        let payload = ModuleSignaturePayload(
            schema: 1,
            app: "picharbor",
            kind: "module",
            moduleId: manifest.id,
            version: manifest.version,
            trustTier: trustTier,
            files: files
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let payloadBytes = try encoder.encode(payload)
        let signature = try privateKey.signature(for: payloadBytes)
        let envelope = ModuleSignatureEnvelope(
            keyId: keyID,
            payload: payloadBytes.base64EncodedString(),
            signature: signature.derRepresentation.base64EncodedString()
        )
        let envelopeEncoder = JSONEncoder()
        envelopeEncoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let envelopeData = try envelopeEncoder.encode(envelope)
        try envelopeData.write(to: packageDirectory.appendingPathComponent(PluginFrameworkConstants.signatureFileName), options: .atomic)
        return envelope
    }
}

/// Safe pure-Swift ZIP extractor supporting Stored (0) and Deflate (8 via Apple Compression framework),
/// with CRC-32 validation, zip-slip protection, entry-count limit, and total uncompressed size cap.
enum PluginZipArchive {
    private static let crcTable: [UInt32] = (0..<256).map { value in
        var crc = UInt32(value)
        for _ in 0..<8 { crc = (crc & 1) == 1 ? (crc >> 1) ^ 0xedb88320 : crc >> 1 }
        return crc
    }

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xffffffff
        for byte in data {
            crc = crcTable[Int((crc ^ UInt32(byte)) & 0xff)] ^ (crc >> 8)
        }
        return crc ^ 0xffffffff
    }

    static func extractZipSafely(from zipURL: URL, to targetDirectory: URL) throws {
        let archiveData: Data
        do {
            archiveData = try Data(contentsOf: zipURL)
        } catch {
            throw ModuleFrameworkError(code: ModuleErrorCodes.archiveInvalid, message: L10n.text("无法读取所选插件压缩包。"))
        }
        try extractZipSafely(data: archiveData, to: targetDirectory)
    }

    static func extractZipSafely(data: Data, to targetDirectory: URL) throws {
        let bytes = [UInt8](data)
        guard bytes.count >= 22 else {
            throw ModuleFrameworkError(code: ModuleErrorCodes.archiveInvalid, message: L10n.text("所选文件不是有效的 ZIP 插件包。"))
        }

        // Locate End of Central Directory (EOCD) signature 0x06054b50.
        let minOffset = max(0, bytes.count - 65557)
        var eocdOffset: Int?
        var scan = bytes.count - 22
        while scan >= minOffset {
            if readUInt32(bytes, scan) == 0x06054b50 {
                let commentLen = Int(readUInt16(bytes, scan + 20))
                if scan + 22 + commentLen == bytes.count {
                    eocdOffset = scan
                    break
                }
            }
            scan -= 1
        }
        guard let eocd = eocdOffset else {
            throw ModuleFrameworkError(code: ModuleErrorCodes.archiveInvalid, message: L10n.text("所选文件不是有效的 ZIP 插件包。"))
        }

        let totalEntries = Int(readUInt16(bytes, eocd + 10))
        let cdSize = Int(readUInt32(bytes, eocd + 12))
        let cdOffset = Int(readUInt32(bytes, eocd + 16))
        guard totalEntries > 0 else {
            throw ModuleFrameworkError(code: ModuleErrorCodes.archiveInvalid, message: L10n.text("所选文件不是有效的 ZIP 插件包。"))
        }
        guard totalEntries <= PluginFrameworkConstants.maxArchiveEntries else {
            throw ModuleFrameworkError(code: ModuleErrorCodes.archiveInvalid, message: L10n.text("插件压缩包文件数量超出安全上限。"))
        }
        guard cdOffset >= 0, cdSize >= 0, cdOffset + cdSize <= eocd else {
            throw ModuleFrameworkError(code: ModuleErrorCodes.archiveInvalid, message: L10n.text("所选文件不是有效的 ZIP 插件包。"))
        }

        try FileManager.default.createDirectory(at: targetDirectory, withIntermediateDirectories: true)
        let canonicalRoot = targetDirectory.standardizedFileURL.resolvingSymlinksInPath()
        let rootPrefix = canonicalRoot.path.hasSuffix("/") ? canonicalRoot.path : canonicalRoot.path + "/"

        var cursor = cdOffset
        var totalUncompressed: Int64 = 0

        for _ in 0..<totalEntries {
            guard cursor + 46 <= cdOffset + cdSize,
                  readUInt32(bytes, cursor) == 0x02014b50 else {
                throw ModuleFrameworkError(code: ModuleErrorCodes.archiveInvalid, message: L10n.text("插件压缩包目录结构损坏。"))
            }
            let method = readUInt16(bytes, cursor + 10)
            let expectedCRC = readUInt32(bytes, cursor + 16)
            let compressedSize = Int(readUInt32(bytes, cursor + 20))
            let uncompressedSize = Int64(readUInt32(bytes, cursor + 24))
            let nameLen = Int(readUInt16(bytes, cursor + 28))
            let extraLen = Int(readUInt16(bytes, cursor + 30))
            let commentLen = Int(readUInt16(bytes, cursor + 32))
            let externalAttr = readUInt32(bytes, cursor + 38)
            let localHeaderOffset = Int(readUInt32(bytes, cursor + 42))

            let nameStart = cursor + 46
            guard nameStart + nameLen + extraLen + commentLen <= cdOffset + cdSize else {
                throw ModuleFrameworkError(code: ModuleErrorCodes.archiveInvalid, message: L10n.text("插件压缩包目录结构损坏。"))
            }
            guard let rawEntryName = String(bytes: bytes[nameStart..<(nameStart + nameLen)], encoding: .utf8) else {
                throw ModuleFrameworkError(code: ModuleErrorCodes.archiveInvalid, message: L10n.text("插件压缩包包含非法路径，已拒绝解压。"))
            }
            cursor = nameStart + nameLen + extraLen + commentLen

            // Reject symlinks encoded in Unix external file attributes.
            let unixMode = (externalAttr >> 16) & 0o170000
            if unixMode == 0o120000 {
                throw ModuleFrameworkError(code: ModuleErrorCodes.archiveInvalid, message: L10n.text("插件包不允许包含符号链接。"))
            }

            let normalized = rawEntryName.replacingOccurrences(of: "\\", with: "/")
            let segments = normalized.split(separator: "/", omittingEmptySubsequences: false)
            if normalized.isEmpty ||
                normalized.hasPrefix("/") ||
                normalized.contains("\0") ||
                segments.contains("..") {
                throw ModuleFrameworkError(code: ModuleErrorCodes.archiveInvalid, message: L10n.text("插件压缩包包含非法路径，已拒绝解压。"))
            }

            let isDirectory = normalized.hasSuffix("/")
            let destination = canonicalRoot.appendingPathComponent(normalized).standardizedFileURL
            if destination.path != canonicalRoot.path && !destination.path.hasPrefix(rootPrefix) {
                throw ModuleFrameworkError(code: ModuleErrorCodes.archiveInvalid, message: L10n.text("插件压缩包存在路径穿越风险，已拒绝解压。"))
            }

            if isDirectory {
                try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
                continue
            }

            guard localHeaderOffset >= 0, localHeaderOffset + 30 <= bytes.count,
                  readUInt32(bytes, localHeaderOffset) == 0x04034b50 else {
                throw ModuleFrameworkError(code: ModuleErrorCodes.archiveInvalid, message: L10n.text("插件压缩包文件头损坏。"))
            }
            let localNameLen = Int(readUInt16(bytes, localHeaderOffset + 26))
            let localExtraLen = Int(readUInt16(bytes, localHeaderOffset + 28))
            let payloadStart = localHeaderOffset + 30 + localNameLen + localExtraLen
            let payloadEnd = payloadStart + compressedSize
            guard payloadStart >= 0, payloadEnd <= bytes.count else {
                throw ModuleFrameworkError(code: ModuleErrorCodes.archiveInvalid, message: L10n.text("插件压缩包文件数据越界。"))
            }

            let remainingAllowance = PluginFrameworkConstants.maxPackageUncompressedBytes - totalUncompressed
            guard remainingAllowance >= 0, uncompressedSize <= remainingAllowance else {
                throw ModuleFrameworkError(code: ModuleErrorCodes.archiveInvalid, message: L10n.text("插件压缩包解压后体积超出安全上限。"))
            }

            let compressedSlice = Data(bytes[payloadStart..<payloadEnd])
            let outputData: Data
            switch method {
            case 0:
                outputData = compressedSlice
            case 8:
                outputData = try inflateRawDeflate(compressedSlice, maxOutputBytes: Int(remainingAllowance))
            default:
                throw ModuleFrameworkError(code: ModuleErrorCodes.archiveInvalid, message: L10n.text("插件压缩包使用了不支持的压缩方式。"))
            }

            totalUncompressed += Int64(outputData.count)
            guard totalUncompressed <= PluginFrameworkConstants.maxPackageUncompressedBytes else {
                throw ModuleFrameworkError(code: ModuleErrorCodes.archiveInvalid, message: L10n.text("插件压缩包解压后体积超出安全上限。"))
            }
            guard crc32(outputData) == expectedCRC else {
                throw ModuleFrameworkError(code: ModuleErrorCodes.archiveInvalid, message: L10n.text("插件压缩包 CRC 校验失败。"))
            }

            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try outputData.write(to: destination, options: .atomic)
        }
    }

    private static func inflateRawDeflate(_ compressed: Data, maxOutputBytes: Int) throws -> Data {
        if compressed.isEmpty { return Data() }
        let streamPtr = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { streamPtr.deallocate() }
        let initStatus = compression_stream_init(streamPtr, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB)
        guard initStatus != COMPRESSION_STATUS_ERROR else {
            throw ModuleFrameworkError(code: ModuleErrorCodes.archiveInvalid, message: L10n.text("插件压缩包解压失败。"))
        }
        defer { compression_stream_destroy(streamPtr) }

        let chunkSize = 65536
        let outBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { outBuffer.deallocate() }

        var output = Data()
        try compressed.withUnsafeBytes { rawBuf in
            guard let srcBase = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return }
            streamPtr.pointee.src_ptr = srcBase
            streamPtr.pointee.src_size = compressed.count
            while true {
                streamPtr.pointee.dst_ptr = outBuffer
                streamPtr.pointee.dst_size = chunkSize
                let status = compression_stream_process(streamPtr, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = chunkSize - streamPtr.pointee.dst_size
                if produced > 0 {
                    if output.count + produced > maxOutputBytes {
                        throw ModuleFrameworkError(code: ModuleErrorCodes.archiveInvalid, message: L10n.text("插件压缩包解压后体积超出安全上限。"))
                    }
                    output.append(outBuffer, count: produced)
                }
                if status == COMPRESSION_STATUS_END {
                    break
                }
                if status == COMPRESSION_STATUS_ERROR {
                    throw ModuleFrameworkError(code: ModuleErrorCodes.archiveInvalid, message: L10n.text("插件压缩包解压失败。"))
                }
            }
        }
        return output
    }

    /// Creates a stored ZIP archive from a directory (including nested files), used by unit tests.
    static func createZip(from directory: URL, to destination: URL) throws {
        let root = directory.standardizedFileURL.resolvingSymlinksInPath()
        let rootPrefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        var files: [(String, Data)] = []
        if let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) {
            for case let fileURL as URL in enumerator {
                if (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                    let resolved = fileURL.standardizedFileURL.resolvingSymlinksInPath().path
                    if resolved.hasPrefix(rootPrefix) {
                        let rel = String(resolved.dropFirst(rootPrefix.count))
                        files.append((rel, try Data(contentsOf: fileURL)))
                    }
                }
            }
        }
        files.sort { $0.0 < $1.0 }
        try writeStoredZip(entries: files, to: destination)
    }

    static func writeStoredZip(entries: [(String, Data)], to destination: URL) throws {
        var archive = Data()
        var central = Data()
        for (name, content) in entries {
            let nameData = Data(name.utf8)
            let offset = UInt64(archive.count)
            let size = UInt64(content.count)
            let crc = UInt64(crc32(content))
            archive.append(leHeader([(0x04034b50, 4), (20, 2), (0x800, 2), (0, 2), (0, 2), (0, 2), (crc, 4), (size, 4), (size, 4), (UInt64(nameData.count), 2), (0, 2)]))
            archive.append(nameData)
            archive.append(content)
            central.append(leHeader([(0x02014b50, 4), (20, 2), (20, 2), (0x800, 2), (0, 2), (0, 2), (0, 2), (crc, 4), (size, 4), (size, 4), (UInt64(nameData.count), 2), (0, 2), (0, 2), (0, 2), (0, 2), (0, 4), (offset, 4)]))
            central.append(nameData)
        }
        let cdOffset = UInt64(archive.count)
        let count = UInt64(entries.count)
        archive.append(central)
        archive.append(leHeader([(0x06054b50, 4), (0, 2), (0, 2), (count, 2), (count, 2), (UInt64(central.count), 4), (cdOffset, 4), (0, 2)]))
        try archive.write(to: destination, options: .atomic)
    }

    private static func leHeader(_ values: [(UInt64, Int)]) -> Data {
        var result = Data()
        for (value, count) in values {
            for byte in 0..<count {
                result.append(UInt8(truncatingIfNeeded: value >> (byte * 8)))
            }
        }
        return result
    }

    private static func readUInt16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func readUInt32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }
}

enum ModuleSettingsValidator {
    static func buildDefaults(manifest: ModuleManifest) -> [String: AnyCodableValue] {
        var defaults: [String: AnyCodableValue] = [:]
        for item in manifest.settingItems {
            if let def = item.default {
                defaults[item.key] = def
            } else {
                switch item.type {
                case ModuleSettingTypes.string:
                    defaults[item.key] = .string("")
                case ModuleSettingTypes.integer:
                    defaults[item.key] = .integer(0)
                case ModuleSettingTypes.number:
                    defaults[item.key] = .number(0.0)
                case ModuleSettingTypes.boolean:
                    defaults[item.key] = .boolean(false)
                case ModuleSettingTypes.select:
                    defaults[item.key] = .string(item.options?.first?.value ?? "")
                default:
                    defaults[item.key] = .null
                }
            }
        }
        return defaults
    }

    static func mergeAndValidate(
        manifest: ModuleManifest,
        currentValues: [String: AnyCodableValue],
        patch: [String: AnyCodableValue]
    ) throws -> ([String: AnyCodableValue], [String]) {
        let schemaByKey = Dictionary(uniqueKeysWithValues: manifest.settingItems.map { ($0.key, $0) })
        var next = currentValues
        var changed: [String] = []

        for (key, value) in patch {
            guard let schema = schemaByKey[key] else {
                throw ModuleFrameworkError(code: ModuleErrorCodes.settingsInvalid, message: L10n.text("存在未知的插件设置项。"))
            }
            let normalized = try validateSingleValue(schema: schema, value: value)
            if next[key] != normalized {
                changed.append(key)
            }
            next[key] = normalized
        }

        for schema in manifest.settingItems {
            _ = try validateSingleValue(schema: schema, value: next[schema.key] ?? .null)
        }
        return (next, changed)
    }

    static func validateSingleValue(schema: ModuleSettingSchemaItem, value: AnyCodableValue) throws -> AnyCodableValue {
        if value == .null {
            if schema.isRequired {
                throw ModuleFrameworkError(code: ModuleErrorCodes.settingsInvalid, message: L10n.text("必填插件设置项不能为空。"))
            }
            return .null
        }

        switch schema.type {
        case ModuleSettingTypes.string:
            guard case .string(let str) = value else {
                throw ModuleFrameworkError(code: ModuleErrorCodes.settingsInvalid, message: L10n.text("文本设置项需要字符串值。"))
            }
            if schema.isRequired && str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw ModuleFrameworkError(code: ModuleErrorCodes.settingsInvalid, message: L10n.text("必填文本设置项不能为空。"))
            }
            if let minLen = schema.minLength, str.count < minLen {
                throw ModuleFrameworkError(code: ModuleErrorCodes.settingsInvalid, message: L10n.text("文本长度短于最小限制。"))
            }
            if let maxLen = schema.maxLength, str.count > maxLen {
                throw ModuleFrameworkError(code: ModuleErrorCodes.settingsInvalid, message: L10n.text("文本长度超过最大限制。"))
            }
            return .string(str)

        case ModuleSettingTypes.integer:
            let intVal: Int64
            switch value {
            case .integer(let v): intVal = v
            case .number(let d) where d.isFinite && d.truncatingRemainder(dividingBy: 1) == 0:
                intVal = Int64(d)
            default:
                throw ModuleFrameworkError(code: ModuleErrorCodes.settingsInvalid, message: L10n.text("整数设置项必须输入整数。"))
            }
            if let min = schema.min, Double(intVal) < min {
                throw ModuleFrameworkError(code: ModuleErrorCodes.settingsInvalid, message: L10n.text("数值小于允许的最小值。"))
            }
            if let max = schema.max, Double(intVal) > max {
                throw ModuleFrameworkError(code: ModuleErrorCodes.settingsInvalid, message: L10n.text("数值大于允许的最大值。"))
            }
            return .integer(intVal)

        case ModuleSettingTypes.number:
            let dblVal: Double
            switch value {
            case .number(let v): dblVal = v
            case .integer(let v): dblVal = Double(v)
            default:
                throw ModuleFrameworkError(code: ModuleErrorCodes.settingsInvalid, message: L10n.text("数值设置项需要有效数字。"))
            }
            guard dblVal.isFinite else {
                throw ModuleFrameworkError(code: ModuleErrorCodes.settingsInvalid, message: L10n.text("数值设置项必须是有限数字。"))
            }
            if let min = schema.min, dblVal < min {
                throw ModuleFrameworkError(code: ModuleErrorCodes.settingsInvalid, message: L10n.text("数值小于允许的最小值。"))
            }
            if let max = schema.max, dblVal > max {
                throw ModuleFrameworkError(code: ModuleErrorCodes.settingsInvalid, message: L10n.text("数值大于允许的最大值。"))
            }
            return .number(dblVal)

        case ModuleSettingTypes.boolean:
            guard case .boolean(let b) = value else {
                throw ModuleFrameworkError(code: ModuleErrorCodes.settingsInvalid, message: L10n.text("开关设置项需要布尔值。"))
            }
            return .boolean(b)

        case ModuleSettingTypes.select:
            guard case .string(let selected) = value else {
                throw ModuleFrameworkError(code: ModuleErrorCodes.settingsInvalid, message: L10n.text("下拉设置项需要字符串选项值。"))
            }
            guard schema.options?.contains(where: { $0.value == selected }) == true else {
                throw ModuleFrameworkError(code: ModuleErrorCodes.settingsInvalid, message: L10n.text("所选值不在允许的选项范围内。"))
            }
            return .string(selected)

        default:
            throw ModuleFrameworkError(code: ModuleErrorCodes.settingsInvalid, message: L10n.text("不支持的插件设置类型。"))
        }
    }
}

final class ModuleSettingsStore {
    private let settingsDirectory: URL
    private let lock = NSLock()

    init(settingsDirectory: URL) {
        self.settingsDirectory = settingsDirectory
    }

    func loadEffective(manifest: ModuleManifest) -> [String: AnyCodableValue] {
        lock.withLock {
            var defaults = ModuleSettingsValidator.buildDefaults(manifest: manifest)
            let url = settingsURL(for: manifest.id)
            guard let data = try? Data(contentsOf: url),
                  let persisted = try? JSONDecoder().decode([String: AnyCodableValue].self, from: data) else {
                return defaults
            }
            for schema in manifest.settingItems {
                if let val = persisted[schema.key],
                   let validated = try? ModuleSettingsValidator.validateSingleValue(schema: schema, value: val) {
                    defaults[schema.key] = validated
                }
            }
            return defaults
        }
    }

    func savePatch(manifest: ModuleManifest, patch: [String: AnyCodableValue]) throws -> ([String: AnyCodableValue], [String]) {
        try lock.withLock {
            let current = loadEffectiveUnlocked(manifest: manifest)
            let (effective, changed) = try ModuleSettingsValidator.mergeAndValidate(
                manifest: manifest,
                currentValues: current,
                patch: patch
            )
            try writeAtomic(moduleID: manifest.id, values: effective)
            return (effective, changed)
        }
    }

    func initializeDefaults(manifest: ModuleManifest) throws -> [String: AnyCodableValue] {
        try lock.withLock {
            let effective = loadEffectiveUnlocked(manifest: manifest)
            let url = settingsURL(for: manifest.id)
            if !FileManager.default.fileExists(atPath: url.path) {
                try writeAtomic(moduleID: manifest.id, values: effective)
            }
            return effective
        }
    }

    func delete(moduleID: String) {
        lock.withLock {
            let url = settingsURL(for: moduleID)
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func loadEffectiveUnlocked(manifest: ModuleManifest) -> [String: AnyCodableValue] {
        var defaults = ModuleSettingsValidator.buildDefaults(manifest: manifest)
        let url = settingsURL(for: manifest.id)
        guard let data = try? Data(contentsOf: url),
              let persisted = try? JSONDecoder().decode([String: AnyCodableValue].self, from: data) else {
            return defaults
        }
        for schema in manifest.settingItems {
            if let val = persisted[schema.key],
               let validated = try? ModuleSettingsValidator.validateSingleValue(schema: schema, value: val) {
                defaults[schema.key] = validated
            }
        }
        return defaults
    }

    private func writeAtomic(moduleID: String, values: [String: AnyCodableValue]) throws {
        try FileManager.default.createDirectory(at: settingsDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(values)
        try data.write(to: settingsURL(for: moduleID), options: .atomic)
    }

    private func settingsURL(for moduleID: String) -> URL {
        settingsDirectory.appendingPathComponent("\(moduleID).json")
    }
}

struct PluginBlacklistEntry: Codable, Equatable {
    let moduleId: String
    let version: String?
    let reason: String
}

private struct PluginBlacklistDocument: Codable {
    let entries: [PluginBlacklistEntry]
}

final class PluginBlacklistStore {
    private let fileURL: URL

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    func findMatch(moduleID: String, version: String) -> PluginBlacklistEntry? {
        guard let data = try? Data(contentsOf: fileURL),
              let doc = try? JSONDecoder().decode(PluginBlacklistDocument.self, from: data) else {
            return nil
        }
        return doc.entries.first { entry in
            entry.moduleId == moduleID && (entry.version == nil || entry.version?.isEmpty == true || entry.version == version)
        }
    }
}

// 免责声明：隐藏插件的解锁码仅为可见性门槛，本地校验可被逆向提取；通过逆向、提取解锁码等方式显示或使用隐藏插件，属使用者自行行为，由此产生的任何后果由使用者自行承担，作者不承担责任。
// Disclaimer: Hidden-plugin unlock codes are strictly a visibility gate and local verification can be reverse-engineered or extracted; revealing or using a hidden plugin via reverse engineering, code extraction, or similar means is solely the user's own act, and the user assumes all resulting consequences with no liability to the author.
enum PluginUnlockCode {
    static let expectedLength = 8
    static let minDigitCount = 4
    static let maxDigitCount = 6

    /// Normalizes user input by stripping all whitespace and uppercasing ASCII letters.
    static func normalize(_ raw: String) -> String {
        raw.filter { !$0.isWhitespace }.uppercased()
    }

    /// Checks whether the normalized code is 8 ASCII alphanumeric characters with 4 to 6 digits.
    static func isValidFormat(_ raw: String) -> Bool {
        let normalized = normalize(raw)
        guard normalized.count == expectedLength else { return false }
        var digitCount = 0
        for scalar in normalized.unicodeScalars {
            if scalar.value >= 0x30 && scalar.value <= 0x39 {
                digitCount += 1
            } else if scalar.value >= 0x41 && scalar.value <= 0x5A {
                continue
            } else {
                return false
            }
        }
        return digitCount >= minDigitCount && digitCount <= maxDigitCount
    }

    /// Computes lowercase hex SHA-256 of the normalized unlock code.
    static func sha256Hex(for raw: String) -> String {
        ModuleSignatureVerifier.sha256Hex(Data(normalize(raw).utf8))
    }

    /// Verifies raw code input against a manifest's lowercase hex SHA-256 unlock hash.
    static func matches(rawCode: String, expectedSha256: String?) -> Bool {
        guard let expected = expectedSha256?.trimmingCharacters(in: .whitespacesAndNewlines),
              expected.count == 64,
              isValidFormat(rawCode) else {
            return false
        }
        return sha256Hex(for: rawCode) == expected.lowercased()
    }
}

private struct PluginHiddenStateDocument: Codable, Equatable {
    var unlockedPluginIds: [String]
    var manuallyHiddenPluginIds: [String]
}

final class PluginHiddenStateStore {
    private let fileURL: URL
    private let lock = NSLock()

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    func loadUnlockedIDs() -> Set<String> {
        lock.withLock { Set(readDocumentUnlocked().unlockedPluginIds) }
    }

    func isUnlocked(_ pluginID: String) -> Bool {
        lock.withLock { readDocumentUnlocked().unlockedPluginIds.contains(pluginID) }
    }

    func isManuallyHidden(_ pluginID: String) -> Bool {
        lock.withLock { readDocumentUnlocked().manuallyHiddenPluginIds.contains(pluginID) }
    }

    @discardableResult
    func markUnlocked(_ pluginID: String) throws -> Bool {
        try lock.withLock {
            var doc = readDocumentUnlocked()
            var unlocked = Set(doc.unlockedPluginIds)
            var hidden = Set(doc.manuallyHiddenPluginIds)
            let changed = unlocked.insert(pluginID).inserted || hidden.remove(pluginID) != nil
            if changed {
                doc.unlockedPluginIds = unlocked.sorted()
                doc.manuallyHiddenPluginIds = hidden.sorted()
                try writeDocumentUnlocked(doc)
            }
            return changed
        }
    }

    @discardableResult
    func markUnlockedIfNotManuallyHidden(_ pluginID: String) -> Bool {
        lock.withLock {
            var doc = readDocumentUnlocked()
            if doc.manuallyHiddenPluginIds.contains(pluginID) {
                return false
            }
            var unlocked = Set(doc.unlockedPluginIds)
            if unlocked.insert(pluginID).inserted {
                doc.unlockedPluginIds = unlocked.sorted()
                try? writeDocumentUnlocked(doc)
                return true
            }
            return false
        }
    }

    @discardableResult
    func markManuallyHidden(_ pluginID: String) throws -> Bool {
        try lock.withLock {
            var doc = readDocumentUnlocked()
            var unlocked = Set(doc.unlockedPluginIds)
            var hidden = Set(doc.manuallyHiddenPluginIds)
            let changed = unlocked.remove(pluginID) != nil || hidden.insert(pluginID).inserted
            if changed {
                doc.unlockedPluginIds = unlocked.sorted()
                doc.manuallyHiddenPluginIds = hidden.sorted()
                try writeDocumentUnlocked(doc)
            }
            return changed
        }
    }

    func clear(_ pluginID: String) {
        lock.withLock {
            var doc = readDocumentUnlocked()
            var unlocked = Set(doc.unlockedPluginIds)
            var hidden = Set(doc.manuallyHiddenPluginIds)
            let changed = unlocked.remove(pluginID) != nil || hidden.remove(pluginID) != nil
            if changed {
                doc.unlockedPluginIds = unlocked.sorted()
                doc.manuallyHiddenPluginIds = hidden.sorted()
                try? writeDocumentUnlocked(doc)
            }
        }
    }

    private func readDocumentUnlocked() -> PluginHiddenStateDocument {
        guard let data = try? Data(contentsOf: fileURL),
              let doc = try? JSONDecoder().decode(PluginHiddenStateDocument.self, from: data) else {
            return PluginHiddenStateDocument(unlockedPluginIds: [], manuallyHiddenPluginIds: [])
        }
        return doc
    }

    private func writeDocumentUnlocked(_ doc: PluginHiddenStateDocument) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(doc)
        try data.write(to: fileURL, options: .atomic)
    }
}

struct PluginRegistryRecord: Codable, Equatable {
    let id: String
    let version: String
    var enabled: Bool
    var hasBeenEnabled: Bool
    let installedAtUtc: String
    let signatureKeyId: String
    let trustTier: String
}

struct PluginSnapshot: Equatable, Identifiable {
    let manifest: ModuleManifest
    let state: ModuleLifecycleState
    let enabled: Bool
    let isPreRegistered: Bool
    let canUninstall: Bool
    let signatureKeyID: String
    let installedAtUtc: String
    let settings: [String: AnyCodableValue]
    let internalPrivileges: [PluginInternalPrivilege]
    let disabledReason: String?
    let isUnlocked: Bool

    var id: String { manifest.id }
    var version: String { manifest.version }
    var isOfficial: Bool { manifest.trustTier == ModuleTrustTiers.official }
    var isOfficialNode: Bool { manifest.id == PluginFrameworkConstants.officialNodePluginID }
    var isHiddenByDefault: Bool { manifest.isHiddenByDefault }
    var isVisibleInCenter: Bool { !isHiddenByDefault || isUnlocked }
    var canRehide: Bool { isHiddenByDefault && isUnlocked }
}

struct PendingPluginImport: Equatable, Identifiable {
    let token: String
    let manifest: ModuleManifest
    let verification: ModuleSignatureVerificationResult
    let stagingDirectory: URL

    var id: String { token }
}

/// Minimal iOS plugin host: pre-registers official plugins (Official Node), verifies & imports
/// signed .zip packages, manages lifecycle states, and validates/persists settings schema.
@MainActor
final class PluginRegistryManager: ObservableObject {
    static let shared = PluginRegistryManager()

    @Published private(set) var plugins: [PluginSnapshot] = []
    @Published private(set) var visiblePlugins: [PluginSnapshot] = []
    @Published private(set) var pendingImport: PendingPluginImport?

    private let rootDirectory: URL
    private let packagesDirectory: URL
    private let stagingDirectory: URL
    private let registryURL: URL
    private let settingsStore: ModuleSettingsStore
    private let blacklistStore: PluginBlacklistStore
    private let hiddenStateStore: PluginHiddenStateStore
    private let verifier: ModuleSignatureVerifier
    private let hostApiVersion: String

    private var officialNodeState: ModuleLifecycleState = .notEnabled
    private var officialNodeEnabled = false
    private var officialNodeDisabledReason: String?
    private var officialNodeExistingUser = false

    init(
        rootDirectory: URL? = nil,
        verifier: ModuleSignatureVerifier = ModuleSignatureVerifier(),
        hostApiVersion: String = PluginFrameworkConstants.hostApiVersion
    ) {
        let base = rootDirectory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PicHarbor/plugins", isDirectory: true)
        self.rootDirectory = base
        self.packagesDirectory = base.appendingPathComponent("packages", isDirectory: true)
        self.stagingDirectory = base.appendingPathComponent("staging", isDirectory: true)
        self.registryURL = base.appendingPathComponent("registry.json")
        self.settingsStore = ModuleSettingsStore(settingsDirectory: base.appendingPathComponent("settings", isDirectory: true))
        self.blacklistStore = PluginBlacklistStore(fileURL: base.appendingPathComponent("blacklist.json"))
        self.hiddenStateStore = PluginHiddenStateStore(fileURL: base.appendingPathComponent("hidden-state.json"))
        self.verifier = verifier
        self.hostApiVersion = hostApiVersion

        try? FileManager.default.createDirectory(at: packagesDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        reload()
    }

    func syncOfficialNodeState(
        isLoggedIn: Bool,
        isOfficialNodeActive: Bool,
        unavailableReason: OfficialNodeUnavailableReason?,
        hasBeenEnabledPreviously: Bool
    ) {
        let nextState: ModuleLifecycleState
        if isOfficialNodeActive {
            nextState = .running
        } else if unavailableReason == .disabled {
            nextState = .disabled
        } else if isLoggedIn || hasBeenEnabledPreviously {
            nextState = .stopped
        } else {
            nextState = .notEnabled
        }
        let nextReason = nextState == .disabled ? unavailableReason?.statusBanner : nil
        let nextExistingUser = isLoggedIn || isOfficialNodeActive || hasBeenEnabledPreviously
        var unlockedChanged = false
        if nextExistingUser {
            unlockedChanged = hiddenStateStore.markUnlockedIfNotManuallyHidden(PluginFrameworkConstants.officialNodePluginID)
        }
        if officialNodeState != nextState
            || officialNodeEnabled != isOfficialNodeActive
            || officialNodeDisabledReason != nextReason
            || officialNodeExistingUser != nextExistingUser
            || unlockedChanged {
            officialNodeState = nextState
            officialNodeEnabled = isOfficialNodeActive
            officialNodeDisabledReason = nextReason
            officialNodeExistingUser = nextExistingUser
            reload()
        }
    }

    func plugin(id: String) -> PluginSnapshot? {
        plugins.first { $0.id == id }
    }

    @discardableResult
    func unlockPlugin(code rawCode: String) throws -> PluginSnapshot {
        guard PluginUnlockCode.isValidFormat(rawCode) else {
            throw ModuleFrameworkError(
                code: ModuleErrorCodes.unlockCodeInvalidFormat,
                message: L10n.text("请输入 8 位字母数字兑换码（含 4–6 位数字）。")
            )
        }
        let codeHash = PluginUnlockCode.sha256Hex(for: rawCode)
        let matches = plugins.filter { snapshot in
            snapshot.manifest.isHiddenByDefault &&
                snapshot.manifest.unlockCodeSha256?.lowercased() == codeHash
        }
        guard let firstMatch = matches.first else {
            throw ModuleFrameworkError(
                code: ModuleErrorCodes.unlockCodeMismatch,
                message: L10n.text("兑换码无效，请检查后重试。")
            )
        }
        for match in matches {
            _ = try hiddenStateStore.markUnlocked(match.id)
        }
        reload()
        guard let unlocked = plugin(id: firstMatch.id) else {
            throw ModuleFrameworkError(code: ModuleErrorCodes.moduleNotFound, message: L10n.text("未找到指定插件。"))
        }
        return unlocked
    }

    func rehidePlugin(pluginID: String) throws {
        guard let target = plugin(id: pluginID) else {
            throw ModuleFrameworkError(code: ModuleErrorCodes.moduleNotFound, message: L10n.text("未找到指定插件。"))
        }
        guard target.manifest.isHiddenByDefault else {
            throw ModuleFrameworkError(code: ModuleErrorCodes.manifestInvalid, message: L10n.text("该插件不支持重新隐藏。"))
        }
        _ = try hiddenStateStore.markManuallyHidden(pluginID)
        reload()
    }

    func prepareImport(zipURL: URL) throws -> PendingPluginImport {
        cleanupPending()
        let token = UUID().uuidString
        let workDir = stagingDirectory.appendingPathComponent(token, isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        do {
            try PluginZipArchive.extractZipSafely(from: zipURL, to: workDir)
            let manifest = try ModuleManifestParser.loadFromDirectory(workDir, hostApiVersion: hostApiVersion)
            try ModuleManifestParser.validateMobileExecutionLayerPolicy(manifest)

            if manifest.id == PluginFrameworkConstants.officialNodePluginID {
                throw ModuleFrameworkError(
                    code: ModuleErrorCodes.moduleAlreadyInstalled,
                    message: L10n.text("官方节点插件已预注册，不能通过导入包覆盖。")
                )
            }
            let records = loadRegistryRecords()
            if records.contains(where: { $0.id == manifest.id }) {
                throw ModuleFrameworkError(
                    code: ModuleErrorCodes.moduleAlreadyInstalled,
                    message: L10n.text("该插件已安装，请先卸载旧版本后再导入。")
                )
            }
            if let blocked = blacklistStore.findMatch(moduleID: manifest.id, version: manifest.version) {
                throw ModuleFrameworkError(code: ModuleErrorCodes.moduleBlacklisted, message: blocked.reason)
            }

            let verification = try verifier.verifyPackageDirectory(workDir, manifest: manifest)
            let pending = PendingPluginImport(
                token: token,
                manifest: manifest,
                verification: verification,
                stagingDirectory: workDir
            )
            pendingImport = pending
            return pending
        } catch let err as ModuleFrameworkError {
            try? FileManager.default.removeItem(at: workDir)
            throw err
        } catch {
            try? FileManager.default.removeItem(at: workDir)
            throw ModuleFrameworkError(
                code: ModuleErrorCodes.archiveInvalid,
                message: L10n.text("解析插件包失败，请检查文件是否为有效的 ZIP 插件包。")
            )
        }
    }

    func cancelPendingImport() {
        cleanupPending()
    }

    @discardableResult
    func confirmPendingImport(token: String) throws -> PluginSnapshot {
        guard let pending = pendingImport else {
            throw ModuleFrameworkError(code: ModuleErrorCodes.moduleNotFound, message: L10n.text("没有待确认的插件导入任务。"))
        }
        guard pending.token == token else {
            throw ModuleFrameworkError(code: ModuleErrorCodes.moduleNotFound, message: L10n.text("待确认的插件导入已失效，请重新选择文件。"))
        }
        let targetDir = packagesDirectory.appendingPathComponent(pending.manifest.id, isDirectory: true)
        try? FileManager.default.removeItem(at: targetDir)
        do {
            try FileManager.default.copyItem(at: pending.stagingDirectory, to: targetDir)
            _ = try settingsStore.initializeDefaults(manifest: pending.manifest)
            var records = loadRegistryRecords().filter { $0.id != pending.manifest.id }
            records.append(
                PluginRegistryRecord(
                    id: pending.manifest.id,
                    version: pending.manifest.version,
                    enabled: false,
                    hasBeenEnabled: false,
                    installedAtUtc: ISO8601DateFormatter().string(from: Date()),
                    signatureKeyId: pending.verification.keyID,
                    trustTier: pending.verification.trustTier
                )
            )
            try saveRegistryRecords(records)
            cleanupPending()
            reload()
            guard let installed = plugin(id: pending.manifest.id) else {
                throw ModuleFrameworkError(code: ModuleErrorCodes.archiveInvalid, message: L10n.text("安装插件失败，请重试。"))
            }
            return installed
        } catch let err as ModuleFrameworkError {
            try? FileManager.default.removeItem(at: targetDir)
            cleanupPending()
            throw err
        } catch {
            try? FileManager.default.removeItem(at: targetDir)
            cleanupPending()
            throw ModuleFrameworkError(code: ModuleErrorCodes.archiveInvalid, message: L10n.text("安装插件失败，请重试。"))
        }
    }

    @discardableResult
    func setPluginEnabled(pluginID: String, enabled: Bool) throws -> PluginSnapshot {
        guard pluginID != PluginFrameworkConstants.officialNodePluginID else {
            throw ModuleFrameworkError(code: ModuleErrorCodes.manifestInvalid, message: L10n.text("官方节点启停由官方节点控制器管理。"))
        }
        var records = loadRegistryRecords()
        guard let idx = records.firstIndex(where: { $0.id == pluginID }) else {
            throw ModuleFrameworkError(code: ModuleErrorCodes.moduleNotFound, message: L10n.text("未找到指定插件。"))
        }
        let pkgDir = packagesDirectory.appendingPathComponent(pluginID, isDirectory: true)
        let manifest = try ModuleManifestParser.loadFromDirectory(pkgDir, hostApiVersion: hostApiVersion)
        if enabled {
            if let blocked = blacklistStore.findMatch(moduleID: manifest.id, version: manifest.version) {
                records[idx].enabled = false
                try saveRegistryRecords(records)
                reload()
                throw ModuleFrameworkError(code: ModuleErrorCodes.moduleBlacklisted, message: blocked.reason)
            }
            try ModuleManifestParser.validateMobileExecutionLayerPolicy(manifest)
            _ = try verifier.verifyPackageDirectory(pkgDir, manifest: manifest)
            records[idx].enabled = true
            records[idx].hasBeenEnabled = true
        } else {
            records[idx].enabled = false
        }
        try saveRegistryRecords(records)
        reload()
        guard let updated = plugin(id: pluginID) else {
            throw ModuleFrameworkError(code: ModuleErrorCodes.moduleNotFound, message: L10n.text("未找到指定插件。"))
        }
        return updated
    }

    @discardableResult
    func savePluginSettings(pluginID: String, patch: [String: AnyCodableValue]) throws -> [String: AnyCodableValue] {
        let manifest: ModuleManifest
        if pluginID == PluginFrameworkConstants.officialNodePluginID {
            manifest = Self.officialNodeManifest()
        } else {
            let pkgDir = packagesDirectory.appendingPathComponent(pluginID, isDirectory: true)
            guard FileManager.default.fileExists(atPath: pkgDir.path) else {
                throw ModuleFrameworkError(code: ModuleErrorCodes.moduleNotFound, message: L10n.text("未找到指定插件。"))
            }
            manifest = try ModuleManifestParser.loadFromDirectory(pkgDir, hostApiVersion: hostApiVersion)
        }
        let (effective, _) = try settingsStore.savePatch(manifest: manifest, patch: patch)
        reload()
        return effective
    }

    func uninstallPlugin(pluginID: String) throws {
        guard pluginID != PluginFrameworkConstants.officialNodePluginID else {
            throw ModuleFrameworkError(code: ModuleErrorCodes.manifestInvalid, message: L10n.text("官方预注册插件不支持卸载。"))
        }
        var records = loadRegistryRecords()
        let before = records.count
        records.removeAll { $0.id == pluginID }
        guard records.count != before else {
            throw ModuleFrameworkError(code: ModuleErrorCodes.moduleNotFound, message: L10n.text("未找到指定插件。"))
        }
        try saveRegistryRecords(records)
        try? FileManager.default.removeItem(at: packagesDirectory.appendingPathComponent(pluginID, isDirectory: true))
        settingsStore.delete(moduleID: pluginID)
        hiddenStateStore.clear(pluginID)
        reload()
    }

    func reload() {
        let unlockedIDs = hiddenStateStore.loadUnlockedIDs()
        var result: [PluginSnapshot] = [buildOfficialNodeSnapshot()]
        for record in loadRegistryRecords() {
            let pkgDir = packagesDirectory.appendingPathComponent(record.id, isDirectory: true)
            guard let manifest = try? ModuleManifestParser.loadFromDirectory(pkgDir, hostApiVersion: hostApiVersion) else {
                continue
            }
            let blocked = blacklistStore.findMatch(moduleID: manifest.id, version: manifest.version)
            let state: ModuleLifecycleState
            if blocked != nil {
                state = .disabled
            } else if record.enabled {
                state = .running
            } else if record.hasBeenEnabled {
                state = .stopped
            } else {
                state = .notEnabled
            }
            let isUnlocked = !manifest.isHiddenByDefault || unlockedIDs.contains(manifest.id)
            result.append(
                PluginSnapshot(
                    manifest: manifest,
                    state: state,
                    enabled: state == .running,
                    isPreRegistered: false,
                    canUninstall: true,
                    signatureKeyID: record.signatureKeyId,
                    installedAtUtc: record.installedAtUtc,
                    settings: settingsStore.loadEffective(manifest: manifest),
                    internalPrivileges: [],
                    disabledReason: blocked?.reason,
                    isUnlocked: isUnlocked
                )
            )
        }
        plugins = result
        visiblePlugins = result.filter(\.isVisibleInCenter)
    }

    private func buildOfficialNodeSnapshot() -> PluginSnapshot {
        let officialID = PluginFrameworkConstants.officialNodePluginID
        let isUnlocked = hiddenStateStore.isUnlocked(officialID) ||
            (officialNodeExistingUser && !hiddenStateStore.isManuallyHidden(officialID))
        return PluginSnapshot(
            manifest: Self.officialNodeManifest(),
            state: officialNodeState,
            enabled: officialNodeEnabled,
            isPreRegistered: true,
            canUninstall: false,
            signatureKeyID: PluginFrameworkConstants.officialSigningKeyID,
            installedAtUtc: "pre-registered",
            settings: [:],
            internalPrivileges: Self.officialNodeInternalPrivileges(),
            disabledReason: officialNodeDisabledReason,
            isUnlocked: isUnlocked
        )
    }

    private func cleanupPending() {
        if let pending = pendingImport {
            try? FileManager.default.removeItem(at: pending.stagingDirectory)
        }
        pendingImport = nil
    }

    private func loadRegistryRecords() -> [PluginRegistryRecord] {
        guard let data = try? Data(contentsOf: registryURL),
              let records = try? JSONDecoder().decode([PluginRegistryRecord].self, from: data) else {
            return []
        }
        return records.filter { !$0.id.isEmpty }
    }

    private func saveRegistryRecords(_ records: [PluginRegistryRecord]) throws {
        try FileManager.default.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(records)
        try data.write(to: registryURL, options: .atomic)
    }

    static func officialNodeManifest() -> ModuleManifest {
        ModuleManifest(
            schemaVersion: PluginFrameworkConstants.manifestSchemaVersion,
            id: PluginFrameworkConstants.officialNodePluginID,
            name: L10n.text("官方节点"),
            nameKey: L10n.text("官方节点"),
            description: L10n.text("PicHarbor 官方托管内置节点插件，提供免配置中转连接与匿名连接遥测。"),
            descriptionKey: L10n.text("PicHarbor 官方托管内置节点插件，提供免配置中转连接与匿名连接遥测。"),
            version: PluginFrameworkConstants.officialNodePluginVersion,
            author: "PicHarbor Official",
            trustTier: ModuleTrustTiers.official,
            minHostApiVersion: PluginFrameworkConstants.hostApiVersion,
            execution: ModuleExecutionSpec(
                kind: ModuleExecutionLayers.remoteServer,
                supportedLayers: [ModuleExecutionLayers.remoteServer],
                entry: nil,
                script: nil,
                declarative: nil,
                remote: nil
            ),
            capabilities: [
                ModuleCapabilities.networkEgress,
                ModuleCapabilities.statusReport,
                ModuleCapabilities.settingsRead,
                ModuleCapabilities.settingsWrite,
            ],
            networkEgress: ModuleNetworkEgressDeclaration(
                protocols: ["https", "socks5"],
                allowedHosts: [],
                reasonKey: L10n.text("官方节点账号验证、配额查询、托管节点下发与代理出口连接")
            ),
            contributions: ModuleContributions(),
            i18n: nil,
            // 免责声明：隐藏插件的解锁码仅为可见性门槛，本地校验可被逆向提取；通过逆向、提取解锁码等方式显示或使用隐藏插件，属使用者自行行为，由此产生的任何后果由使用者自行承担，作者不承担责任。
            // Disclaimer: Hidden-plugin unlock codes are strictly a visibility gate and local verification can be reverse-engineered or extracted; revealing or using a hidden plugin via reverse engineering, code extraction, or similar means is solely the user's own act, and the user assumes all resulting consequences with no liability to the author.
            hiddenByDefault: true,
            unlockCodeSha256: PluginFrameworkConstants.officialNodeUnlockCodeSha256
        )
    }

    static func officialNodeInternalPrivileges() -> [PluginInternalPrivilege] {
        [
            PluginInternalPrivilege(
                id: "host.proxy.managed_profile",
                title: L10n.text("受管代理配置通道"),
                description: L10n.text("自动写入并切换隐藏的官方托管代理配置，不影响用户自有代理列表。")
            ),
            PluginInternalPrivilege(
                id: "host.credentials.secure_token",
                title: L10n.text("宿主安全令牌存储"),
                description: L10n.text("通过系统安全存储（Keystore / 钥匙串）持久化官方节点登录会话令牌。")
            ),
            PluginInternalPrivilege(
                id: "host.login_webview.proxy_route",
                title: L10n.text("登录网页代理路由"),
                description: L10n.text("在 Google 账号网页登录时自动将流量路由至已激活的官方节点。")
            ),
            PluginInternalPrivilege(
                id: "host.telemetry.anonymized_upload",
                title: L10n.text("匿名上传连接遥测"),
                description: L10n.text("经注册页明示同意后，采集本地哈希脱敏后的上传连接统计数据。")
            ),
        ]
    }
}
