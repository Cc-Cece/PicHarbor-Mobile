"""Cross-platform guard tests for About page version & CI build metadata injection."""
import plistlib
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]


class AboutVersionGuardTests(unittest.TestCase):
    def test_ios_plist_and_project_define_build_metadata_defaults(self):
        project = (ROOT / "ios/project.yml").read_text(encoding="utf-8")
        self.assertIn('PICHARBOR_BUILD_COMMIT: ""', project)
        self.assertIn('PICHARBOR_BUILD_DATE: ""', project)

        plist = plistlib.loads((ROOT / "ios/Resources/Background.plist").read_bytes())
        self.assertEqual(plist.get("PicHarborBuildCommit"), "$(PICHARBOR_BUILD_COMMIT)")
        self.assertEqual(plist.get("PicHarborBuildDate"), "$(PICHARBOR_BUILD_DATE)")

    def test_ios_about_view_formats_version_with_build_and_optional_meta(self):
        view = (ROOT / "ios/Sources/Features/HarborSettingsView.swift").read_text(encoding="utf-8")
        self.assertIn("enum AppVersionInfo", view)
        self.assertIn('return "\\(shortVersion) (\\(buildNumber))"', view)
        self.assertIn('info?["PicHarborBuildCommit"]', view)
        self.assertIn('info?["PicHarborBuildDate"]', view)
        self.assertIn('parts.joined(separator: " · ")', view)
        self.assertIn('if let buildMeta = AppVersionInfo.buildMetadataLine()', view)

    def test_android_gradle_and_about_screen_format_version_and_optional_meta(self):
        gradle = (ROOT / "android/app/build.gradle.kts").read_text(encoding="utf-8")
        self.assertIn('providers.gradleProperty("picharborBuildCommit")', gradle)
        self.assertIn('providers.gradleProperty("picharborBuildDate")', gradle)
        self.assertIn('buildConfigField("String", "BUILD_COMMIT"', gradle)
        self.assertIn('buildConfigField("String", "BUILD_DATE"', gradle)

        screen = (ROOT / "android/app/src/main/java/com/cccece/picharbor/ParityScreens.kt").read_text(encoding="utf-8")
        self.assertIn('"$cleanName ($versionCode)"', screen)
        self.assertIn('parts.joinToString(" · ")', screen)
        self.assertIn('formatAboutVersion(BuildConfig.VERSION_NAME,BuildConfig.VERSION_CODE)', screen)
        self.assertIn('formatAboutBuildMeta(BuildConfig.BUILD_COMMIT,BuildConfig.BUILD_DATE)', screen)
        self.assertIn('if(buildMeta!=null)', screen)

    def test_ci_workflows_inject_short_commit_and_utc_date(self):
        ios_wf = (ROOT / ".github/workflows/ios-build.yml").read_text(encoding="utf-8")
        self.assertIn("git rev-parse --short=7 HEAD", ios_wf)
        self.assertIn("date -u +%Y-%m-%d", ios_wf)
        self.assertIn('PICHARBOR_BUILD_COMMIT="$BUILD_COMMIT"', ios_wf)
        self.assertIn('PICHARBOR_BUILD_DATE="$BUILD_DATE"', ios_wf)

        for name in ("android-build.yml", "android-release.yml"):
            wf = (ROOT / ".github/workflows" / name).read_text(encoding="utf-8")
            self.assertIn("git rev-parse --short=7 HEAD", wf, name)
            self.assertIn("date -u +%Y-%m-%d", wf, name)
            self.assertIn('"-PpicharborBuildCommit=$BUILD_COMMIT"', wf, name)
            self.assertIn('"-PpicharborBuildDate=$BUILD_DATE"', wf, name)


if __name__ == "__main__":
    unittest.main()
