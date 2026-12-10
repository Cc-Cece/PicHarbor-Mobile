"""Offline guard & regression probes for iCloud original availability handling on iOS.

Verifies Yuto's architectural boundaries and all five fix invariants statically on
Linux without requiring Xcode/Swift compilation.
"""
from pathlib import Path
import sys
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "Python"))


class CloudOriginalGuardTests(unittest.TestCase):
    def _read(self, rel: str) -> str:
        return (ROOT / rel).read_text(encoding="utf-8")

    def test_backup_export_remains_strictly_offline(self):
        writer = self._read("Sources/Core/ResourceFileWriter.swift")
        self.assertIn("options.isNetworkAccessAllowed = false", writer)
        self.assertNotIn("isNetworkAccessAllowed = true", writer)
        self.assertIn('static let cloudOriginalNotDownloaded = "CLOUD_ORIGINAL_NOT_DOWNLOADED"', writer)

    def test_availability_scanner_verifies_videos_offline_without_first_chunk_shortcut(self):
        scanner = self._read("Sources/Core/LocalAvailabilityScanner.swift")
        self.assertNotIn("isNetworkAccessAllowed = true", scanner)
        self.assertIn("requestAVAsset(forVideo:", scanner)
        self.assertIn("case .pairedVideo, .fullSizePairedVideo:", scanner)
        self.assertIn("return .fullRead", scanner)
        self.assertIn("func markCloudOnly(assetID: String)", scanner)
        self.assertIn("func evict(assetIDs: Set<String>)", scanner)
        self.assertIn("func recordBatchProbeResults(", scanner)

    def test_cloud_fetcher_never_auto_reenqueues_into_backup(self):
        fetcher = self._read("Sources/Core/CloudOriginalFetcher.swift")
        self.assertNotIn("automaticScan(", fetcher)
        self.assertNotIn("HarborModel.shared.enqueue", fetcher)
        self.assertIn("func preselect(assetIDs: Set<String>)", fetcher)
        self.assertIn("AssetInformation.exportResources(asset, edits: .both)", fetcher)

        view = self._read("Sources/Features/CloudFetchView.swift")
        self.assertNotIn("model.enqueue", view)
        self.assertNotIn("加入备份", view)

    def test_failed_cloud_original_job_only_offers_go_fetch_and_is_not_retry_eligible(self):
        resilience = self._read("Sources/Core/BackupResilience.swift")
        self.assertIn("!needsCloudFetch", resilience)

        presentation = self._read("Sources/Core/TaskPresentation.swift")
        self.assertIn("case all, unfinished, failed, pendingFetch, completed", presentation)
        self.assertIn('if needsCloudFetch { return L10n.text("原件未下载") }', presentation)
        self.assertIn("(job.state == .failed || job.state == .attention) && !job.needsCloudFetch", presentation)

        detail = self._read("Sources/Features/JobDetailView.swift")
        self.assertIn("if job.needsCloudFetch {", detail)
        self.assertIn('Label(L10n.text("去拉取")', detail)
        self.assertIn("CloudOriginalFetcher.shared.preselect(assetIDs: [job.assetID])", detail)

    def test_harbor_model_classifies_export_errors_and_invalidates_cache(self):
        model = self._read("Sources/Core/HarborModel.swift")
        self.assertIn("ExportErrorClassifier.classify(error, stage: stage)", model)
        self.assertIn("LocalAvailabilityScanner.shared.markCloudOnly(assetID: job.assetID)", model)
        self.assertIn("LocalAvailabilityScanner.shared.evict(assetIDs: [job.assetID])", model)
        self.assertIn("LocalAvailabilityScanner.shared.recordBatchProbeResults(", model)
        self.assertIn("enqueueSummary = summary", model)
        self.assertIn("!value.needsCloudFetch", model)
        self.assertIn("!job.needsCloudFetch", model)
        self.assertNotIn("completedAssets.reset(", model)

    def test_enqueue_skip_prompt_opens_cloud_fetch_with_preselection(self):
        root_view = self._read("Sources/Features/HarborRootView.swift")
        self.assertIn("enqueue.cloudSkippedFetch", root_view)
        self.assertIn("CloudOriginalFetcher.shared.preselect(assetIDs: ids)", root_view)
        self.assertIn("openCloudFetchFromNotice = true", root_view)

    def test_remote_settings_registry_accepts_pending_fetch_status(self):
        import harbor_remote
        self.assertTrue(harbor_remote.valid("activityStatus", "pendingFetch", "ios"))
        self.assertTrue(harbor_remote.valid("activityStatus", "failed", "ios"))

    def test_swift_unit_test_suite_covers_required_scenarios(self):
        tests = self._read("Tests/CloudOriginalAvailabilityTests.swift")
        for expected in [
            "testFirstChunkCancelsEarlyWhileFullReadDetectsMidStreamCloudFailure",
            "testVideoAVAssetEvaluationUsesFastPathAndFallsBackOnlyForComposition",
            "testExportErrorClassifierMapsCloudNotDownloadedDirectAndWrapped",
            "testExportErrorClassifierDistinguishesMissingPermissionDiskAndGenericErrors",
            "testEnqueueSummaryCountsAndDeduplicatesPreselectionSet",
            "testCloudOriginalFetcherPreselectDoesNotAutoStart",
            "testPendingFetchJobIsSeparateFromFailedAndNotRetryEligible",
            "testAvailabilityCacheMarkCloudOnlyAndEvictClearStaleLocalClassification",
        ]:
            self.assertIn(expected, tests)


if __name__ == "__main__":
    unittest.main()
