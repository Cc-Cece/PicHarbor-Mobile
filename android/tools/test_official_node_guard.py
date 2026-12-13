"""Offline guard & contract verification tests for Official Built-in Node on Android.

Verifies API contract alignment, managed-profile secrecy, Keystore token storage,
client-side telemetry redaction, fallback invariants, tri-lingual localization, and
JUnit test coverage even when no JDK is installed in the container.
"""
import json
from pathlib import Path
import sys
import unittest

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "app/src/main/java/com/cccece/picharbor"
TEST = ROOT / "app/src/test/java/com/cccece/picharbor"
sys.path.insert(0, str(ROOT / "tools"))
import localization_inventory as inv


class OfficialNodeAndroidGuardTests(unittest.TestCase):
    def _read(self, path: Path) -> str:
        return path.read_text(encoding="utf-8")

    def test_hardcoded_endpoint_direct_transport_and_keystore_storage(self):
        core = self._read(SRC / "OfficialNode.kt")
        screen = self._read(SRC / "OfficialNodeScreen.kt")
        creds = self._read(SRC / "CredentialStore.kt")

        self.assertIn('const val BASE_URL = "https://harbor.akihito.dpdns.org:8443/api/picharbor"', core)
        self.assertIn("openConnection(Proxy.NO_PROXY)", core)
        for endpoint in ("/register", "/login", "/logout", "/usage", "/config", "/telemetry"):
            self.assertIn(endpoint, core)
        self.assertNotIn("harbor.akihito.dpdns.org", screen)
        self.assertNotIn("baseUrl", screen)

        self.assertIn("saveOfficialNodeToken(", creds)
        self.assertIn("loadOfficialNodeToken(", creds)
        self.assertIn("clearOfficialNodeToken(", creds)
        self.assertIn("picharbor.official.token.v1", creds)

    def test_settings_entry_consent_disclosure_and_zero_config_exposure(self):
        mgmt = self._read(SRC / "ParityManagementScreens.kt")
        settings_block = mgmt[mgmt.index("fun UnifiedSettingsScreen("):mgmt.index("fun ActivityScreen(")]
        self.assertIn('SettingsRow("插件中心"', settings_block)
        self.assertIn('vm.navigate("plugin-center")', settings_block)
        self.assertNotIn('SettingsRow("官方节点"', settings_block)
        self.assertNotIn('vm.navigate("official-node")', settings_block)
        self.assertIn("vm.graph.proxy.userProfiles()", mgmt)
        self.assertIn("!ProxyManager.isOfficialManaged(", mgmt)

        screen = self._read(SRC / "OfficialNodeScreen.kt")
        self.assertIn("域名、字节数、成功/失败类别、延迟、上传参数、格式/大小/实况标记、文件名哈希、账号截断哈希", screen)
        self.assertIn("照片本体与内容、令牌、EXIF 地点", screen)
        self.assertIn("consentAgreed", screen)
        for forbidden in ("mihomoYaml", "ACTION_SEND", "ClipboardManager", "CreateDocument"):
            self.assertNotIn(forbidden, screen)

        proxy_mgr = self._read(SRC / "ProxyManager.kt")
        self.assertIn('const val OFFICIAL_MANAGED_PROFILE_ID="picharbor.official.managed"', proxy_mgr)
        self.assertIn("suspend fun upsertOfficialManagedProfile(", proxy_mgr)
        self.assertIn("suspend fun restoreUserProxy(", proxy_mgr)
        self.assertIn("onUserProfileActivated", proxy_mgr)

    def test_error_mapping_telemetry_redaction_bounded_queue_and_wiring(self):
        core = self._read(SRC / "OfficialNode.kt")
        for status_branch in ("429 ->", "409 ->", "401 ->", "403 ->", "400 ->"):
            self.assertIn(status_branch, core)
        self.assertIn('"Retry-After"', core)
        self.assertIn('return "sha256:" + sha256Hex(rawFilename).take(16)', core)
        self.assertIn("return sha256Hex(normalized).take(8)", core)
        self.assertIn("const val MAX_TELEMETRY_QUEUE_COUNT = 500", core)
        self.assertIn("const val MAX_TELEMETRY_BATCH_COUNT = 100", core)
        self.assertIn("const val MAX_TELEMETRY_BATCH_BYTES = 480 * 1024", core)
        self.assertIn("handleTokenExpiredLocked", core)
        self.assertIn("fallbackToUserProxy", core)

        app = self._read(SRC / "PicHarborApp.kt")
        self.assertIn("graph.officialNode.refreshOnAppStart()", app)

        repo = self._read(SRC / "BackupRepository.kt")
        self.assertIn("graph.officialNode.recordUploadSession(", repo)
        self.assertIn("graph.officialNode.flushTelemetryIfPossible()", repo)

    def test_kotlin_unit_test_suite_covers_all_required_scenarios(self):
        tests = self._read(TEST / "OfficialNodeTest.kt")
        for expected in (
            "registerAndLoginRequestsMatchServerContract",
            "errorHandlingCoversInvalidCodeDuplicateUsernameRateLimitAndExpiredToken",
            "usageParsingAndRegionDisplay",
            "telemetryRedactsRawFilenameAndAccountAndBoundsQueue",
            "configPullManagedProfileCoexistenceTokenExpiryAndQuotaExhaustionFallback",
            "loginWebViewProxyRuleParsingAndStatusMessaging",
        ):
            self.assertIn(expected, tests)

    def test_login_webview_applies_and_clears_proxy_override_with_direct_fallback_status(self):
        gradle = self._read(ROOT / "app/build.gradle.kts")
        lockfile = self._read(ROOT / "app/gradle.lockfile")
        self.assertIn('implementation("androidx.webkit:webkit:1.12.1")', gradle)
        self.assertIn("androidx.webkit:webkit:1.12.1=", lockfile)

        proxy_mgr = self._read(SRC / "ProxyManager.kt")
        self.assertIn("suspend fun resolveWebViewProxy():LoginProxyResolution", proxy_mgr)
        self.assertIn("openConnection(java.net.Proxy.NO_PROXY)", proxy_mgr)

        login = self._read(SRC / "LoginActivity.kt")
        self.assertIn("graph.startup.await()", login)
        self.assertIn("graph.proxy.resolveWebViewProxy()", login)
        self.assertIn("WebViewFeature.isFeatureSupported(WebViewFeature.PROXY_OVERRIDE)", login)
        self.assertIn("ProxyController.getInstance().setProxyOverride(", login)
        self.assertIn("ProxyController.getInstance().clearProxyOverride(", login)
        self.assertIn("override fun finish()", login)
        self.assertIn("clearProxyOverrideIfNeeded()", login)
        # Ensure setProxyOverride precedes URL load and non-blocking direct statuses are explicit.
        self.assertLess(
            login.index("ProxyController.getInstance().setProxyOverride("),
            login.index("web.loadUrl(LoginWebViewProxy.GOOGLE_LOGIN_URL)"),
        )
        for status_text in (
            "当前登录已通过官方内置节点连接",
            "当前登录已通过已启用的代理连接",
            "当前未启用代理，正在直连 Google；若无法加载，请先启用官方节点或代理配置。",
            "代理节点当前不可用，已尝试直连 Google；若无法访问，请检查节点设置后重试。",
            "当前系统 WebView 不支持应用内代理，已尝试直连 Google；若无法加载，请更新系统 WebView 或使用系统代理。",
        ):
            self.assertIn(status_text, login)

    def test_trilingual_localization_has_zero_missing_official_node_keys(self):
        en = json.loads((ROOT / "app/src/main/assets/localization/en.json").read_text(encoding="utf-8"))
        hk = json.loads((ROOT / "app/src/main/assets/localization/yue-Hant-HK.json").read_text(encoding="utf-8"))
        self.assertEqual(set(en.keys()), set(hk.keys()))
        for path in (SRC / "OfficialNode.kt", SRC / "OfficialNodeScreen.kt", SRC / "ParityManagementScreens.kt", SRC / "ProxyManager.kt", SRC / "LoginActivity.kt"):
            missing = [s for s in inv.strings(self._read(path)) if s not in en]
            self.assertEqual(missing, [], f"Missing translations in {path.name}")


if __name__ == "__main__":
    unittest.main()
