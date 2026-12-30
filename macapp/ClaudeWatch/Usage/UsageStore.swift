import Foundation

/// Usage history on disk: one row per reply, and how far each transcript has
/// been read. It holds token counts, model names and folder paths, and nothing
/// that was said.
///
/// Rows are keyed by message id, so reading a line twice changes nothing. That
/// covers replies written several times, chats that were resumed into a new
/// file, and a transcript that is read again from the start.
///
/// Not thread safe: `UsageService` owns it.
final class UsageStore {
    struct Failure: LocalizedError {
        var errorDescription: String?
    }

    struct Totals: Equatable, Sendable {
        var cost = 0.0
        var input = 0
        var output = 0
        /// Replies whose model has no known price. `cost` leaves them out.
        var unpriced = 0
        var replies = 0
        var tokens: Int { input + output }
        /// nil when there was use but none of it could be priced.
        var knownCost: Double? { replies > 0 && unpriced == replies ? nil : cost }
    }

    private static let schemaVersion = 1
    private let database: SQLite

    /// A damaged history is moved aside and a new one started, because it can
    /// be imported again. A file from a newer version is left alone.
    convenience init(file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        do {
            try self.init(opening: file)
        } catch let failure as SQLite.Failure where failure.isDamage {
            for suffix in ["", "-wal", "-shm"] {
                let aside = file.path + ".damaged" + suffix
                try? FileManager.default.removeItem(atPath: aside)
                try? FileManager.default.moveItem(atPath: file.path + suffix, toPath: aside)
            }
            try self.init(opening: file)
        }
    }

    private init(opening file: URL) throws {
        if !FileManager.default.fileExists(atPath: file.path) {
            FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        database = try SQLite(path: file.path)
        var version = 0
        try database.run("PRAGMA user_version") { version = $0.int(0) }
        guard version <= Self.schemaVersion else {
            throw Failure(errorDescription: "The usage history was made by a newer version of Claude Watch.")
        }
        try database.run("PRAGMA journal_mode = WAL")
        try database.execute("PRAGMA synchronous = NORMAL")
        try database.transaction {
            try database.execute("""
                CREATE TABLE IF NOT EXISTS files (
                    path TEXT PRIMARY KEY, inode INTEGER NOT NULL, offset INTEGER NOT NULL) WITHOUT ROWID;
                CREATE TABLE IF NOT EXISTS sessions (id TEXT PRIMARY KEY, folder TEXT NOT NULL) WITHOUT ROWID;
                CREATE TABLE IF NOT EXISTS messages (
                    id TEXT PRIMARY KEY, session TEXT NOT NULL, at REAL NOT NULL, model TEXT,
                    input INTEGER NOT NULL, output INTEGER NOT NULL, write5m INTEGER NOT NULL,
                    write1h INTEGER NOT NULL, read INTEGER NOT NULL, searches INTEGER NOT NULL,
                    fast INTEGER NOT NULL, us INTEGER NOT NULL, cost REAL) WITHOUT ROWID;
                CREATE INDEX IF NOT EXISTS messages_at ON messages (at);
                CREATE INDEX IF NOT EXISTS messages_session ON messages (session);
                CREATE TABLE IF NOT EXISTS readings (
                    kind TEXT PRIMARY KEY, used REAL NOT NULL, resets REAL NOT NULL, seen REAL NOT NULL,
                    session TEXT NOT NULL) WITHOUT ROWID;
                CREATE TABLE IF NOT EXISTS refusals (
                    kind TEXT PRIMARY KEY, at REAL NOT NULL, resets REAL) WITHOUT ROWID;
                CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID;
                PRAGMA user_version = \(Self.schemaVersion);
                """)
        }
        try updatePrices()
        if try setting("compact") == "yes" { compact() }
    }

    // MARK: - Transcripts

    func position(of path: String) throws -> (offset: UInt64, inode: UInt64)? {
        var result: (UInt64, UInt64)?
        try database.run("SELECT offset, inode FROM files WHERE path = ?", [.text(path)]) {
            result = (UInt64($0.int(0)), UInt64(bitPattern: Int64($0.int(1))))
        }
        return result
    }

    /// Saves what a chunk held together with where to continue, so a crash
    /// between the two is not possible.
    func save(_ records: [TranscriptRecord], path: String, offset: UInt64, inode: UInt64) throws {
        var merged: [String: MessageUsage] = [:]
        var folders: [String: String] = [:]
        var refusals: [LimitRefusal] = []
        let deletedAt = try setting("deletedAt").flatMap(Double.init) ?? 0
        for record in records {
            switch record {
            // A chat that is opened again, or a transcript written anew, still
            // holds what was used before the history was deleted.
            case .usage(let usage, _) where usage.at.timeIntervalSince1970 < deletedAt: continue
            case .limitReached(let refusal) where refusal.at.timeIntervalSince1970 < deletedAt: continue
            case .usage(let usage, let cwd):
                if merged[usage.id]?.merge(usage) == nil { merged[usage.id] = usage }
                if folders[usage.session] == nil, !cwd.isEmpty { folders[usage.session] = cwd }
            case .limitReached(let refusal):
                refusals.append(refusal)
            }
        }
        try database.transaction {
            // The first folder wins: Claude can move around during a session.
            for (session, folder) in folders {
                try database.run("INSERT OR IGNORE INTO sessions VALUES (?, ?)", [.text(session), .text(folder)])
            }
            for usage in merged.values { try save(usage) }
            for refusal in refusals {
                try database.run("""
                    INSERT INTO refusals VALUES (?, ?, ?) ON CONFLICT (kind) DO UPDATE
                    SET at = excluded.at, resets = excluded.resets WHERE excluded.at > at
                    """, [.text(refusal.kind.name), .double(refusal.at.timeIntervalSince1970),
                          refusal.resetsAt.map { .double($0.timeIntervalSince1970) } ?? .null])
            }
            try database.run("INSERT OR REPLACE INTO files VALUES (?, ?, ?)",
                             [.text(path), .int(Int(Int64(bitPattern: inode))), .int(Int(offset))])
        }
    }

    private static let columns = "id, session, at, model, input, output, write5m, write1h, read, searches, fast, us"

    private func save(_ new: MessageUsage) throws {
        var usage = new
        var old: MessageUsage?
        try database.run("SELECT \(Self.columns) FROM messages WHERE id = ?", [.text(new.id)]) { old = Self.usage($0) }
        if var old {
            let before = old
            old.merge(new)
            if old == before { return }
            usage = old
        }
        try database.run("INSERT OR REPLACE INTO messages VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)", [
            .text(usage.id), .text(usage.session), .double(usage.at.timeIntervalSince1970),
            usage.model.map { .text($0) } ?? .null,
            .int(usage.input), .int(usage.output), .int(usage.cacheWrite5m), .int(usage.cacheWrite1h),
            .int(usage.cacheRead), .int(usage.webSearches), .int(usage.isFast ? 1 : 0), .int(usage.isUSOnly ? 1 : 0),
            ModelPrices.cost(of: usage).map { .double($0) } ?? .null,
        ])
    }

    private static func usage(_ row: SQLite.Row) -> MessageUsage {
        MessageUsage(id: row.text(0) ?? "", session: row.text(1) ?? "",
                     at: Date(timeIntervalSince1970: row.double(2)), model: row.text(3),
                     input: row.int(4), output: row.int(5), cacheWrite5m: row.int(6), cacheWrite1h: row.int(7),
                     cacheRead: row.int(8), webSearches: row.int(9), isFast: row.int(10) != 0, isUSOnly: row.int(11) != 0)
    }

    /// When the price list changes, stored costs are worked out again. That is
    /// also how a model that was new last week gets its price.
    func updatePrices(version: String = ModelPrices.version) throws {
        guard try setting("prices") != version else { return }
        try database.transaction {
            var last = ""
            while true {
                var page: [MessageUsage] = []
                try database.run("SELECT \(Self.columns) FROM messages WHERE id > ? ORDER BY id LIMIT 500",
                                 [.text(last)]) { page.append(Self.usage($0)) }
                guard let end = page.last else { break }
                for usage in page {
                    try database.run("UPDATE messages SET cost = ? WHERE id = ?",
                                     [ModelPrices.cost(of: usage).map { .double($0) } ?? .null, .text(usage.id)])
                }
                last = end.id
            }
            try set("prices", to: version)
        }
    }

    // MARK: - Totals

    private static let sums = """
        coalesce(sum(cost), 0), coalesce(sum(input + write5m + write1h + read), 0), coalesce(sum(output), 0),
        count(*) - count(cost), count(*)
        """

    private static func totals(_ row: SQLite.Row, from first: Int32 = 0) -> Totals {
        Totals(cost: row.double(first), input: row.int(first + 1), output: row.int(first + 2),
               unpriced: row.int(first + 3), replies: row.int(first + 4))
    }

    func totals(in period: DateInterval) throws -> Totals {
        var result = Totals()
        try database.run("SELECT \(Self.sums) FROM messages WHERE at >= ? AND at < ?", Self.bounds(period)) {
            result = Self.totals($0)
        }
        return result
    }

    func totals(session: String) throws -> Totals {
        var result = Totals()
        try database.run("SELECT \(Self.sums) FROM messages WHERE session = ?", [.text(session)]) {
            result = Self.totals($0)
        }
        return result
    }

    /// Keyed by folder path; empty when the folder was never recorded.
    func totalsByFolder(in period: DateInterval) throws -> [String: Totals] {
        try grouped(by: "coalesce(folder, '')", in: period)
    }

    /// Keyed by model id; empty when the model was never recorded.
    func totalsByModel(in period: DateInterval) throws -> [String: Totals] {
        try grouped(by: "coalesce(model, '')", in: period)
    }

    private func grouped(by key: String, in period: DateInterval) throws -> [String: Totals] {
        var result: [String: Totals] = [:]
        try database.run("""
            SELECT \(key), \(Self.sums) FROM messages LEFT JOIN sessions ON sessions.id = messages.session
            WHERE at >= ? AND at < ? GROUP BY 1
            """, Self.bounds(period)) { result[$0.text(0) ?? ""] = Self.totals($0, from: 1) }
        return result
    }

    private static func bounds(_ period: DateInterval) -> [SQLite.Value] {
        [.double(period.start.timeIntervalSince1970), .double(period.end.timeIntervalSince1970)]
    }

    // MARK: - Limits

    func save(_ reading: LimitReading) throws {
        if let old = try readings().first(where: { $0.kind == reading.kind }),
           !reading.isNewer(than: old) || reading == old { return }
        try database.run("INSERT OR REPLACE INTO readings VALUES (?, ?, ?, ?, ?)", [
            .text(reading.kind.name), .double(reading.usedPercent), .double(reading.resetsAt.timeIntervalSince1970),
            .double(reading.seenAt.timeIntervalSince1970), .text(reading.session),
        ])
    }

    private func readings() throws -> [LimitReading] {
        var result: [LimitReading] = []
        try database.run("SELECT kind, used, resets, seen, session FROM readings") {
            result.append(LimitReading(kind: LimitKind(name: $0.text(0) ?? ""), usedPercent: $0.double(1),
                                       resetsAt: Date(timeIntervalSince1970: $0.double(2)),
                                       seenAt: Date(timeIntervalSince1970: $0.double(3)), session: $0.text(4) ?? ""))
        }
        return result
    }

    func limits() throws -> LimitStatus {
        var status = LimitStatus(readings: try readings())
        try database.run("SELECT kind, at, resets FROM refusals") {
            status.refusals.append(LimitRefusal(kind: LimitKind(name: $0.text(0) ?? ""),
                                                at: Date(timeIntervalSince1970: $0.double(1)),
                                                resetsAt: $0.isNull(2) ? nil : Date(timeIntervalSince1970: $0.double(2))))
        }
        try database.run("SELECT max(at) FROM messages") {
            if !$0.isNull(0) { status.lastReply = Date(timeIntervalSince1970: $0.double(0)) }
        }
        return status
    }

    // MARK: - Deleting

    /// Removes what was used, and from the file too, not just from view.
    ///
    /// What was used before now stays away until the user imports again, which
    /// then starts from the beginning. Throws only when nothing was deleted.
    func deleteHistory(at now: Date = Date()) throws {
        try database.transaction {
            // Refusals go too: without the replies after it, an old one would
            // look like a limit that still holds.
            for table in ["messages", "sessions", "refusals"] { try database.run("DELETE FROM \(table)") }
            try set("importAgain", to: "yes")
            try set("deletedAt", to: String(now.timeIntervalSince1970))
            try set("compact", to: "yes")
        }
        compact()
    }

    /// Clears the deleted rows out of the files. When something else is reading
    /// them that has to wait, and is done the next time the history is opened.
    private func compact() {
        do {
            try database.run("VACUUM")
            var isBusy = true
            try database.run("PRAGMA wal_checkpoint(TRUNCATE)") { isBusy = $0.int(0) != 0 }
            if !isBusy { try set("compact", to: "no") }
        } catch {
            NSLog("Claude Watch will finish clearing its deleted history later: %@", String(describing: error))
        }
    }

    /// Before an import: after a deletion, every transcript is new again.
    func prepareImport() throws {
        guard try setting("importAgain") == "yes" else { return }
        try database.transaction {
            try database.run("DELETE FROM files")
            try set("importAgain", to: "no")
            try set("deletedAt", to: "0")
        }
    }

    // MARK: - Settings

    func setting(_ key: String) throws -> String? {
        var value: String?
        try database.run("SELECT value FROM settings WHERE key = ?", [.text(key)]) { value = $0.text(0) }
        return value
    }

    func set(_ key: String, to value: String) throws {
        try database.run("INSERT OR REPLACE INTO settings VALUES (?, ?)", [.text(key), .text(value)])
    }
}
