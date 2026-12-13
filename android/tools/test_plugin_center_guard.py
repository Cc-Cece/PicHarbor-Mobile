"""Offline guard & contract verification tests for Plugin Center on Android.

Verifies unified plugin architecture alignment with desktop-framework:
- Settings page exposes ONLY Plugin Center and no direct Official Node entry.
- Official Node is pre-registered as an official plugin with explicit internal privilege disclosure.
- Manifest fields and official ECDSA P-256 public key align with desktop ModuleSignatureVerifier & harbor_remote.py.
- Import verification rejects unsigned, tampered, untrusted, native_process, and js_sandbox packages.
- Permission confirmation dialog lists declared capabilities before installation commits.
- Tri-lingual localization has zero missing keys and uses 'Plugin Center' in English.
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


class PluginCenterAndroidGuardTests(unittest.TestCase):
    def _read(self, path: Path) -> str:
        return path.read_text(encoding="utf-8")

    def test_settings_has_only_plugin_center_and_no_direct_official_node_entry(self):
        mgmt = self._read(SRC / "ParityManagementScreens.kt")
        settings_block = mgmt[mgmt.index("fun UnifiedSettingsScreen("):mgmt.index("fun ActivityScreen(")]
        self.assertIn('SettingsRow("插件中心"', settings_block)
        self.assertIn('vm.navigate("plugin-center")', settings_block)
        self.assertNotIn('SettingsRow("官方节点"', settings_block)
        self.assertNotIn('vm.navigate("official-node")', settings_block)

        proxy_block = mgmt[mgmt.index("fun ProxyScreen("):mgmt.index("fun ProxyProfilesScreen(")]
        self.assertNotIn('SettingsRow("官方节点"', proxy_block)
        self.assertNotIn('vm.navigate("official-node")', proxy_block)

        nav = self._read(SRC / "MobileNavigation.kt")
        self.assertIn('PluginCenter("plugin-center")', nav)
        self.assertIn('PluginDetail("plugin-detail")', nav)
        self.assertIn('PluginAbout("plugin-about")', nav)
        self.assertNotIn('OfficialNode("official-node")', nav)

    def test_official_node_appears_as_preregistered_plugin_with_concise_about_entry(self):
        fw = self._read(SRC / "PluginFramework.kt")
        screen = self._read(SRC / "PluginCenterScreen.kt")
        ui = self._read(SRC / "HarborUi.kt")
        vm = self._read(SRC / "HarborViewModel.kt")

        self.assertIn('const val OFFICIAL_NODE_PLUGIN_ID = "picharbor.official.node"', fw)
        self.assertIn("fun officialNodeManifest(): ModuleManifest", fw)
        self.assertIn("list.add(buildOfficialNodeSnapshot())", fw)
        self.assertIn('OFFICIAL -> "官方插件"', fw)
        self.assertIn('THIRD_PARTY -> "第三方插件"', fw)
        for privilege_id in (
            "host.proxy.managed_profile",
            "host.credentials.secure_token",
            "host.login_webview.proxy_route",
            "host.telemetry.anonymized_upload",
        ):
            self.assertIn(privilege_id, fw)

        self.assertIn("PluginListRow(", screen)
        self.assertIn("if (plugin.isOfficialNode)", screen)
        self.assertIn("OfficialNodeScreen(", screen)
        self.assertIn("PluginAboutEntrySection", screen)
        self.assertIn('SettingsRow("关于此插件"', screen)
        self.assertIn('fun showPluginAbout(', vm)
        self.assertIn('"plugin-about"->PluginAboutScreen(vm)', ui)

        # Detail screen must stay concise: no technical metadata flattened on detail page
        self.assertNotIn("PluginMetadataAndCapabilitiesSections", screen)
        detail_block = screen[screen.index("fun PluginDetailScreen("):screen.index("fun PluginAboutScreen(")]
        self.assertIn("PluginAboutEntrySection", detail_block)
        for forbidden_in_detail in (
            "插件 ID",
            "信任层级",
            "执行层",
            "最低宿主 API",
            "签名密钥",
            "框架状态",
            "能力与权限声明",
            "声明的命令",
            "网络出口协议",
            "网络出口主机",
            "ModuleCapabilities.title(",
            "manifest.version",
            "manifest.author",
        ):
            self.assertNotIn(forbidden_in_detail, detail_block)

        # About screen contains only concise one-item-per-line info and short capability names
        about_block = screen[screen.index("fun PluginAboutScreen("):screen.index("private fun PluginSchemaSettingsSection(")]
        for required_in_about in (
            'ProductPage("关于此插件"',
            'ProductValue("版本"',
            'ProductValue("作者"',
            'ProductValue("来源"',
            'title = "能力权限"',
            'ModuleCapabilities.title(cap)',
        ):
            self.assertIn(required_in_about, about_block)
        for forbidden_in_about in (
            "插件 ID",
            "最低宿主 API",
            "签名密钥",
            "框架状态",
            "ModuleCapabilities.description(",
            "执行方式",
            "可使用内部接口",
        ):
            self.assertNotIn(forbidden_in_about, about_block)

    def test_no_verbose_privilege_wording_remains_in_sources_or_localizations(self):
        forbidden_phrases = (
            "官方插件内部能力特权",
            "官方内部能力特权",
            "宿主内部特权",
            "不隐藏权限边界",
            "声明的宿主能力与权限",
            "能力与权限声明",
            "Official Plugin Internal Privileges",
            "internal host privileges",
            "解锁隐藏插件",
            "官方插件，可使用内部接口",
            "不展示底层节点地址",
            "本轮仅支持注册与状态管理",
            "官方 ECDSA 副署",
        )
        scan_paths = (
            list(SRC.rglob("*.kt"))
            + list((ROOT / "localization").glob("*.tsv"))
            + list((ROOT / "app/src/main/assets/localization").glob("*.json"))
        )
        for path in scan_paths:
            text = path.read_text(encoding="utf-8")
            for phrase in forbidden_phrases:
                self.assertNotIn(phrase, text, f"Found stale wording {phrase!r} in {path}")

    def test_manifest_alignment_and_ecdsa_public_key_match_desktop(self):
        fw = self._read(SRC / "PluginFramework.kt")
        for field in (
            "schemaVersion",
            "nameKey",
            "descriptionKey",
            "trustTier",
            "minHostApiVersion",
            "networkEgress",
            "contributions",
            "supportedLayers",
            "i18n",
        ):
            self.assertIn(field, fw)

        # Official P-256 key coordinates shared with desktop ModuleSignatureVerifier & harbor_remote.py
        self.assertIn('const val OFFICIAL_SIGNING_KEY_ID = "picharbor-2026"', fw)
        self.assertIn('const val OFFICIAL_PUBLIC_KEY_X = "iuedfHRaV44kApnWvkzd4I8845b5jR3fF-J4ZhT-4d8"', fw)
        self.assertIn('const val OFFICIAL_PUBLIC_KEY_Y = "VnI6wfaBJwEcODfDuEm8Hw1ck7ucrVV6xfMRma3YH2U"', fw)
        self.assertIn("SHA256withECDSA", fw)
        self.assertIn("secp256r1", fw)
        self.assertIn("fun isStrictDerEcdsaSignature(", fw)
        self.assertIn("fun computePackageFileHashes(", fw)

    def test_import_rejection_paths_and_permission_confirmation_flow(self):
        fw = self._read(SRC / "PluginFramework.kt")
        screen = self._read(SRC / "PluginCenterScreen.kt")
        vm = self._read(SRC / "HarborViewModel.kt")
        activity = self._read(SRC / "MainActivity.kt")

        # Signature & integrity rejection paths
        for code in (
            'const val SIGNATURE_MISSING = "MODULE_SIGNATURE_MISSING"',
            'const val SIGNATURE_KEY = "MODULE_SIGNATURE_KEY"',
            'const val SIGNATURE_FORMAT = "MODULE_SIGNATURE_FORMAT"',
            'const val SIGNATURE_INVALID = "MODULE_SIGNATURE_INVALID"',
            'const val SIGNATURE_PAYLOAD_MISMATCH = "MODULE_SIGNATURE_PAYLOAD_MISMATCH"',
            'const val PACKAGE_INTEGRITY_FAILED = "MODULE_PACKAGE_INTEGRITY_FAILED"',
            'const val UNSUPPORTED_EXECUTION_LAYER = "MODULE_UNSUPPORTED_EXECUTION_LAYER"',
            'const val ARCHIVE_INVALID = "MODULE_ARCHIVE_INVALID"',
        ):
            self.assertIn(code, fw)

        # Execution layer boundary: native_process and js_sandbox rejected
        self.assertIn("当前设备不支持此插件，无法安装。", fw)
        self.assertIn("ModuleExecutionLayers.NATIVE_PROCESS", fw)
        self.assertIn("ModuleExecutionLayers.JS_SANDBOX", fw)

        # Two-phase import with permission confirmation UI before install commits
        self.assertIn("suspend fun prepareImport(", fw)
        self.assertIn("suspend fun confirmPendingImport(", fw)
        self.assertIn("suspend fun cancelPendingImport(", fw)
        self.assertIn("PluginImportConfirmationDialog(", screen)
        self.assertIn("确认安装插件并授予权限", screen)
        self.assertIn("能力权限", screen)
        import_block = screen[screen.index("private fun PluginImportConfirmationDialog("):screen.index("fun PluginDetailScreen(")]
        self.assertIn("ModuleCapabilities.title(cap)", import_block)
        for forbidden_in_import in ("ModuleCapabilities.description(", "插件 ID", "签名密钥", "已校验文件数", "执行方式", "可使用内部接口"):
            self.assertNotIn(forbidden_in_import, import_block)
        self.assertIn("vm.confirmPluginImport(", screen)
        self.assertIn("vm.cancelPluginImport()", screen)
        self.assertIn("model.importPluginZip(uri)", activity)
        self.assertIn("fun importPluginZip(", vm)

        # Settings schema renderer
        self.assertIn("PluginSchemaSettingsSection(", screen)

    def test_trilingual_localization_and_junit_coverage(self):
        en = json.loads((ROOT / "app/src/main/assets/localization/en.json").read_text(encoding="utf-8"))
        hk = json.loads((ROOT / "app/src/main/assets/localization/yue-Hant-HK.json").read_text(encoding="utf-8"))
        self.assertEqual(en.get("插件中心"), "Plugin Center")
        self.assertEqual(hk.get("插件中心"), "插件中心")
        self.assertEqual(set(en.keys()), set(hk.keys()))
        for key in (
            "关于此插件",
            "官方插件",
            "第三方插件",
            "能力权限",
            "未申请权限",
            "输入兑换码",
            "兑换码",
            "兑换码无效",
            "确定",
            "重新隐藏",
            "重新隐藏此插件？",
            "隐藏后需重新输入兑换码才能在插件中心显示。",
            "暂无已安装插件",
            "已添加：{0}",
            "插件已重新隐藏",
            "测试节点",
        ):
            self.assertIn(key, en)
            self.assertIn(key, hk)

        for path in (SRC / "PluginFramework.kt", SRC / "PluginCenterScreen.kt", SRC / "ParityManagementScreens.kt", SRC / "HarborViewModel.kt"):
            missing = [s for s in inv.strings(self._read(path)) if s not in en]
            self.assertEqual(missing, [], f"Missing translations in {path.name}")

        tests = self._read(TEST / "PluginFrameworkTest.kt")
        for expected in (
            "officialNodeIsPreRegisteredWithExplicitInternalPrivileges",
            "signatureVerificationRejectsUnsignedTamperedUntrustedKeyAndInvalidDer",
            "importRejectsNativeProcessAndJsSandboxExecutionLayers",
            "importAcceptsSignedDeclarativePluginAfterPermissionConfirmationAndPersistsSettings",
            "importAcceptsSignedRemoteServerPluginAndRejectsZipSlip",
            "hiddenPluginMechanismUnlockPersistenceRehideAndOfficialNodeExistingUser",
        ):
            self.assertIn(expected, tests)

    def test_hidden_plugin_mechanism_unlock_rehide_official_node_and_disclaimers(self):
        fw = self._read(SRC / "PluginFramework.kt")
        screen = self._read(SRC / "PluginCenterScreen.kt")
        vm = self._read(SRC / "HarborViewModel.kt")

        # Framework-level manifest hidden fields & validation
        self.assertIn("val hiddenByDefault: Boolean = false", fw)
        self.assertIn("val unlockCodeSha256: String? = null", fw)
        self.assertIn("private fun validateHiddenPolicy(manifest: ModuleManifest)", fw)
        self.assertIn("val isHiddenByDefault: Boolean get() = manifest.hiddenByDefault", fw)
        self.assertIn("val isVisibleInCenter: Boolean get() = !isHiddenByDefault || isUnlocked", fw)
        self.assertIn("val canRehide: Boolean get() = isHiddenByDefault && isUnlocked", fw)
        self.assertIn("val visiblePlugins: StateFlow<List<PluginSnapshot>>", fw)
        self.assertIn("_visiblePlugins.value = list.filter { it.isVisibleInCenter }", fw)

        # Unlock verification & persistence
        self.assertIn("object PluginUnlockCode", fw)
        self.assertIn("fun normalize(raw: String): String", fw)
        self.assertIn("fun sha256Hex(raw: String): String", fw)
        self.assertIn("class PluginHiddenStateStore", fw)
        self.assertIn('File(rootDir, "hidden-state.json")', fw)
        self.assertIn("suspend fun unlockPlugin(rawCode: String): PluginSnapshot", fw)
        self.assertIn("suspend fun rehidePlugin(pluginId: String)", fw)

        # Plugin Center & About UI wiring for hidden filtering, unlock, and re-hide
        self.assertIn("vm.graph.plugins.visiblePlugins.collectAsState()", screen)
        self.assertIn('LText("输入兑换码")', screen)
        self.assertIn("PluginUnlockDialog(", screen)
        self.assertIn("vm.unlockPlugin(", screen)
        self.assertIn("if (plugin == null || !plugin.isVisibleInCenter)", screen)
        self.assertIn("if (plugin.canRehide)", screen)
        self.assertIn('ProductAction("重新隐藏"', screen)
        self.assertIn("vm.rehidePlugin(", screen)
        self.assertIn("fun unlockPlugin(", vm)
        self.assertIn("fun rehidePlugin(", vm)

        # Official Node default hidden with exact SHA-256 hash & existing-user direct visibility
        self.assertIn(
            'const val OFFICIAL_NODE_UNLOCK_CODE_SHA256 = "623e18d25c041cd49463286fbab6264980836d3e99914a5b15b3944513e415e2"',
            fw,
        )
        official_block = fw[fw.index("fun officialNodeManifest()"):fw.index("fun officialNodeInternalPrivileges()")]
        self.assertIn("hiddenByDefault = true", official_block)
        self.assertIn("unlockCodeSha256 = PluginFrameworkConstants.OFFICIAL_NODE_UNLOCK_CODE_SHA256", official_block)
        self.assertIn("val nextExistingUser = isLoggedIn || isOfficialNodeActive || hasBeenEnabledPreviously", fw)
        self.assertIn("hiddenStateStore.markUnlockedIfNotManuallyHidden(PluginFrameworkConstants.OFFICIAL_NODE_PLUGIN_ID)", fw)
        self.assertIn("(officialNodeExistingUser && !hiddenStateStore.isManuallyHidden(officialId))", fw)

        # Three bilingual disclaimer comments in manifest, unlock verification, and official node registration; never in UI
        zh_disclaimer = "免责声明：隐藏插件的解锁码仅为可见性门槛，本地校验可被逆向提取"
        en_disclaimer = "Disclaimer: Hidden-plugin unlock codes are strictly a visibility gate and local verification can be reverse-engineered or extracted"
        self.assertEqual(fw.count(zh_disclaimer), 3)
        self.assertEqual(fw.count(en_disclaimer), 3)
        manifest_block = fw[fw.index("data class ModuleManifest("):fw.index("data class PluginInternalPrivilege(")]
        unlock_block = fw[fw.index("object PluginUnlockCode") - 600:fw.index("class PluginHiddenStateStore")]
        self.assertIn(zh_disclaimer, manifest_block)
        self.assertIn(en_disclaimer, manifest_block)
        self.assertIn(zh_disclaimer, unlock_block)
        self.assertIn(en_disclaimer, unlock_block)
        self.assertIn(zh_disclaimer, official_block)
        self.assertIn(en_disclaimer, official_block)
        self.assertNotIn("免责声明", screen)
        self.assertNotIn("visibility gate", screen)


if __name__ == "__main__":
    unittest.main()
