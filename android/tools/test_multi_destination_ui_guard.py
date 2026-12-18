"""Offline guard tests for Android multi-destination pure UI round."""
import json
from pathlib import Path
import sys
import unittest

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "app/src/main/java/com/cccece/picharbor"
TEST = ROOT / "app/src/test/java/com/cccece/picharbor"
sys.path.insert(0, str(ROOT / "tools"))
import localization_inventory as inv


class MultiDestinationAndroidUiGuardTests(unittest.TestCase):
    def _read(self, path: Path) -> str:
        return path.read_text(encoding="utf-8")

    def test_navigation_routes_and_harbor_ui_wiring(self):
        nav = self._read(SRC / "MobileNavigation.kt")
        ui = self._read(SRC / "HarborUi.kt")
        for enum_decl, route in (
            ('Destinations("destinations")', '"destinations"->DestinationsScreen(vm,data)'),
            ('DestinationAdd("destination-add")', '"destination-add"->AddDestinationScreen(vm)'),
            ('DestinationConnect("destination-connect")', '"destination-connect"->ConnectDestinationScreen(vm)'),
            ('DestinationDetail("destination-detail")', '"destination-detail"->DestinationDetailScreen(vm,data)'),
            ('DestinationAbout("destination-about")', '"destination-about"->DestinationAboutScreen(vm,data)'),
        ):
            self.assertIn(enum_decl, nav)
            self.assertIn(route, ui)

    def test_settings_has_destinations_and_local_account_entries_while_preserving_globals(self):
        mgmt = self._read(SRC / "ParityManagementScreens.kt")
        settings_block = mgmt[mgmt.index("fun UnifiedSettingsScreen("):mgmt.index("fun ActivityScreen(")]
        for expected in (
            'title="备份目的地"',
            'vm.navigate("destinations")',
            'SettingsRow("本地账号"',
            'SettingsRow("绑定云账号同步"',
            'SettingsRow("应用内代理"',
            'SettingsRow("插件中心"',
            "全局默认设置；各目的地可在其详情页单独设置。",
        ):
            self.assertIn(expected, settings_block)

        local_idx = settings_block.index('SettingsRow("本地账号"')
        cloud_idx = settings_block.index('SettingsRow("绑定云账号同步"')
        dest_idx = settings_block.index('title="备份目的地"')
        backup_idx = settings_block.index('ProductSection("备份"')
        self.assertLess(local_idx, cloud_idx)
        self.assertLess(cloud_idx, dest_idx)
        self.assertLess(dest_idx, backup_idx)

    def test_destinations_platforms_auth_styles_backfill_and_about_screen(self):
        models = self._read(SRC / "DestinationModels.kt")
        screens = self._read(SRC / "DestinationsScreen.kt")

        for platform in ("Google 相册", "阿里云盘", "夸克网盘", "百度网盘", "WebDAV", "S3", "Immich", "OneDrive"):
            self.assertIn(platform, models)

        for auth_style in ("DestinationAuthStyle.QR", "DestinationAuthStyle.CREDENTIALS", "DestinationAuthStyle.SERVER_KEY"):
            self.assertIn(auth_style, screens)

        for expected in (
            "添加目的地",
            "把已有照片也补备份到这里吗？",
            "立即备份",
            "拉取照片",
            "重新登录",
            "移除目的地",
            "备份范围",
            "媒体策略",
            "保留相册分类",
            "相册映射",
            "仅通过 Wi-Fi 备份",
            "自动备份",
            "已备份判定模式",
            "此目的地设置",
            "已单独设置",
            "恢复跟随全局默认",
            "将压缩后上传，该目的地不保留原图",
            "DestinationMockData.showsSaverCompressionNotice(dest)",
            "DestinationMockData.globalOverrides(dest, data.settings)",
            "vm.resetMockDestinationToGlobalDefaults(dest.id)",
            "关于此目的地",
            "切换或管理账号",
            "登录状态与凭据",
            "Icons.Outlined.HelpOutline",
            "添加说明",
            "查看文档",
            "DestinationMockData.DOCS_URL",
            "DestinationMockData.setupGuideSteps(platform)",
        ):
            self.assertIn(expected, screens)

        keep_album_idx = screens.index('title = "保留相册分类"')
        album_mapping_idx = screens.index('title = "相册映射"')
        self.assertLess(keep_album_idx, album_mapping_idx)

        self.assertIn('const val DOCS_URL = "https://docs.akihito.dpdns.org/picharbor"', models)
        self.assertIn("fun createMockDestination(", models)
        self.assertIn("fun applyGlobalDefaults(", models)
        self.assertIn("fun showsSaverCompressionNotice(", models)
        self.assertIn("fun globalOverrides(", models)
        self.assertIn("fun setupGuideSteps(", models)

    def test_backup_preferences_two_section_hierarchy_preserves_real_storage(self):
        parity = self._read(SRC / "ParityScreens.kt")
        settings_block = parity[parity.index("fun SettingsScreen("):parity.index("fun FoldersScreen(")]

        general_idx = settings_block.index('ProductSection("通用")')
        defaults_idx = settings_block.index('ProductSection("全局默认"')
        self.assertLess(general_idx, defaults_idx)

        general_section = settings_block[general_idx:defaults_idx]
        defaults_section = settings_block[defaults_idx:]

        for expected in (
            'ToggleRow("自动备份"',
            'ToggleRow("重启后恢复备份"',
            'SettingsRow("通知、电池优化和自启动"',
            'ProductPicker("并发模式"',
            'ProductPicker("Live Photo 备份方式"',
        ):
            self.assertIn(expected, general_section)

        for expected in (
            "新建目的地默认继承，可在各目的地详情页单独设置。",
            'ProductPicker("上传画质"',
            'vm.setString("quality",it)',
            'ToggleRow("保留相册分类"',
            'vm.setAlbumSync(it)',
            'SettingsRow("备份范围"',
            'vm.navigate("folders")',
            'ToggleRow("仅通过 Wi-Fi 备份"',
            'vm.setMobile(',
            'ProductPicker("已备份判定模式"',
            'vm.setString("backedUpMatchMode",it)',
            'SettingsRow("高级备份检查"',
        ):
            self.assertIn(expected, defaults_section)

    def test_overview_dialog_gallery_and_detail_multi_destination_ui(self):
        parity = self._read(SRC / "ParityScreens.kt")
        detail = self._read(SRC / "DetailUi.kt")
        info = self._read(SRC / "MediaInformationScreen.kt")

        for expected in (
            "全部备完",
            "部分备份",
            "未备份",
            "skippedBackedUp=data.scopedBackedUpCount",
            "fullBackup=true",
            "使用默认配置",
            "本次目的地",
            "本次备份范围",
            "本次媒体策略",
            "仅本次生效，不改动默认配置",
            "PartialBackupBadge(",
            "vm.toggleDestinationFilter(",
            "vm.clearDestinationFilters()",
        ):
            self.assertIn(expected, parity)

        self.assertIn("PhotoDestinationStatusSection(", detail)
        self.assertIn("PhotoDestinationStatusSection(", info)
        self.assertIn("各目的地状态", info)

    def test_trilingual_localization_complete_for_multi_destination_files(self):
        en = json.loads((ROOT / "app/src/main/assets/localization/en.json").read_text(encoding="utf-8"))
        hk = json.loads((ROOT / "app/src/main/assets/localization/yue-Hant-HK.json").read_text(encoding="utf-8"))
        self.assertEqual(set(en.keys()), set(hk.keys()))
        for name in (
            "DestinationModels.kt",
            "DestinationsScreen.kt",
            "ParityManagementScreens.kt",
            "DetailUi.kt",
            "MediaInformationScreen.kt",
            "HarborViewModel.kt",
        ):
            missing = [s for s in inv.strings(self._read(SRC / name)) if s not in en]
            self.assertEqual(missing, [], f"Missing translations in {name}: {missing}")

        parity = self._read(SRC / "ParityScreens.kt")
        settings_block = parity[parity.index("fun SettingsScreen("):parity.index("fun FoldersScreen(")]
        settings_missing = [s for s in inv.strings(settings_block) if s not in en]
        self.assertEqual(settings_missing, [], f"Missing translations in SettingsScreen: {settings_missing}")

        junit = self._read(TEST / "MultiDestinationUiTest.kt")
        self.assertIn("googleAlwaysAppearsFirstAndDefaultMocksCoverRequiredStates", junit)
        self.assertIn("summaryAndGalleryFiltersProduceConsistentThreeStateCounts", junit)
        self.assertIn("newMockDestinationInheritsGlobalPreferencesAndEachPlatformHasSetupSteps", junit)
        self.assertIn("saverNoticeAppliesOnlyToNonGoogleAndGlobalOverridesResetCleanly", junit)


if __name__ == "__main__":
    unittest.main()
