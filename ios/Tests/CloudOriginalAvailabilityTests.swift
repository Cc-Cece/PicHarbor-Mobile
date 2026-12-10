import XCTest
import Darwin
import Photos
@testable import PicHarbor

final class CloudOriginalAvailabilityTests: XCTestCase {
    private var previousLanguage: String?

    override func setUp() {
        super.setUp()
        previousLanguage = UserDefaults.standard.string(forKey: "picharbor.language")
        UserDefaults.standard.set("zh-Hans", forKey: "picharbor.language")
    }

    override func tearDown() {
        if let previousLanguage {
            UserDefaults.standard.set(previousLanguage, forKey: "picharbor.language")
        } else {
            UserDefaults.standard.removeObject(forKey: "picharbor.language")
        }
        super.tearDown()
    }

    // MARK: - 1. Probing Logic (Full vs First-Chunk, AVAsset, EditPolicy, Stamp)

    func testProbeModeSelectsAVAssetForVideoFullReadForPairedVideoAndFirstChunkForPhoto() {
        XCTAssertEqual(LocalAvailabilityProbe.mode(for: .video), .videoAVAsset(.original))
        XCTAssertEqual(LocalAvailabilityProbe.mode(for: .fullSizeVideo), .videoAVAsset(.current))
        XCTAssertEqual(LocalAvailabilityProbe.mode(for: .pairedVideo), .fullRead)
        XCTAssertEqual(LocalAvailabilityProbe.mode(for: .fullSizePairedVideo), .fullRead)
        XCTAssertEqual(LocalAvailabilityProbe.mode(for: .photo), .firstChunk)
        XCTAssertEqual(LocalAvailabilityProbe.mode(for: .fullSizePhoto), .firstChunk)
    }

    func testFirstChunkCancelsEarlyWhileFullReadDetectsMidStreamCloudFailure() async {
        let cloudError = NSError(
            domain: PHPhotosErrorDomain,
            code: PHPhotosError.networkAccessRequired.rawValue,
            userInfo: nil
        )
        final class AtomicBool: @unchecked Sendable {
            private let lock = NSLock()
            private var value = false
            func set() { lock.withLock { value = true } }
            var isSet: Bool { lock.withLock { value } }
        }

        let firstChunkCancelled = AtomicBool()
        let firstChunkResult = await LocalAvailabilityProbe.evaluateDataStream(fullRead: false) { onChunk, onComplete in
            DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(10)) {
                onChunk(Data(repeating: 0xAB, count: 64 * 1024))
                if !firstChunkCancelled.isSet {
                    onComplete(cloudError)
                }
            }
            return { firstChunkCancelled.set() }
        }
        XCTAssertTrue(firstChunkResult, "First-chunk mode should succeed on initial non-empty chunk")
        XCTAssertTrue(firstChunkCancelled.isSet, "First-chunk mode should cancel immediately after chunk 1")

        let fullReadCancelled = AtomicBool()
        let fullReadResult = await LocalAvailabilityProbe.evaluateDataStream(fullRead: true) { onChunk, onComplete in
            DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(10)) {
                onChunk(Data(repeating: 0xAB, count: 64 * 1024))
                onComplete(cloudError)
            }
            return { fullReadCancelled.set() }
        }
        XCTAssertFalse(fullReadResult, "Full-read mode must reject partially cached resources failing mid-stream")
        XCTAssertFalse(fullReadCancelled.isSet, "Full-read mode must not cancel on the first chunk")
    }

    func testFullReadRequiresNonEmptyStreamAndNilError() async {
        let emptyResult = await LocalAvailabilityProbe.evaluateDataStream(fullRead: true) { _, onComplete in
            onComplete(nil)
            return {}
        }
        XCTAssertFalse(emptyResult)

        let completeResult = await LocalAvailabilityProbe.evaluateDataStream(fullRead: true) { onChunk, onComplete in
            onChunk(Data(repeating: 1, count: 1024))
            onChunk(Data(repeating: 2, count: 2048))
            onComplete(nil)
            return {}
        }
        XCTAssertTrue(completeResult)
    }

    func testVideoAVAssetEvaluationUsesFastPathAndFallsBackOnlyForComposition() async {
        var streamCalls = 0
        let localFast = await LocalAvailabilityProbe.evaluate(
            mode: .videoAVAsset(.original),
            avAssetProbe: { version in
                XCTAssertEqual(version, .original)
                return .local
            },
            dataStreamProbe: { _ in
                streamCalls += 1
                return true
            }
        )
        XCTAssertTrue(localFast)
        XCTAssertEqual(streamCalls, 0, "Local AVURLAsset must avoid full byte streaming")

        let cloudFast = await LocalAvailabilityProbe.evaluate(
            mode: .videoAVAsset(.original),
            avAssetProbe: { _ in .unavailable },
            dataStreamProbe: { _ in
                streamCalls += 1
                return true
            }
        )
        XCTAssertFalse(cloudFast)
        XCTAssertEqual(streamCalls, 0, "Unavailable AVAsset must fail fast without streaming")

        var sawFullReadFlag: Bool?
        let compositionFallback = await LocalAvailabilityProbe.evaluate(
            mode: .videoAVAsset(.current),
            avAssetProbe: { version in
                XCTAssertEqual(version, .current)
                return .needsFullResourceRead
            },
            dataStreamProbe: { fullRead in
                streamCalls += 1
                sawFullReadFlag = fullRead
                return false
            }
        )
        XCTAssertFalse(compositionFallback)
        XCTAssertEqual(streamCalls, 1)
        XCTAssertEqual(sawFullReadFlag, true, "AVComposition fallback must use fullRead, not first-chunk")
    }

    func testExportResourceSelectionMatchesEditPolicies() {
        // Unedited video
        XCTAssertEqual(
            AssetInformation.selectExportResourceTypes(isVideo: true, isLive: false, availableTypes: [.video], edits: .both),
            [.video]
        )
        // Edited video
        XCTAssertEqual(
            AssetInformation.selectExportResourceTypes(isVideo: true, isLive: false, availableTypes: [.video, .fullSizeVideo, .adjustmentData], edits: .both),
            [.video, .fullSizeVideo]
        )
        XCTAssertEqual(
            AssetInformation.selectExportResourceTypes(isVideo: true, isLive: false, availableTypes: [.video, .fullSizeVideo, .adjustmentData], edits: .original),
            [.video]
        )
        XCTAssertEqual(
            AssetInformation.selectExportResourceTypes(isVideo: true, isLive: false, availableTypes: [.video, .fullSizeVideo, .adjustmentData], edits: .current),
            [.fullSizeVideo]
        )
        // Edited Live Photo
        XCTAssertEqual(
            AssetInformation.selectExportResourceTypes(
                isVideo: false,
                isLive: true,
                availableTypes: [.photo, .pairedVideo, .fullSizePhoto, .fullSizePairedVideo],
                edits: .both
            ),
            [.photo, .pairedVideo, .fullSizePhoto, .fullSizePairedVideo]
        )
        XCTAssertEqual(
            AssetInformation.selectExportResourceTypes(
                isVideo: false,
                isLive: true,
                availableTypes: [.photo, .pairedVideo, .fullSizePhoto, .fullSizePairedVideo],
                edits: .current
            ),
            [.fullSizePhoto, .fullSizePairedVideo]
        )
    }

    @MainActor
    func testAvailabilityStampBumpsVideosAndLivePhotosToV3() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let stillStamp = LocalAvailabilityScanner.stamp(
            createdAt: date, pixelWidth: 4032, pixelHeight: 3024, mediaType: .image, mediaSubtypes: [], duration: 0
        )
        let videoStamp = LocalAvailabilityScanner.stamp(
            createdAt: date, pixelWidth: 1920, pixelHeight: 1080, mediaType: .video, mediaSubtypes: [], duration: 12
        )
        let liveStamp = LocalAvailabilityScanner.stamp(
            createdAt: date, pixelWidth: 4032, pixelHeight: 3024, mediaType: .image, mediaSubtypes: .photoLive, duration: 0
        )
        XCTAssertTrue(stillStamp.hasPrefix("v2:"))
        XCTAssertTrue(videoStamp.hasPrefix("v3:"))
        XCTAssertTrue(liveStamp.hasPrefix("v3:"))
    }

    // MARK: - 2. Error Code Mapping (Not Downloaded vs Missing vs Permission vs Disk)

    func testExportErrorClassifierMapsCloudNotDownloadedDirectAndWrapped() {
        let networkRequired = NSError(domain: PHPhotosErrorDomain, code: PHPhotosError.networkAccessRequired.rawValue)
        XCTAssertEqual(ExportErrorClassifier.classify(networkRequired, stage: "export"), "CLOUD_ORIGINAL_NOT_DOWNLOADED")
        XCTAssertEqual(ExportErrorClassifier.systemCode(networkRequired), "\(PHPhotosErrorDomain):\(PHPhotosError.networkAccessRequired.rawValue)")

        let networkErr = NSError(domain: PHPhotosErrorDomain, code: 3169)
        XCTAssertEqual(ExportErrorClassifier.classify(networkErr, stage: "export"), "CLOUD_ORIGINAL_NOT_DOWNLOADED")

        let cplError = NSError(domain: "CloudPhotoLibraryErrorDomain", code: 25)
        XCTAssertEqual(ExportErrorClassifier.classify(cplError, stage: "export"), "CLOUD_ORIGINAL_NOT_DOWNLOADED")
        XCTAssertEqual(ExportErrorClassifier.systemCode(cplError), "CloudPhotoLibraryErrorDomain:25")

        let urlError = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
        XCTAssertEqual(ExportErrorClassifier.classify(urlError, stage: "export"), "CLOUD_ORIGINAL_NOT_DOWNLOADED")
        XCTAssertEqual(ExportErrorClassifier.classify(urlError, stage: "staging_recovery"), "CLOUD_ORIGINAL_NOT_DOWNLOADED")
        XCTAssertNotEqual(ExportErrorClassifier.classify(urlError, stage: "prepare_upload"), "CLOUD_ORIGINAL_NOT_DOWNLOADED")

        // Wrapped error: outer NSCocoaErrorDomain:260 (file not found) or PHPhotosErrorDomain:3303 with underlying 3164
        let wrappedCocoa = NSError(
            domain: NSCocoaErrorDomain,
            code: NSFileReadNoSuchFileError,
            userInfo: [NSUnderlyingErrorKey: networkRequired]
        )
        XCTAssertEqual(ExportErrorClassifier.classify(wrappedCocoa, stage: "export"), "CLOUD_ORIGINAL_NOT_DOWNLOADED")
        XCTAssertEqual(ExportErrorClassifier.systemCode(wrappedCocoa), "\(PHPhotosErrorDomain):\(PHPhotosError.networkAccessRequired.rawValue)")

        let wrappedMultiple = NSError(
            domain: PHPhotosErrorDomain,
            code: 3303,
            userInfo: [NSMultipleUnderlyingErrorsKey: [cplError]]
        )
        XCTAssertEqual(ExportErrorClassifier.classify(wrappedMultiple, stage: "export"), "CLOUD_ORIGINAL_NOT_DOWNLOADED")
    }

    func testExportErrorClassifierDistinguishesMissingPermissionDiskAndGenericErrors() {
        // Genuine missing resource (no underlying cloud error)
        XCTAssertEqual(ExportErrorClassifier.classify(NSError(domain: PHPhotosErrorDomain, code: 3201), stage: "export"), "RESOURCE_MISSING")
        XCTAssertEqual(ExportErrorClassifier.classify(NSError(domain: PHPhotosErrorDomain, code: 3303), stage: "export"), "RESOURCE_MISSING")
        XCTAssertEqual(ExportErrorClassifier.classify(NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError), stage: "export"), "RESOURCE_MISSING")
        XCTAssertEqual(ExportErrorClassifier.classify(NSError(domain: NSPOSIXErrorDomain, code: Int(ENOENT)), stage: "export"), "RESOURCE_MISSING")

        // Permission errors
        XCTAssertEqual(ExportErrorClassifier.classify(NSError(domain: PHPhotosErrorDomain, code: PHPhotosError.accessUserDenied.rawValue), stage: "export"), "PHOTO_PERMISSION")
        XCTAssertEqual(ExportErrorClassifier.classify(NSError(domain: PHPhotosErrorDomain, code: PHPhotosError.accessRestricted.rawValue), stage: "export"), "PHOTO_PERMISSION")
        XCTAssertEqual(ExportErrorClassifier.classify(NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError), stage: "export"), "PHOTO_PERMISSION")
        XCTAssertEqual(ExportErrorClassifier.classify(NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES)), stage: "export"), "PHOTO_PERMISSION")

        // Disk full
        XCTAssertEqual(ExportErrorClassifier.classify(NSError(domain: PHPhotosErrorDomain, code: PHPhotosError.notEnoughSpace.rawValue), stage: "export"), "DISK_FULL")
        XCTAssertEqual(ExportErrorClassifier.classify(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError), stage: "export"), "DISK_FULL")
        XCTAssertEqual(ExportErrorClassifier.classify(NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC)), stage: "export"), "DISK_FULL")

        // Other file access & unknown
        XCTAssertEqual(ExportErrorClassifier.classify(NSError(domain: NSCocoaErrorDomain, code: NSFileReadCorruptFileError), stage: "export"), "FILE_ACCESS")
        XCTAssertEqual(ExportErrorClassifier.classify(NSError(domain: "CustomDomain", code: 99), stage: "export"), "ENGINE_ERROR")
        XCTAssertEqual(ExportErrorClassifier.classify(HarborError("JOB_PAUSED"), stage: "export"), "JOB_PAUSED")
    }

    // MARK: - 3. Enqueue Skip Counts & Preselection Set

    func testEnqueueSummaryCountsAndDeduplicatesPreselectionSet() {
        let summary = EnqueueSummary.make(
            addedCount: 4,
            backedUpSkippedCount: 10,
            cloudSkippedAssetIDs: ["v1", "v2", "v1", "v3"]
        )
        XCTAssertEqual(summary.addedCount, 4)
        XCTAssertEqual(summary.backedUpSkippedCount, 10)
        XCTAssertEqual(summary.cloudSkippedCount, 3)
        XCTAssertEqual(summary.cloudSkippedAssetIDs, ["v1", "v2", "v3"])
        XCTAssertTrue(summary.hasCloudSkipped)

        let noneSkipped = EnqueueSummary.make(addedCount: 2, backedUpSkippedCount: 0, cloudSkippedAssetIDs: [])
        XCTAssertFalse(noneSkipped.hasCloudSkipped)
        XCTAssertEqual(noneSkipped.cloudSkippedCount, 0)
    }

    @MainActor
    func testCloudOriginalFetcherPreselectDoesNotAutoStart() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let fetcher = CloudOriginalFetcher(queueURL: folder.appendingPathComponent("queue.json"), monitorNetwork: false)
        fetcher.preselect(assetIDs: ["video-1", "video-2", "video-3"])

        XCTAssertEqual(fetcher.scope, .selectedMedia)
        XCTAssertEqual(fetcher.selectedAssetIDs, Set(["video-1", "video-2", "video-3"]))
        XCTAssertFalse(fetcher.running, "Preselecting assets must never auto-start iCloud download")
        XCTAssertEqual(fetcher.remainingCount, 0, "Preselecting assets must not auto-enqueue or start fetching")
    }

    // MARK: - 4. Pending-Fetch Separation from Failed

    func testPendingFetchJobIsSeparateFromFailedAndNotRetryEligible() {
        var pending = BackupJob(account: "a", assetID: "vid-1", assetRevision: "v1", settings: BackupSettings())
        pending.state = .attention
        pending.error = ExportErrorClassifier.cloudOriginalNotDownloaded

        var realFailed = BackupJob(account: "a", assetID: "vid-2", assetRevision: "v1", settings: BackupSettings())
        realFailed.state = .failed
        realFailed.error = "RESOURCE_MISSING"

        var realAttention = BackupJob(account: "a", assetID: "vid-3", assetRevision: "v1", settings: BackupSettings())
        realAttention.state = .attention
        realAttention.error = "PHOTO_PERMISSION"

        XCTAssertTrue(pending.needsCloudFetch)
        XCTAssertFalse(pending.retryEligible, "Pending-fetch jobs must never be bulk-retried into a failure loop")
        XCTAssertEqual(pending.displayStatus, "原件未下载")
        XCTAssertEqual(pending.statusSymbol, "icloud.and.arrow.down")
        XCTAssertFalse(pending.friendlyMessage.contains("CLOUD_ORIGINAL_NOT_DOWNLOADED"))
        XCTAssertTrue(pending.diagnosticText.contains("CLOUD_ORIGINAL_NOT_DOWNLOADED"))

        // Independent filter separation: pendingFetch never mixes into failed or unfinished.
        XCTAssertTrue(ActivityStatus.pendingFetch.matches(pending))
        XCTAssertFalse(ActivityStatus.failed.matches(pending))
        XCTAssertFalse(ActivityStatus.unfinished.matches(pending))
        XCTAssertTrue(ActivityStatus.all.matches(pending))

        XCTAssertTrue(ActivityStatus.failed.matches(realFailed))
        XCTAssertTrue(ActivityStatus.failed.matches(realAttention))
        XCTAssertFalse(ActivityStatus.pendingFetch.matches(realFailed))
        XCTAssertFalse(ActivityStatus.pendingFetch.matches(realAttention))
        XCTAssertTrue(realFailed.retryEligible)
        XCTAssertTrue(realAttention.retryEligible)
    }

    // MARK: - 5. Availability Cache Invalidation on Export Failure

    @MainActor
    func testAvailabilityCacheMarkCloudOnlyAndEvictClearStaleLocalClassification() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let scanner = LocalAvailabilityScanner(cacheURL: folder.appendingPathComponent("cache.json"))
        scanner.recordBatchProbeResults([
            (id: "a1", stamp: "v3:1:1920x1080:0:10", available: true),
            (id: "a2", stamp: "v3:2:1920x1080:0:20", available: true),
        ])
        XCTAssertEqual(scanner.isLocalCached(assetID: "a1"), true)
        XCTAssertEqual(scanner.isLocalCached(assetID: "a2"), true)
        XCTAssertEqual(scanner.localOriginalCount, 2)
        XCTAssertEqual(scanner.cloudOnlyCount, 0)

        // Confirmed cloud-only export failure flips stale local=true to local=false immediately.
        scanner.markCloudOnly(assetID: "a1")
        XCTAssertEqual(scanner.isLocalCached(assetID: "a1"), false)
        XCTAssertEqual(scanner.localOriginalCount, 1)
        XCTAssertEqual(scanner.cloudOnlyCount, 1)

        // General export failure evicts stale cache entry completely (nil, not stale true).
        scanner.evict(assetIDs: ["a2"])
        XCTAssertNil(scanner.isLocalCached(assetID: "a2"))
        XCTAssertEqual(scanner.localOriginalCount, 0)
        XCTAssertEqual(scanner.cloudOnlyCount, 1)
    }
}
