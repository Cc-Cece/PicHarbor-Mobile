import Foundation
import Photos
import CryptoKit

/// Lightweight persistent mark for a confirmed completed backup, avoiding
/// loading tens of thousands of full BackupJob records into memory at boot.
struct CompletedMark: Codable, Equatable {
    var account: String
    var assetID: String
    var assetRevision: String
    var mediaPolicy: String
    var remoteKey: String
    var skippedExisting: Bool
    var liveWarning: Bool
    var completedAt: Date

    var dedupKey: String { "\(account)|\(assetID)|\(assetRevision)|\(mediaPolicy)" }
    var storageID: String { dedupKey }

    static func from(_ job: BackupJob) -> CompletedMark? {
        guard job.state == .completed else { return nil }
        let key = job.remoteKey
            ?? job.livePairs?.first(where: { !$0.remoteKey.isEmpty })?.remoteKey
            ?? job.resources.first(where: { !$0.remoteKey.isEmpty })?.remoteKey
            ?? ""
        return CompletedMark(
            account: job.account,
            assetID: job.assetID,
            assetRevision: job.assetRevision,
            mediaPolicy: job.settings.mediaPolicy,
            remoteKey: key,
            skippedExisting: job.skippedExisting,
            liveWarning: job.hasLiveWarning,
            completedAt: job.completedAt ?? job.updated
        )
    }
}

/// Thread-safe stop flag readable from background scan tasks without hopping to MainActor.
final class AtomicStopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    func reset() { lock.lock(); stopped = false; lock.unlock() }
    func stop() { lock.lock(); stopped = true; lock.unlock() }
    var isStopped: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
}

/// Throttles MainActor progress deliveries to at most ~4 updates/second.
struct ScanThroughputThrottle {
    let minInterval: TimeInterval
    private var lastEmission: TimeInterval = -1000

    init(minInterval: TimeInterval = 0.25) {
        self.minInterval = minInterval
    }

    mutating func shouldEmit(now: TimeInterval, force: Bool = false) -> Bool {
        if force || (now - lastEmission) >= minInterval {
            lastEmission = now
            return true
        }
        return false
    }
}

struct ScanBatchProgress: Equatable, Sendable {
    let processed: Int
    let total: Int
}

/// Pure cloud-claim outcome planner: maps claim_hashes hits to CompletedMark
/// records without creating upload tasks, leaving misses as normal candidates.
enum CloudClaimPlanner {
    struct Candidate: Sendable {
        let assetID: String
        let assetRevision: String
        let sha1: String
    }

    struct Outcome {
        let claimedMarks: [CompletedMark]
        let unclaimedAssetIDs: [String]
    }

    static func apply(
        candidates: [Candidate],
        claimedByID: [String: String],
        account: String,
        mediaPolicy: String,
        now: Date = Date()
    ) -> Outcome {
        var marks: [CompletedMark] = []
        var unclaimed: [String] = []
        marks.reserveCapacity(claimedByID.count)
        for candidate in candidates {
            if let remoteKey = claimedByID[candidate.assetID], !remoteKey.isEmpty {
                marks.append(CompletedMark(
                    account: account,
                    assetID: candidate.assetID,
                    assetRevision: candidate.assetRevision,
                    mediaPolicy: mediaPolicy,
                    remoteKey: remoteKey,
                    skippedExisting: true,
                    liveWarning: false,
                    completedAt: now
                ))
            } else {
                unclaimed.append(candidate.assetID)
            }
        }
        return Outcome(claimedMarks: marks, unclaimedAssetIDs: unclaimed)
    }
}

/// Off-MainActor bounded-concurrency pipeline for large-library scanning,
/// availability probing, and streaming SHA-1 computation (no temp files).
actor BackgroundScanPipeline {
    static let defaultConcurrency = 6

    /// Executes `work` over `items` off the MainActor with bounded concurrency (4–8),
    /// periodic yielding, cancellation/stop checking, and ≤ 4 Hz progress delivery.
    static func runBoundedScan<Item: Sendable, Output: Sendable>(
        items: [Item],
        maxConcurrency: Int = defaultConcurrency,
        minProgressInterval: TimeInterval = 0.25,
        shouldStop: @escaping @Sendable () -> Bool,
        onProgress: @escaping @Sendable (ScanBatchProgress) async -> Void,
        work: @escaping @Sendable (Item) async -> Output
    ) async -> [Output] {
        guard !items.isEmpty else { return [] }
        let limit = max(1, min(8, maxConcurrency))
        let total = items.count
        var results: [Output?] = Array(repeating: nil, count: total)
        var processed = 0
        var throttle = ScanThroughputThrottle(minInterval: minProgressInterval)

        await withTaskGroup(of: (Int, Output).self) { group in
            var nextIndex = 0

            func enqueueNext() {
                while nextIndex < total && !shouldStop() && !Task.isCancelled {
                    let index = nextIndex
                    let item = items[index]
                    nextIndex += 1
                    group.addTask {
                        let out = await work(item)
                        return (index, out)
                    }
                    if nextIndex - processed >= limit { break }
                }
            }

            enqueueNext()

            while let (index, output) = await group.next() {
                results[index] = output
                processed += 1
                let now = ProcessInfo.processInfo.systemUptime
                let isFinal = processed == total || shouldStop() || Task.isCancelled
                if throttle.shouldEmit(now: now, force: isFinal) {
                    await onProgress(ScanBatchProgress(processed: processed, total: total))
                }
                if processed % QueueScaling.chunkSize == 0 {
                    await Task.yield()
                }
                if shouldStop() || Task.isCancelled {
                    group.cancelAll()
                    break
                }
                enqueueNext()
            }
        }

        return results.compactMap { $0 }
    }

    /// Computes SHA-1 of an asset's primary local resource purely via streaming
    /// (`PHAssetResourceManager.requestData`), without exporting any temporary file.
    /// Returns nil when the resource is not locally available on device.
    static func streamPrimarySHA1(for asset: PHAsset) async -> String? {
        let resources = PHAssetResource.assetResources(for: asset)
        let primaryType: PHAssetResourceType = asset.mediaType == .video ? .video : .photo
        guard let resource = resources.first(where: { $0.type == primaryType }) ?? resources.first else {
            return nil
        }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = false

        return await withCheckedContinuation { continuation in
            var hasher = Insecure.SHA1()
            var receivedBytes = false
            var resumed = false
            PHAssetResourceManager.default().requestData(for: resource, options: options, dataReceivedHandler: { chunk in
                if !chunk.isEmpty {
                    receivedBytes = true
                    hasher.update(data: chunk)
                }
            }, completionHandler: { error in
                guard !resumed else { return }
                resumed = true
                if error != nil || !receivedBytes {
                    continuation.resume(returning: nil)
                } else {
                    let digest = hasher.finalize()
                    let hex = digest.map { String(format: "%02x", $0) }.joined()
                    continuation.resume(returning: hex)
                }
            })
        }
    }
}
