import XCTest
@testable import PicHarbor

final class LargeLibraryPerformanceTests: XCTestCase {
    func testFortyThousandSyntheticLibraryScanIsBoundedAndThrottled() async {
        let items = Array(0..<40_000)
        let stop = AtomicStopFlag()
        let counterLock = NSLock()
        var progressDeliveries = 0
        var lastProcessed = 0
        let start = Date()

        let results = await BackgroundScanPipeline.runBoundedScan(
            items: items,
            maxConcurrency: 6,
            minProgressInterval: 0.25,
            shouldStop: { stop.isStopped },
            onProgress: { progress in
                counterLock.lock()
                progressDeliveries += 1
                lastProcessed = progress.processed
                counterLock.unlock()
            },
            work: { value in value }
        )

        let elapsed = Date().timeIntervalSince(start)
        XCTAssertEqual(results.count, 40_000)
        XCTAssertEqual(lastProcessed, 40_000)
        // Throttling at <= 4 Hz must coalesce 40,000 items into a tiny number of UI updates
        XCTAssertLessThan(progressDeliveries, 200, "MainActor progress updates must be throttled, not per-item")
        XCTAssertLessThan(elapsed, 15.0, "40k synthetic scan should complete promptly")
    }

    func testScanStopsImmediatelyWhenStopFlagIsRaised() async {
        let items = Array(0..<10_000)
        let stop = AtomicStopFlag()
        let results = await BackgroundScanPipeline.runBoundedScan(
            items: items,
            maxConcurrency: 4,
            minProgressInterval: 0.25,
            shouldStop: { stop.isStopped },
            onProgress: { _ in },
            work: { value in
                if value >= 50 { stop.stop() }
                return value
            }
        )
        XCTAssertLessThan(results.count, 1_000, "Raising stop flag must halt remaining work promptly")
    }

    func testCloudClaimWritesMarksForHitsAndEnqueuesMisses() {
        let policy = BackupSettings().mediaPolicy
        let candidates = [
            CloudClaimPlanner.Candidate(assetID: "a-hit-1", assetRevision: "r1", sha1: String(repeating: "1", count: 40)),
            CloudClaimPlanner.Candidate(assetID: "a-hit-2", assetRevision: "r1", sha1: String(repeating: "2", count: 40)),
            CloudClaimPlanner.Candidate(assetID: "a-miss", assetRevision: "r1", sha1: String(repeating: "3", count: 40)),
        ]
        let outcome = CloudClaimPlanner.apply(
            candidates: candidates,
            claimedByID: ["a-hit-1": "rk-1", "a-hit-2": "rk-2"],
            account: "acct@example.com",
            mediaPolicy: policy
        )

        XCTAssertEqual(outcome.claimedMarks.count, 2)
        XCTAssertTrue(outcome.claimedMarks.allSatisfy { $0.skippedExisting && !$0.remoteKey.isEmpty })
        XCTAssertEqual(outcome.unclaimedAssetIDs, ["a-miss"])

        var admission = QueueAdmissionIndex()
        for mark in outcome.claimedMarks { admission.rememberBackedUp(dedupKey: mark.dedupKey) }

        let hitJob = BackupJob(account: "acct@example.com", assetID: "a-hit-1", assetRevision: "r1", settings: BackupSettings())
        let missJob = BackupJob(account: "acct@example.com", assetID: "a-miss", assetRevision: "r1", settings: BackupSettings())
        XCTAssertEqual(admission.evaluate(hitJob, origin: .manual), .skippedBackedUp)
        XCTAssertEqual(admission.evaluate(missJob, origin: .manual), .accept)
    }

    func testBootLoadsOnlyRecentCompletedJobsWhileMarkIndexCoversAll() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try BackupStore(url: folder.appendingPathComponent("boot-memory.sqlite"))

        var completedJobs: [BackupJob] = []
        var marks: [CompletedMark] = []
        for i in 0..<400 {
            var job = BackupJob(account: "acct", assetID: "done-\(i)", assetRevision: "r1", settings: BackupSettings())
            job.id = "job-done-\(i)"
            job.state = .completed
            job.remoteKey = "rk-\(i)"
            job.completedAt = Date(timeIntervalSince1970: Double(1_700_000_000 + i))
            completedJobs.append(job)
            if let mark = CompletedMark.from(job) { marks.append(mark) }
        }
        var activeJobs: [BackupJob] = []
        for i in 0..<5 {
            var job = BackupJob(account: "acct", assetID: "active-\(i)", assetRevision: "r1", settings: BackupSettings())
            job.id = "job-active-\(i)"
            job.state = .queued
            activeJobs.append(job)
        }
        try await store.saveJobs(completedJobs + activeJobs)
        try await store.saveCompletedMarks(marks)

        let loadedAtBoot = try await store.loadActiveAndRecentJobs(recentCompletedLimit: 50)
        XCTAssertEqual(loadedAtBoot.count, 55, "Boot must load all 5 active jobs plus at most 50 recent completed jobs")

        let loadedMarks = try await store.loadCompletedMarks()
        XCTAssertEqual(loadedMarks.count, 400)

        var completedIndex = CompletedAssetIndex()
        completedIndex.rebuild(from: loadedAtBoot, marks: loadedMarks, account: "acct")
        XCTAssertEqual(completedIndex.count, 400)
        XCTAssertTrue(completedIndex.containsAssetID("done-0", account: "acct"))
        XCTAssertTrue(completedIndex.containsAssetID("done-399", account: "acct"))

        let page1 = try await store.loadCompletedJobsPage(offset: 50, limit: 25)
        XCTAssertEqual(page1.count, 25)
    }

    func testAutomaticToggleImmediatePersistenceRoundTrip() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try BackupStore(url: folder.appendingPathComponent("settings.sqlite"))

        var settings = BackupSettings()
        settings.automatic = true
        try await store.save(settings, kind: "settings_test", id: "acct", revision: 1)
        let enabledReloaded = try await store.load(BackupSettings.self, kind: "settings_test")
        XCTAssertEqual(enabledReloaded.first?.automatic, true)

        settings.automatic = false
        try await store.save(settings, kind: "settings_test", id: "acct", revision: 2)
        let disabledReloaded = try await store.load(BackupSettings.self, kind: "settings_test")
        XCTAssertEqual(disabledReloaded.first?.automatic, false)
    }
}
