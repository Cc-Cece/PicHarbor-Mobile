"""Offline guard & contract verification tests for Plugin Center on iOS.

Verifies unified plugin architecture alignment with desktop-framework:
- Settings page exposes ONLY Plugin Center and no direct Official Node entry.
- Official Node is pre-registered as an official plugin with explicit internal privilege disclosure.
- Manifest fields and official ECDSA P-256 public key align with desktop ModuleSignatureVerifier & harbor_remote.py.
- Import verification rejects unsigned, tampered, untrusted, native_process, and js_sandbox packages.
- Permission confirmation sheet lists declared capabilities before installation commits.
- Tri-lingual localization covers Plugin Center keys and uses 'Plugin Center' in English.
"""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


class PluginCenterIOSGuardTests(unittest.TestCase):
    def _read(self, rel: str) -> str:
        return (ROOT / rel).read_text(encoding="utf-8")

    def test_settings_has_only_plugin_center_and_no_direct_official_node_entry(self):
        settings = self._read("Sources/Features/HarborSettingsView.swift")
        settings_block = settings[settings.index("struct HarborSettingsView"):settings.index("struct BackupPreferencesView")]
        self.assertIn("PluginCenterView()", settings_block)
        self.assertIn('L10n.text("插件中心")', settings_block)
        self.assertNotIn("OfficialNodeView()", settings_block)
        self.assertNotIn('L10n.text("官方节点")', settings_block)

        proxy_prefs = self._read("Sources/Features/ProxyPreferencesView.swift")
        self.assertNotIn("OfficialNodeView()", proxy_prefs)

    def test_official_node_appears_as_preregistered_plugin_with_concise_about_entry(self):
        fw = self._read("Sources/Core/PluginFramework.swift")
        view = self._read("Sources/Features/PluginCenterView.swift")

        self.assertIn('static let officialNodePluginID = "picharbor.official.node"', fw)
        self.assertIn("static func officialNodeManifest() -> ModuleManifest", fw)
        self.assertIn("var result: [PluginSnapshot] = [buildOfficialNodeSnapshot()]", fw)
        self.assertIn('case official: return L10n.text("官方插件")', fw)
        self.assertIn('case thirdParty: return L10n.text("第三方插件")', fw)
        for privilege_id in (
            "host.proxy.managed_profile",
            "host.credentials.secure_token",
            "host.login_webview.proxy_route",
            "host.telemetry.anonymized_upload",
        ):
            self.assertIn(privilege_id, fw)

        self.assertIn("if plugin.isOfficialNode", view)
        self.assertIn("OfficialNodeView {", view)
        self.assertIn("aboutEntrySection(plugin)", view)
        self.assertIn("PluginAboutView(plugin: plugin)", view)
        self.assertIn('L10n.text("关于此插件")', view)

        # Detail view must stay concise: no technical metadata flattened on detail page
        self.assertNotIn("PluginMetadataAndCapabilitiesSections", view)
        detail_block = view[view.index("struct PluginDetailView"):view.index("struct PluginAboutView")]
        self.assertIn("aboutEntrySection(plugin)", detail_block)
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

        # About page contains only concise one-item-per-line info and short capability names
        about_block = view[view.index("struct PluginAboutView"):view.index("private struct PluginSchemaSettingsSection")]
        for required_in_about in (
            'L10n.text("关于此插件")',
            'L10n.text("版本")',
            'L10n.text("作者")',
            'L10n.text("来源")',
            'L10n.text("执行方式")',
            'L10n.text("能力权限")',
            'ModuleCapabilities.title(cap)',
            'L10n.text("官方插件，可使用内部接口")',
        ):
            self.assertIn(required_in_about, about_block)
        for forbidden_in_about in ("插件 ID", "最低宿主 API", "签名密钥", "框架状态", "ModuleCapabilities.description("):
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
        )
        scan_paths = (
            list((ROOT / "Sources").rglob("*.swift"))
            + list((ROOT / "Resources").rglob("Localizable.strings"))
            + list((ROOT / "Localization").glob("*.tsv"))
            + [ROOT / "Resources/MessageKeys.json"]
        )
        for path in scan_paths:
            text = path.read_text(encoding="utf-8")
            for phrase in forbidden_phrases:
                self.assertNotIn(phrase, text, f"Found stale wording {phrase!r} in {path}")

    def test_manifest_alignment_and_ecdsa_public_key_match_desktop(self):
        fw = self._read("Sources/Core/PluginFramework.swift")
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

        self.assertIn('static let officialSigningKeyID = "picharbor-2026"', fw)
        self.assertIn('static let officialPublicKeyX = "iuedfHRaV44kApnWvkzd4I8845b5jR3fF-J4ZhT-4d8"', fw)
        self.assertIn('static let officialPublicKeyY = "VnI6wfaBJwEcODfDuEm8Hw1ck7ucrVV6xfMRma3YH2U"', fw)
        self.assertIn("P256.Signing.PublicKey(rawRepresentation:", fw)
        self.assertIn("P256.Signing.ECDSASignature(derRepresentation:", fw)
        self.assertIn("static func isStrictDerEcdsaSignature(", fw)
        self.assertIn("static func computePackageFileHashes(", fw)

    def test_import_rejection_paths_and_permission_confirmation_flow(self):
        fw = self._read("Sources/Core/PluginFramework.swift")
        view = self._read("Sources/Features/PluginCenterView.swift")

        for code in (
            'static let signatureMissing = "MODULE_SIGNATURE_MISSING"',
            'static let signatureKey = "MODULE_SIGNATURE_KEY"',
            'static let signatureFormat = "MODULE_SIGNATURE_FORMAT"',
            'static let signatureInvalid = "MODULE_SIGNATURE_INVALID"',
            'static let signaturePayloadMismatch = "MODULE_SIGNATURE_PAYLOAD_MISMATCH"',
            'static let packageIntegrityFailed = "MODULE_PACKAGE_INTEGRITY_FAILED"',
            'static let unsupportedExecutionLayer = "MODULE_UNSUPPORTED_EXECUTION_LAYER"',
            'static let archiveInvalid = "MODULE_ARCHIVE_INVALID"',
        ):
            self.assertIn(code, fw)

        self.assertIn('L10n.text("移动端不支持原生进程层插件，无法安装。")', fw)
        self.assertIn('L10n.text("移动端本轮暂不支持 JS 沙箱层插件，无法安装。")', fw)
        self.assertIn("ModuleExecutionLayers.nativeProcess", fw)
        self.assertIn("ModuleExecutionLayers.jsSandbox", fw)

        # Two-phase import with permission confirmation sheet before install commits
        self.assertIn("func prepareImport(zipURL:", fw)
        self.assertIn("func confirmPendingImport(token:", fw)
        self.assertIn("func cancelPendingImport()", fw)
        self.assertIn("struct PluginImportConfirmationSheet", view)
        self.assertIn('L10n.text("确认安装插件并授予权限")', view)
        self.assertIn('L10n.text("能力权限")', view)
        import_block = view[view.index("struct PluginImportConfirmationSheet"):view.index("struct PluginDetailView")]
        self.assertIn("ModuleCapabilities.title(cap)", import_block)
        for forbidden_in_import in ("ModuleCapabilities.description(", "插件 ID", "签名密钥", "已校验文件数"):
            self.assertNotIn(forbidden_in_import, import_block)
        self.assertIn("registry.confirmPendingImport(token:", view)
        self.assertIn("registry.cancelPendingImport()", view)
        self.assertIn(".fileImporter(isPresented: $importing, allowedContentTypes: [.zip]", view)

        # Settings schema renderer & remote_server boundary disclosure
        self.assertIn("PluginSchemaSettingsSection(", view)
        self.assertIn('L10n.text("服务器遥控层插件本轮仅支持注册与状态管理，暂未实现与服务器的遥控协议。")', view)

    def test_trilingual_localization_and_xctest_coverage(self):
        en = self._read("Resources/en.lproj/Localizable.strings")
        zh = self._read("Resources/zh-Hans.lproj/Localizable.strings")
        hk = self._read("Resources/zh-Hant-HK.lproj/Localizable.strings")
        yue = self._read("Resources/yue-Hant-HK.lproj/Localizable.strings")
        self.assertIn('"插件中心" = "Plugin Center";', en)
        self.assertIn('"插件中心" = "插件中心";', zh)
        self.assertIn('"插件中心" = "插件中心";', hk)
        self.assertIn('"插件中心" = "插件中心";', yue)

        for content in (en, zh, hk, yue):
            self.assertIn('"导入插件包 (.zip)" = ', content)
            self.assertIn('"确认安装插件并授予权限" = ', content)
            self.assertIn('"关于此插件" = ', content)
            self.assertIn('"官方插件" = ', content)
            self.assertIn('"第三方插件" = ', content)
            self.assertIn('"执行方式" = ', content)
            self.assertIn('"能力权限" = ', content)
            self.assertIn('"未申请权限" = ', content)
            self.assertIn('"官方插件，可使用内部接口" = ', content)
            self.assertIn('"移动端不支持原生进程层插件，无法安装。" = ', content)
            self.assertIn('"输入兑换码" = ', content)
            self.assertIn('"解锁隐藏插件" = ', content)
            self.assertIn('"兑换码" = ', content)
            self.assertIn('"解锁" = ', content)
            self.assertIn('"重新隐藏" = ', content)
            self.assertIn('"重新隐藏此插件？" = ', content)
            self.assertIn('"隐藏后需重新输入兑换码才能在插件中心显示。" = ', content)
            self.assertIn('"暂无已安装插件" = ', content)
            self.assertIn('"已解锁：{0}" = ', content)

        tests = self._read("Tests/PluginFrameworkTests.swift")
        for expected in (
            "testOfficialNodeIsPreRegisteredWithExplicitInternalPrivileges",
            "testSignatureVerificationRejectsUnsignedTamperedUntrustedKeyAndInvalidDer",
            "testImportRejectsNativeProcessAndJsSandboxExecutionLayers",
            "testImportAcceptsSignedDeclarativePluginAfterPermissionConfirmationAndPersistsSettings",
            "testImportAcceptsSignedRemoteServerPluginAndRejectsZipSlip",
            "testHiddenPluginFilteringUnlockPersistenceRehideAndExistingOfficialNodeUser",
        ):
            self.assertIn(expected, tests)

    def test_hidden_plugin_mechanism_unlock_rehide_official_node_and_disclaimers(self):
        fw = self._read("Sources/Core/PluginFramework.swift")
        view = self._read("Sources/Features/PluginCenterView.swift")

        # Framework-level manifest hidden fields & validation
        self.assertIn("let hiddenByDefault: Bool?", fw)
        self.assertIn("let unlockCodeSha256: String?", fw)
        self.assertIn("private static func validateHiddenPolicy(_ manifest: ModuleManifest) throws", fw)
        self.assertIn("var isHiddenByDefault: Bool { manifest.isHiddenByDefault }", fw)
        self.assertIn("var isVisibleInCenter: Bool { !isHiddenByDefault || isUnlocked }", fw)
        self.assertIn("var canRehide: Bool { isHiddenByDefault && isUnlocked }", fw)
        self.assertIn("@Published private(set) var visiblePlugins: [PluginSnapshot] = []", fw)
        self.assertIn("visiblePlugins = result.filter(\\.isVisibleInCenter)", fw)

        # Unlock verification & persistence
        self.assertIn("enum PluginUnlockCode", fw)
        self.assertIn("static func normalize(_ raw: String) -> String", fw)
        self.assertIn("static func sha256Hex(for raw: String) -> String", fw)
        self.assertIn("final class PluginHiddenStateStore", fw)
        self.assertIn('base.appendingPathComponent("hidden-state.json")', fw)
        self.assertIn("func unlockPlugin(code rawCode: String) throws -> PluginSnapshot", fw)
        self.assertIn("func rehidePlugin(pluginID: String) throws", fw)

        # Plugin Center & About UI wiring for hidden filtering, unlock, and re-hide
        self.assertIn("registry.visiblePlugins", view)
        self.assertIn('L10n.text("输入兑换码")', view)
        self.assertIn("PluginUnlockSheet", view)
        self.assertIn("registry.unlockPlugin(code:", view)
        self.assertIn("if let plugin, plugin.isVisibleInCenter", view)
        self.assertIn("if activePlugin.canRehide", view)
        self.assertIn('Button(L10n.text("重新隐藏"), role: .destructive)', view)
        self.assertIn("registry.rehidePlugin(pluginID:", view)

        # Official Node default hidden with exact SHA-256 hash & existing-user direct visibility
        self.assertIn(
            'static let officialNodeUnlockCodeSha256 = "623e18d25c041cd49463286fbab6264980836d3e99914a5b15b3944513e415e2"',
            fw,
        )
        official_block = fw[fw.index("static func officialNodeManifest()"):fw.index("static func officialNodeInternalPrivileges()")]
        self.assertIn("hiddenByDefault: true", official_block)
        self.assertIn("unlockCodeSha256: PluginFrameworkConstants.officialNodeUnlockCodeSha256", official_block)
        self.assertIn("let nextExistingUser = isLoggedIn || isOfficialNodeActive || hasBeenEnabledPreviously", fw)
        self.assertIn("hiddenStateStore.markUnlockedIfNotManuallyHidden(PluginFrameworkConstants.officialNodePluginID)", fw)
        self.assertIn("(officialNodeExistingUser && !hiddenStateStore.isManuallyHidden(officialID))", fw)

        # Three bilingual disclaimer comments in manifest, unlock verification, and official node registration; never in UI
        zh_disclaimer = "免责声明：隐藏插件的解锁码仅为可见性门槛，本地校验可被逆向提取"
        en_disclaimer = "Disclaimer: Hidden-plugin unlock codes are strictly a visibility gate and local verification can be reverse-engineered or extracted"
        self.assertEqual(fw.count(zh_disclaimer), 3)
        self.assertEqual(fw.count(en_disclaimer), 3)
        manifest_block = fw[fw.index("struct ModuleManifest:"):fw.index("struct PluginInternalPrivilege:")]
        unlock_block = fw[fw.index("enum PluginUnlockCode") - 600:fw.index("private struct PluginHiddenStateDocument")]
        self.assertIn(zh_disclaimer, manifest_block)
        self.assertIn(en_disclaimer, manifest_block)
        self.assertIn(zh_disclaimer, unlock_block)
        self.assertIn(en_disclaimer, unlock_block)
        self.assertIn(zh_disclaimer, official_block)
        self.assertIn(en_disclaimer, official_block)
        self.assertNotIn("免责声明", view)
        self.assertNotIn("visibility gate", view)


if __name__ == "__main__":
    unittest.main()
