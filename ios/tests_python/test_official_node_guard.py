"""Offline guard & contract verification tests for Official Built-in Node on iOS.

Verifies API contract alignment, managed-profile secrecy, client-side telemetry redaction,
fallback invariants, tri-lingual localization, and Swift unit test coverage without Xcode.
"""
import json
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


class OfficialNodeIOSGuardTests(unittest.TestCase):
    def _read(self, rel: str) -> str:
        return (ROOT / rel).read_text(encoding="utf-8")

    def test_hardcoded_endpoint_and_direct_transport_without_user_override(self):
        core = self._read("Sources/Core/OfficialNode.swift")
        view = self._read("Sources/Features/OfficialNodeView.swift")
        self.assertIn('static let baseURLString = "https://harbor.akihito.dpdns.org:8443/api/picharbor"', core)
        self.assertIn("config.proxyConfigurations = []", core)
        for endpoint in ("register", "login", "logout", "usage", "config", "telemetry"):
            self.assertIn(f'appendingPathComponent("{endpoint}")', core)
        self.assertNotIn("baseURL", view)
        self.assertNotIn("harbor.akihito.dpdns.org", view)

    def test_settings_entry_consent_disclosure_and_zero_config_exposure(self):
        settings = self._read("Sources/Features/HarborSettingsView.swift")
        settings_block = settings[settings.index("struct HarborSettingsView"):settings.index("struct BackupPreferencesView")]
        self.assertIn("PluginCenterView()", settings_block)
        self.assertIn('L10n.text("插件中心")', settings_block)
        self.assertNotIn("OfficialNodeView()", settings_block)
        self.assertNotIn('L10n.text("官方节点")', settings_block)

        view = self._read("Sources/Features/OfficialNodeView.swift")
        self.assertIn("域名、字节数、成功/失败类别、延迟、上传参数、格式/大小/实况标记、文件名哈希、账号截断哈希", view)
        self.assertIn("照片本体与内容、令牌、EXIF 地点", view)
        self.assertIn("consentAgreed", view)
        self.assertIn("mode == .register && !consentAgreed", view)
        # Secrecy: never expose raw YAML, server host, UUID, subscription URL, or export/share.
        for forbidden in ("mihomoYaml", "subscriptionURL", "ShareLink", "UIPasteboard", "fileExporter"):
            self.assertNotIn(forbidden, view)

        profiles_view = self._read("Sources/Features/ProxyProfilesView.swift")
        self.assertIn("ForEach(proxy.userProfiles)", profiles_view)
        self.assertIn("!$0.isOfficialManaged", profiles_view)

        routing = self._read("Sources/Core/ProxyRouting.swift")
        self.assertIn("func upsertOfficialManagedProfile(", routing)
        self.assertIn("func restoreUserProxy(", routing)
        self.assertIn("id != ProxyProfile.officialManagedID", routing)
        self.assertIn("onUserProfileActivated", routing)

    def test_error_mapping_usage_fallback_and_token_expiry_invariants(self):
        core = self._read("Sources/Core/OfficialNode.swift")
        for status_check in ("status == 429", "status == 409", "status == 401", "status == 403", "status == 400"):
            self.assertIn(status_check, core)
        self.assertIn("retry-after", core)
        self.assertIn("case overQuota = \"over_quota\"", core)
        self.assertIn("case expired = \"expired\"", core)
        self.assertIn("case disabled = \"disabled\"", core)
        self.assertIn("fallbackToUserProxy", core)
        self.assertIn("handleTokenExpired", core)
        self.assertIn("isBoundProfileUsable", core)
        self.assertIn("OfficialNodeSecretStore", core)
        self.assertIn("kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly", core)

    def test_telemetry_client_side_redaction_bounded_queue_and_wiring(self):
        core = self._read("Sources/Core/OfficialNode.swift")
        self.assertIn('return "sha256:" + String(sha256Hex(rawFilename).prefix(16))', core)
        self.assertIn("return String(sha256Hex(normalized).prefix(8))", core)
        self.assertIn("static let maxTelemetryQueueCount = 500", core)
        self.assertIn("static let maxTelemetryBatchCount = 100", core)
        self.assertIn("static let maxTelemetryBatchBytes = 480 * 1024", core)

        model = self._read("Sources/Core/HarborModel.swift")
        self.assertIn("OfficialNodeManager.shared.recordUploadSession(", model)

        root_view = self._read("Sources/Features/HarborRootView.swift")
        self.assertIn("OfficialNodeManager.shared.refreshOnAppStart()", root_view)
        self.assertIn("OfficialNodeManager.shared.flushTelemetryIfPossible()", root_view)

    def test_swift_unit_test_suite_covers_all_required_scenarios(self):
        tests = self._read("Tests/OfficialNodeTests.swift")
        for expected in (
            "testRegisterAndLoginRequestConstruction",
            "testErrorHandlingForInvalidCodeDuplicateUsernameRateLimitAndExpiredToken",
            "testUsageParsingAndRegionDisplayFallback",
            "testTelemetryRedactionNeverContainsRawFilenameOrAccountAndQueueIsBounded",
            "testConfigPullCreatesHiddenManagedProfileQuotaExhaustionRestoresUserProxyAndTokenExpiryPreservesBoundProfile",
            "testGoogleLoginProxyStateResolutionCoversOfficialUserDirectFailureAndLowerOS",
        ):
            self.assertIn(expected, tests)

    def test_google_login_webview_applies_and_clears_proxy_with_availability_and_status(self):
        login = self._read("Sources/Features/GoogleLoginView.swift")
        self.assertIn("ProxyManager.shared.route()", login)
        self.assertIn("if #available(iOS 17.0, *)", login)
        self.assertIn("configuration.websiteDataStore = .nonPersistent()", login)
        self.assertIn("configuration.websiteDataStore.proxyConfigurations = [ProxyConfigurationForPort.make(port)]", login)
        self.assertIn("target?.configuration.websiteDataStore.proxyConfigurations = []", login)
        self.assertIn("coordinator.cleanup(webView: uiView)", login)
        # Ensure WebView is rendered even after proxy startup failure (preparing = false after catch).
        self.assertIn("failed: true", login)
        self.assertLess(login.index("failed: true"), login.rindex("preparing = false"))
        for status_text in (
            "当前登录已通过官方内置节点连接",
            "当前登录已通过已启用的代理连接",
            "当前未启用代理，正在直连 Google；若无法加载，请先启用官方节点或代理配置。",
            "代理节点当前不可用，已尝试直连 Google；若无法访问，请检查节点设置后重试。",
            "当前 iOS 版本低于 17，登录页面暂不支持内置代理，已尝试直连 Google；若无法加载，请升级系统或使用系统代理。",
        ):
            self.assertIn(status_text, login)

    def test_trilingual_localization_covers_official_node_keys(self):
        for lang in ("zh-Hans", "en", "zh-Hant-HK", "yue-Hant-HK"):
            content = self._read(f"Resources/{lang}.lproj/Localizable.strings")
            self.assertIn('"官方节点" = ', content)
            self.assertIn('"内置节点 · {0}" = ', content)
            self.assertIn('"我已阅读并同意上述数据采集说明" = ', content)
            self.assertIn('"官方节点流量配额已耗尽，已自动切换回您原有的代理设置。" = ', content)
            self.assertIn('"当前登录已通过官方内置节点连接" = ', content)
            self.assertIn('"代理节点当前不可用，已尝试直连 Google；若无法访问，请检查节点设置后重试。" = ', content)
            self.assertIn('"当前 iOS 版本低于 17，登录页面暂不支持内置代理，已尝试直连 Google；若无法加载，请升级系统或使用系统代理。" = ', content)


if __name__ == "__main__":
    unittest.main()
