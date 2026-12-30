import Foundation

/// Reads transcripts into the usage history and answers questions about it,
/// off the main thread. Between chunks it lets other calls in, so the usage
/// screen stays quick while an import runs.
actor UsageRecorder {
    let store: UsageStore

    init(file: URL) throws { store = try UsageStore(file: file) }

    // MARK: - Reading transcripts

    /// Reads what is new in one session: its transcript and its subagents'.
    /// True when it held new replies.
    @discardableResult
    func read(transcript path: String) async throws -> Bool {
        var grew = try await readNew(in: path)
        for file in Self.subagentTranscripts(of: path) where try await readNew(in: file.path) { grew = true }
        return grew
    }

    /// `<session>.jsonl` keeps its subagents in `<session>/subagents/`.
    static func subagentTranscripts(of path: String) -> [URL] {
        guard path.hasSuffix(".jsonl") else { return [] }
        return transcripts(in: URL(filePath: String(path.dropLast(6)) + "/subagents", directoryHint: .isDirectory))
            .map(\.url)
    }

    @discardableResult
    private func readNew(in path: String, progress: (UInt64) -> Void = { _ in }) async throws -> Bool {
        guard let reader = LineReader(path: path, resume: try store.position(of: path)) else { return false }
        var grew = false
        var records: [TranscriptRecord] = []
        func collect(_ line: UnsafeRawBufferPointer) {
            if let record = TranscriptRecord.parse(line) { records.append(record); grew = true }
        }
        var saved = reader.offset
        while reader.readChunk(collect) {
            // Most chunks of a long transcript hold no replies.
            if !records.isEmpty || reader.offset - saved > 64 << 20 {
                try store.save(records, path: path, offset: reader.offset, inode: reader.inode)
                saved = reader.offset
                records.removeAll(keepingCapacity: true)
            }
            progress(reader.offset)
            try Task.checkCancellation()
            await Task.yield()
        }
        // Not counted as read, so if it was still being written the finished
        // line is read again and replaces this.
        reader.readTail(collect)
        if !records.isEmpty || reader.offset != saved {
            try store.save(records, path: path, offset: reader.offset, inode: reader.inode)
        }
        progress(reader.offset)
        return grew
    }

    // MARK: - Import

    /// Reads every transcript under `folder`. Files already read are skipped,
    /// so a cancelled import carries on where it stopped, and running it again
    /// only picks up what is new.
    func importAll(from folder: URL, progress: @Sendable (Double) -> Void) async throws {
        try store.prepareImport()
        var files: [(path: String, size: UInt64)] = []
        for file in Self.transcripts(in: folder) {
            let done = try store.position(of: file.url.path)
            if done?.offset != file.size || done?.inode != file.inode { files.append((file.url.path, file.size)) }
        }
        // A session's own transcript first: it names the project folder.
        files.sort { ($0.path.contains("/subagents/") ? 1 : 0, $0.path) < ($1.path.contains("/subagents/") ? 1 : 0, $1.path) }

        let total = files.reduce(0.0) { $0 + Double($1.size) }
        var finished = 0.0
        var reported = 0.0
        for file in files {
            try await readNew(in: file.path) { offset in
                let now = min((finished + Double(offset)) / max(total, 1), 1)
                if now - reported >= 0.005 { reported = now; progress(now) }
            }
            finished += Double(file.size)
        }
        progress(1)
    }

    private static func transcripts(in folder: URL) -> [(url: URL, size: UInt64, inode: UInt64)] {
        guard let found = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { return [] }
        var result: [(URL, UInt64, UInt64)] = []
        for case let url as URL in found where url.pathExtension == "jsonl" {
            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { continue }
            result.append((url, UInt64(info.st_size), UInt64(info.st_ino)))
        }
        return result
    }

    // MARK: - Status line

    func record(_ readings: [LimitReading]) throws {
        for reading in readings { try store.save(reading) }
    }

    func deleteHistory() throws { try store.deleteHistory() }
    func limits() throws -> LimitStatus { try store.limits() }
    func totals(session: String) throws -> UsageStore.Totals { try store.totals(session: session) }
    func totals(in period: DateInterval) throws -> UsageStore.Totals { try store.totals(in: period) }

    // MARK: - Reports

    struct Share: Equatable, Sendable {
        var id: String
        var name: String
        var tokens: Int
        /// nil when the price is not known.
        var cost: Double?
    }

    struct Figures: Equatable, Sendable {
        struct Bar: Equatable, Sendable {
            var start: Date
            var totals: UsageStore.Totals
        }
        var current: UsageStore.Totals
        /// Oldest first; the last is the current period.
        var bars: [Bar]
        /// One per day from a Monday, 20 weeks, ending today.
        var days: [Bar]
        var projects: [Share]
        var models: [Share]
        /// Names of the models left out of the cost.
        var unpricedModels: [String]
    }

    func figures(_ range: UsagePeriod, now: Date, calendar: Calendar) throws -> Figures {
        let bars = try range.periods(endingAt: now, calendar: calendar).map {
            Figures.Bar(start: $0.start, totals: try store.totals(in: $0))
        }
        let current = range.period(containing: now, calendar: calendar)
        let models = try store.totalsByModel(in: current)
        return Figures(
            current: bars.last?.totals ?? .init(),
            bars: bars,
            days: try UsagePeriod.heatmapDays(endingAt: now, calendar: calendar).map {
                Figures.Bar(start: $0.start, totals: try store.totals(in: $0))
            },
            projects: Self.shares(try store.totalsByFolder(in: current), names: Self.folderNames),
            models: Self.shares(models) { keys in
                Dictionary(uniqueKeysWithValues: keys.map { ($0, $0.isEmpty ? "Unknown model" : ModelPrices.displayName($0)) })
            },
            unpricedModels: Set(models.filter { $0.value.unpriced > 0 }.keys
                .map { $0.isEmpty ? "Unknown model" : ModelPrices.displayName($0) }).sorted()
        )
    }

    private static let mostShares = 5

    /// Most tokens first. What does not fit is added up as "Other".
    private static func shares(_ totals: [String: UsageStore.Totals],
                               names: (Dictionary<String, UsageStore.Totals>.Keys) -> [String: String]) -> [Share] {
        let names = names(totals.keys)
        var all = totals.map { Share(id: $0.key, name: names[$0.key] ?? $0.key, tokens: $0.value.tokens, cost: $0.value.knownCost) }
            .sorted { ($0.tokens, $1.name) > ($1.tokens, $0.name) }
        if all.count > mostShares {
            let others = all[(mostShares - 1)...], rest = others.compactMap(\.cost)
            all.removeSubrange((mostShares - 1)...)
            all.append(Share(id: "other", name: "Other", tokens: others.reduce(0) { $0 + $1.tokens },
                             cost: rest.isEmpty ? nil : rest.reduce(0, +)))
        }
        return all
    }

    /// The folder's name, with its parent when two projects share a name.
    static func folderNames(_ paths: some Collection<String>) -> [String: String] {
        let parts = paths.map { ($0, $0.split(separator: "/").map(String.init)) }
        let counts = Dictionary(grouping: parts, by: { $0.1.last ?? "" }).mapValues(\.count)
        return Dictionary(uniqueKeysWithValues: parts.map { path, parts in
            guard let last = parts.last else { return (path, "Unknown folder") }
            return (path, counts[last] == 1 ? last : parts.suffix(2).joined(separator: "/"))
        })
    }
}

/// How the usage screen cuts up time.
enum UsagePeriod: Sendable {
    case day, week, month

    /// Weeks start on Monday, as in the design, whatever the region says.
    static func calendar(timeZone: TimeZone = .current) -> Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = timeZone
        return calendar
    }

    private var component: Calendar.Component {
        switch self {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        }
    }

    func period(containing date: Date, calendar: Calendar) -> DateInterval {
        calendar.dateInterval(of: component, for: date) ?? DateInterval(start: date, duration: 0)
    }

    /// The last seven days or weeks, or six months. Whole calendar periods, so
    /// a day that lasts 23 or 25 hours is still one bar.
    func periods(endingAt now: Date, calendar: Calendar) -> [DateInterval] {
        let count = self == .month ? 6 : 7
        let current = period(containing: now, calendar: calendar)
        return (0..<count).reversed().compactMap { back in
            calendar.date(byAdding: component, value: -back, to: current.start)
                .map { period(containing: $0, calendar: calendar) }
        }
    }

    static func heatmapDays(endingAt now: Date, calendar: Calendar) -> [DateInterval] {
        let week = UsagePeriod.week.period(containing: now, calendar: calendar)
        return (-19 * 7..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: week.start) }
            .filter { $0 <= now }
            .map { UsagePeriod.day.period(containing: $0, calendar: calendar) }
    }
}
