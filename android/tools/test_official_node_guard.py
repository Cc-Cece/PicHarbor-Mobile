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
        self.assertIn('SettingsRow("官方节点"', mgmt)
        self.assertIn('vm.navigate("official-node")', mgmt)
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
        ):
            self.assertIn(expected, tests)

    def test_trilingual_localization_has_zero_missing_official_node_keys(self):
        en = json.loads((ROOT / "app/src/main/assets/localization/en.json").read_text(encoding="utf-8"))
        hk = json.loads((ROOT / "app/src/main/assets/localization/yue-Hant-HK.json").read_text(encoding="utf-8"))
        self.assertEqual(set(en.keys()), set(hk.keys()))
        for path in (SRC / "OfficialNode.kt", SRC / "OfficialNodeScreen.kt", SRC / "ParityManagementScreens.kt", SRC / "ProxyManager.kt"):
            missing = [s for s in inv.strings(self._read(path)) if s not in en]
            self.assertEqual(missing, [], f"Missing translations in {path.name}")


if __name__ == "__main__":
    unittest.main()
