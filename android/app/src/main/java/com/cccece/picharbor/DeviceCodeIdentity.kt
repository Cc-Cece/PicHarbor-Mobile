package com.cccece.picharbor

import org.json.JSONObject
import java.security.MessageDigest

/**
 * Deterministic 6-character device code identity specification (v1).
 * Must match PicHarbor desktop `DeviceCodeIdentity.cs` and iOS `DeviceCodeIdentity` bit-for-bit.
 */
object DeviceCodeIdentity {
    const val ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
    const val CODE_LENGTH = 6
    const val IDENTITY_FILE_NAME = ".picharbor-serial"
    const val TEMPORARY_PREFIX = "temp:"

    fun normalizePhoneNumber(raw: String?): String {
        if (raw.isNullOrBlank()) return ""
        val sb = StringBuilder(raw.length)
        for (c in raw) {
            if (c in '0'..'9') sb.append(c)
        }
        var digits = sb.toString()
        if (digits.startsWith("00") && digits.length > 8) {
            digits = digits.substring(2)
        }
        when {
            digits.length == 13 && digits.startsWith("86") -> digits = digits.substring(2)
            digits.length == 11 && (digits.startsWith("852") || digits.startsWith("853")) -> digits = digits.substring(3)
            digits.length == 12 && digits.startsWith("886") -> digits = digits.substring(3)
        }
        return digits
    }

    fun normalizeModelCode(raw: String?): String {
        if (raw.isNullOrBlank()) return "UNKNOWN"
        val sb = StringBuilder(raw.length)
        var prevDash = false
        for (c in raw.trim()) {
            val upper = c.uppercaseChar()
            if (upper in 'A'..'Z' || upper in '0'..'9' || upper == '.' || upper == '_') {
                sb.append(upper)
                prevDash = false
            } else if (upper == '-' || c.isWhitespace()) {
                if (sb.isNotEmpty() && !prevDash) {
                    sb.append('-')
                    prevDash = true
                }
            }
        }
        val cleaned = sb.toString().trim('-')
        return cleaned.ifEmpty { "UNKNOWN" }
    }

    fun normalizeAppleSerial(raw: String?): String {
        if (raw.isNullOrBlank()) return ""
        val sb = StringBuilder(raw.length)
        for (c in raw) {
            val upper = c.uppercaseChar()
            if (upper in 'A'..'Z' || upper in '0'..'9') {
                sb.append(upper)
            }
        }
        return sb.toString()
    }

    fun deriveAndroidCode(model: String, phoneNumber: String): String? {
        val normModel = normalizeModelCode(model)
        val normPhone = normalizePhoneNumber(phoneNumber)
        if (normPhone.length < 6) return null
        return deriveFromCanonical("picharbor:device-code:v1:android|$normModel|$normPhone")
    }

    fun deriveIPhoneCode(appleSerial: String): String? {
        val normSerial = normalizeAppleSerial(appleSerial)
        if (normSerial.length < 6) return null
        return deriveFromCanonical("picharbor:device-code:v1:iphone|$normSerial")
    }

    fun isValidDeviceCode(code: String?): Boolean {
        if (code.isNullOrBlank()) return false
        val trimmed = code.trim().uppercase()
        if (trimmed.length != CODE_LENGTH) return false
        return trimmed.all { ALPHABET.indexOf(it) >= 0 }
    }

    fun isLegacyPhCode(value: String?): Boolean {
        if (value.isNullOrBlank()) return false
        val trimmed = value.trim()
        return trimmed.startsWith("PH-", ignoreCase = true) && trimmed.length >= 8
    }

    fun isTemporaryDeviceId(value: String?): Boolean =
        !value.isNullOrBlank() && value.trim().startsWith(TEMPORARY_PREFIX, ignoreCase = true)

    fun stripAndroidPrefix(value: String?): String? {
        if (value.isNullOrBlank()) return null
        var trimmed = value.trim()
        if (trimmed.startsWith("android:", ignoreCase = true)) {
            trimmed = trimmed.substring("android:".length).trim()
        }
        return trimmed.ifEmpty { null }
    }

    fun extractStoredCode(raw: String?): String? {
        if (raw.isNullOrBlank()) return null
        val trimmed = raw.trim()
        if (trimmed.startsWith("{")) {
            val code = runCatching { JSONObject(trimmed).optString("deviceCode", "") }.getOrDefault("")
            if (isValidDeviceCode(code)) return code.trim().uppercase()
        }
        val firstLine = trimmed.lineSequence().firstOrNull { it.isNotBlank() }?.trim().orEmpty()
        val stripped = stripAndroidPrefix(firstLine) ?: return null
        if (isValidDeviceCode(stripped)) return stripped.uppercase()
        if (isLegacyPhCode(stripped)) return stripped
        if (!isTemporaryDeviceId(stripped) && stripped.length in 4..64 && !stripped.contains('&')) return stripped
        return null
    }

    private fun deriveFromCanonical(canonical: String): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(canonical.toByteArray(Charsets.UTF_8))
        val top32 = ((digest[0].toLong() and 0xFF) shl 24) or
            ((digest[1].toLong() and 0xFF) shl 16) or
            ((digest[2].toLong() and 0xFF) shl 8) or
            (digest[3].toLong() and 0xFF)
        val bits30 = top32 ushr 2
        val chars = CharArray(CODE_LENGTH)
        for (i in 0 until CODE_LENGTH) {
            val shift = (CODE_LENGTH - 1 - i) * 5
            val idx = ((bits30 ushr shift) and 0x1FL).toInt()
            chars[i] = ALPHABET[idx]
        }
        return String(chars)
    }
}
