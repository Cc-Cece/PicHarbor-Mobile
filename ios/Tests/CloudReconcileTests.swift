import XCTest
@testable import PicHarbor

final class CloudReconcileTests: XCTestCase {
    private func makeCompletedJob(
        id: String,
        assetID: String,
        remoteKey: String = "rk-1",
        completedAt: Date = Date(timeIntervalSince1970: 1_700_000_000)
    ) -> BackupJob {
        var job = BackupJob(account: "acct@example.com", assetID: assetID, assetRevision: "rev-1", settings: BackupSettings())
        job.id = id
        job.state = .completed
        job.remoteKey = remoteKey
        job.completedAt = completedAt
        job.resources = [
            MediaResource(
                role: "original.photo",
                path: "p",
                name: "\(assetID).jpg",
                sha1: String(repeating: "a", count: 40),
                sha256: String(repeating: "b", count: 64),
                size: 1024,
                remoteKey: remoteKey,
                confirmed: true
            )
        ]
        return job
    }

    func testFullMarkDerivationCoversMoreThan200HistoricalJobs() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try BackupStore(url: folder.appendingPathComponent("full-derivation.sqlite"))

        let total = 350
        var completedJobs: [BackupJob] = []
        completedJobs.reserveCapacity(total)
        for i in 0..<total {
            completedJobs.append(
                makeCompletedJob(
                    id: String(format: "job-%04d", i),
                    assetID: "asset-\(i)",
                    remoteKey: "rk-\(i)",
                    completedAt: Date(timeIntervalSince1970: Double(1_700_000_000 + i))
                )
            )
        }
        try await store.saveJobs(completedJobs)

        // Boot memory window is capped at 200, but mark derivation must paginate through all 350 jobs.
        let bootWindow = try await store.loadActiveAndRecentJobs(recentCompletedLimit: 200)
        XCTAssertEqual(bootWindow.count, 200)

        let derived = try await store.repairAndDeriveCompletedMarks(pageSize: 80)
        XCTAssertEqual(derived.derivedCount, total)
        XCTAssertEqual(derived.marks.count, total)

        let persisted = try await store.loadCompletedMarks()
        XCTAssertEqual(persisted.count, total)

        var completedIndex = CompletedAssetIndex()
        completedIndex.rebuild(from: bootWindow, marks: persisted, account: "acct@example.com")
        XCTAssertEqual(completedIndex.count, total)
        XCTAssertTrue(completedIndex.containsAssetID("asset-0", account: "acct@example.com"))
        XCTAssertTrue(completedIndex.containsAssetID("asset-349", account: "acct@example.com"))

        // Second boot derivation is idempotent and never deletes marks.
        let secondPass = try await store.repairAndDeriveCompletedMarks(pageSize: 80)
        XCTAssertEqual(secondPass.derivedCount, 0)
        XCTAssertEqual(secondPass.marks.count, total)
    }

    func testBeta2InvalidatedJobsAreRepairedIdempotentlyAndMarksRebuilt() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try BackupStore(url: folder.appendingPathComponent("beta2-repair.sqlite"))

        var invalidatedMissing = makeCompletedJob(id: "j-missing", assetID: "a-missing", remoteKey: "rk-missing")
        invalidatedMissing.state = .cancelled
        invalidatedMissing.activityHidden = true
        invalidatedMissing.invalidationReason = "missing"
        invalidatedMissing.generation = 2

        var invalidatedTrashed = makeCompletedJob(id: "j-trashed", assetID: "a-trashed", remoteKey: "rk-trashed")
        invalidatedTrashed.state = .cancelled
        invalidatedTrashed.activityHidden = true
        invalidatedTrashed.invalidationReason = "trashed"
        invalidatedTrashed.generation = 3

        var userCancelled = BackupJob(account: "acct@example.com", assetID: "a-user-cancel", assetRevision: "rev-1", settings: BackupSettings())
        userCancelled.id = "j-user-cancel"
        userCancelled.state = .cancelled
        userCancelled.activityHidden = true
        userCancelled.invalidationReason = nil
        userCancelled.generation = 1

        let healthy = makeCompletedJob(id: "j-healthy", assetID: "a-healthy", remoteKey: "rk-healthy")

        try await store.saveJobs([invalidatedMissing, invalidatedTrashed, userCancelled, healthy])

        // First boot runs one-time repair and rebuilds marks for all completed jobs.
        let firstPass = try await store.repairAndDeriveCompletedMarks(pageSize: 2)
        XCTAssertEqual(firstPass.repairedCount, 2)
        XCTAssertEqual(firstPass.marks.count, 3)
        let marker = try await store.loadRepairMarker(id: BackupStore.beta2InvalidationRepairID)
        XCTAssertNotNil(marker)
        XCTAssertEqual(marker?.repairedCount, 2)

        let reloaded = try await store.load(BackupJob.self, kind: "job")
        let byID = Dictionary(uniqueKeysWithValues: reloaded.map { ($0.id, $0) })
        XCTAssertEqual(byID["j-missing"]?.state, .completed)
        XCTAssertNil(byID["j-missing"]?.activityHidden)
        XCTAssertNil(byID["j-missing"]?.invalidationReason)
        XCTAssertEqual(byID["j-missing"]?.remoteKey, "rk-missing")

        XCTAssertEqual(byID["j-trashed"]?.state, .completed)
        XCTAssertNil(byID["j-trashed"]?.activityHidden)
        XCTAssertNil(byID["j-trashed"]?.invalidationReason)
        XCTAssertEqual(byID["j-trashed"]?.remoteKey, "rk-trashed")

        // User-cancelled task (no invalidationReason) must stay cancelled.
        XCTAssertEqual(byID["j-user-cancel"]?.state, .cancelled)
        XCTAssertEqual(byID["j-user-cancel"]?.activityHidden, true)

        // Second boot skips repair (marker present) and preserves all marks.
        let secondPass = try await store.repairAndDeriveCompletedMarks(pageSize: 2)
        XCTAssertEqual(secondPass.repairedCount, 0)
        XCTAssertEqual(secondPass.derivedCount, 0)
        XCTAssertEqual(secondPass.marks.count, 3)

        // Adding another completed job without a mark still derives the missing mark additively.
        let extra = makeCompletedJob(id: "j-extra", assetID: "a-extra", remoteKey: "rk-extra")
        try await store.saveJobs([extra])
        let thirdPass = try await store.repairAndDeriveCompletedMarks(pageSize: 2)
        XCTAssertEqual(thirdPass.repairedCount, 0)
        XCTAssertEqual(thirdPass.derivedCount, 1)
        XCTAssertEqual(thirdPass.marks.count, 4)
    }

    func testFullEnqueueDoesNotSubtractMarksWhileIncrementalSubtracts() {
        let completed = makeCompletedJob(id: "j-done", assetID: "a-done", remoteKey: "rk-done")
        guard let mark = CompletedMark.from(completed) else {
            XCTFail("Expected CompletedMark from completed job")
            return
        }

        var incrementalAdmission = QueueAdmissionIndex()
        incrementalAdmission.rememberBackedUp(dedupKey: mark.dedupKey)
        incrementalAdmission.remember(completed, account: "acct@example.com", origin: .manual)

        let candidateIncremental = BackupJob(account: "acct@example.com", assetID: "a-done", assetRevision: "rev-1", settings: BackupSettings())
        XCTAssertEqual(incrementalAdmission.evaluate(candidateIncremental, origin: .manual, force: false), .skippedBackedUp)

        var fullAdmission = QueueAdmissionIndex()
        fullAdmission.rememberBackedUp(dedupKey: mark.dedupKey)
        fullAdmission.remember(completed, account: "acct@example.com", origin: .manual)

        let candidateFull = BackupJob(account: "acct@example.com", assetID: "a-done", assetRevision: "rev-1", settings: BackupSettings())
        XCTAssertEqual(fullAdmission.evaluate(candidateFull, origin: .manual, force: true), .accept)
        // A second identical item in the same full batch is still deduplicated as an active in-flight job.
        XCTAssertEqual(fullAdmission.evaluate(candidateFull, origin: .manual, force: true), .skippedDuplicate)
    }

    func testReconcileEntryAndDestructivePathsRemoved() throws {
        let testFileURL = URL(fileURLWithPath: #filePath)
        let sourcesRoot = testFileURL.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
        guard let enumerator = FileManager.default.enumerator(at: sourcesRoot, includingPropertiesForKeys: nil) else {
            XCTFail("Unable to enumerate ios/Sources")
            return
        }
        let forbidden = ["removeCompletedMarks", "reconcileCloudMarks", "CloudReconciler", "reconcile_marks"]
        for case let fileURL as URL in enumerator where fileURL.pathExtension == "swift" {
            let content = try String(contentsOf: fileURL, encoding: .utf8)
            for token in forbidden {
                XCTAssertFalse(content.contains(token), "Forbidden symbol '\(token)' found in \(fileURL.path)")
            }
        }
    }
}
