import Foundation
import CryptoKit

/// Deterministic 6-character device code identity specification (v1).
/// Must match PicHarbor desktop `DeviceCodeIdentity.cs` and Android `DeviceCodeIdentity.kt` bit-for-bit.
enum DeviceCodeIdentity {
    static let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
    static let alphabetSet = Set(alphabet)
    static let codeLength = 6
    static let identityFileName = ".picharbor-serial"
    static let temporaryPrefix = "temp:"

    static func normalizePhoneNumber(_ raw: String) -> String {
        var digits = String(raw.filter { $0 >= "0" && $0 <= "9" })
        if digits.hasPrefix("00") && digits.count > 8 {
            digits = String(digits.dropFirst(2))
        }
        if digits.count == 13 && digits.hasPrefix("86") {
            digits = String(digits.dropFirst(2))
        } else if digits.count == 11 && (digits.hasPrefix("852") || digits.hasPrefix("853")) {
            digits = String(digits.dropFirst(3))
        } else if digits.count == 12 && digits.hasPrefix("886") {
            digits = String(digits.dropFirst(3))
        }
        return digits
    }

    static func normalizeModelCode(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "UNKNOWN" }
        var result = ""
        var prevDash = false
        for ch in trimmed {
            let upper = Character(String(ch).uppercased())
            if (upper >= "A" && upper <= "Z") || (upper >= "0" && upper <= "9") || upper == "." || upper == "_" {
                result.append(upper)
                prevDash = false
            } else if upper == "-" || ch.isWhitespace {
                if !result.isEmpty && !prevDash {
                    result.append("-")
                    prevDash = true
                }
            }
        }
        let cleaned = result.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return cleaned.isEmpty ? "UNKNOWN" : cleaned
    }

    static func normalizeAppleSerial(_ raw: String) -> String {
        var result = ""
        for ch in raw {
            for scalar in String(ch).uppercased().unicodeScalars {
                if (scalar.value >= 65 && scalar.value <= 90) || (scalar.value >= 48 && scalar.value <= 57) {
                    result.unicodeScalars.append(scalar)
                }
            }
        }
        return result
    }

    static func deriveIPhoneCode(_ appleSerial: String) -> String? {
        let norm = normalizeAppleSerial(appleSerial)
        guard norm.count >= 6 else { return nil }
        return deriveFromCanonical("picharbor:device-code:v1:iphone|\(norm)")
    }

    static func deriveAndroidCode(model: String, phoneNumber: String) -> String? {
        let normModel = normalizeModelCode(model)
        let normPhone = normalizePhoneNumber(phoneNumber)
        guard normPhone.count >= 6 else { return nil }
        return deriveFromCanonical("picharbor:device-code:v1:android|\(normModel)|\(normPhone)")
    }

    static func isValidDeviceCode(_ code: String?) -> Bool {
        guard let raw = code else { return false }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard trimmed.count == codeLength else { return false }
        return trimmed.allSatisfy { alphabetSet.contains($0) }
    }

    static func isTemporaryDeviceId(_ value: String?) -> Bool {
        guard let value else { return false }
        return value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix(temporaryPrefix)
    }

    private static func deriveFromCanonical(_ canonical: String) -> String {
        let digest = Array(SHA256.hash(data: Data(canonical.utf8)))
        let top32: UInt32 = (UInt32(digest[0]) << 24)
            | (UInt32(digest[1]) << 16)
            | (UInt32(digest[2]) << 8)
            | UInt32(digest[3])
        let bits30 = top32 >> 2
        var chars = [Character]()
        chars.reserveCapacity(codeLength)
        for i in 0..<codeLength {
            let shift = UInt32((codeLength - 1 - i) * 5)
            let idx = Int((bits30 >> shift) & 0x1F)
            chars.append(alphabet[idx])
        }
        return String(chars)
    }
}

/// The archive identity the iPhone app can read. Either a deterministic 6-char device code
/// derived from the Apple serial number or a cable UDID written here after a paired check-in.
enum LiveLinkIdentityFile {
    private static let placeholders: Set<String> = [
        "0123456789", "0123456789abcdef", "1234567890", "0000000000000000", "ffffffffffffffff",
        "unknown", "none", "null", "n/a", "na", "default"
    ]

    static var directory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PicHarbor", isDirectory: true)
    }

    static var file: URL { directory.appendingPathComponent(DeviceCodeIdentity.identityFileName) }

    /// Create the sandbox folder on first launch and keep it out of iCloud backup.
    static func prepare() {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var folder = directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
        } catch {
            // A later check-in reports the folder as unreadable. Photo backup is not involved.
        }
    }

    static func report() -> (value: String?, directoryReady: Bool, unreadable: Bool, usable: Bool) {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return (nil, false, false, false)
        }
        if !FileManager.default.fileExists(atPath: file.path) {
            return (nil, true, false, false)
        }
        do {
            let text = try String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { return (nil, true, false, false) }
            if let parsed = extractCode(from: text) {
                return (parsed, true, false, usable(parsed))
            }
            return (text, true, false, usable(text))
        } catch {
            return (nil, true, true, false)
        }
    }

    static func extractCode(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let code = obj["deviceCode"] as? String, DeviceCodeIdentity.isValidDeviceCode(code) {
            return code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        }
        let firstLine = trimmed.split(whereSeparator: \.isNewline).first.map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        return firstLine.isEmpty ? nil : firstLine
    }

    static func write(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard usable(trimmed) else { return false }
        prepare()
        do {
            try Data(trimmed.utf8).write(to: file, options: .atomic)
            var url = file
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
            return true
        } catch {
            return false
        }
    }

    /// Same single-value rules the computer uses. Accepts 6-char deterministic device codes and real UDIDs.
    static func usable(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if DeviceCodeIdentity.isValidDeviceCode(trimmed) { return true }
        guard (4...64).contains(trimmed.count), !trimmed.contains("&"),
              !trimmed.lowercased().hasPrefix("android:"),
              !DeviceCodeIdentity.isTemporaryDeviceId(trimmed) else { return false }
        guard Set(trimmed).count > 1, !placeholders.contains(trimmed.lowercased()) else { return false }
        return true
    }

    /// What to tell the user before any file is sent.
    static func block(paired: Bool) -> String? {
        guard !report().usable else { return nil }
        if paired { return L10n.text("用数据线连接，并打开电脑上的 PicHarbor。") }
        return L10n.text("请先配对这台电脑，再用数据线连接一次。")
    }
}
