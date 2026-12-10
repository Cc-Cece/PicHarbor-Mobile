import Foundation
import Photos
import AVFoundation
import Combine

/// Pure probing strategy & outcome helpers, kept injectable so unit tests can verify
/// full-read vs first-chunk behavior and AVAsset fallback without PhotoKit media fixtures.
enum LocalAvailabilityProbe {
    enum ResourceMode: Equatable {
        case firstChunk
        case fullRead
        case videoAVAsset(PHVideoRequestOptionsVersion)
    }

    enum VideoAVAssetOutcome: Equatable {
        case local
        case unavailable
        case needsFullResourceRead
    }

    /// Videos verify full local availability via offline `requestAVAsset` (O(1) metadata + readability
    /// check, falling back to full stream for `AVComposition`); Live Photo paired videos (1–5 MB)
    /// always stream completely to EOF; plain still photos use fast first-chunk probing.
    static func mode(for type: PHAssetResourceType) -> ResourceMode {
        switch type {
        case .video:
            return .videoAVAsset(.original)
        case .fullSizeVideo:
            return .videoAVAsset(.current)
        case .pairedVideo, .fullSizePairedVideo:
            return .fullRead
        default:
            return .firstChunk
        }
    }

    /// Evaluates one resource with injectable AVAsset & data-stream probes.
    static func evaluate(
        mode: ResourceMode,
        avAssetProbe: (PHVideoRequestOptionsVersion) async -> VideoAVAssetOutcome,
        dataStreamProbe: (_ fullRead: Bool) async -> Bool
    ) async -> Bool {
        switch mode {
        case .firstChunk:
            return await dataStreamProbe(false)
        case .fullRead:
            return await dataStreamProbe(true)
        case .videoAVAsset(let version):
            switch await avAssetProbe(version) {
            case .local:
                return true
            case .unavailable:
                return false
            case .needsFullResourceRead:
                return await dataStreamProbe(true)
            }
        }
    }

    private final class StreamProbeState: @unchecked Sendable {
        private let lock = NSLock()
        private var finished = false
        private var receivedBytes = false
        private var cancelHandler: (() -> Void)?

        func markChunkReceived() {
            lock.withLock { receivedBytes = true }
        }

        func hasReceivedBytes() -> Bool {
            lock.withLock { receivedBytes }
        }

        func setCancelHandler(_ handler: @escaping () -> Void) -> Bool {
            lock.withLock {
                cancelHandler = handler
                return finished
            }
        }

        func takeCancelHandler() -> (() -> Void)? {
            lock.withLock { cancelHandler }
        }

        func tryFinish() -> Bool {
            lock.withLock {
                if finished { return false }
                finished = true
                return true
            }
        }
    }

    /// Evaluates a chunked data stream in either first-chunk mode (cancels after first non-empty chunk)
    /// or full-read mode (streams to completion, requiring `error == nil` and at least 1 byte).
    static func evaluateDataStream(
        fullRead: Bool,
        start: (
            _ onChunk: @escaping (Data) -> Void,
            _ onComplete: @escaping (Error?) -> Void
        ) -> (() -> Void)
    ) async -> Bool {
        await withCheckedContinuation { continuation in
            let state = StreamProbeState()
            let finish: (Bool) -> Void = { value in
                if state.tryFinish() {
                    continuation.resume(returning: value)
                }
            }
            let cancel = start({ chunk in
                guard !chunk.isEmpty else { return }
                if fullRead {
                    state.markChunkReceived()
                } else {
                    state.takeCancelHandler()?()
                    finish(true)
                }
            }, { error in
                if fullRead {
                    finish(error == nil && state.hasReceivedBytes())
                } else {
                    finish(error == nil)
                }
            })
            if state.setCancelHandler(cancel) {
                cancel()
            }
        }
    }
}

private final class DataRequestCancelBox: @unchecked Sendable {
    private let lock = NSLock()
    private var id: PHAssetResourceDataRequestID?
    private var cancelled = false

    func set(_ requestID: PHAssetResourceDataRequestID) {
        let shouldCancel = lock.withLock { () -> Bool in
            self.id = requestID
            return cancelled
        }
        if shouldCancel {
            PHAssetResourceManager.default().cancelDataRequest(requestID)
        }
    }

    func cancel() {
        let requestID = lock.withLock { () -> PHAssetResourceDataRequestID? in
            cancelled = true
            return id
        }
        if let requestID {
            PHAssetResourceManager.default().cancelDataRequest(requestID)
        }
    }
}

private final class ImageRequestCancelBox: @unchecked Sendable {
    private let lock = NSLock()
    private var id: PHImageRequestID?
    private var cancelled = false

    func set(_ requestID: PHImageRequestID) {
        let shouldCancel = lock.withLock { () -> Bool in
            self.id = requestID
            return cancelled
        }
        if shouldCancel {
            PHImageManager.default().cancelImageRequest(requestID)
        }
    }

    func cancel() {
        let requestID = lock.withLock { () -> PHImageRequestID? in
            cancelled = true
            return id
        }
        if let requestID {
            PHImageManager.default().cancelImageRequest(requestID)
        }
    }
}

/// Background, throttled local-original availability scanner with persistent stamp cache.
/// Determines whether each PHAsset's required original resources (including video and Live Photo paired video)
/// are materialized locally on device with `isNetworkAccessAllowed = false`.
@MainActor
final class LocalAvailabilityScanner: ObservableObject {
    static let shared = LocalAvailabilityScanner()

    @Published private(set) var totalCount: Int = 0
    @Published private(set) var localOriginalCount: Int = 0
    @Published private(set) var cloudOnlyCount: Int = 0
    @Published private(set) var scannedCount: Int = 0
    @Published private(set) var scanning: Bool = false

    var isIncomplete: Bool {
        totalCount > 0 && scannedCount < totalCount
    }

    private struct CacheEntry: Codable {
        var stamp: String
        var local: Bool
    }

    private let cacheURL: URL
    private var cache: [String: CacheEntry] = [:]
    /// Last known classification per asset ID currently in the active library.
    private var accounted: [String: Bool] = [:]
    private var internalTotal: Int = 0
    private var internalLocal: Int = 0
    private var internalCloud: Int = 0
    private var internalScanned: Int = 0
    private var internalScanning: Bool = false

    private var lastRevision: Int = -1
    private var activePendingIDs: Set<String> = []
    private var scanTask: Task<Void, Never>?
    private var pausedForScroll: Bool = false
    private var resumeScrollTask: Task<Void, Never>?
    private var visiblePriorityIDs: Set<String> = []

    private var lastPublishUptime: TimeInterval = 0
    private var publishTask: Task<Void, Never>?

    private convenience init() {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PicHarbor", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        self.init(cacheURL: folder.appendingPathComponent("local-availability-cache.json"))
    }

    init(cacheURL: URL) {
        self.cacheURL = cacheURL
        if let data = try? Data(contentsOf: cacheURL),
           let decoded = try? JSONDecoder().decode([String: CacheEntry].self, from: data) {
            cache = decoded
        }
    }

    /// Stable invalidation stamp excluding `modificationDate` (which iCloud sync touches without changing pixels).
    /// Real content edits are invalidated via `PHChange.changedObjects` -> `invalidate(assetIDs:)`.
    /// Videos and Live Photos use `v3:` so pre-fix first-chunk cache entries (`v2:`) are automatically re-verified.
    static func stamp(for asset: PHAsset) -> String {
        stamp(
            createdAt: asset.creationDate,
            pixelWidth: asset.pixelWidth,
            pixelHeight: asset.pixelHeight,
            mediaType: asset.mediaType,
            mediaSubtypes: asset.mediaSubtypes,
            duration: asset.duration
        )
    }

    static func stamp(
        createdAt: Date?,
        pixelWidth: Int,
        pixelHeight: Int,
        mediaType: PHAssetMediaType,
        mediaSubtypes: PHAssetMediaSubtype,
        duration: TimeInterval
    ) -> String {
        let created = createdAt.map { String(Int64($0.timeIntervalSince1970.rounded())) } ?? "0"
        let dur = Int(duration.rounded())
        let version = (mediaType == .video || mediaSubtypes.contains(.photoLive)) ? "v3" : "v2"
        return "\(version):\(created):\(pixelWidth)x\(pixelHeight):\(mediaSubtypes.rawValue):\(dur)"
    }

    /// Returns cached availability if known; falls back to last known classification even while re-probing
    /// so UI filters/counts never flicker during background revalidation.
    func isLocalCached(_ asset: PHAsset) -> Bool? {
        isLocalCached(assetID: asset.localIdentifier)
    }

    func isLocalCached(assetID: String) -> Bool? {
        if let entry = cache[assetID] {
            return entry.local
        }
        return nil
    }

    /// Returns whether all required original resources (including paired video for Live Photos)
    /// are materialized locally on device, probing on-demand if not yet freshly verified.
    func isLocallyAvailable(_ asset: PHAsset) async -> Bool {
        let s = Self.stamp(for: asset)
        if let entry = cache[asset.localIdentifier], entry.stamp == s {
            return entry.local
        }
        let available = await Self.probePrimaryLocal(asset)
        recordProbeResult(id: asset.localIdentifier, stamp: s, available: available)
        return available
    }

    func cloudOnlyAssets(in assets: [PHAsset]) -> [PHAsset] {
        assets.filter { isLocalCached($0) == false }
    }

    func localCount(in assets: [PHAsset]) -> Int {
        assets.reduce(0) { $0 + (isLocalCached($1) == true ? 1 : 0) }
    }

    func cloudOnlyCount(in assets: [PHAsset]) -> Int {
        assets.reduce(0) { $0 + (isLocalCached($1) == false ? 1 : 0) }
    }

    func markLocal(_ asset: PHAsset) {
        let s = Self.stamp(for: asset)
        recordProbeResult(id: asset.localIdentifier, stamp: s, available: true, forcePublish: true)
        persistCache()
    }

    /// Marks changed assets for re-probe without discarding their last known classification.
    func invalidate(assetIDs: Set<String>) {
        guard !assetIDs.isEmpty else { return }
        var changed = false
        for id in assetIDs {
            if var entry = cache[id], !entry.stamp.isEmpty {
                entry.stamp = ""
                cache[id] = entry
                changed = true
            }
        }
        if changed {
            lastRevision = -1
        }
    }

    /// Records a confirmed cloud-only classification after an offline export failed with
    /// `CLOUD_ORIGINAL_NOT_DOWNLOADED`. Clears stamp so future scans still detect later downloads,
    /// while immediately flipping cached state to `false` so stale `local: true` never lingers.
    func markCloudOnly(assetID: String) {
        let prevEntry = cache[assetID]
        let wasFresh = prevEntry.map { !$0.stamp.isEmpty } ?? false
        cache[assetID] = CacheEntry(stamp: "", local: false)
        if let prev = accounted[assetID] {
            if prev {
                internalLocal = max(0, internalLocal - 1)
                internalCloud += 1
            }
            accounted[assetID] = false
        } else {
            accounted[assetID] = false
            internalCloud += 1
        }
        if wasFresh {
            internalScanned = max(0, internalScanned - 1)
        }
        lastRevision = -1
        publishCounts(force: true)
        persistCache()
    }

    /// Completely evicts cached availability entries after an unexpected export failure so
    /// stale `local: true` classifications cannot cause repeated failed job creation.
    func evict(assetIDs: Set<String>) {
        guard !assetIDs.isEmpty else { return }
        var changed = false
        for id in assetIDs {
            if let prevEntry = cache.removeValue(forKey: id) {
                changed = true
                if !prevEntry.stamp.isEmpty {
                    internalScanned = max(0, internalScanned - 1)
                }
            }
            if let prev = accounted.removeValue(forKey: id) {
                changed = true
                if prev {
                    internalLocal = max(0, internalLocal - 1)
                } else {
                    internalCloud = max(0, internalCloud - 1)
                }
            }
        }
        if changed {
            lastRevision = -1
            publishCounts(force: true)
            persistCache()
        }
    }

    /// Syncs fresh on-demand probe results (e.g. from `HarborModel.enqueue`) back into the cache.
    func recordBatchProbeResults(_ results: [(id: String, stamp: String, available: Bool)]) {
        guard !results.isEmpty else { return }
        for item in results {
            recordProbeResult(id: item.id, stamp: item.stamp, available: item.available, forcePublish: false)
        }
        publishCounts(force: true)
        persistCache()
    }

    /// Pauses background probing while the photo grid is actively scrolling; resumes 1s after scroll stops.
    func setGridScrolling(_ scrolling: Bool) {
        resumeScrollTask?.cancel()
        resumeScrollTask = nil
        if scrolling {
            pausedForScroll = true
        } else {
            resumeScrollTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                self?.pausedForScroll = false
            }
        }
    }

    func updateVisiblePriorityIDs(_ ids: Set<String>) {
        visiblePriorityIDs = ids
    }

    private func waitWhileScrolling() async {
        while pausedForScroll && !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(150))
        }
    }

    func scheduleScan(assets: [PHAsset], revision: Int, force: Bool = false) {
        guard !assets.isEmpty else {
            scanTask?.cancel()
            activePendingIDs.removeAll()
            accounted.removeAll()
            internalTotal = 0
            internalLocal = 0
            internalCloud = 0
            internalScanned = 0
            internalScanning = false
            publishCounts(force: true)
            return
        }

        // Reconcile accounted set & pending list while preserving every asset's last known classification.
        var nextAccounted: [String: Bool] = [:]
        nextAccounted.reserveCapacity(assets.count)
        var freshScanned = 0
        var localCnt = 0
        var cloudCnt = 0
        var pendingPriority: [(id: String, stamp: String, asset: PHAsset)] = []
        var pendingRest: [(id: String, stamp: String, asset: PHAsset)] = []
        pendingRest.reserveCapacity(assets.count)

        for asset in assets {
            let id = asset.localIdentifier
            let s = Self.stamp(for: asset)
            if let entry = cache[id] {
                nextAccounted[id] = entry.local
                if entry.local { localCnt += 1 } else { cloudCnt += 1 }
                if entry.stamp == s {
                    freshScanned += 1
                } else if visiblePriorityIDs.contains(id) {
                    pendingPriority.append((id, s, asset))
                } else {
                    pendingRest.append((id, s, asset))
                }
            } else {
                if visiblePriorityIDs.contains(id) {
                    pendingPriority.append((id, s, asset))
                } else {
                    pendingRest.append((id, s, asset))
                }
            }
        }

        accounted = nextAccounted
        internalTotal = assets.count
        internalLocal = localCnt
        internalCloud = cloudCnt
        internalScanned = freshScanned

        let pending = pendingPriority + pendingRest
        let nextPendingIDs = Set(pending.map(\.id))

        if pending.isEmpty {
            scanTask?.cancel()
            activePendingIDs.removeAll()
            internalScanning = false
            lastRevision = revision
            publishCounts(force: true)
            return
        }

        // Debounce: if already scanning the exact same pending set (or same revision), do not restart.
        if !force && internalScanning && nextPendingIDs == activePendingIDs {
            lastRevision = revision
            publishCounts(force: false)
            return
        }
        if !force && revision == lastRevision && !internalScanning {
            return
        }

        lastRevision = revision
        activePendingIDs = nextPendingIDs
        scanTask?.cancel()
        internalScanning = true
        publishCounts(force: false)

        scanTask = Task { [weak self] in
            guard let self else { return }
            let concurrency = 2
            var nextIndex = 0
            var dirtySinceFlush = 0

            await withTaskGroup(of: (String, String, Bool)?.self) { group in
                while nextIndex < min(concurrency, pending.count) && !Task.isCancelled {
                    await self.waitWhileScrolling()
                    guard !Task.isCancelled else { break }
                    let item = pending[nextIndex]
                    nextIndex += 1
                    group.addTask(priority: .utility) {
                        let available = await Self.probePrimaryLocal(item.asset)
                        return (item.id, item.stamp, available)
                    }
                }
                for await result in group {
                    if Task.isCancelled { break }
                    if let (id, stamp, available) = result {
                        self.recordProbeResult(id: id, stamp: stamp, available: available)
                        dirtySinceFlush += 1
                        if dirtySinceFlush >= 40 {
                            dirtySinceFlush = 0
                            self.persistCache()
                            await Task.yield()
                        }
                    }
                    if nextIndex < pending.count && !Task.isCancelled {
                        await self.waitWhileScrolling()
                        guard !Task.isCancelled else { break }
                        let item = pending[nextIndex]
                        nextIndex += 1
                        group.addTask(priority: .utility) {
                            let available = await Self.probePrimaryLocal(item.asset)
                            return (item.id, item.stamp, available)
                        }
                    }
                }
            }
            if !Task.isCancelled {
                let validIDs = Set(assets.map(\.localIdentifier))
                self.cache = self.cache.filter { validIDs.contains($0.key) }
                self.activePendingIDs.removeAll()
                self.internalScanning = false
                self.persistCache()
                self.publishCounts(force: true)
            }
        }
    }

    private func recordProbeResult(id: String, stamp: String, available: Bool, forcePublish: Bool = false) {
        let wasFresh = (cache[id]?.stamp == stamp)
        let prevAccounted = accounted[id]
        cache[id] = CacheEntry(stamp: stamp, local: available)
        accounted[id] = available

        if let prev = prevAccounted {
            if prev != available {
                if available {
                    internalLocal += 1
                    internalCloud = max(0, internalCloud - 1)
                } else {
                    internalCloud += 1
                    internalLocal = max(0, internalLocal - 1)
                }
            }
        } else {
            if available { internalLocal += 1 } else { internalCloud += 1 }
        }

        if !wasFresh {
            internalScanned = min(internalTotal, internalScanned + 1)
        }
        activePendingIDs.remove(id)
        publishCounts(force: forcePublish)
    }

    private func publishCounts(force: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        if force || now - lastPublishUptime >= 0.25 {
            publishTask?.cancel()
            publishTask = nil
            lastPublishUptime = now
            applyPublishedCounts()
            return
        }
        guard publishTask == nil else { return }
        publishTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, !Task.isCancelled else { return }
            self.publishTask = nil
            self.lastPublishUptime = ProcessInfo.processInfo.systemUptime
            self.applyPublishedCounts()
        }
    }

    private func applyPublishedCounts() {
        if totalCount != internalTotal { totalCount = internalTotal }
        if localOriginalCount != internalLocal { localOriginalCount = internalLocal }
        if cloudOnlyCount != internalCloud { cloudOnlyCount = internalCloud }
        if scannedCount != internalScanned { scannedCount = internalScanned }
        if scanning != internalScanning { scanning = internalScanning }
    }

    private func persistCache() {
        let snapshot = cache
        let url = cacheURL
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    /// Probes whether all required original resources (matching `ResourceExporter`'s version selection)
    /// are materialized locally on device without network access.
    /// - Videos (`.video`, `.fullSizeVideo`): verified via offline `PHImageManager.requestAVAsset` +
    ///   `AVURLAsset.load(.isReadable)` (O(1), avoiding multi-GB disk reads), falling back to full
    ///   offline streaming for `AVComposition` (e.g. slow-mo/edited renders).
    /// - Live Photo paired videos (`.pairedVideo`, `.fullSizePairedVideo`): full offline streaming to EOF.
    /// - Still photos (`.photo`, `.fullSizePhoto`): fast first-chunk offline check.
    nonisolated static func probePrimaryLocal(_ asset: PHAsset, edits: EditPolicy = .both) async -> Bool {
        let required: [PHAssetResource] = autoreleasepool {
            AssetInformation.exportResources(asset, edits: edits)
        }
        guard !required.isEmpty else { return false }
        for resource in required {
            let mode = LocalAvailabilityProbe.mode(for: resource.type)
            let ok = await LocalAvailabilityProbe.evaluate(
                mode: mode,
                avAssetProbe: { version in
                    await probeVideoAVAsset(asset, version: version)
                },
                dataStreamProbe: { fullRead in
                    await probeResourceLocal(resource, fullRead: fullRead)
                }
            )
            if !ok { return false }
        }
        return true
    }

    /// Offline secondary check used when `ResourceExporter.export` fails with an ambiguous PhotoKit error:
    /// asks PhotoKit with `isNetworkAccessAllowed = false` whether the asset resource is in iCloud.
    nonisolated static func isResourceInCloudOfflineCheck(asset: PHAsset, resource: PHAssetResource) async -> Bool {
        switch resource.type {
        case .video, .fullSizeVideo:
            let version: PHVideoRequestOptionsVersion = resource.type == .fullSizeVideo ? .current : .original
            let box = ImageRequestCancelBox()
            return await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    let lock = NSLock()
                    var finished = false
                    let finish: (Bool) -> Void = { value in
                        let shouldResume = lock.withLock { () -> Bool in
                            if finished { return false }
                            finished = true
                            return true
                        }
                        if shouldResume { continuation.resume(returning: value) }
                    }
                    let options = PHVideoRequestOptions()
                    options.isNetworkAccessAllowed = false
                    options.deliveryMode = .highQualityFormat
                    options.version = version
                    let id = PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { _, _, info in
                        let inCloud = (info?[PHImageResultIsInCloudKey] as? Bool) == true
                        let errorIsCloud = (info?[PHImageErrorKey] as? Error).map {
                            ExportErrorClassifier.classify($0, stage: "export") == ExportErrorClassifier.cloudOriginalNotDownloaded
                        } ?? false
                        finish(inCloud || errorIsCloud)
                    }
                    box.set(id)
                }
            } onCancel: {
                box.cancel()
            }
        case .photo, .fullSizePhoto:
            let box = ImageRequestCancelBox()
            return await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    let lock = NSLock()
                    var finished = false
                    let finish: (Bool) -> Void = { value in
                        let shouldResume = lock.withLock { () -> Bool in
                            if finished { return false }
                            finished = true
                            return true
                        }
                        if shouldResume { continuation.resume(returning: value) }
                    }
                    let options = PHImageRequestOptions()
                    options.isNetworkAccessAllowed = false
                    options.version = resource.type == .fullSizePhoto ? .current : .original
                    options.deliveryMode = .highQualityFormat
                    let id = PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { _, _, _, info in
                        let inCloud = (info?[PHImageResultIsInCloudKey] as? Bool) == true
                        let errorIsCloud = (info?[PHImageErrorKey] as? Error).map {
                            ExportErrorClassifier.classify($0, stage: "export") == ExportErrorClassifier.cloudOriginalNotDownloaded
                        } ?? false
                        finish(inCloud || errorIsCloud)
                    }
                    box.set(id)
                }
            } onCancel: {
                box.cancel()
            }
        default:
            return false
        }
    }

    nonisolated private static func probeVideoAVAsset(
        _ asset: PHAsset,
        version: PHVideoRequestOptionsVersion
    ) async -> LocalAvailabilityProbe.VideoAVAssetOutcome {
        let box = ImageRequestCancelBox()
        let result: (avAsset: AVAsset?, inCloud: Bool, failed: Bool) = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let lock = NSLock()
                var finished = false
                let finish: ((AVAsset?, Bool, Bool)) -> Void = { value in
                    let shouldResume = lock.withLock { () -> Bool in
                        if finished { return false }
                        finished = true
                        return true
                    }
                    if shouldResume { continuation.resume(returning: value) }
                }
                let options = PHVideoRequestOptions()
                options.isNetworkAccessAllowed = false
                options.deliveryMode = .highQualityFormat
                options.version = version
                let id = PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { avAsset, _, info in
                    let inCloud = (info?[PHImageResultIsInCloudKey] as? Bool) == true
                    let cancelled = (info?[PHImageCancelledKey] as? Bool) == true
                    let hasError = info?[PHImageErrorKey] != nil
                    if inCloud || cancelled || hasError || avAsset == nil {
                        finish((nil, inCloud, true))
                    } else {
                        finish((avAsset, false, false))
                    }
                }
                box.set(id)
            }
        } onCancel: {
            box.cancel()
        }

        guard !result.inCloud, !result.failed, let avAsset = result.avAsset else {
            return .unavailable
        }
        if let urlAsset = avAsset as? AVURLAsset {
            let url = urlAsset.url
            guard url.isFileURL,
                  FileManager.default.fileExists(atPath: url.path),
                  ((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) > 0 else {
                return .unavailable
            }
            let readable = (try? await urlAsset.load(.isReadable)) ?? false
            return readable ? .local : .unavailable
        }
        // Slow-mo or edited video returned as AVComposition: verify the underlying PHAssetResource fully.
        return .needsFullResourceRead
    }

    nonisolated private static func probeResourceLocal(_ resource: PHAssetResource, fullRead: Bool) async -> Bool {
        let box = DataRequestCancelBox()
        return await withTaskCancellationHandler {
            await LocalAvailabilityProbe.evaluateDataStream(fullRead: fullRead) { onChunk, onComplete in
                let options = PHAssetResourceRequestOptions()
                options.isNetworkAccessAllowed = false
                let id = PHAssetResourceManager.default().requestData(
                    for: resource,
                    options: options,
                    dataReceivedHandler: { chunk in onChunk(chunk) },
                    completionHandler: { error in onComplete(error) }
                )
                box.set(id)
                return { box.cancel() }
            }
        } onCancel: {
            box.cancel()
        }
    }
}
