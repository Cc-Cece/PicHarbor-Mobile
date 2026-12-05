import XCTest
@testable import PicHarbor

final class CloudReconcileTests: XCTestCase {
    private func makeCompletedJob(id: String, assetID: String, remoteKey: String = "rk-1") -> BackupJob {
        var job = BackupJob(account: "acct@example.com", assetID: assetID, assetRevision: "rev-1", settings: BackupSettings())
        job.id = id
        job.state = .completed
        job.remoteKey = remoteKey
        job.resources = [MediaResource(role: "original.photo", path: "p", name: "\(assetID).jpg", sha1: String(repeating: "a", count: 40), sha256: String(repeating: "b", count: 64), size: 1024, remoteKey: remoteKey, confirmed: true)]
        return job
    }

    func testReconcileInvalidationFlipsAssetsToNotBackedUpAndAllowsReenqueue() {
        let jobs = [
            makeCompletedJob(id: "j-present", assetID: "a-present", remoteKey: "rk-present"),
            makeCompletedJob(id: "j-missing", assetID: "a-missing", remoteKey: "rk-missing"),
            makeCompletedJob(id: "j-trashed", assetID: "a-trashed", remoteKey: "rk-trashed"),
            makeCompletedJob(id: "j-downgraded", assetID: "a-downgraded", remoteKey: "rk-downgraded"),
            makeCompletedJob(id: "j-rekey", assetID: "a-rekey", remoteKey: "rk-old"),
        ]
        let verdicts = [
            ReconcileVerdict(id: "j-present", verdict: "present", remoteKey: "rk-present"),
            ReconcileVerdict(id: "j-missing", verdict: "missing", remoteKey: ""),
            ReconcileVerdict(id: "j-trashed", verdict: "trashed", remoteKey: "rk-trashed"),
            ReconcileVerdict(id: "j-downgraded", verdict: "downgraded", remoteKey: "rk-downgraded"),
            ReconcileVerdict(id: "j-rekey", verdict: "present_new_key", remoteKey: "rk-new"),
        ]

        let outcome = CloudReconciler.apply(verdicts: verdicts, to: jobs, account: "acct@example.com")
        XCTAssertEqual(outcome.report.presentCount, 1)
        XCTAssertEqual(outcome.report.rekeyedCount, 1)
        XCTAssertEqual(outcome.report.missingCount, 1)
        XCTAssertEqual(outcome.report.trashedCount, 1)
        XCTAssertEqual(outcome.report.downgradedCount, 1)
        XCTAssertEqual(outcome.report.invalidatedCount, 3)

        // CompletedAssetIndex rebuilt from updated jobs: invalidated assets flip back to not backed up
        var completedIndex = CompletedAssetIndex()
        completedIndex.rebuild(from: outcome.updatedJobs, account: "acct@example.com")
        XCTAssertTrue(completedIndex.containsAssetID("a-present", account: "acct@example.com"))
        XCTAssertTrue(completedIndex.containsAssetID("a-rekey", account: "acct@example.com"))
        XCTAssertFalse(completedIndex.containsAssetID("a-missing", account: "acct@example.com"))
        XCTAssertFalse(completedIndex.containsAssetID("a-trashed", account: "acct@example.com"))
        XCTAssertFalse(completedIndex.containsAssetID("a-downgraded", account: "acct@example.com"))

        // present_new_key updated remoteKey in-place without invalidation
        let rekeyed = outcome.updatedJobs.first { $0.id == "j-rekey" }
        XCTAssertEqual(rekeyed?.state, .completed)
        XCTAssertEqual(rekeyed?.remoteKey, "rk-new")
        XCTAssertNil(rekeyed?.invalidationReason)

        // Confirm re-enqueue: QueueAdmissionIndex accepts invalidated assets and still skips healthy + rekeyed
        var admission = QueueAdmissionIndex()
        for job in outcome.updatedJobs { admission.remember(job, account: "acct@example.com", origin: .manual) }
        XCTAssertEqual(admission.evaluate(BackupJob(account: "acct@example.com", assetID: "a-present", assetRevision: "rev-1", settings: BackupSettings()), origin: .manual), .skippedBackedUp)
        XCTAssertEqual(admission.evaluate(BackupJob(account: "acct@example.com", assetID: "a-rekey", assetRevision: "rev-1", settings: BackupSettings()), origin: .manual), .skippedBackedUp)
        XCTAssertEqual(admission.evaluate(BackupJob(account: "acct@example.com", assetID: "a-missing", assetRevision: "rev-1", settings: BackupSettings()), origin: .manual), .accept)
        XCTAssertEqual(admission.evaluate(BackupJob(account: "acct@example.com", assetID: "a-trashed", assetRevision: "rev-1", settings: BackupSettings()), origin: .manual), .accept)
        XCTAssertEqual(admission.evaluate(BackupJob(account: "acct@example.com", assetID: "a-downgraded", assetRevision: "rev-1", settings: BackupSettings()), origin: .manual), .accept)
    }

    func testCancelFullBackupKeepsInvalidatedMarksPersistedWithoutEnqueueing() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try BackupStore(url: folder.appendingPathComponent("reconcile.sqlite"))

        let initial = [makeCompletedJob(id: "j-1", assetID: "a-1", remoteKey: "rk-1")]
        try await store.saveJobs(initial)

        let outcome = CloudReconciler.apply(
            verdicts: [ReconcileVerdict(id: "j-1", verdict: "missing", remoteKey: "")],
            to: initial,
            account: "acct@example.com"
        )
        try await store.saveJobs(outcome.changedJobs)

        // Simulate user cancelling upload: no new jobs created, invalidated mark remains persisted
        let reloaded = try await store.load(BackupJob.self, kind: "job")
        XCTAssertEqual(reloaded.count, 1)
        XCTAssertEqual(reloaded[0].state, .cancelled)
        XCTAssertEqual(reloaded[0].invalidationReason, "missing")
        var completedIndex = CompletedAssetIndex()
        completedIndex.rebuild(from: reloaded, account: "acct@example.com")
        XCTAssertFalse(completedIndex.containsAssetID("a-1", account: "acct@example.com"))
    }
}
