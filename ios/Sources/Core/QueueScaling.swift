import Foundation

/// Bounded scheduler: a single pass, retaining at most the available lane slots.
/// Kept independent of PhotoKit so large queues can be tested without user media.
struct QueueCandidate {
    let id: String
    let created: Date
    let confirmation: Bool
}

enum QueueMutation { case replace, pause, remove }

enum QueueScaling {
    static let chunkSize = 100
    static let recoveryThreshold = 500
    static let maximumUploads = 12

    static func reconcile(_ proposed: BackupJob, current: BackupJob?, intent: QueueMutation) -> BackupJob {
        guard let current else { return proposed }
        var value = proposed
        switch intent {
        case .replace:
            // A callback may have saved a newer checkpoint during a prior chunk.
            guard (current.generation ?? 0) <= (proposed.generation ?? 0) else { return current }
        case .pause:
            guard current.unfinished, current.state != .cancelled else { return current }
            value = current; value.state = .paused
        case .remove:
            guard current.unfinished else { return current }
            value = current; value.removeFromActivity()
        }
        value.updated = Date()
        value.generation = max(value.generation ?? 0, (current.generation ?? 0) + 1)
        return value
    }

    static func select(_ candidates: some Sequence<QueueCandidate>, uploads: Int, confirmations: Int) -> [String] {
        guard uploads > 0 || confirmations > 0 else { return [] }
        var upload: [QueueCandidate] = [], confirmation: [QueueCandidate] = []
        for candidate in candidates {
            let capacity = candidate.confirmation ? confirmations : uploads
            guard capacity > 0 else { continue }
            if candidate.confirmation { insert(candidate, into: &confirmation, capacity: capacity) }
            else { insert(candidate, into: &upload, capacity: capacity) }
        }
        return (upload + confirmation).map(\.id)
    }

    private static func insert(_ candidate: QueueCandidate, into values: inout [QueueCandidate], capacity: Int) {
        let index = values.firstIndex { $0.created > candidate.created || ($0.created == candidate.created && $0.id > candidate.id) } ?? values.count
        guard index < capacity else { return }
        values.insert(candidate, at: index)
        if values.count > capacity { values.removeLast() }
    }
}

enum QueueAdmissionDecision: Equatable { case accept, skippedBackedUp, skippedDuplicate }

/// Admission uses sets rather than scanning the persisted queue for each asset.
struct QueueAdmissionIndex {
    let matchMode: BackedUpMatchMode
    private var known = Set<String>(), active = Set<String>(), preparing = Set<String>()
    /// Confirmed completed marks only, keyed by `backedUpKey(..., mode: matchMode)`.
    /// Failed and cancelled jobs are excluded so manual/incremental runs can retry them.
    private var backedUp = Set<String>()

    init(matchMode: BackedUpMatchMode = .relaxed) {
        self.matchMode = matchMode
    }

    static func backedUpKey(
        account: String,
        assetID: String,
        assetRevision: String,
        mediaPolicy: String,
        mode: BackedUpMatchMode
    ) -> String {
        let stable = CompletedAssetIndex.stableRevision(assetRevision)
        switch mode {
        case .relaxed:
            return "\(account)|\(assetID)|\(stable)"
        case .strict:
            return "\(account)|\(assetID)|\(stable)|\(mediaPolicy)"
        }
    }

    static func make(
        marks: some Sequence<CompletedMark>,
        jobs: some Sequence<BackupJob>,
        account: String,
        origin: BackupOrigin,
        matchMode: BackedUpMatchMode
    ) -> QueueAdmissionIndex {
        var index = QueueAdmissionIndex(matchMode: matchMode)
        for mark in marks where mark.account == account {
            index.rememberBackedUp(mark)
        }
        for job in jobs {
            index.remember(job, account: account, origin: origin)
        }
        return index
    }

    mutating func remember(_ job: BackupJob, account: String, origin: BackupOrigin) {
        if job.state == .completed {
            backedUp.insert(Self.backedUpKey(
                account: job.account,
                assetID: job.assetID,
                assetRevision: job.assetRevision,
                mediaPolicy: job.settings.mediaPolicy,
                mode: matchMode
            ))
        }
        if job.state != .cancelled || (origin == .automatic && job.activityHidden == true) {
            known.insert(job.discoveryKey(origin: origin, matchMode: matchMode))
        }
        if job.state.active || job.state == .queued || job.state == .paused { active.insert(job.dedupKey) }
        if job.account == account && job.canRefreshSource && [.queued, .preparing, .waiting, .paused].contains(job.state) {
            preparing.insert(job.assetID + "|" + job.settings.mediaPolicy)
        }
    }

    mutating func rememberBackedUp(_ mark: CompletedMark) {
        backedUp.insert(Self.backedUpKey(
            account: mark.account,
            assetID: mark.assetID,
            assetRevision: mark.assetRevision,
            mediaPolicy: mark.mediaPolicy,
            mode: matchMode
        ))
    }

    func isBackedUp(account: String, assetID: String, assetRevision: String, mediaPolicy: String) -> Bool {
        backedUp.contains(Self.backedUpKey(
            account: account,
            assetID: assetID,
            assetRevision: assetRevision,
            mediaPolicy: mediaPolicy,
            mode: matchMode
        ))
    }

    func backedUpCount(
        assets: [(assetID: String, assetRevision: String)],
        account: String,
        mediaPolicy: String
    ) -> Int {
        guard !account.isEmpty else { return 0 }
        var count = 0
        for asset in assets {
            if isBackedUp(account: account, assetID: asset.assetID, assetRevision: asset.assetRevision, mediaPolicy: mediaPolicy) {
                count += 1
            }
        }
        return count
    }

    mutating func evaluate(_ job: BackupJob, origin: BackupOrigin, force: Bool = false, recreate: Bool = false) -> QueueAdmissionDecision {
        if !force && !recreate && isBackedUp(
            account: job.account,
            assetID: job.assetID,
            assetRevision: job.assetRevision,
            mediaPolicy: job.settings.mediaPolicy
        ) { return .skippedBackedUp }
        let preparation = job.assetID + "|" + job.settings.mediaPolicy
        let discovery = job.discoveryKey(origin: origin, matchMode: matchMode)
        guard !preparing.contains(preparation),
              !(origin == .automatic && !force && !recreate && known.contains(discovery)),
              !active.contains(job.dedupKey) else { return .skippedDuplicate }
        known.insert(discovery); active.insert(job.dedupKey); preparing.insert(preparation)
        return .accept
    }
    mutating func accept(_ job: BackupJob, origin: BackupOrigin, force: Bool = false, recreate: Bool = false) -> Bool {
        evaluate(job, origin: origin, force: force, recreate: recreate) == .accept
    }
}

/// Per-account recovery holds only scheduling/discovery; it never removes jobs.
/// A marker is scoped to expensive queue operations, not to the upload session.
struct QueueRecovery {
    private let defaults: UserDefaults
    private let key = "backup.queueRecovery.v1"
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    private var records: [String: String] { defaults.dictionary(forKey: key) as? [String: String] ?? [:] }
    func requiresReview(account: String, unfinished: Int) -> Bool {
        guard !account.isEmpty else { return false }
        return records[account] == "interrupted" || (unfinished >= QueueScaling.recoveryThreshold && records[account] == nil)
    }
    func begin(account: String) { set("interrupted", account: account) }
    func finish(account: String) { set("ready", account: account) }
    private func set(_ state: String, account: String) {
        guard !account.isEmpty else { return }
        var values = records; values[account] = state; defaults.set(values, forKey: key)
    }
}
