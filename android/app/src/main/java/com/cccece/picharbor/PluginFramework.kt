package com.cccece.picharbor

import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream
import java.math.BigInteger
import java.security.AlgorithmParameters
import java.security.KeyFactory
import java.security.MessageDigest
import java.security.PublicKey
import java.security.Signature
import java.security.spec.ECGenParameterSpec
import java.security.spec.ECParameterSpec
import java.security.spec.ECPoint
import java.security.spec.ECPublicKeySpec
import java.time.Instant
import java.util.Base64
import java.util.UUID
import java.util.zip.ZipInputStream

object PluginFrameworkConstants {
    const val HOST_API_VERSION = "1.0"
    const val PROTOCOL_VERSION = "1.0"
    const val MANIFEST_SCHEMA_VERSION = 1
    const val MANIFEST_FILE_NAME = "module.json"
    const val SIGNATURE_FILE_NAME = "signature.json"
    const val MAX_MANIFEST_BYTES = 256 * 1024
    const val MAX_SIGNATURE_PAYLOAD_BYTES = 256 * 1024
    const val MAX_ARCHIVE_ENTRIES = 512
    const val MAX_PACKAGE_UNCOMPRESSED_BYTES = 64L * 1024L * 1024L

    const val OFFICIAL_NODE_PLUGIN_ID = "picharbor.official.node"
    const val OFFICIAL_NODE_PLUGIN_VERSION = "1.0.0"

    /** Official ECDSA P-256 signing key shared with desktop ModuleSignatureVerifier & harbor_remote.py. */
    const val OFFICIAL_SIGNING_KEY_ID = "picharbor-2026"
    const val OFFICIAL_PUBLIC_KEY_X = "iuedfHRaV44kApnWvkzd4I8845b5jR3fF-J4ZhT-4d8"
    const val OFFICIAL_PUBLIC_KEY_Y = "VnI6wfaBJwEcODfDuEm8Hw1ck7ucrVV6xfMRma3YH2U"
}

object ModuleCapabilities {
    const val LOGGING = "logging"
    const val SETTINGS_READ = "settings.read"
    const val SETTINGS_WRITE = "settings.write"
    const val STATUS_REPORT = "status.report"
    const val EVENTS_SUBSCRIBE = "events.subscribe"
    const val COMMANDS_REGISTER = "commands.register"
    const val NETWORK_EGRESS = "network.egress"

    val ALL_KNOWN: Set<String> = setOf(
        LOGGING,
        SETTINGS_READ,
        SETTINGS_WRITE,
        STATUS_REPORT,
        EVENTS_SUBSCRIBE,
        COMMANDS_REGISTER,
        NETWORK_EGRESS
    )

    fun title(capability: String): String = when (capability) {
        LOGGING -> "日志上报"
        SETTINGS_READ -> "读取设置"
        SETTINGS_WRITE -> "写入设置"
        STATUS_REPORT -> "状态上报"
        EVENTS_SUBSCRIBE -> "事件订阅"
        COMMANDS_REGISTER -> "命令注册"
        NETWORK_EGRESS -> "网络出口"
        else -> capability
    }

    fun description(capability: String): String = when (capability) {
        LOGGING -> "允许插件向宿主输出结构化运行日志。"
        SETTINGS_READ -> "允许插件读取自身的持久化设置。"
        SETTINGS_WRITE -> "允许插件修改并保存自身的持久化设置。"
        STATUS_REPORT -> "允许插件向宿主上报健康状态与运行摘要。"
        EVENTS_SUBSCRIBE -> "允许插件订阅宿主公开的运行事件。"
        COMMANDS_REGISTER -> "允许插件注册声明的命令入口。"
        NETWORK_EGRESS -> "允许插件声明并使用网络出口或代理通道能力。"
        else -> "插件声明的宿主能力。"
    }
}

object ModuleExecutionLayers {
    const val DECLARATIVE = "declarative"
    const val JS_SANDBOX = "js_sandbox"
    const val REMOTE_SERVER = "remote_server"
    const val NATIVE_PROCESS = "native_process"

    val ALL_KNOWN: Set<String> = setOf(
        DECLARATIVE,
        JS_SANDBOX,
        REMOTE_SERVER,
        NATIVE_PROCESS
    )

    /** Mobile host accepts only declarative and remote_server layers in this round. */
    val SUPPORTED_MOBILE: Set<String> = setOf(
        DECLARATIVE,
        REMOTE_SERVER
    )

    fun label(layer: String): String = when (layer) {
        DECLARATIVE -> "声明式"
        JS_SANDBOX -> "JS 沙箱"
        REMOTE_SERVER -> "服务器遥控"
        NATIVE_PROCESS -> "原生进程"
        else -> layer
    }
}

object ModuleTrustTiers {
    const val OFFICIAL = "official"
    const val THIRD_PARTY = "third_party"

    val ALL_KNOWN: Set<String> = setOf(OFFICIAL, THIRD_PARTY)

    fun label(tier: String): String = when (tier) {
        OFFICIAL -> "官方"
        THIRD_PARTY -> "第三方"
        else -> tier
    }
}

object ModuleSettingTypes {
    const val STRING = "string"
    const val INTEGER = "integer"
    const val NUMBER = "number"
    const val BOOLEAN = "boolean"
    const val SELECT = "select"

    val ALL_KNOWN: Set<String> = setOf(STRING, INTEGER, NUMBER, BOOLEAN, SELECT)
}

object ModuleErrorCodes {
    const val MANIFEST_MISSING = "MODULE_MANIFEST_MISSING"
    const val MANIFEST_INVALID = "MODULE_MANIFEST_INVALID"
    const val INCOMPATIBLE_HOST_API = "MODULE_INCOMPATIBLE_HOST_API"
    const val UNSUPPORTED_EXECUTION_LAYER = "MODULE_UNSUPPORTED_EXECUTION_LAYER"
    const val SIGNATURE_MISSING = "MODULE_SIGNATURE_MISSING"
    const val SIGNATURE_KEY = "MODULE_SIGNATURE_KEY"
    const val SIGNATURE_FORMAT = "MODULE_SIGNATURE_FORMAT"
    const val SIGNATURE_INVALID = "MODULE_SIGNATURE_INVALID"
    const val SIGNATURE_PAYLOAD_MISMATCH = "MODULE_SIGNATURE_PAYLOAD_MISMATCH"
    const val PACKAGE_INTEGRITY_FAILED = "MODULE_PACKAGE_INTEGRITY_FAILED"
    const val THIRD_PARTY_NOT_SUPPORTED = "MODULE_THIRD_PARTY_NOT_SUPPORTED"
    const val MODULE_BLACKLISTED = "MODULE_BLACKLISTED"
    const val MODULE_NOT_FOUND = "MODULE_NOT_FOUND"
    const val MODULE_ALREADY_INSTALLED = "MODULE_ALREADY_INSTALLED"
    const val SETTINGS_INVALID = "MODULE_SETTINGS_INVALID"
    const val ARCHIVE_INVALID = "MODULE_ARCHIVE_INVALID"
}

class ModuleFrameworkException(
    val code: String,
    override val message: String,
    cause: Throwable? = null
) : Exception(message, cause)

enum class ModuleLifecycleState(val wireName: String) {
    NOT_ENABLED("NotEnabled"),
    RUNNING("Running"),
    STOPPED("Stopped"),
    CRASHED("Crashed"),
    DISABLED("Disabled");

    fun displayLabel(): String = when (this) {
        NOT_ENABLED -> "未启用"
        RUNNING -> "运行中"
        STOPPED -> "已停止"
        CRASHED -> "异常"
        DISABLED -> "被禁用"
    }
}

data class ModuleApiVersion(val major: Int, val minor: Int) : Comparable<ModuleApiVersion> {
    override fun compareTo(other: ModuleApiVersion): Int {
        val cmp = major.compareTo(other.major)
        return if (cmp != 0) cmp else minor.compareTo(other.minor)
    }

    override fun toString(): String = "$major.$minor"

    companion object {
        fun tryParse(raw: String?): ModuleApiVersion? {
            if (raw.isNullOrBlank()) return null
            val parts = raw.trim().split('.')
            if (parts.size != 2) return null
            val major = parts[0].toIntOrNull() ?: return null
            val minor = parts[1].toIntOrNull() ?: return null
            if (major < 0 || minor < 0) return null
            return ModuleApiVersion(major, minor)
        }

        fun isHostCompatible(hostVersion: ModuleApiVersion, minRequiredVersion: ModuleApiVersion): Boolean =
            hostVersion.major == minRequiredVersion.major && hostVersion.minor >= minRequiredVersion.minor
    }
}

data class ModuleProcessEntry(
    val command: String,
    val args: List<String> = emptyList(),
    val workingDirectory: String? = null,
    val env: Map<String, String>? = null,
    val platformOverrides: Map<String, ModuleProcessEntry>? = null
)

data class ModuleExecutionSpec(
    val kind: String,
    val supportedLayers: List<String>? = null,
    val entry: ModuleProcessEntry? = null,
    val script: String? = null,
    val declarative: JSONObject? = null,
    val remote: JSONObject? = null
) {
    fun effectiveLayers(): List<String> {
        val layers = mutableListOf<String>()
        if (kind.isNotBlank()) layers.add(kind.trim())
        supportedLayers?.forEach { layer ->
            val trimmed = layer.trim()
            if (trimmed.isNotEmpty() && trimmed !in layers) {
                layers.add(trimmed)
            }
        }
        return layers
    }
}

data class ModuleNetworkEgressDeclaration(
    val protocols: List<String> = emptyList(),
    val allowedHosts: List<String> = emptyList(),
    val reasonKey: String? = null
) {
    fun validate() {
        val allowedProtocols = setOf("http", "https", "socks5", "tcp")
        for (protocol in protocols) {
            if (protocol.isBlank() || protocol.lowercase() !in allowedProtocols) {
                throw ModuleFrameworkException(
                    ModuleErrorCodes.MANIFEST_INVALID,
                    "不支持的网络出口协议。"
                )
            }
        }
    }
}

data class ModuleSettingOption(
    val value: String,
    val labelKey: String = "",
    val label: String? = null
)

data class ModuleSettingSchemaItem(
    val key: String,
    val type: String,
    val defaultValue: Any? = null,
    val labelKey: String = "",
    val label: String? = null,
    val descriptionKey: String? = null,
    val description: String? = null,
    val required: Boolean = false,
    val secret: Boolean = false,
    val min: Double? = null,
    val max: Double? = null,
    val minLength: Int? = null,
    val maxLength: Int? = null,
    val options: List<ModuleSettingOption>? = null
)

data class ModuleCommandContribution(
    val id: String,
    val title: String? = null,
    val titleKey: String? = null,
    val description: String? = null,
    val descriptionKey: String? = null
)

data class ModuleContributions(
    val settings: List<ModuleSettingSchemaItem> = emptyList(),
    val commands: List<ModuleCommandContribution> = emptyList(),
    val events: List<String> = emptyList(),
    val ui: JSONObject? = null
)

/**
 * Shared PicHarbor module manifest aligned 1:1 with desktop-framework's module.json schemaVersion 1.
 */
data class ModuleManifest(
    val schemaVersion: Int = PluginFrameworkConstants.MANIFEST_SCHEMA_VERSION,
    val id: String,
    val name: String,
    val nameKey: String? = null,
    val description: String? = null,
    val descriptionKey: String? = null,
    val version: String,
    val author: String,
    val trustTier: String = ModuleTrustTiers.OFFICIAL,
    val minHostApiVersion: String = PluginFrameworkConstants.HOST_API_VERSION,
    val execution: ModuleExecutionSpec,
    val capabilities: List<String> = emptyList(),
    val networkEgress: ModuleNetworkEgressDeclaration? = null,
    val contributions: ModuleContributions = ModuleContributions(),
    val i18n: Map<String, Map<String, String>>? = null
) {
    fun resolveText(
        key: String?,
        fallback: String?,
        localeTag: String,
        hostTranslate: (String) -> String
    ): String {
        val candidateKeys = candidateLocaleKeys(localeTag)
        if (!key.isNullOrBlank()) {
            for (loc in candidateKeys) {
                val inline = i18n?.get(loc)?.get(key)
                if (!inline.isNullOrBlank()) return inline
            }
            val hostValue = hostTranslate(key)
            if (hostValue != key && hostValue.isNotBlank()) return hostValue
            val enInline = i18n?.get("en-US")?.get(key) ?: i18n?.get("en")?.get(key)
            if (!enInline.isNullOrBlank()) return enInline
            val zhInline = i18n?.get("zh-CN")?.get(key) ?: i18n?.get("zh-Hans")?.get(key)
            if (!zhInline.isNullOrBlank()) return zhInline
        }
        if (!fallback.isNullOrBlank()) {
            val hostFallback = hostTranslate(fallback)
            return if (hostFallback.isNotBlank()) hostFallback else fallback
        }
        return key.orEmpty()
    }

    companion object {
        private fun candidateLocaleKeys(localeTag: String): List<String> {
            val lower = localeTag.lowercase()
            return when {
                lower.startsWith("en") -> listOf("en-US", "en")
                lower.startsWith("yue") || lower.contains("hk") || lower.contains("hant") ->
                    listOf("zh-HK", "yue-Hant-HK", "zh-Hant-HK")
                else -> listOf("zh-CN", "zh-Hans")
            }
        }
    }
}

data class PluginInternalPrivilege(
    val id: String,
    val title: String,
    val description: String
)

object ModuleManifestParser {
    private val MODULE_ID_REGEX = Regex("^[a-z][a-z0-9]*(?:[._-][a-z0-9]+)*$")
    private val SEMVER_REGEX = Regex("^\\d+\\.\\d+\\.\\d+(?:-[0-9A-Za-z.-]+)?(?:\\+[0-9A-Za-z.-]+)?$")
    private val IDENTIFIER_REGEX = Regex("^[a-zA-Z][a-zA-Z0-9._-]{0,63}$")

    fun loadFromDirectory(packageDirectory: File, hostApiVersion: String = PluginFrameworkConstants.HOST_API_VERSION): ModuleManifest {
        val manifestFile = File(packageDirectory, PluginFrameworkConstants.MANIFEST_FILE_NAME)
        if (!manifestFile.exists() || !manifestFile.isFile) {
            throw ModuleFrameworkException(
                ModuleErrorCodes.MANIFEST_MISSING,
                "插件包缺少 module.json 清单文件。"
            )
        }
        if (manifestFile.length() > PluginFrameworkConstants.MAX_MANIFEST_BYTES) {
            throw ModuleFrameworkException(
                ModuleErrorCodes.MANIFEST_INVALID,
                "插件清单 module.json 体积超过上限。"
            )
        }
        val text = runCatching { manifestFile.readText(Charsets.UTF_8) }.getOrElse {
            throw ModuleFrameworkException(ModuleErrorCodes.MANIFEST_INVALID, "无法读取插件清单 module.json。", it)
        }
        return parseAndValidate(text, hostApiVersion)
    }

    fun parseAndValidate(jsonText: String, hostApiVersion: String = PluginFrameworkConstants.HOST_API_VERSION): ModuleManifest {
        if (jsonText.isBlank()) {
            throw ModuleFrameworkException(ModuleErrorCodes.MANIFEST_INVALID, "插件清单内容为空。")
        }
        val root = runCatching { JSONObject(jsonText) }.getOrElse {
            throw ModuleFrameworkException(ModuleErrorCodes.MANIFEST_INVALID, "插件清单 JSON 格式无效。", it)
        }
        val manifest = decodeManifest(root)
        validate(manifest, hostApiVersion)
        return manifest
    }

    private fun decodeManifest(root: JSONObject): ModuleManifest {
        val schemaVersion = if (root.has("schemaVersion")) root.optInt("schemaVersion", -1) else -1
        val executionObj = root.optJSONObject("execution")
            ?: throw ModuleFrameworkException(ModuleErrorCodes.MANIFEST_INVALID, "插件清单缺少 execution 字段。")
        val execution = ModuleExecutionSpec(
            kind = executionObj.optString("kind", ""),
            supportedLayers = executionObj.optJSONArray("supportedLayers")?.toStringList(),
            entry = executionObj.optJSONObject("entry")?.let(::decodeProcessEntry),
            script = executionObj.optString("script", "").takeIf { executionObj.has("script") && !executionObj.isNull("script") },
            declarative = executionObj.optJSONObject("declarative"),
            remote = executionObj.optJSONObject("remote")
        )

        val capabilities = root.optJSONArray("capabilities")?.toStringList() ?: emptyList()

        val egress = root.optJSONObject("networkEgress")?.let { obj ->
            ModuleNetworkEgressDeclaration(
                protocols = obj.optJSONArray("protocols")?.toStringList() ?: emptyList(),
                allowedHosts = obj.optJSONArray("allowedHosts")?.toStringList() ?: emptyList(),
                reasonKey = obj.optNullableString("reasonKey")
            )
        }

        val contributionsObj = root.optJSONObject("contributions")
        val contributions = if (contributionsObj != null) {
            val settingsArray = contributionsObj.optJSONArray("settings")
            val settings = mutableListOf<ModuleSettingSchemaItem>()
            if (settingsArray != null) {
                for (i in 0 until settingsArray.length()) {
                    val itemObj = settingsArray.optJSONObject(i)
                        ?: throw ModuleFrameworkException(ModuleErrorCodes.MANIFEST_INVALID, "设置项定义格式无效。")
                    val optionsArr = itemObj.optJSONArray("options")
                    val options = if (optionsArr != null) {
                        (0 until optionsArr.length()).map { idx ->
                            val opt = optionsArr.optJSONObject(idx)
                                ?: throw ModuleFrameworkException(ModuleErrorCodes.MANIFEST_INVALID, "下拉选项定义格式无效。")
                            ModuleSettingOption(
                                value = opt.optString("value", ""),
                                labelKey = opt.optString("labelKey", ""),
                                label = opt.optNullableString("label")
                            )
                        }
                    } else null
                    val defaultVal = if (itemObj.has("default") && !itemObj.isNull("default")) itemObj.get("default") else null
                    settings.add(
                        ModuleSettingSchemaItem(
                            key = itemObj.optString("key", ""),
                            type = itemObj.optString("type", ""),
                            defaultValue = defaultVal,
                            labelKey = itemObj.optString("labelKey", ""),
                            label = itemObj.optNullableString("label"),
                            descriptionKey = itemObj.optNullableString("descriptionKey"),
                            description = itemObj.optNullableString("description"),
                            required = itemObj.optBoolean("required", false),
                            secret = itemObj.optBoolean("secret", false),
                            min = if (itemObj.has("min") && !itemObj.isNull("min")) itemObj.optDouble("min") else null,
                            max = if (itemObj.has("max") && !itemObj.isNull("max")) itemObj.optDouble("max") else null,
                            minLength = if (itemObj.has("minLength") && !itemObj.isNull("minLength")) itemObj.optInt("minLength") else null,
                            maxLength = if (itemObj.has("maxLength") && !itemObj.isNull("maxLength")) itemObj.optInt("maxLength") else null,
                            options = options
                        )
                    )
                }
            }

            val commandsArray = contributionsObj.optJSONArray("commands")
            val commands = mutableListOf<ModuleCommandContribution>()
            if (commandsArray != null) {
                for (i in 0 until commandsArray.length()) {
                    val cmdObj = commandsArray.optJSONObject(i)
                        ?: throw ModuleFrameworkException(ModuleErrorCodes.MANIFEST_INVALID, "命令贡献项定义格式无效。")
                    commands.add(
                        ModuleCommandContribution(
                            id = cmdObj.optString("id", ""),
                            title = cmdObj.optNullableString("title"),
                            titleKey = cmdObj.optNullableString("titleKey"),
                            description = cmdObj.optNullableString("description"),
                            descriptionKey = cmdObj.optNullableString("descriptionKey")
                        )
                    )
                }
            }

            val events = contributionsObj.optJSONArray("events")?.toStringList() ?: emptyList()
            ModuleContributions(
                settings = settings,
                commands = commands,
                events = events,
                ui = contributionsObj.optJSONObject("ui")
            )
        } else {
            ModuleContributions()
        }

        val i18nObj = root.optJSONObject("i18n")
        val i18n = if (i18nObj != null) {
            val map = mutableMapOf<String, Map<String, String>>()
            val keys = i18nObj.keys()
            while (keys.hasNext()) {
                val localeKey = keys.next()
                val tableObj = i18nObj.optJSONObject(localeKey) ?: continue
                val table = mutableMapOf<String, String>()
                val tKeys = tableObj.keys()
                while (tKeys.hasNext()) {
                    val k = tKeys.next()
                    table[k] = tableObj.optString(k, "")
                }
                map[localeKey] = table
            }
            map
        } else null

        return ModuleManifest(
            schemaVersion = schemaVersion,
            id = root.optString("id", ""),
            name = root.optString("name", ""),
            nameKey = root.optNullableString("nameKey"),
            description = root.optNullableString("description"),
            descriptionKey = root.optNullableString("descriptionKey"),
            version = root.optString("version", ""),
            author = root.optString("author", ""),
            trustTier = root.optString("trustTier", ""),
            minHostApiVersion = root.optString("minHostApiVersion", ""),
            execution = execution,
            capabilities = capabilities,
            networkEgress = egress,
            contributions = contributions,
            i18n = i18n
        )
    }

    private fun decodeProcessEntry(obj: JSONObject): ModuleProcessEntry {
        val envObj = obj.optJSONObject("env")
        val env = envObj?.let {
            val map = mutableMapOf<String, String>()
            val ks = it.keys()
            while (ks.hasNext()) {
                val k = ks.next()
                map[k] = it.optString(k, "")
            }
            map
        }
        val overridesObj = obj.optJSONObject("platformOverrides")
        val overrides = overridesObj?.let {
            val map = mutableMapOf<String, ModuleProcessEntry>()
            val ks = it.keys()
            while (ks.hasNext()) {
                val k = ks.next()
                it.optJSONObject(k)?.let { sub -> map[k] = decodeProcessEntry(sub) }
            }
            map
        }
        return ModuleProcessEntry(
            command = obj.optString("command", ""),
            args = obj.optJSONArray("args")?.toStringList() ?: emptyList(),
            workingDirectory = obj.optNullableString("workingDirectory"),
            env = env,
            platformOverrides = overrides
        )
    }

    fun validate(manifest: ModuleManifest, hostApiVersion: String = PluginFrameworkConstants.HOST_API_VERSION) {
        if (manifest.schemaVersion != PluginFrameworkConstants.MANIFEST_SCHEMA_VERSION) {
            throw ModuleFrameworkException(
                ModuleErrorCodes.MANIFEST_INVALID,
                "不支持的插件清单版本。"
            )
        }
        if (manifest.id.isBlank() || manifest.id.length !in 3..80 || !MODULE_ID_REGEX.matches(manifest.id)) {
            throw ModuleFrameworkException(
                ModuleErrorCodes.MANIFEST_INVALID,
                "插件 ID 格式无效。"
            )
        }
        if (manifest.name.isBlank() || manifest.name.length > 120) {
            throw ModuleFrameworkException(
                ModuleErrorCodes.MANIFEST_INVALID,
                "插件名称缺失或超过长度限制。"
            )
        }
        if (manifest.version.isBlank() || !SEMVER_REGEX.matches(manifest.version)) {
            throw ModuleFrameworkException(
                ModuleErrorCodes.MANIFEST_INVALID,
                "插件版本号不符合语义化版本规范。"
            )
        }
        if (manifest.author.isBlank() || manifest.author.length > 120) {
            throw ModuleFrameworkException(
                ModuleErrorCodes.MANIFEST_INVALID,
                "插件作者信息缺失或超过长度限制。"
            )
        }
        if (manifest.trustTier !in ModuleTrustTiers.ALL_KNOWN) {
            throw ModuleFrameworkException(
                ModuleErrorCodes.MANIFEST_INVALID,
                "插件信任层级无效。"
            )
        }
        val minRequired = ModuleApiVersion.tryParse(manifest.minHostApiVersion)
            ?: throw ModuleFrameworkException(
                ModuleErrorCodes.MANIFEST_INVALID,
                "插件最低宿主 API 版本格式无效。"
            )
        val currentHost = ModuleApiVersion.tryParse(hostApiVersion)
        if (currentHost != null && !ModuleApiVersion.isHostCompatible(currentHost, minRequired)) {
            throw ModuleFrameworkException(
                ModuleErrorCodes.INCOMPATIBLE_HOST_API,
                "该插件需要更高的宿主 API 版本，当前移动端版本不兼容。"
            )
        }

        validateExecution(manifest.execution)
        validateCapabilities(manifest.capabilities, manifest.networkEgress)
        validateContributions(manifest.contributions)
    }

    private fun validateExecution(execution: ModuleExecutionSpec) {
        if (execution.kind.isBlank() || execution.kind !in ModuleExecutionLayers.ALL_KNOWN) {
            throw ModuleFrameworkException(
                ModuleErrorCodes.MANIFEST_INVALID,
                "插件执行层声明无效。"
            )
        }
        execution.supportedLayers?.forEach { layer ->
            if (layer !in ModuleExecutionLayers.ALL_KNOWN) {
                throw ModuleFrameworkException(
                    ModuleErrorCodes.MANIFEST_INVALID,
                    "插件支持的执行层列表中存在未知项。"
                )
            }
        }
    }

    fun validateMobileExecutionLayerPolicy(manifest: ModuleManifest) {
        val layers = manifest.execution.effectiveLayers()
        if (manifest.execution.kind == ModuleExecutionLayers.NATIVE_PROCESS || ModuleExecutionLayers.NATIVE_PROCESS in layers) {
            throw ModuleFrameworkException(
                ModuleErrorCodes.UNSUPPORTED_EXECUTION_LAYER,
                "移动端不支持原生进程层插件，无法安装。"
            )
        }
        if (manifest.execution.kind == ModuleExecutionLayers.JS_SANDBOX || ModuleExecutionLayers.JS_SANDBOX in layers) {
            throw ModuleFrameworkException(
                ModuleErrorCodes.UNSUPPORTED_EXECUTION_LAYER,
                "移动端本轮暂不支持 JS 沙箱层插件，无法安装。"
            )
        }
        if (manifest.execution.kind !in ModuleExecutionLayers.SUPPORTED_MOBILE) {
            throw ModuleFrameworkException(
                ModuleErrorCodes.UNSUPPORTED_EXECUTION_LAYER,
                "移动端仅支持声明式与服务器遥控层插件。"
            )
        }
    }

    private fun validateCapabilities(capabilities: List<String>, egress: ModuleNetworkEgressDeclaration?) {
        val seen = mutableSetOf<String>()
        for (cap in capabilities) {
            if (cap.isBlank() || cap !in ModuleCapabilities.ALL_KNOWN) {
                throw ModuleFrameworkException(ModuleErrorCodes.MANIFEST_INVALID, "插件声明了未知的宿主能力。")
            }
            if (!seen.add(cap)) {
                throw ModuleFrameworkException(ModuleErrorCodes.MANIFEST_INVALID, "插件能力声明存在重复项。")
            }
        }
        if (egress != null && ModuleCapabilities.NETWORK_EGRESS !in seen) {
            throw ModuleFrameworkException(
                ModuleErrorCodes.MANIFEST_INVALID,
                "声明了 networkEgress 但未请求 network.egress 能力。"
            )
        }
        egress?.validate()
    }

    private fun validateContributions(contributions: ModuleContributions) {
        val settingKeys = mutableSetOf<String>()
        for (item in contributions.settings) {
            if (item.key.isBlank() || !IDENTIFIER_REGEX.matches(item.key)) {
                throw ModuleFrameworkException(ModuleErrorCodes.MANIFEST_INVALID, "插件设置键名格式无效。")
            }
            if (!settingKeys.add(item.key)) {
                throw ModuleFrameworkException(ModuleErrorCodes.MANIFEST_INVALID, "插件设置键名重复。")
            }
            if (item.type !in ModuleSettingTypes.ALL_KNOWN) {
                throw ModuleFrameworkException(ModuleErrorCodes.MANIFEST_INVALID, "插件设置字段类型不受支持。")
            }
            if (item.labelKey.isBlank() && item.label.isNullOrBlank()) {
                throw ModuleFrameworkException(ModuleErrorCodes.MANIFEST_INVALID, "插件设置字段缺少显示标签。")
            }
            if (item.min != null && item.max != null && item.min > item.max) {
                throw ModuleFrameworkException(ModuleErrorCodes.MANIFEST_INVALID, "插件设置数值范围无效。")
            }
            if (item.minLength != null && item.maxLength != null && item.minLength > item.maxLength) {
                throw ModuleFrameworkException(ModuleErrorCodes.MANIFEST_INVALID, "插件设置文本长度范围无效。")
            }
            if (item.type == ModuleSettingTypes.SELECT) {
                val opts = item.options
                if (opts.isNullOrEmpty()) {
                    throw ModuleFrameworkException(ModuleErrorCodes.MANIFEST_INVALID, "下拉设置项至少需要一个选项。")
                }
                val seenOpts = mutableSetOf<String>()
                for (opt in opts) {
                    if (opt.value.isBlank() || !seenOpts.add(opt.value)) {
                        throw ModuleFrameworkException(ModuleErrorCodes.MANIFEST_INVALID, "下拉选项值缺失或重复。")
                    }
                    if (opt.labelKey.isBlank() && opt.label.isNullOrBlank()) {
                        throw ModuleFrameworkException(ModuleErrorCodes.MANIFEST_INVALID, "下拉选项缺少显示标签。")
                    }
                }
            }
            if (item.defaultValue != null) {
                ModuleSettingsValidator.validateSingleValue(item, item.defaultValue)
            }
        }

        val commandIds = mutableSetOf<String>()
        for (cmd in contributions.commands) {
            if (cmd.id.isBlank() || !IDENTIFIER_REGEX.matches(cmd.id)) {
                throw ModuleFrameworkException(ModuleErrorCodes.MANIFEST_INVALID, "命令贡献 ID 格式无效。")
            }
            if (!commandIds.add(cmd.id)) {
                throw ModuleFrameworkException(ModuleErrorCodes.MANIFEST_INVALID, "命令贡献 ID 重复。")
            }
        }
        for (topic in contributions.events) {
            if (topic.isBlank() || topic.length > 100) {
                throw ModuleFrameworkException(ModuleErrorCodes.MANIFEST_INVALID, "事件订阅主题无效。")
            }
        }
    }

    private fun JSONObject.optNullableString(key: String): String? =
        if (has(key) && !isNull(key)) optString(key) else null

    private fun JSONArray.toStringList(): List<String> =
        (0 until length()).map { getString(it) }
}

data class ModuleTrustedPublicKey(
    val keyId: String,
    val xBase64Url: String,
    val yBase64Url: String,
    val trustTier: String = ModuleTrustTiers.OFFICIAL
) {
    fun createPublicKey(): PublicKey {
        val xBytes = decodeBase64Url(xBase64Url)
        val yBytes = decodeBase64Url(yBase64Url)
        if (xBytes.size != 32 || yBytes.size != 32) {
            throw ModuleFrameworkException(
                ModuleErrorCodes.SIGNATURE_KEY,
                "受信任公钥坐标长度无效。"
            )
        }
        val params = AlgorithmParameters.getInstance("EC")
        params.init(ECGenParameterSpec("secp256r1"))
        val spec = params.getParameterSpec(ECParameterSpec::class.java)
        val point = ECPoint(BigInteger(1, xBytes), BigInteger(1, yBytes))
        val keySpec = ECPublicKeySpec(point, spec)
        return KeyFactory.getInstance("EC").generatePublic(keySpec)
    }

    companion object {
        fun decodeBase64Url(value: String): ByteArray {
            val normalized = value.replace('-', '+').replace('_', '/')
            val padded = when (normalized.length % 4) {
                0 -> normalized
                2 -> "$normalized=="
                3 -> "$normalized="
                else -> throw IllegalArgumentException("Invalid base64url length")
            }
            return Base64.getDecoder().decode(padded)
        }

        fun encodeBase64Url(bytes: ByteArray): String =
            Base64.getEncoder().encodeToString(bytes).trimEnd('=').replace('+', '-').replace('/', '_')
    }
}

class ModuleTrustKeyRing(trustedKeys: List<ModuleTrustedPublicKey>) {
    private val keys: Map<String, ModuleTrustedPublicKey> =
        trustedKeys.filter { it.keyId.isNotBlank() }.associateBy { it.keyId }

    fun getKey(keyId: String?): ModuleTrustedPublicKey? =
        if (keyId.isNullOrBlank()) null else keys[keyId]

    companion object {
        val OFFICIAL_DEFAULT: ModuleTrustKeyRing = ModuleTrustKeyRing(
            listOf(
                ModuleTrustedPublicKey(
                    keyId = PluginFrameworkConstants.OFFICIAL_SIGNING_KEY_ID,
                    xBase64Url = PluginFrameworkConstants.OFFICIAL_PUBLIC_KEY_X,
                    yBase64Url = PluginFrameworkConstants.OFFICIAL_PUBLIC_KEY_Y,
                    trustTier = ModuleTrustTiers.OFFICIAL
                )
            )
        )
    }
}

data class ModuleSignatureVerificationResult(
    val keyId: String,
    val trustTier: String,
    val verifiedFileCount: Int
)

/**
 * Verifies official ECDSA/SHA-256 countersignatures (NIST P-256 strict ASN.1 DER)
 * and complete SHA-256 package file integrity, aligned with desktop ModuleSignatureVerifier & harbor_remote.py.
 */
class ModuleSignatureVerifier(
    private val keyRing: ModuleTrustKeyRing = ModuleTrustKeyRing.OFFICIAL_DEFAULT
) {
    fun verifyPackageDirectory(packageDirectory: File, manifest: ModuleManifest): ModuleSignatureVerificationResult {
        if (manifest.trustTier != ModuleTrustTiers.OFFICIAL) {
            throw ModuleFrameworkException(
                ModuleErrorCodes.THIRD_PARTY_NOT_SUPPORTED,
                "当前仅允许安装通过官方副署验证的插件包。"
            )
        }

        val sigFile = File(packageDirectory, PluginFrameworkConstants.SIGNATURE_FILE_NAME)
        if (!sigFile.exists() || !sigFile.isFile) {
            throw ModuleFrameworkException(
                ModuleErrorCodes.SIGNATURE_MISSING,
                "插件包缺少官方副署文件 signature.json，已拒绝安装。"
            )
        }

        val envelope = runCatching { JSONObject(sigFile.readText(Charsets.UTF_8)) }.getOrElse {
            throw ModuleFrameworkException(
                ModuleErrorCodes.SIGNATURE_FORMAT,
                "签名文件 signature.json 格式无效，已拒绝安装。",
                it
            )
        }

        val keyId = envelope.optString("key_id", "")
        val payloadB64 = envelope.optString("payload", "")
        val sigB64 = envelope.optString("signature", "")
        if (keyId.isBlank() || payloadB64.isBlank() || sigB64.isBlank()) {
            throw ModuleFrameworkException(
                ModuleErrorCodes.SIGNATURE_FORMAT,
                "签名信封缺少 key_id、payload 或 signature 字段。"
            )
        }

        val trustedKey = keyRing.getKey(keyId)
            ?: throw ModuleFrameworkException(
                ModuleErrorCodes.SIGNATURE_KEY,
                "签名密钥未受官方信任，已拒绝安装。"
            )
        if (trustedKey.trustTier != ModuleTrustTiers.OFFICIAL) {
            throw ModuleFrameworkException(
                ModuleErrorCodes.THIRD_PARTY_NOT_SUPPORTED,
                "签名密钥无权签发官方插件，已拒绝安装。"
            )
        }

        val rawPayload = runCatching { Base64.getDecoder().decode(payloadB64) }.getOrElse {
            throw ModuleFrameworkException(ModuleErrorCodes.SIGNATURE_FORMAT, "签名载荷 Base64 解码失败。", it)
        }
        val rawSig = runCatching { Base64.getDecoder().decode(sigB64) }.getOrElse {
            throw ModuleFrameworkException(ModuleErrorCodes.SIGNATURE_FORMAT, "签名数据 Base64 解码失败。", it)
        }

        if (rawPayload.isEmpty() || rawPayload.size > PluginFrameworkConstants.MAX_SIGNATURE_PAYLOAD_BYTES || !isStrictDerEcdsaSignature(rawSig)) {
            throw ModuleFrameworkException(
                ModuleErrorCodes.SIGNATURE_FORMAT,
                "签名不符合严格的 DER ECDSA/SHA-256 格式规范。"
            )
        }

        val verified = runCatching {
            val sig = Signature.getInstance("SHA256withECDSA")
            sig.initVerify(trustedKey.createPublicKey())
            sig.update(rawPayload)
            sig.verify(rawSig)
        }.getOrDefault(false)

        if (!verified) {
            throw ModuleFrameworkException(
                ModuleErrorCodes.SIGNATURE_INVALID,
                "官方 ECDSA 副署验签失败，插件包可能已被篡改。"
            )
        }

        val payloadJson = runCatching { JSONObject(String(rawPayload, Charsets.UTF_8)) }.getOrElse {
            throw ModuleFrameworkException(ModuleErrorCodes.SIGNATURE_FORMAT, "已签名的载荷不是合法 JSON。", it)
        }

        if (payloadJson.optInt("schema", -1) != 1 ||
            payloadJson.optString("app", "") != "picharbor" ||
            payloadJson.optString("kind", "") != "module" ||
            payloadJson.optString("module_id", "") != manifest.id ||
            payloadJson.optString("version", "") != manifest.version ||
            payloadJson.optString("trust_tier", "") != ModuleTrustTiers.OFFICIAL
        ) {
            throw ModuleFrameworkException(
                ModuleErrorCodes.SIGNATURE_PAYLOAD_MISMATCH,
                "签名载荷元数据与插件清单不一致，已拒绝安装。"
            )
        }

        val filesObj = payloadJson.optJSONObject("files")
            ?: throw ModuleFrameworkException(
                ModuleErrorCodes.PACKAGE_INTEGRITY_FAILED,
                "签名载荷缺少文件哈希清单。"
            )
        val signedHashes = mutableMapOf<String, String>()
        val fileKeys = filesObj.keys()
        while (fileKeys.hasNext()) {
            val rel = fileKeys.next()
            signedHashes[rel] = filesObj.optString(rel, "")
        }

        if (signedHashes.isEmpty() || PluginFrameworkConstants.MANIFEST_FILE_NAME !in signedHashes) {
            throw ModuleFrameworkException(
                ModuleErrorCodes.PACKAGE_INTEGRITY_FAILED,
                "签名文件哈希清单必须覆盖 module.json 及全部包内文件。"
            )
        }

        val actualHashes = computePackageFileHashes(packageDirectory)
        if (actualHashes.size != signedHashes.size) {
            throw ModuleFrameworkException(
                ModuleErrorCodes.PACKAGE_INTEGRITY_FAILED,
                "插件包文件数量与签名清单不匹配，存在缺失或未签名文件。"
            )
        }

        for ((relPath, expectedSha256) in signedHashes) {
            val actualSha256 = actualHashes[relPath]
            if (actualSha256 == null || !actualSha256.equals(expectedSha256, ignoreCase = true)) {
                throw ModuleFrameworkException(
                    ModuleErrorCodes.PACKAGE_INTEGRITY_FAILED,
                    "插件包文件完整性校验失败，文件内容已被篡改。"
                )
            }
        }

        return ModuleSignatureVerificationResult(
            keyId = trustedKey.keyId,
            trustTier = trustedKey.trustTier,
            verifiedFileCount = actualHashes.size
        )
    }

    companion object {
        fun computePackageFileHashes(packageDirectory: File): Map<String, String> {
            val root = packageDirectory.canonicalFile
            val result = sortedMapOf<String, String>()
            root.walkTopDown().filter { it.isFile }.forEach { file ->
                val rel = file.relativeTo(root).path.replace('\\', '/')
                if (rel == PluginFrameworkConstants.SIGNATURE_FILE_NAME) return@forEach
                result[rel] = sha256Hex(file.readBytes())
            }
            return result
        }

        fun sha256Hex(bytes: ByteArray): String =
            MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }

        /**
         * Strict ASN.1 DER sequence encoding of two canonical positive integers (r, s),
         * matching desktop ModuleSignatureVerifier.IsStrictDerEcdsaSignature & harbor_remote.py.
         */
        fun isStrictDerEcdsaSignature(sig: ByteArray): Boolean {
            if (sig.size < 8 || sig[0].toInt() != 0x30 || (sig[1].toInt() and 0xFF) != sig.size - 2) {
                return false
            }
            val next = readDerIntegerEnd(sig, 2) ?: return false
            val end = readDerIntegerEnd(sig, next) ?: return false
            return end == sig.size
        }

        private fun readDerIntegerEnd(sig: ByteArray, offset: Int): Int? {
            if (offset + 2 > sig.size || sig[offset].toInt() != 0x02) return null
            val size = sig[offset + 1].toInt() and 0xFF
            val end = offset + 2 + size
            if (size <= 0 || size > 33 || end > sig.size) return null
            val first = sig[offset + 2].toInt() and 0xFF
            if ((first and 0x80) != 0) return null
            if (size > 1 && first == 0x00 && ((sig[offset + 3].toInt() and 0x80) == 0)) return null
            var anyNonZero = false
            for (i in offset + 2 until end) {
                if (sig[i].toInt() != 0) {
                    anyNonZero = true
                    break
                }
            }
            return if (anyNonZero) end else null
        }
    }
}

object PluginPackageArchive {
    fun extractZipSafely(inputStream: InputStream, targetDirectory: File) {
        if (!targetDirectory.exists()) targetDirectory.mkdirs()
        val canonicalRoot = targetDirectory.canonicalFile
        var entryCount = 0
        var totalUncompressed = 0L

        ZipInputStream(BufferedInputStream(inputStream)).use { zis ->
            var entry = zis.nextEntry
            var sawAnyEntry = false
            while (entry != null) {
                sawAnyEntry = true
                entryCount++
                if (entryCount > PluginFrameworkConstants.MAX_ARCHIVE_ENTRIES) {
                    throw ModuleFrameworkException(
                        ModuleErrorCodes.ARCHIVE_INVALID,
                        "插件压缩包文件数量超出安全上限。"
                    )
                }

                val rawName = entry.name.replace('\\', '/')
                if (rawName.isBlank() ||
                    rawName.startsWith("/") ||
                    rawName.contains('\u0000') ||
                    rawName.split('/').any { it == ".." }
                ) {
                    throw ModuleFrameworkException(
                        ModuleErrorCodes.ARCHIVE_INVALID,
                        "插件压缩包包含非法路径，已拒绝解压。"
                    )
                }

                val destination = File(canonicalRoot, rawName).canonicalFile
                val rootPath = canonicalRoot.path.trimEnd(File.separatorChar) + File.separatorChar
                if (destination != canonicalRoot && !destination.path.startsWith(rootPath)) {
                    throw ModuleFrameworkException(
                        ModuleErrorCodes.ARCHIVE_INVALID,
                        "插件压缩包存在路径穿越风险，已拒绝解压。"
                    )
                }

                if (entry.isDirectory) {
                    destination.mkdirs()
                } else {
                    destination.parentFile?.mkdirs()
                    destination.outputStream().use { out ->
                        val buffer = ByteArray(8192)
                        while (true) {
                            val read = zis.read(buffer)
                            if (read < 0) break
                            totalUncompressed += read
                            if (totalUncompressed > PluginFrameworkConstants.MAX_PACKAGE_UNCOMPRESSED_BYTES) {
                                throw ModuleFrameworkException(
                                    ModuleErrorCodes.ARCHIVE_INVALID,
                                    "插件压缩包解压后体积超出安全上限。"
                                )
                            }
                            out.write(buffer, 0, read)
                        }
                    }
                }
                zis.closeEntry()
                entry = zis.nextEntry
            }
            if (!sawAnyEntry) {
                throw ModuleFrameworkException(
                    ModuleErrorCodes.ARCHIVE_INVALID,
                    "所选文件不是有效的 ZIP 插件包。"
                )
            }
        }
    }
}

object ModuleSettingsValidator {
    fun buildDefaults(manifest: ModuleManifest): JSONObject {
        val defaults = JSONObject()
        for (item in manifest.contributions.settings) {
            val value = item.defaultValue ?: when (item.type) {
                ModuleSettingTypes.STRING -> ""
                ModuleSettingTypes.INTEGER -> 0L
                ModuleSettingTypes.NUMBER -> 0.0
                ModuleSettingTypes.BOOLEAN -> false
                ModuleSettingTypes.SELECT -> item.options?.firstOrNull()?.value.orEmpty()
                else -> JSONObject.NULL
            }
            defaults.put(item.key, value)
        }
        return defaults
    }

    fun mergeAndValidate(
        manifest: ModuleManifest,
        currentValues: JSONObject,
        patch: JSONObject
    ): Pair<JSONObject, List<String>> {
        val schemaByKey = manifest.contributions.settings.associateBy { it.key }
        val next = JSONObject(currentValues.toString())
        val changed = mutableListOf<String>()

        val patchKeys = patch.keys()
        while (patchKeys.hasNext()) {
            val key = patchKeys.next()
            val schema = schemaByKey[key]
                ?: throw ModuleFrameworkException(ModuleErrorCodes.SETTINGS_INVALID, "存在未知的插件设置项。")
            val rawVal = if (patch.isNull(key)) null else patch.get(key)
            val normalized = validateSingleValue(schema, rawVal)
            val previous = if (next.has(key) && !next.isNull(key)) next.get(key) else null
            if (previous != normalized) {
                changed.add(key)
            }
            next.put(key, normalized ?: JSONObject.NULL)
        }

        for (schema in manifest.contributions.settings) {
            val currentVal = if (next.has(schema.key) && !next.isNull(schema.key)) next.get(schema.key) else null
            validateSingleValue(schema, currentVal)
        }

        return next to changed
    }

    fun validateSingleValue(schema: ModuleSettingSchemaItem, value: Any?): Any? {
        if (value == null || value === JSONObject.NULL) {
            if (schema.required) {
                throw ModuleFrameworkException(ModuleErrorCodes.SETTINGS_INVALID, "必填插件设置项不能为空。")
            }
            return null
        }

        return when (schema.type) {
            ModuleSettingTypes.STRING -> {
                if (value !is String) {
                    throw ModuleFrameworkException(ModuleErrorCodes.SETTINGS_INVALID, "文本设置项需要字符串值。")
                }
                if (schema.required && value.isBlank()) {
                    throw ModuleFrameworkException(ModuleErrorCodes.SETTINGS_INVALID, "必填文本设置项不能为空。")
                }
                if (schema.minLength != null && value.length < schema.minLength) {
                    throw ModuleFrameworkException(ModuleErrorCodes.SETTINGS_INVALID, "文本长度短于最小限制。")
                }
                if (schema.maxLength != null && value.length > schema.maxLength) {
                    throw ModuleFrameworkException(ModuleErrorCodes.SETTINGS_INVALID, "文本长度超过最大限制。")
                }
                value
            }

            ModuleSettingTypes.INTEGER -> {
                val intVal = when (value) {
                    is Int -> value.toLong()
                    is Long -> value
                    is Number -> {
                        val d = value.toDouble()
                        if (!d.isFinite() || d % 1.0 != 0.0) {
                            throw ModuleFrameworkException(ModuleErrorCodes.SETTINGS_INVALID, "整数设置项必须输入整数。")
                        }
                        d.toLong()
                    }
                    else -> throw ModuleFrameworkException(ModuleErrorCodes.SETTINGS_INVALID, "整数设置项需要整数值。")
                }
                if (schema.min != null && intVal.toDouble() < schema.min) {
                    throw ModuleFrameworkException(ModuleErrorCodes.SETTINGS_INVALID, "数值小于允许的最小值。")
                }
                if (schema.max != null && intVal.toDouble() > schema.max) {
                    throw ModuleFrameworkException(ModuleErrorCodes.SETTINGS_INVALID, "数值大于允许的最大值。")
                }
                intVal
            }

            ModuleSettingTypes.NUMBER -> {
                val dblVal = when (value) {
                    is Number -> value.toDouble()
                    else -> throw ModuleFrameworkException(ModuleErrorCodes.SETTINGS_INVALID, "数值设置项需要有效数字。")
                }
                if (!dblVal.isFinite()) {
                    throw ModuleFrameworkException(ModuleErrorCodes.SETTINGS_INVALID, "数值设置项必须是有限数字。")
                }
                if (schema.min != null && dblVal < schema.min) {
                    throw ModuleFrameworkException(ModuleErrorCodes.SETTINGS_INVALID, "数值小于允许的最小值。")
                }
                if (schema.max != null && dblVal > schema.max) {
                    throw ModuleFrameworkException(ModuleErrorCodes.SETTINGS_INVALID, "数值大于允许的最大值。")
                }
                dblVal
            }

            ModuleSettingTypes.BOOLEAN -> {
                if (value !is Boolean) {
                    throw ModuleFrameworkException(ModuleErrorCodes.SETTINGS_INVALID, "开关设置项需要布尔值。")
                }
                value
            }

            ModuleSettingTypes.SELECT -> {
                if (value !is String) {
                    throw ModuleFrameworkException(ModuleErrorCodes.SETTINGS_INVALID, "下拉设置项需要字符串选项值。")
                }
                val allowed = schema.options?.any { it.value == value } == true
                if (!allowed) {
                    throw ModuleFrameworkException(ModuleErrorCodes.SETTINGS_INVALID, "所选值不在允许的选项范围内。")
                }
                value
            }

            else -> throw ModuleFrameworkException(ModuleErrorCodes.SETTINGS_INVALID, "不支持的插件设置类型。")
        }
    }
}

class ModuleSettingsStore(private val settingsDirectory: File) {
    private val lock = Any()

    fun loadEffective(manifest: ModuleManifest): JSONObject = synchronized(lock) {
        val defaults = ModuleSettingsValidator.buildDefaults(manifest)
        val file = settingsFile(manifest.id)
        if (!file.exists()) return@synchronized defaults
        val persisted = runCatching { JSONObject(file.readText(Charsets.UTF_8)) }.getOrNull()
            ?: return@synchronized defaults
        for (schema in manifest.contributions.settings) {
            if (persisted.has(schema.key)) {
                val raw = if (persisted.isNull(schema.key)) null else persisted.get(schema.key)
                runCatching {
                    val validated = ModuleSettingsValidator.validateSingleValue(schema, raw)
                    defaults.put(schema.key, validated ?: JSONObject.NULL)
                }
            }
        }
        defaults
    }

    fun savePatch(manifest: ModuleManifest, patch: JSONObject): Pair<JSONObject, List<String>> = synchronized(lock) {
        val current = loadEffective(manifest)
        val (effective, changed) = ModuleSettingsValidator.mergeAndValidate(manifest, current, patch)
        writeAtomic(manifest.id, effective)
        effective to changed
    }

    fun initializeDefaults(manifest: ModuleManifest): JSONObject = synchronized(lock) {
        val effective = loadEffective(manifest)
        val file = settingsFile(manifest.id)
        if (!file.exists()) {
            writeAtomic(manifest.id, effective)
        }
        effective
    }

    fun delete(moduleId: String) = synchronized(lock) {
        val file = settingsFile(moduleId)
        if (file.exists()) file.delete()
    }

    private fun writeAtomic(moduleId: String, obj: JSONObject) {
        if (!settingsDirectory.exists()) settingsDirectory.mkdirs()
        val target = settingsFile(moduleId)
        val tmp = File(settingsDirectory, "$moduleId.json.tmp")
        tmp.writeText(obj.toString(2), Charsets.UTF_8)
        if (!tmp.renameTo(target)) {
            target.writeText(obj.toString(2), Charsets.UTF_8)
            tmp.delete()
        }
    }

    private fun settingsFile(moduleId: String): File = File(settingsDirectory, "$moduleId.json")
}

data class PluginBlacklistEntry(
    val moduleId: String,
    val version: String? = null,
    val reason: String
)

class PluginBlacklistStore(private val file: File) {
    fun findMatch(moduleId: String, version: String): PluginBlacklistEntry? {
        if (!file.exists()) return null
        val root = runCatching { JSONObject(file.readText(Charsets.UTF_8)) }.getOrNull() ?: return null
        val entries = root.optJSONArray("entries") ?: return null
        for (i in 0 until entries.length()) {
            val obj = entries.optJSONObject(i) ?: continue
            val id = obj.optString("moduleId", "")
            val ver = obj.optString("version", "").takeIf { it.isNotBlank() }
            if (id == moduleId && (ver == null || ver == version)) {
                return PluginBlacklistEntry(
                    moduleId = id,
                    version = ver,
                    reason = obj.optString("reason", "该插件已被安全策略禁用。")
                )
            }
        }
        return null
    }
}

data class PluginRegistryRecord(
    val id: String,
    val version: String,
    val enabled: Boolean,
    val hasBeenEnabled: Boolean,
    val installedAtUtc: String,
    val signatureKeyId: String,
    val trustTier: String
) {
    fun toJson(): JSONObject = JSONObject()
        .put("id", id)
        .put("version", version)
        .put("enabled", enabled)
        .put("hasBeenEnabled", hasBeenEnabled)
        .put("installedAtUtc", installedAtUtc)
        .put("signatureKeyId", signatureKeyId)
        .put("trustTier", trustTier)

    companion object {
        fun fromJson(obj: JSONObject): PluginRegistryRecord = PluginRegistryRecord(
            id = obj.optString("id", ""),
            version = obj.optString("version", ""),
            enabled = obj.optBoolean("enabled", false),
            hasBeenEnabled = obj.optBoolean("hasBeenEnabled", false),
            installedAtUtc = obj.optString("installedAtUtc", ""),
            signatureKeyId = obj.optString("signatureKeyId", ""),
            trustTier = obj.optString("trustTier", ModuleTrustTiers.OFFICIAL)
        )
    }
}

data class PluginSnapshot(
    val manifest: ModuleManifest,
    val state: ModuleLifecycleState,
    val enabled: Boolean,
    val isPreRegistered: Boolean,
    val canUninstall: Boolean,
    val signatureKeyId: String,
    val installedAtUtc: String,
    val settings: JSONObject,
    val internalPrivileges: List<PluginInternalPrivilege> = emptyList(),
    val disabledReason: String? = null
) {
    val id: String get() = manifest.id
    val version: String get() = manifest.version
    val isOfficial: Boolean get() = manifest.trustTier == ModuleTrustTiers.OFFICIAL
    val isOfficialNode: Boolean get() = manifest.id == PluginFrameworkConstants.OFFICIAL_NODE_PLUGIN_ID
}

data class PendingPluginImport(
    val token: String,
    val manifest: ModuleManifest,
    val verification: ModuleSignatureVerificationResult,
    val stagingDirectory: File
)

/**
 * Minimal mobile plugin host: pre-registers official plugins (Official Node), verifies & imports
 * signed .zip packages, manages lifecycle states, and validates/persists settings schema.
 */
class PluginRegistryManager(
    private val rootDir: File,
    private val verifier: ModuleSignatureVerifier = ModuleSignatureVerifier(),
    private val hostApiVersion: String = PluginFrameworkConstants.HOST_API_VERSION
) {
    private val gate = Mutex()
    private val packagesDir = File(rootDir, "packages")
    private val stagingDir = File(rootDir, "staging")
    private val settingsStore = ModuleSettingsStore(File(rootDir, "settings"))
    private val blacklistStore = PluginBlacklistStore(File(rootDir, "blacklist.json"))
    private val registryFile = File(rootDir, "registry.json")

    private val _plugins = MutableStateFlow<List<PluginSnapshot>>(emptyList())
    val plugins: StateFlow<List<PluginSnapshot>> = _plugins.asStateFlow()

    private val _pendingImport = MutableStateFlow<PendingPluginImport?>(null)
    val pendingImport: StateFlow<PendingPluginImport?> = _pendingImport.asStateFlow()

    private var officialNodeState: ModuleLifecycleState = ModuleLifecycleState.NOT_ENABLED
    private var officialNodeEnabled: Boolean = false
    private var officialNodeDisabledReason: String? = null

    init {
        rootDir.mkdirs()
        packagesDir.mkdirs()
        stagingDir.mkdirs()
        reloadLocked()
    }

    fun syncOfficialNodeState(
        isLoggedIn: Boolean,
        isOfficialNodeActive: Boolean,
        unavailableReason: OfficialNodeUnavailableReason?,
        hasBeenEnabledPreviously: Boolean
    ) {
        val nextState = when {
            isOfficialNodeActive -> ModuleLifecycleState.RUNNING
            unavailableReason == OfficialNodeUnavailableReason.DISABLED -> ModuleLifecycleState.DISABLED
            isLoggedIn || hasBeenEnabledPreviously -> ModuleLifecycleState.STOPPED
            else -> ModuleLifecycleState.NOT_ENABLED
        }
        val nextReason = if (nextState == ModuleLifecycleState.DISABLED) {
            unavailableReason?.statusBanner()
        } else null
        if (officialNodeState != nextState || officialNodeEnabled != isOfficialNodeActive || officialNodeDisabledReason != nextReason) {
            officialNodeState = nextState
            officialNodeEnabled = isOfficialNodeActive
            officialNodeDisabledReason = nextReason
            reloadLocked()
        }
    }

    fun pluginById(id: String): PluginSnapshot? = _plugins.value.firstOrNull { it.id == id }

    suspend fun prepareImport(zipStream: InputStream): PendingPluginImport = gate.withLock {
        cleanupPendingLocked()
        val token = UUID.randomUUID().toString()
        val workDir = File(stagingDir, token)
        workDir.mkdirs()
        try {
            PluginPackageArchive.extractZipSafely(zipStream, workDir)
            val manifest = ModuleManifestParser.loadFromDirectory(workDir, hostApiVersion)
            ModuleManifestParser.validateMobileExecutionLayerPolicy(manifest)

            if (manifest.id == PluginFrameworkConstants.OFFICIAL_NODE_PLUGIN_ID) {
                throw ModuleFrameworkException(
                    ModuleErrorCodes.MODULE_ALREADY_INSTALLED,
                    "官方节点插件已预注册，不能通过导入包覆盖。"
                )
            }
            val records = loadRegistryRecords()
            if (records.any { it.id == manifest.id }) {
                throw ModuleFrameworkException(
                    ModuleErrorCodes.MODULE_ALREADY_INSTALLED,
                    "该插件已安装，请先卸载旧版本后再导入。"
                )
            }

            blacklistStore.findMatch(manifest.id, manifest.version)?.let { blocked ->
                throw ModuleFrameworkException(ModuleErrorCodes.MODULE_BLACKLISTED, blocked.reason)
            }

            val verification = verifier.verifyPackageDirectory(workDir, manifest)
            val pending = PendingPluginImport(
                token = token,
                manifest = manifest,
                verification = verification,
                stagingDirectory = workDir
            )
            _pendingImport.value = pending
            pending
        } catch (error: Throwable) {
            workDir.deleteRecursively()
            if (error is ModuleFrameworkException) throw error
            throw ModuleFrameworkException(
                ModuleErrorCodes.ARCHIVE_INVALID,
                "解析插件包失败，请检查文件是否为有效的 ZIP 插件包。",
                error
            )
        }
    }

    suspend fun cancelPendingImport() = gate.withLock {
        cleanupPendingLocked()
    }

    suspend fun confirmPendingImport(token: String): PluginSnapshot = gate.withLock {
        val pending = _pendingImport.value
            ?: throw ModuleFrameworkException(ModuleErrorCodes.MODULE_NOT_FOUND, "没有待确认的插件导入任务。")
        if (pending.token != token) {
            throw ModuleFrameworkException(ModuleErrorCodes.MODULE_NOT_FOUND, "待确认的插件导入已失效，请重新选择文件。")
        }

        val targetDir = File(packagesDir, pending.manifest.id)
        if (targetDir.exists()) targetDir.deleteRecursively()
        try {
            copyDirectory(pending.stagingDirectory, targetDir)
            settingsStore.initializeDefaults(pending.manifest)
            val records = loadRegistryRecords().toMutableList()
            records.removeAll { it.id == pending.manifest.id }
            records.add(
                PluginRegistryRecord(
                    id = pending.manifest.id,
                    version = pending.manifest.version,
                    enabled = false,
                    hasBeenEnabled = false,
                    installedAtUtc = Instant.now().toString(),
                    signatureKeyId = pending.verification.keyId,
                    trustTier = pending.verification.trustTier
                )
            )
            saveRegistryRecords(records)
            cleanupPendingLocked()
            reloadLocked()
            _plugins.value.first { it.id == pending.manifest.id }
        } catch (error: Throwable) {
            targetDir.deleteRecursively()
            cleanupPendingLocked()
            if (error is ModuleFrameworkException) throw error
            throw ModuleFrameworkException(ModuleErrorCodes.ARCHIVE_INVALID, "安装插件失败，请重试。", error)
        }
    }

    suspend fun setPluginEnabled(pluginId: String, enabled: Boolean): PluginSnapshot = gate.withLock {
        if (pluginId == PluginFrameworkConstants.OFFICIAL_NODE_PLUGIN_ID) {
            throw ModuleFrameworkException(
                ModuleErrorCodes.MANIFEST_INVALID,
                "官方节点启停由官方节点控制器管理。"
            )
        }
        val records = loadRegistryRecords().toMutableList()
        val idx = records.indexOfFirst { it.id == pluginId }
        if (idx < 0) {
            throw ModuleFrameworkException(ModuleErrorCodes.MODULE_NOT_FOUND, "未找到指定插件。")
        }
        val current = records[idx]
        val packageDir = File(packagesDir, current.id)
        val manifest = ModuleManifestParser.loadFromDirectory(packageDir, hostApiVersion)
        if (enabled) {
            blacklistStore.findMatch(manifest.id, manifest.version)?.let { blocked ->
                records[idx] = current.copy(enabled = false)
                saveRegistryRecords(records)
                reloadLocked()
                throw ModuleFrameworkException(ModuleErrorCodes.MODULE_BLACKLISTED, blocked.reason)
            }
            ModuleManifestParser.validateMobileExecutionLayerPolicy(manifest)
            verifier.verifyPackageDirectory(packageDir, manifest)
            records[idx] = current.copy(enabled = true, hasBeenEnabled = true)
        } else {
            records[idx] = current.copy(enabled = false)
        }
        saveRegistryRecords(records)
        reloadLocked()
        _plugins.value.first { it.id == pluginId }
    }

    suspend fun savePluginSettings(pluginId: String, patch: JSONObject): JSONObject = gate.withLock {
        val packageDir = File(packagesDir, pluginId)
        val manifest = if (pluginId == PluginFrameworkConstants.OFFICIAL_NODE_PLUGIN_ID) {
            officialNodeManifest()
        } else {
            if (!packageDir.exists()) {
                throw ModuleFrameworkException(ModuleErrorCodes.MODULE_NOT_FOUND, "未找到指定插件。")
            }
            ModuleManifestParser.loadFromDirectory(packageDir, hostApiVersion)
        }
        val (effective, _) = settingsStore.savePatch(manifest, patch)
        reloadLocked()
        effective
    }

    suspend fun uninstallPlugin(pluginId: String) = gate.withLock {
        if (pluginId == PluginFrameworkConstants.OFFICIAL_NODE_PLUGIN_ID) {
            throw ModuleFrameworkException(ModuleErrorCodes.MANIFEST_INVALID, "官方预注册插件不支持卸载。")
        }
        val records = loadRegistryRecords().toMutableList()
        val removed = records.removeAll { it.id == pluginId }
        if (!removed) {
            throw ModuleFrameworkException(ModuleErrorCodes.MODULE_NOT_FOUND, "未找到指定插件。")
        }
        saveRegistryRecords(records)
        File(packagesDir, pluginId).deleteRecursively()
        settingsStore.delete(pluginId)
        reloadLocked()
    }

    fun reload() {
        reloadLocked()
    }

    private fun reloadLocked() {
        val list = mutableListOf<PluginSnapshot>()
        list.add(buildOfficialNodeSnapshot())

        for (record in loadRegistryRecords()) {
            val pkgDir = File(packagesDir, record.id)
            val manifest = runCatching {
                ModuleManifestParser.loadFromDirectory(pkgDir, hostApiVersion)
            }.getOrNull() ?: continue

            val blocked = blacklistStore.findMatch(manifest.id, manifest.version)
            val state = when {
                blocked != null -> ModuleLifecycleState.DISABLED
                record.enabled -> ModuleLifecycleState.RUNNING
                record.hasBeenEnabled -> ModuleLifecycleState.STOPPED
                else -> ModuleLifecycleState.NOT_ENABLED
            }
            val effectiveSettings = settingsStore.loadEffective(manifest)
            list.add(
                PluginSnapshot(
                    manifest = manifest,
                    state = state,
                    enabled = state == ModuleLifecycleState.RUNNING,
                    isPreRegistered = false,
                    canUninstall = true,
                    signatureKeyId = record.signatureKeyId,
                    installedAtUtc = record.installedAtUtc,
                    settings = effectiveSettings,
                    internalPrivileges = emptyList(),
                    disabledReason = blocked?.reason
                )
            )
        }
        _plugins.value = list
    }

    private fun buildOfficialNodeSnapshot(): PluginSnapshot {
        val manifest = officialNodeManifest()
        return PluginSnapshot(
            manifest = manifest,
            state = officialNodeState,
            enabled = officialNodeEnabled,
            isPreRegistered = true,
            canUninstall = false,
            signatureKeyId = PluginFrameworkConstants.OFFICIAL_SIGNING_KEY_ID,
            installedAtUtc = "pre-registered",
            settings = JSONObject(),
            internalPrivileges = officialNodeInternalPrivileges(),
            disabledReason = officialNodeDisabledReason
        )
    }

    private fun cleanupPendingLocked() {
        _pendingImport.value?.stagingDirectory?.deleteRecursively()
        _pendingImport.value = null
    }

    private fun loadRegistryRecords(): List<PluginRegistryRecord> {
        if (!registryFile.exists()) return emptyList()
        return runCatching {
            val arr = JSONArray(registryFile.readText(Charsets.UTF_8))
            (0 until arr.length()).mapNotNull { idx ->
                arr.optJSONObject(idx)?.let(PluginRegistryRecord::fromJson)
            }.filter { it.id.isNotBlank() }
        }.getOrDefault(emptyList())
    }

    private fun saveRegistryRecords(records: List<PluginRegistryRecord>) {
        val arr = JSONArray()
        records.forEach { arr.put(it.toJson()) }
        val tmp = File(rootDir, "registry.json.tmp")
        tmp.writeText(arr.toString(2), Charsets.UTF_8)
        if (!tmp.renameTo(registryFile)) {
            registryFile.writeText(arr.toString(2), Charsets.UTF_8)
            tmp.delete()
        }
    }

    private fun copyDirectory(source: File, destination: File) {
        destination.mkdirs()
        source.walkTopDown().forEach { src ->
            val rel = src.relativeTo(source).path
            if (rel.isEmpty()) return@forEach
            val dest = File(destination, rel)
            if (src.isDirectory) {
                dest.mkdirs()
            } else {
                dest.parentFile?.mkdirs()
                src.copyTo(dest, overwrite = true)
            }
        }
    }

    companion object {
        fun officialNodeManifest(): ModuleManifest = ModuleManifest(
            schemaVersion = PluginFrameworkConstants.MANIFEST_SCHEMA_VERSION,
            id = PluginFrameworkConstants.OFFICIAL_NODE_PLUGIN_ID,
            name = "官方节点",
            nameKey = "官方节点",
            description = "PicHarbor 官方托管内置节点插件，提供免配置中转连接与匿名连接遥测。",
            descriptionKey = "PicHarbor 官方托管内置节点插件，提供免配置中转连接与匿名连接遥测。",
            version = PluginFrameworkConstants.OFFICIAL_NODE_PLUGIN_VERSION,
            author = "PicHarbor Official",
            trustTier = ModuleTrustTiers.OFFICIAL,
            minHostApiVersion = PluginFrameworkConstants.HOST_API_VERSION,
            execution = ModuleExecutionSpec(
                kind = ModuleExecutionLayers.REMOTE_SERVER,
                supportedLayers = listOf(ModuleExecutionLayers.REMOTE_SERVER)
            ),
            capabilities = listOf(
                ModuleCapabilities.NETWORK_EGRESS,
                ModuleCapabilities.STATUS_REPORT,
                ModuleCapabilities.SETTINGS_READ,
                ModuleCapabilities.SETTINGS_WRITE
            ),
            networkEgress = ModuleNetworkEgressDeclaration(
                protocols = listOf("https", "socks5"),
                allowedHosts = emptyList(),
                reasonKey = "官方节点账号验证、配额查询、托管节点下发与代理出口连接"
            ),
            contributions = ModuleContributions()
        )

        fun officialNodeInternalPrivileges(): List<PluginInternalPrivilege> = listOf(
            PluginInternalPrivilege(
                id = "host.proxy.managed_profile",
                title = "受管代理配置通道",
                description = "自动写入并切换隐藏的官方托管代理配置，不影响用户自有代理列表。"
            ),
            PluginInternalPrivilege(
                id = "host.credentials.secure_token",
                title = "宿主安全令牌存储",
                description = "通过系统安全存储（Keystore / 钥匙串）持久化官方节点登录会话令牌。"
            ),
            PluginInternalPrivilege(
                id = "host.login_webview.proxy_route",
                title = "登录网页代理路由",
                description = "在 Google 账号网页登录时自动将流量路由至已激活的官方节点。"
            ),
            PluginInternalPrivilege(
                id = "host.telemetry.anonymized_upload",
                title = "匿名上传连接遥测",
                description = "经注册页明示同意后，采集本地哈希脱敏后的上传连接统计数据。"
            )
        )

        fun create(context: Context): PluginRegistryManager =
            PluginRegistryManager(File(context.noBackupFilesDir, "plugins"))
    }
}
