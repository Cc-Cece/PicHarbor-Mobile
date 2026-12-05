import XCTest
@testable import PicHarbor

final class CompletedCountMonotonicityTests: XCTestCase {
    private let account = "acct@example.com"

    private func makeJob(
        id: String,
        assetID: String,
        revision: String = "rev-1",
        state: JobState,
        created: Date,
        completedAt: Date? = nil,
        remoteKey: String = "rk-1"
    ) -> BackupJob {
        var job = BackupJob(account: account, assetID: assetID, assetRevision: revision, settings: BackupSettings())
        job.id = id
        job.state = state
        job.created = created
        job.updated = completedAt ?? created
        job.completedAt = completedAt
        if state == .completed {
            job.remoteKey = remoteKey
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
        }
        return job
    }

    func testMonotonicityAcrossRemoveUnfinishedFullEnqueuePauseAndNewCompletions() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try BackupStore(url: folder.appendingPathComponent("monotonicity.sqlite"))

        // Seed 350 historical completed jobs (> 200 boot memory window).
        let historicalTotal = 350
        let baseTime: TimeInterval = 1_700_000_000
        let historicalJobs = (0..<historicalTotal).map { i in
            let ts = Date(timeIntervalSince1970: baseTime + Double(i))
            return makeJob(
                id: String(format: "hist-%04d", i),
                assetID: "asset-\(i)",
                revision: "rev-1",
                state: .completed,
                created: ts,
                completedAt: ts,
                remoteKey: "rk-\(i)"
            )
        }
        try await store.saveJobs(historicalJobs)

        // Boot state: full marks (350) + capped in-memory job window (200).
        let derived = try await store.repairAndDeriveCompletedMarks(pageSize: 100)
        var completedMarks = Dictionary(uniqueKeysWithValues: derived.marks.map { ($0.dedupKey, $0) })
        var jobs = try await store.loadActiveAndRecentJobs(recentCompletedLimit: 200)
        XCTAssertEqual(jobs.count, 200)
        XCTAssertEqual(completedMarks.count, historicalTotal)

        var completedAssets = CompletedAssetIndex()
        var assetStates: [String: AssetBackupState] = [:]
        BackupDerivedState.rebuild(
            completedAssets: &completedAssets,
            assetStates: &assetStates,
            jobs: jobs,
            marks: Array(completedMarks.values),
            account: account
        )

        func visibleJobs() -> [BackupJob] {
            jobs.filter { $0.account == account && $0.activityHidden != true }
        }
        func currentCompletedCount() -> Int {
            BackupDerivedState.completedCount(completedAssets: completedAssets, visibleJobs: visibleJobs(), account: account)
        }

        XCTAssertEqual(currentCompletedCount(), historicalTotal)
        XCTAssertEqual(assetStates["asset-0"]?.state, .completed)
        XCTAssertEqual(assetStates["asset-349"]?.state, .completed)

        // (2) Full backup enqueue: queued jobs for already-completed assets (both same & changed revision)
        // must NOT downgrade assetStates or completedCount.
        let enqueueTime = Date(timeIntervalSince1970: baseTime + 10_000)
        let fullSameRev = makeJob(id: "full-0", assetID: "asset-0", revision: "rev-1", state: .queued, created: enqueueTime)
        let fullNewRev = makeJob(id: "full-349", assetID: "asset-349", revision: "rev-2", state: .queued, created: enqueueTime)
        let pendingNew = makeJob(id: "new-pending", assetID: "asset-new-pending", revision: "rev-1", state: .queued, created: enqueueTime)
        jobs.append(contentsOf: [fullSameRev, fullNewRev, pendingNew])
        BackupDerivedState.applyJobs([fullSameRev, fullNewRev, pendingNew], completedAssets: &completedAssets, assetStates: &assetStates, account: account)

        XCTAssertEqual(currentCompletedCount(), historicalTotal)
        XCTAssertEqual(assetStates["asset-0"]?.state, .completed)
        XCTAssertEqual(assetStates["asset-349"]?.state, .completed)
        XCTAssertEqual(assetStates["asset-349"]?.revision, "rev-1")
        XCTAssertEqual(assetStates["asset-new-pending"]?.state, .queued)

        // (3) Pausing and failing unfinished jobs must NOT change completedCount or downgrade completed assets.
        var pausedSameRev = fullSameRev
        pausedSameRev.state = .paused
        var failedNewRev = fullNewRev
        failedNewRev.state = .failed
        var pausedPending = pendingNew
        pausedPending.state = .paused
        for updated in [pausedSameRev, failedNewRev, pausedPending] {
            if let idx = jobs.firstIndex(where: { $0.id == updated.id }) { jobs[idx] = updated }
        }
        BackupDerivedState.applyJobs([pausedSameRev, failedNewRev, pausedPending], completedAssets: &completedAssets, assetStates: &assetStates, account: account)

        XCTAssertEqual(currentCompletedCount(), historicalTotal)
        XCTAssertEqual(assetStates["asset-0"]?.state, .completed)
        XCTAssertEqual(assetStates["asset-349"]?.state, .completed)
        XCTAssertEqual(assetStates["asset-new-pending"]?.state, .paused)

        // (1) removeUnfinished: removing unfinished jobs and rebuilding derived state must NOT drop count to 200.
        let unfinishedIDs: Set<String> = [pausedSameRev.id, failedNewRev.id, pausedPending.id]
        for idx in jobs.indices where unfinishedIDs.contains(jobs[idx].id) {
            jobs[idx] = QueueScaling.reconcile(jobs[idx], current: jobs[idx], intent: .remove)
        }
        BackupDerivedState.rebuild(
            completedAssets: &completedAssets,
            assetStates: &assetStates,
            jobs: jobs,
            marks: Array(completedMarks.values),
            account: account
        )

        XCTAssertEqual(currentCompletedCount(), historicalTotal)
        XCTAssertEqual(assetStates["asset-0"]?.state, .completed)
        XCTAssertEqual(assetStates["asset-349"]?.state, .completed)
        XCTAssertNil(assetStates["asset-new-pending"])
        XCTAssertTrue(completedAssets.containsAssetID("asset-0", account: account))

        // (4) Completing 5 new assets increases completedCount by +5 (355, never 205 after another removeUnfinished).
        let finishTime = Date(timeIntervalSince1970: baseTime + 20_000)
        var newlyCompleted: [BackupJob] = []
        for k in 0..<5 {
            let job = makeJob(
                id: "new-done-\(k)",
                assetID: "asset-new-\(k)",
                revision: "rev-1",
                state: .completed,
                created: finishTime.addingTimeInterval(Double(k)),
                completedAt: finishTime.addingTimeInterval(Double(k + 1)),
                remoteKey: "rk-new-\(k)"
            )
            newlyCompleted.append(job)
            if let mark = CompletedMark.from(job) {
                completedMarks[mark.dedupKey] = mark
            }
        }
        jobs.append(contentsOf: newlyCompleted)
        BackupDerivedState.applyJobs(newlyCompleted, completedAssets: &completedAssets, assetStates: &assetStates, account: account)

        XCTAssertEqual(currentCompletedCount(), historicalTotal + 5)
        for k in 0..<5 {
            XCTAssertEqual(assetStates["asset-new-\(k)"]?.state, .completed)
        }

        // Another rebuild (simulating removeUnfinished after 5 new completions) must keep 355 (not 205).
        BackupDerivedState.rebuild(
            completedAssets: &completedAssets,
            assetStates: &assetStates,
            jobs: jobs,
            marks: Array(completedMarks.values),
            account: account
        )
        XCTAssertEqual(currentCompletedCount(), historicalTotal + 5)

        // Completing a changed revision updates assetStates revision while remaining .completed (count unchanged).
        let upgradedRev2 = makeJob(
            id: "full-349-done",
            assetID: "asset-349",
            revision: "rev-2",
            state: .completed,
            created: finishTime.addingTimeInterval(100),
            completedAt: finishTime.addingTimeInterval(105),
            remoteKey: "rk-349-v2"
        )
        jobs.append(upgradedRev2)
        if let mark = CompletedMark.from(upgradedRev2) {
            completedMarks[mark.dedupKey] = mark
        }
        BackupDerivedState.applyJobs([upgradedRev2], completedAssets: &completedAssets, assetStates: &assetStates, account: account)

        XCTAssertEqual(currentCompletedCount(), historicalTotal + 5)
        XCTAssertEqual(assetStates["asset-349"]?.state, .completed)
        XCTAssertEqual(assetStates["asset-349"]?.revision, "rev-2")
    }

    func testHarborModelHasNoMemoryWindowOnlyReset() throws {
        let testFileURL = URL(fileURLWithPath: #filePath)
        let harborModelURL = testFileURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/Core/HarborModel.swift")
        let content = try String(contentsOf: harborModelURL, encoding: .utf8)
        XCTAssertFalse(
            content.contains("completedAssets.reset("),
            "HarborModel must rebuild completedAssets via rebuildDerivedBackupState() with full completedMarks, never completedAssets.reset(account:)"
        )
    }
}
