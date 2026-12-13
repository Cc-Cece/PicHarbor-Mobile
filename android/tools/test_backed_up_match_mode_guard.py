"""Guard tests for backed-up match mode (relaxed/strict) parity across iOS and Android."""
import json
from pathlib import Path
import unittest

REPO = Path(__file__).resolve().parents[2]
IOS_SRC = REPO / "ios/Sources"
IOS_TESTS = REPO / "ios/Tests"
ANDROID_SRC = REPO / "android/app/src/main/java/com/cccece/picharbor"
ANDROID_TESTS = REPO / "android/app/src/test/java/com/cccece/picharbor"


class BackedUpMatchModeGuardTests(unittest.TestCase):
    def _read(self, path: Path) -> str:
        return path.read_text(encoding="utf-8")

    def test_ios_unified_admission_and_default_relaxed(self):
        models = self._read(IOS_SRC / "Core/BackupModels.swift")
        scaling = self._read(IOS_SRC / "Core/QueueScaling.swift")
        harbor = self._read(IOS_SRC / "Core/HarborModel.swift")
        settings_ui = self._read(IOS_SRC / "Features/HarborSettingsView.swift")

        self.assertIn("enum BackedUpMatchMode: String, Codable, CaseIterable, Identifiable", models)
        self.assertIn("var effectiveBackedUpMatchMode: BackedUpMatchMode { backedUpMatchMode ?? .relaxed }", models)
        self.assertIn("func discoveryKey(origin: BackupOrigin, matchMode: BackedUpMatchMode = .relaxed)", models)
        self.assertIn("CompletedAssetIndex.stableRevision(assetRevision)", models)

        self.assertIn("static func backedUpKey(", scaling)
        self.assertIn("static func make(", scaling)
        self.assertIn("func backedUpCount(", scaling)
        self.assertIn("init(matchMode: BackedUpMatchMode = .relaxed)", scaling)

        # Ensure scopedBackedUpCount delegates to QueueAdmissionIndex instead of building raw keys.
        scoped_block = harbor[harbor.index("func scopedBackedUpCount("):harbor.index("private func refreshCompletedMarkRemoteKey(")]
        self.assertIn("QueueAdmissionIndex.make(", scoped_block)
        self.assertIn("admission.backedUpCount(", scoped_block)
        self.assertNotIn("let key =", scoped_block)

        self.assertIn('L10n.text("已备份判定模式")', settings_ui)
        self.assertIn('accessibilityIdentifier("backup.matchMode")', settings_ui)

    def test_android_unified_matching_and_default_relaxed(self):
        prefs = self._read(ANDROID_SRC / "Preferences.kt")
        db = self._read(ANDROID_SRC / "Database.kt")
        live = self._read(ANDROID_SRC / "LivePhoto.kt")
        repo = self._read(ANDROID_SRC / "BackupRepository.kt")
        ui = self._read(ANDROID_SRC / "HarborUi.kt")
        mobile = self._read(ANDROID_SRC / "MobileScreens.kt")
        parity = self._read(ANDROID_SRC / "ParityScreens.kt")

        self.assertIn("val backedUpMatchMode:String=BackupPolicy.MODE_RELAXED", prefs)
        self.assertIn("BackupPolicy.normalizeMatchMode(", prefs)
        self.assertIn("const val MODE_RELAXED = \"relaxed\"", db)
        self.assertIn("const val MODE_STRICT = \"strict\"", db)
        self.assertIn("val MIGRATION_10_11", db)
        self.assertIn("fun scopedBackedUpCount(", live)
        self.assertIn("LivePhotoPairing.backed(media,allMedia,known,settings)", repo)
        self.assertIn("val scopedBackedUpCount:Int = LivePhotoPairing.scopedBackedUpCount(", ui)
        self.assertIn('"已备份判定模式"', mobile)
        self.assertIn("skippedBackedUp=data.scopedBackedUpCount", parity)

    def test_trilingual_localizations_present_on_both_platforms(self):
        required = [
            "已备份判定",
            "已备份判定模式",
            "宽松（默认）",
            "严格",
            "宽松模式：同一照片内容未变时，任一策略下备份过即跳过。严格模式：仅当前画质与策略下备份过才算已备份，修改策略后增量与自动备份会按新策略补传。",
        ]
        ios_en = self._read(REPO / "ios/Resources/en.lproj/Localizable.strings")
        ios_hk = self._read(REPO / "ios/Resources/yue-Hant-HK.lproj/Localizable.strings")
        android_en = json.loads(self._read(REPO / "android/app/src/main/assets/localization/en.json"))
        android_hk = json.loads(self._read(REPO / "android/app/src/main/assets/localization/yue-Hant-HK.json"))

        for key in required:
            self.assertIn(f'"{key}" =', ios_en, f"Missing iOS en key: {key}")
            self.assertIn(f'"{key}" =', ios_hk, f"Missing iOS yue-Hant-HK key: {key}")
            self.assertIn(key, android_en, f"Missing Android en key: {key}")
            self.assertIn(key, android_hk, f"Missing Android yue-Hant-HK key: {key}")

        android_dialog_key = "本地原图 {0} 项 · 将跳过已备份 {1} 项"
        self.assertIn(android_dialog_key, android_en)
        self.assertIn(android_dialog_key, android_hk)

    def test_unit_tests_cover_required_scenarios(self):
        ios_test = self._read(IOS_TESTS / "QueueScalingTests.swift")
        android_test = self._read(ANDROID_TESTS / "PolicyTest.kt")

        for name in (
            "testBackedUpMatchModeDefaultsRelaxedAndLegacyDecodesRelaxed",
            "testModificationDateDriftDoesNotReuploadButRealEditDoes",
            "testMediaPolicyChangeSkipsInRelaxedAndReuploadsInStrictForManualAndAutomatic",
            "testDialogEstimateMatchesIncrementalExecutionInBothModes",
        ):
            self.assertIn(name, ios_test)

        for name in (
            "defaultBackedUpMatchModeIsRelaxed",
            "modificationTimestampDriftDoesNotRetriggerInEitherMode",
            "mediaPolicyChangeSkipsInRelaxedAndReuploadsInStrict",
            "incrementalDialogEstimateMatchesExecutionInBothModes",
        ):
            self.assertIn(name, android_test)


if __name__ == "__main__":
    unittest.main()
