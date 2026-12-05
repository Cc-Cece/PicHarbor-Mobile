import Foundation
import SQLite3

struct RepairMarker: Codable, Equatable {
    var id: String
    var completedAt: Date
    var repairedCount: Int
}

/// Sole writer of the native business database. Python keeps its legacy observations separately.
actor BackupStore {
    static let beta2InvalidationRepairID = "beta2_reconcile_invalidation_v1"
    private var db: OpaquePointer?
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    init(url: URL) throws {
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else { throw HarborError("DATABASE_ERROR") }
        sqlite3_busy_timeout(db, 5000)
        var versionQuery: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA user_version", -1, &versionQuery, nil) == SQLITE_OK else { throw HarborError("DATABASE_ERROR") }
        let version = sqlite3_step(versionQuery) == SQLITE_ROW ? sqlite3_column_int(versionQuery, 0) : -1
        sqlite3_finalize(versionQuery)
        guard version >= 0 && version <= 2 else { throw HarborError("DATABASE_VERSION_UNSUPPORTED") }
        guard sqlite3_exec(db, "PRAGMA journal_mode=WAL; PRAGMA foreign_keys=ON; CREATE TABLE IF NOT EXISTS documents(kind TEXT NOT NULL,id TEXT NOT NULL,payload BLOB NOT NULL,PRIMARY KEY(kind,id));", nil, nil, nil) == SQLITE_OK else { throw HarborError("DATABASE_ERROR") }
        var columns: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM pragma_table_info('documents') WHERE name='revision'", -1, &columns, nil) == SQLITE_OK else { throw HarborError("DATABASE_ERROR") }
        let hasRevision = sqlite3_step(columns) == SQLITE_ROW && sqlite3_column_int(columns, 0) == 1
        sqlite3_finalize(columns)
        if !hasRevision {
            guard sqlite3_exec(db, "ALTER TABLE documents ADD COLUMN revision INTEGER NOT NULL DEFAULT 0", nil, nil, nil) == SQLITE_OK else { throw HarborError("DATABASE_ERROR") }
        }
        guard sqlite3_exec(db, "PRAGMA user_version=2", nil, nil, nil) == SQLITE_OK else { throw HarborError("DATABASE_ERROR") }
    }
    deinit { sqlite3_close(db) }
    func save<T: Encodable>(_ value: T, kind: String, id: String, revision: Int64 = 0) throws {
        let data = try JSONEncoder().encode(value)
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "INSERT INTO documents(kind,id,payload,revision) VALUES(?,?,?,?) ON CONFLICT(kind,id) DO UPDATE SET payload=excluded.payload,revision=excluded.revision WHERE excluded.revision>=documents.revision", -1, &statement, nil) == SQLITE_OK else { throw HarborError("DATABASE_ERROR") }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, kind, -1, transient)
        sqlite3_bind_text(statement, 2, id, -1, transient)
        _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, 3, $0.baseAddress, Int32($0.count), transient) }
        sqlite3_bind_int64(statement, 4, revision)
        guard sqlite3_step(statement) == SQLITE_DONE else { throw HarborError("DATABASE_ERROR") }
    }
    func load<T: Decodable>(_ type: T.Type, kind: String) throws -> [T] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT payload FROM documents WHERE kind=? ORDER BY id", -1, &statement, nil) == SQLITE_OK else { throw HarborError("DATABASE_ERROR") }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, kind, -1, transient)
        var result: [T] = []
        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { break }
            guard status == SQLITE_ROW, let bytes = sqlite3_column_blob(statement, 0) else { throw HarborError("DATABASE_ERROR") }
            // Corrupt persisted state is an error, never an empty successful history.
            result.append(try JSONDecoder().decode(type, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0)))))
        }
        return result
    }
    func remove(kind: String, id: String) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "DELETE FROM documents WHERE kind=? AND id=?", -1, &statement, nil) == SQLITE_OK else { throw HarborError("DATABASE_ERROR") }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, kind, -1, transient)
        sqlite3_bind_text(statement, 2, id, -1, transient)
        guard sqlite3_step(statement) == SQLITE_DONE else { throw HarborError("DATABASE_ERROR") }
    }
    func saveBatch<T: Encodable>(_ values: [(String, T)], kind: String) throws {
        guard sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK else { throw HarborError("DATABASE_ERROR") }
        do {
            for (id, value) in values { try save(value, kind: kind, id: id) }
            guard sqlite3_exec(db, "COMMIT", nil, nil, nil) == SQLITE_OK else { throw HarborError("DATABASE_ERROR") }
        } catch { sqlite3_exec(db, "ROLLBACK", nil, nil, nil); throw error }
    }
    func saveJobs(_ jobs: [BackupJob]) throws {
        guard sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK else { throw HarborError("DATABASE_ERROR") }
        do {
            for job in jobs { try save(job, kind: "job", id: job.id, revision: job.generation ?? 0) }
            guard sqlite3_exec(db, "COMMIT", nil, nil, nil) == SQLITE_OK else { throw HarborError("DATABASE_ERROR") }
        } catch { sqlite3_exec(db, "ROLLBACK", nil, nil, nil); throw error }
    }
    /// Loads all non-completed jobs plus at most `recentCompletedLimit` recent completed jobs,
    /// avoiding loading tens of thousands of completed job blobs into RAM at startup.
    func loadActiveAndRecentJobs(recentCompletedLimit: Int = 200) throws -> [BackupJob] {
        let all = try load(BackupJob.self, kind: "job")
        var active: [BackupJob] = []
        var completed: [BackupJob] = []
        for job in all {
            if job.state == .completed { completed.append(job) }
            else { active.append(job) }
        }
        if completed.count <= recentCompletedLimit {
            return active + completed
        }
        let recent = completed.sorted { ($0.completedAt ?? $0.updated) > ($1.completedAt ?? $1.updated) }.prefix(recentCompletedLimit)
        return active + recent
    }
    /// Loads a page of completed jobs for on-demand activity history browsing.
    func loadCompletedJobsPage(offset: Int, limit: Int) throws -> [BackupJob] {
        guard offset >= 0, limit > 0 else { return [] }
        let completed = try load(BackupJob.self, kind: "job")
            .filter { $0.state == .completed }
            .sorted { ($0.completedAt ?? $0.updated) > ($1.completedAt ?? $1.updated) }
        guard offset < completed.count else { return [] }
        return Array(completed[offset..<min(offset + limit, completed.count)])
    }
    func saveCompletedMarks(_ marks: [CompletedMark]) throws {
        guard !marks.isEmpty else { return }
        guard sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK else { throw HarborError("DATABASE_ERROR") }
        do {
            for mark in marks { try save(mark, kind: "completed_mark", id: mark.storageID, revision: Int64(mark.completedAt.timeIntervalSince1970)) }
            guard sqlite3_exec(db, "COMMIT", nil, nil, nil) == SQLITE_OK else { throw HarborError("DATABASE_ERROR") }
        } catch { sqlite3_exec(db, "ROLLBACK", nil, nil, nil); throw error }
    }
    func loadCompletedMarks() throws -> [CompletedMark] {
        try load(CompletedMark.self, kind: "completed_mark")
    }
    func loadJobsPage(afterID: String? = nil, limit: Int = 500) throws -> (jobs: [BackupJob], lastID: String?) {
        guard limit > 0 else { return ([], nil) }
        var statement: OpaquePointer?
        let sql = afterID == nil
            ? "SELECT id, payload FROM documents WHERE kind='job' ORDER BY id LIMIT ?"
            : "SELECT id, payload FROM documents WHERE kind='job' AND id>? ORDER BY id LIMIT ?"
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw HarborError("DATABASE_ERROR") }
        defer { sqlite3_finalize(statement) }
        if let afterID {
            sqlite3_bind_text(statement, 1, afterID, -1, transient)
            sqlite3_bind_int(statement, 2, Int32(limit))
        } else {
            sqlite3_bind_int(statement, 1, Int32(limit))
        }
        var jobs: [BackupJob] = []
        var lastID: String?
        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { break }
            guard status == SQLITE_ROW,
                  let idPtr = sqlite3_column_text(statement, 0),
                  let bytes = sqlite3_column_blob(statement, 1) else { throw HarborError("DATABASE_ERROR") }
            lastID = String(cString: idPtr)
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 1)))
            jobs.append(try JSONDecoder().decode(BackupJob.self, from: data))
        }
        return (jobs, lastID)
    }
    func loadRepairMarker(id: String) throws -> RepairMarker? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT payload FROM documents WHERE kind='repair' AND id=?", -1, &statement, nil) == SQLITE_OK else { throw HarborError("DATABASE_ERROR") }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, id, -1, transient)
        let status = sqlite3_step(statement)
        if status == SQLITE_DONE { return nil }
        guard status == SQLITE_ROW, let bytes = sqlite3_column_blob(statement, 0) else { throw HarborError("DATABASE_ERROR") }
        return try JSONDecoder().decode(RepairMarker.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0))))
    }
    func saveRepairMarker(_ marker: RepairMarker) throws {
        try save(marker, kind: "repair", id: marker.id, revision: Int64(marker.completedAt.timeIntervalSince1970))
    }
    /// Paginates through every stored job to:
    /// 1) One-time idempotent repair of jobs falsely invalidated by beta.2 cloud reconciliation
    ///    (`state == .cancelled && !(invalidationReason ?? "").isEmpty`), restoring them to `.completed`.
    /// 2) Additive-only derivation of any missing `CompletedMark` entries across all completed jobs
    ///    (never limited to the 200-item in-memory window, never deleting existing marks).
    func repairAndDeriveCompletedMarks(pageSize: Int = 500, now: Date = Date()) throws -> (marks: [CompletedMark], repairedCount: Int, derivedCount: Int) {
        let persisted = try loadCompletedMarks()
        var markByKey = Dictionary(uniqueKeysWithValues: persisted.map { ($0.dedupKey, $0) })
        let needsRepair = try loadRepairMarker(id: Self.beta2InvalidationRepairID) == nil
        var repairedCount = 0
        var derivedCount = 0
        var cursor: String?

        while true {
            let page = try loadJobsPage(afterID: cursor, limit: pageSize)
            if page.jobs.isEmpty { break }
            var pageJobs = page.jobs
            if needsRepair {
                var repairedChunk: [BackupJob] = []
                for idx in pageJobs.indices {
                    if pageJobs[idx].state == .cancelled, let reason = pageJobs[idx].invalidationReason, !reason.isEmpty {
                        pageJobs[idx].state = .completed
                        pageJobs[idx].activityHidden = nil
                        pageJobs[idx].invalidationReason = nil
                        pageJobs[idx].generation = (pageJobs[idx].generation ?? 0) + 1
                        repairedChunk.append(pageJobs[idx])
                    }
                }
                if !repairedChunk.isEmpty {
                    try saveJobs(repairedChunk)
                    repairedCount += repairedChunk.count
                }
            }
            var missingMarks: [CompletedMark] = []
            for job in pageJobs {
                guard let mark = CompletedMark.from(job) else { continue }
                if let existing = markByKey[mark.dedupKey] {
                    if existing.remoteKey.isEmpty && !mark.remoteKey.isEmpty {
                        var refreshed = mark
                        if existing.completedAt > refreshed.completedAt {
                            refreshed.completedAt = existing.completedAt
                        }
                        markByKey[mark.dedupKey] = refreshed
                        missingMarks.append(refreshed)
                    }
                } else {
                    markByKey[mark.dedupKey] = mark
                    missingMarks.append(mark)
                    derivedCount += 1
                }
            }
            if !missingMarks.isEmpty {
                try saveCompletedMarks(missingMarks)
            }
            cursor = page.lastID
            if page.jobs.count < pageSize { break }
        }

        if needsRepair {
            try saveRepairMarker(RepairMarker(id: Self.beta2InvalidationRepairID, completedAt: now, repairedCount: repairedCount))
        }
        return (Array(markByKey.values), repairedCount, derivedCount)
    }
}
