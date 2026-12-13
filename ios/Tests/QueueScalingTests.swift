import XCTest
@testable import PicHarbor

final class QueueScalingTests: XCTestCase {
    func testBatchControlsKeepLatestCheckpointAndNeverReopenCompletedTasks() {
        var snapshot = BackupJob(account: "a", assetID: "asset", assetRevision: "v1", settings: BackupSettings())
        snapshot.generation = 1
        var latest = snapshot; latest.generation = 2; latest.state = .transferring
        latest.resources = [MediaResource(role: "original.photo", path: "keep", name: "test.heic", remoteKey: "saved", confirmed: true)]
        let paused = QueueScaling.reconcile(snapshot, current: latest, intent: .pause)
        XCTAssertEqual(paused.state, .paused)
        XCTAssertEqual(paused.resources, latest.resources)
        XCTAssertEqual(paused.generation, 3)
        let stale = QueueScaling.reconcile(snapshot, current: latest, intent: .replace)
        XCTAssertEqual(stale.resources, latest.resources)
        XCTAssertEqual(stale.generation, latest.generation)
        let removed = QueueScaling.reconcile(snapshot, current: latest, intent: .remove)
        XCTAssertEqual(removed.activityHidden, true)
        XCTAssertEqual(removed.resources, latest.resources)
        latest.state = .completed
        XCTAssertEqual(QueueScaling.reconcile(snapshot, current: latest, intent: .pause).state, .completed)
        XCTAssertEqual(QueueScaling.reconcile(snapshot, current: latest, intent: .remove).state, .completed)
        XCTAssertNil(QueueScaling.reconcile(snapshot, current: latest, intent: .remove).activityHidden)
    }
    func testBoundedSelectionForThousandToTenThousandTasks() {
        for size in [1_000, 5_000, 10_000] {
            let start = Date()
            let candidates = (0..<size).reversed().map {
                QueueCandidate(id: "task-\($0)", created: Date(timeIntervalSince1970: Double($0)), confirmation: $0 % 7 == 0)
            }
            var visits = 0
            let selected = QueueScaling.select(candidates.lazy.map { value in visits += 1; return value }, uploads: 2, confirmations: 1)
            XCTAssertEqual(selected, ["task-1", "task-2", "task-0"])
            XCTAssertEqual(visits, size, "Each task must be visited only once")
            print("Queue selection \(size): \(Date().timeIntervalSince(start)) seconds")
        }
    }

    func testFullLanesDoNotTraverseQueueAndConfirmationHasIndependentSlot() {
        var visits = 0
        let candidates = (0..<10_000).lazy.map { index in
            visits += 1
            return QueueCandidate(id: "\(index)", created: .distantPast, confirmation: index == 9_999)
        }
        XCTAssertEqual(QueueScaling.select(candidates, uploads: 0, confirmations: 0), [])
        XCTAssertEqual(visits, 0)
        XCTAssertEqual(QueueScaling.select(candidates, uploads: 0, confirmations: 1), ["9999"])
        XCTAssertEqual(visits, 10_000)
    }

    func testAdmissionAtScaleAndFreshCaptureRevisions() {
        for size in [1_000, 5_000, 10_000] {
            var index = QueueAdmissionIndex()
            let jobs = (0..<size).map { BackupJob(account: "a", assetID: "asset-\($0)", assetRevision: "v1", settings: BackupSettings()) }
            for job in jobs { index.remember(job, account: "a", origin: .manual) }
            for var job in jobs {
                XCTAssertFalse(index.accept(job, origin: .manual))
                job.assetRevision = "v2"
                XCTAssertFalse(index.accept(job, origin: .manual), "A settling capture must keep one preparation")
            }
            let new = BackupJob(account: "a", assetID: "new", assetRevision: "v1", settings: BackupSettings())
            XCTAssertTrue(index.accept(new, origin: .manual))
            XCTAssertFalse(index.accept(new, origin: .manual))
        }
    }

    func testAdmissionKeepsAccountAndPolicyBoundariesAndRemovedHistory() {
        var existing = BackupJob(account: "a", assetID: "same", assetRevision: "v1", settings: BackupSettings())
        var index = QueueAdmissionIndex()
        index.remember(existing, account: "b", origin: .automatic)
        var other = existing; other.account = "b"
        XCTAssertTrue(index.accept(other, origin: .automatic))
        existing.state = .completed
        var manual = QueueAdmissionIndex()
        manual.remember(existing, account: "a", origin: .manual)
        XCTAssertEqual(manual.evaluate(existing, origin: .manual), .skippedBackedUp, "Incremental/manual range enqueue must skip completed same-version marks")
        XCTAssertTrue(manual.accept(existing, origin: .manual, force: true), "Force retry/recheck bypasses set subtraction")
        existing.state = .queued; existing.removeFromActivity()
        var automatic = QueueAdmissionIndex()
        automatic.remember(existing, account: "a", origin: .automatic)
        XCTAssertFalse(automatic.accept(existing, origin: .automatic))
    }

    func testSetSubtractionSkipsCompletedAllowsEditRetryForceAndAccountSwitch() {
        var policy = BackupSettings()
        var completed = BackupJob(account: "acct-1", assetID: "asset-1", assetRevision: "rev-1", settings: policy)
        completed.state = .completed
        completed.resources = [MediaResource(role: "original.photo", path: "p", name: "a.jpg", remoteKey: "rk-1", confirmed: true, reused: true)]

        var failed = BackupJob(account: "acct-1", assetID: "asset-failed", assetRevision: "rev-1", settings: policy)
        failed.state = .failed

        var cancelled = BackupJob(account: "acct-1", assetID: "asset-cancelled", assetRevision: "rev-1", settings: policy)
        cancelled.state = .cancelled

        var index = QueueAdmissionIndex()
        index.remember(completed, account: "acct-1", origin: .manual)
        index.remember(failed, account: "acct-1", origin: .manual)
        index.remember(cancelled, account: "acct-1", origin: .manual)

        // 1. Completed same version (including skippedExisting) -> skippedBackedUp
        XCTAssertTrue(completed.skippedExisting)
        let sameCandidate = BackupJob(account: "acct-1", assetID: "asset-1", assetRevision: "rev-1", settings: policy)
        XCTAssertEqual(index.evaluate(sameCandidate, origin: .manual), .skippedBackedUp)
        XCTAssertTrue(index.isBackedUp(account: "acct-1", assetID: "asset-1", assetRevision: "rev-1", mediaPolicy: policy.mediaPolicy))

        // 2. Edited asset (revision changed) -> accepted
        let editedCandidate = BackupJob(account: "acct-1", assetID: "asset-1", assetRevision: "rev-2", settings: policy)
        XCTAssertEqual(index.evaluate(editedCandidate, origin: .manual), .accept)

        // 3. Policy changed -> skipped in default relaxed mode, accepted in strict mode
        policy.quality = .saver
        let newPolicyCandidate = BackupJob(account: "acct-1", assetID: "asset-1", assetRevision: "rev-1", settings: policy)
        XCTAssertEqual(index.evaluate(newPolicyCandidate, origin: .manual), .skippedBackedUp)
        var strictIndex = QueueAdmissionIndex(matchMode: .strict)
        strictIndex.remember(completed, account: "acct-1", origin: .manual)
        XCTAssertEqual(strictIndex.evaluate(newPolicyCandidate, origin: .manual), .accept)

        // 4. Failed & cancelled jobs are not in backedUp -> accepted for retry
        let retryFailed = BackupJob(account: "acct-1", assetID: "asset-failed", assetRevision: "rev-1", settings: BackupSettings())
        XCTAssertEqual(index.evaluate(retryFailed, origin: .manual), .accept)
        let retryCancelled = BackupJob(account: "acct-1", assetID: "asset-cancelled", assetRevision: "rev-1", settings: BackupSettings())
        XCTAssertEqual(index.evaluate(retryCancelled, origin: .manual), .accept)

        // 5. Force / recreate bypasses backedUp set
        XCTAssertEqual(index.evaluate(sameCandidate, origin: .manual, force: true), .accept)
        var index2 = QueueAdmissionIndex()
        index2.remember(completed, account: "acct-1", origin: .manual)
        XCTAssertEqual(index2.evaluate(sameCandidate, origin: .manual, recreate: true), .accept)

        // 6. Account switch invalidates mark
        let otherAccount = BackupJob(account: "acct-2", assetID: "asset-1", assetRevision: "rev-1", settings: BackupSettings())
        XCTAssertEqual(index2.evaluate(otherAccount, origin: .manual), .accept)
    }

    func testBackedUpMatchModeDefaultsRelaxedAndLegacyDecodesRelaxed() throws {
        let fresh = BackupSettings()
        XCTAssertNil(fresh.backedUpMatchMode)
        XCTAssertEqual(fresh.effectiveBackedUpMatchMode, .relaxed)
        XCTAssertEqual(QueueAdmissionIndex().matchMode, .relaxed)

        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(fresh)) as? [String: Any])
        json.removeValue(forKey: "backedUpMatchMode")
        let decoded = try JSONDecoder().decode(BackupSettings.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(decoded.backedUpMatchMode)
        XCTAssertEqual(decoded.effectiveBackedUpMatchMode, .relaxed)
    }

    func testModificationDateDriftDoesNotReuploadButRealEditDoes() {
        let originalPolicy = BackupSettings()
        let baseRev = "1700000000.0:4032:3024:0.0:8"
        let driftedRev = "1700099999.0:4032:3024:0.0:8"
        let editedRev = "1700099999.0:3000:2000:0.0:8"
        let mark = CompletedMark(
            account: "acct-1",
            assetID: "asset-1",
            assetRevision: baseRev,
            mediaPolicy: originalPolicy.mediaPolicy,
            remoteKey: "rk-1",
            skippedExisting: false,
            liveWarning: false,
            completedAt: Date()
        )

        for mode in BackedUpMatchMode.allCases {
            for origin in BackupOrigin.allCases {
                var index = QueueAdmissionIndex.make(marks: [mark], jobs: [], account: "acct-1", origin: origin, matchMode: mode)
                let drifted = BackupJob(account: "acct-1", assetID: "asset-1", assetRevision: driftedRev, settings: originalPolicy)
                XCTAssertEqual(index.evaluate(drifted, origin: origin), .skippedBackedUp, "iCloud modificationDate drift must not re-upload in \(mode)/\(origin)")

                let edited = BackupJob(account: "acct-1", assetID: "asset-1", assetRevision: editedRev, settings: originalPolicy)
                XCTAssertEqual(index.evaluate(edited, origin: origin), .accept, "Genuine dimension/duration edit must re-upload in \(mode)/\(origin)")
            }
        }
    }

    func testMediaPolicyChangeSkipsInRelaxedAndReuploadsInStrictForManualAndAutomatic() {
        let oldSettings = BackupSettings()
        var newSettings = BackupSettings()
        newSettings.quality = .saver
        newSettings.live = .motion
        newSettings.edits = .current

        var completed = BackupJob(account: "acct-1", assetID: "asset-1", assetRevision: "1700000000.0:4032:3024:0.0:8", settings: oldSettings)
        completed.state = .completed

        for origin in BackupOrigin.allCases {
            var relaxed = QueueAdmissionIndex.make(marks: [], jobs: [completed], account: "acct-1", origin: origin, matchMode: .relaxed)
            let candidate = BackupJob(account: "acct-1", assetID: "asset-1", assetRevision: "1700000000.0:4032:3024:0.0:8", settings: newSettings)
            XCTAssertEqual(relaxed.evaluate(candidate, origin: origin), .skippedBackedUp, "Relaxed mode must skip policy change for \(origin)")

            var strict = QueueAdmissionIndex.make(marks: [], jobs: [completed], account: "acct-1", origin: origin, matchMode: .strict)
            XCTAssertEqual(strict.evaluate(candidate, origin: origin), .accept, "Strict mode must re-upload on policy change for \(origin)")
        }

        XCTAssertEqual(
            completed.discoveryKey(origin: .automatic, matchMode: .relaxed),
            BackupJob(account: "acct-1", assetID: "asset-1", assetRevision: "1700099999.0:4032:3024:0.0:8", settings: newSettings).discoveryKey(origin: .automatic, matchMode: .relaxed)
        )
        XCTAssertNotEqual(
            completed.discoveryKey(origin: .automatic, matchMode: .strict),
            BackupJob(account: "acct-1", assetID: "asset-1", assetRevision: "1700099999.0:4032:3024:0.0:8", settings: newSettings).discoveryKey(origin: .automatic, matchMode: .strict)
        )
    }

    func testDialogEstimateMatchesIncrementalExecutionInBothModes() {
        let oldSettings = BackupSettings()
        var currentSettings = BackupSettings()
        currentSettings.quality = .quota

        let markSamePolicy = CompletedMark(account: "acct-1", assetID: "a-same", assetRevision: "100.0:1000:1000:0.0:0", mediaPolicy: currentSettings.mediaPolicy, remoteKey: "rk-1", skippedExisting: false, liveWarning: false, completedAt: Date())
        let markOldPolicy = CompletedMark(account: "acct-1", assetID: "a-old-policy", assetRevision: "100.0:1000:1000:0.0:0", mediaPolicy: oldSettings.mediaPolicy, remoteKey: "rk-2", skippedExisting: false, liveWarning: false, completedAt: Date())
        let markDrifted = CompletedMark(account: "acct-1", assetID: "a-drifted", assetRevision: "100.0:2000:1500:0.0:0", mediaPolicy: currentSettings.mediaPolicy, remoteKey: "rk-3", skippedExisting: false, liveWarning: false, completedAt: Date())
        let markEdited = CompletedMark(account: "acct-1", assetID: "a-edited", assetRevision: "100.0:2000:1500:0.0:0", mediaPolicy: currentSettings.mediaPolicy, remoteKey: "rk-4", skippedExisting: false, liveWarning: false, completedAt: Date())
        var failedJob = BackupJob(account: "acct-1", assetID: "a-failed", assetRevision: "100.0:800:600:0.0:0", settings: currentSettings)
        failedJob.state = .failed

        let scopedAssets: [(assetID: String, assetRevision: String)] = [
            ("a-same", "100.0:1000:1000:0.0:0"),
            ("a-old-policy", "100.0:1000:1000:0.0:0"),
            ("a-drifted", "999.0:2000:1500:0.0:0"),
            ("a-edited", "999.0:1000:750:0.0:0"),
            ("a-failed", "100.0:800:600:0.0:0"),
            ("a-new", "100.0:500:500:0.0:0")
        ]

        let marks = [markSamePolicy, markOldPolicy, markDrifted, markEdited]
        for (mode, expectedSkipped) in [(BackedUpMatchMode.relaxed, 3), (BackedUpMatchMode.strict, 2)] {
            let estimateIndex = QueueAdmissionIndex.make(marks: marks, jobs: [failedJob], account: "acct-1", origin: .manual, matchMode: mode)
            let estimatedSkipped = estimateIndex.backedUpCount(assets: scopedAssets, account: "acct-1", mediaPolicy: currentSettings.mediaPolicy)

            var execIndex = QueueAdmissionIndex.make(marks: marks, jobs: [failedJob], account: "acct-1", origin: .manual, matchMode: mode)
            var actualSkipped = 0
            for entry in scopedAssets {
                let job = BackupJob(account: "acct-1", assetID: entry.assetID, assetRevision: entry.assetRevision, settings: currentSettings)
                if execIndex.evaluate(job, origin: .manual) == .skippedBackedUp {
                    actualSkipped += 1
                }
            }
            XCTAssertEqual(estimatedSkipped, expectedSkipped, "Unexpected estimate in \(mode)")
            XCTAssertEqual(estimatedSkipped, actualSkipped, "Dialog estimate must equal incremental execution skip count in \(mode)")
        }
    }

    func testRecoveryAcrossRestartAndAccountIsolation() throws {
        let suite = "queue-test-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let recovery = QueueRecovery(defaults: defaults)
        XCTAssertFalse(recovery.requiresReview(account: "a", unfinished: 499))
        XCTAssertTrue(recovery.requiresReview(account: "a", unfinished: 5_000))
        recovery.finish(account: "a")
        XCTAssertFalse(recovery.requiresReview(account: "a", unfinished: 10_000))
        recovery.begin(account: "a")
        let restarted = QueueRecovery(defaults: defaults)
        XCTAssertTrue(restarted.requiresReview(account: "a", unfinished: 100))
        XCTAssertFalse(restarted.requiresReview(account: "b", unfinished: 100))
        restarted.finish(account: "a")
        XCTAssertFalse(restarted.requiresReview(account: "a", unfinished: 10_000))
    }

    func testTenThousandPersistedTasksKeepCheckpointsAndRejectStaleWrites() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try BackupStore(url: folder.appendingPathComponent("queue.sqlite"))
        let start = Date()
        for chunk in 0..<100 {
            let jobs = (0..<100).map { item -> BackupJob in
                let index = chunk * 100 + item
                var job = BackupJob(account: index % 2 == 0 ? "a" : "b", assetID: "asset-\(index)", assetRevision: "v1", settings: BackupSettings())
                job.id = "task-\(index)"; job.generation = 2; job.state = .paused
                job.resources = [MediaResource(role: "original.photo", path: "retained-source", name: "test.heic", sha256: "synthetic-hash", remoteKey: "remote-\(index)", confirmed: true)]
                return job
            }
            try await store.saveJobs(jobs)
        }
        var restored = try await store.load(BackupJob.self, kind: "job")
        XCTAssertEqual(restored.count, 10_000)
        XCTAssertEqual(restored.filter { $0.account == "a" }.count, 5_000)
        XCTAssertTrue(restored.allSatisfy { $0.state == .paused && $0.resources[0].confirmed && $0.resources[0].sha256 == "synthetic-hash" })
        var stale = restored[0]; stale.generation = 1; stale.resources = []; stale.state = .queued
        try await store.saveJobs([stale])
        restored = try await store.load(BackupJob.self, kind: "job")
        XCTAssertEqual(restored.first { $0.id == stale.id }?.resources.count, 1)
        print("Persist/restore 10000 tasks with checkpoints: \(Date().timeIntervalSince(start)) seconds")
    }

    func testFailedChunkRollsBackWithoutDiscardingEarlierChunk() async throws {
        struct Document: Codable {
            var fail = false
            func encode(to encoder: Encoder) throws {
                if fail { throw HarborError("SYNTHETIC_WRITE_FAILURE") }
                var values = encoder.singleValueContainer(); try values.encode(false)
            }
            init(fail: Bool = false) { self.fail = fail }
            init(from decoder: Decoder) throws { fail = try decoder.singleValueContainer().decode(Bool.self) }
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try BackupStore(url: folder.appendingPathComponent("queue.sqlite"))
        try await store.saveBatch([("prior", Document())], kind: "probe")
        do {
            try await store.saveBatch([("next", Document()), ("broken", Document(fail: true))], kind: "probe")
            XCTFail("Expected rollback")
        } catch { }
        let saved = try await store.load(Document.self, kind: "probe")
        XCTAssertEqual(saved.count, 1)
    }
}
