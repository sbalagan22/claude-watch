import Foundation
import Observation

/// Costs, tokens, limits and history: what the status line reports, joined
/// with what the transcripts say.
///
/// A session's transcript is read when its hooks or its status line report
/// something. Only while the panel is open are the busy ones also read every
/// two seconds, and the one on the detail screen every second.
@MainActor
@Observable
final class DataService: SessionDataSource, UsageSource {
    private(set) var limits: Limits?
    private(set) var tokensToday: Int?
    private(set) var costToday: Double?
    private(set) var importState = UsageImportState.notStarted

    private var statusLines: [String: StatuslineReport] = [:]
    private var totals: [String: UsageStore.Totals] = [:]
    private var activities: [String: SessionActivity] = [:]
    private var reports: [UsageRange: UsageReport] = [:]

    private var compactWindow = CompactWindow()
    @ObservationIgnored private var settingsChangedAt: Date?

    @ObservationIgnored private var sessions: [String: Session] = [:]
    /// Sessions whose transcript may have grown, by id.
    @ObservationIgnored private var toRead: [String: String] = [:]
    /// Something besides new replies changed, so the totals have to be asked for.
    @ObservationIgnored private var needsUpdate = false
    @ObservationIgnored private var readers: [String: SessionTranscriptReader] = [:]
    @ObservationIgnored private var busyReaders: Set<String> = []
    @ObservationIgnored private var accountFileChangedAt: Date?
    @ObservationIgnored private var recorder: UsageRecorder?
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var importing: Task<Void, Never>?
    @ObservationIgnored private var limitTimer: Task<Void, Never>?
    @ObservationIgnored private var askedAt = Date.distantPast
    @ObservationIgnored private var askFailed = false
    @ObservationIgnored private var asking: Task<Void, Never>?
    /// Runs while Claude works.
    @ObservationIgnored private var busyLimits: Task<Void, Never>?
    @ObservationIgnored private var watcher: DirectoryWatcher?
    @ObservationIgnored private var dayObserver: (any NSObjectProtocol)?

    private let historyFile: URL
    private let statusLineFolder: URL
    private let projectsFolder: () -> URL
    private let accountFile: URL
    private let settingsFile: () -> URL
    private let requestLimits: @Sendable () async -> Bool
    private let preferences: Preferences
    /// Puts the status line in or takes it out, after its switch was used.
    private let applyStatusLine: () -> Void

    init(historyFile: URL = Paths.supportDirectory.appending(path: "usage.db"),
         statusLineFolder: URL = Paths.supportDirectory.appending(path: SupportFolder.statusLine, directoryHint: .isDirectory),
         projectsFolder: @escaping () -> URL = { Paths.claudeConfigDirectory.appending(path: "projects", directoryHint: .isDirectory) },
         accountFile: URL = Paths.claudeState,
         settingsFile: @escaping () -> URL = { Paths.claudeSettings },
         requestLimits: @escaping @Sendable () async -> Bool = LimitsRequest.run,
         preferences: Preferences = .shared,
         applyStatusLine: @escaping () -> Void = { Task.detached { _ = HookInstaller.refresh() } }) {
        self.accountFile = accountFile
        self.settingsFile = settingsFile
        self.requestLimits = requestLimits
        self.preferences = preferences
        self.applyStatusLine = applyStatusLine
        self.historyFile = historyFile
        self.statusLineFolder = statusLineFolder
        self.projectsFolder = projectsFolder
    }

    // MARK: - Lifetime

    /// Called once for each of the two protocols.
    func start() {
        guard opening == nil else { return }
        let file = historyFile
        opening = Task {
            do {
                let recorder = try await Task.detached { try UsageRecorder(file: file) }.value
                guard !Task.isCancelled else { return }
                self.recorder = recorder
                loadStatusLines()
                await update()
                readTranscripts()
                askForLimits()
                if preferences.hasImportedUsage {
                    importState = .finished
                    // What was used while the app was closed.
                    runImport(quietly: true)
                }
            } catch {
                importState = .failed(error.localizedDescription)
                NSLog("Claude Watch could not open its usage history: %@", String(describing: error))
            }
        }
        watchStatusLineSwitch()
        let watcher = DirectoryWatcher(url: statusLineFolder) { [weak self] in
            Task { @MainActor in self?.loadStatusLines() }
        }
        watcher.start()
        self.watcher = watcher
        dayObserver = NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.update() }
        }
    }

    /// Work under way finishes the step it is on after this returns, so the
    /// history file must not be deleted from outside. Use `deleteHistory`.
    func stop() {
        for task in [opening, reading, importing, limitTimer, asking, busyLimits] { task?.cancel() }
        (opening, reading, importing, limitTimer, asking, busyLimits) = (nil, nil, nil, nil, nil, nil)
        watcher?.stop()
        watcher = nil
        if let dayObserver { NotificationCenter.default.removeObserver(dayObserver) }
        dayObserver = nil
        recorder = nil
    }

    // MARK: - What changed

    func sessionsChanged(_ sessions: [Session]) {
        let old = self.sessions
        self.sessions = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        for session in sessions where old[session.id]?.updatedAt != session.updatedAt && !session.transcriptPath.isEmpty {
            toRead[session.id] = session.transcriptPath
        }
        for id in totals.keys where self.sessions[id] == nil { totals[id] = nil }
        for id in activities.keys where self.sessions[id] == nil { activities[id] = nil }
        for id in readers.keys where self.sessions[id] == nil { readers[id] = nil }
        needsUpdate = true
        readTranscripts()
        // Whenever a session finishes a turn or goes away.
        let finished = old.values.contains { Self.isBusy($0) && !(self.sessions[$0.id].map(Self.isBusy) ?? false) }
        if finished { askForLimits(olderThan: 10) }
        // The ring in the menu bar is always in view, so it is kept up at rest too.
        followLimits(isBusy: sessions.contains(where: Self.isBusy) || preferences.showLimitRing)
    }

    func refresh() {
        needsUpdate = true
        askForLimits(olderThan: 5)
        for session in sessions.values where !session.transcriptPath.isEmpty { toRead[session.id] = session.transcriptPath }
        loadStatusLines()
        readTranscripts()
    }

    private func watchStatusLineSwitch() {
        withObservationTracking { _ = preferences.statusLineEnabled } onChange: { [weak self] in
            // Called just before the change, so look once it has happened.
            Task { @MainActor in
                guard let self, self.opening != nil else { return }
                self.watchStatusLineSwitch()
                self.applyStatusLine()
                self.loadStatusLines()
            }
        }
    }

    private func loadStatusLines() {
        // Switched off, what it last said would only get older.
        let files = !preferences.statusLineEnabled ? [] : (try? FileManager.default.contentsOfDirectory(
            at: statusLineFolder, includingPropertiesForKeys: nil)) ?? []
        var next: [String: StatuslineReport] = [:]
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file), let report = StatuslineReport([UInt8](data)) else { continue }
            // Nothing tells the helper that a session ended, so its files are
            // cleared here. One that comes back writes a new file.
            if sessions[report.session] == nil, report.at.timeIntervalSinceNow < -2 * 24 * 3600 {
                try? FileManager.default.removeItem(at: file)
                continue
            }
            next[report.session] = report
        }
        guard next != statusLines else { return }
        for (id, report) in next where report != statusLines[id] {
            if let path = report.transcriptPath, !path.isEmpty { toRead[id] = path }
        }
        statusLines = next
        needsUpdate = true
        readTranscripts()
    }

    /// One pass at a time. What arrives during a pass is read in the next.
    private func readTranscripts() {
        guard reading == nil, recorder != nil, !toRead.isEmpty else { return }
        reading = Task {
            // Claude Code runs a hook just before or after it writes the
            // transcript, and events come in bursts.
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let recorder else { return }
            let batch = toRead
            toRead = [:]
            var grew = needsUpdate
            needsUpdate = false
            for (id, path) in batch {
                do {
                    if try await recorder.read(transcript: path) { grew = true }
                } catch is CancellationError {
                    return
                } catch {
                    NSLog("Claude Watch could not read the usage of session %@: %@", id, String(describing: error))
                }
                await readActivity(id)
            }
            guard self.recorder === recorder else { return }
            if grew { await update() }
            guard !Task.isCancelled else { return }
            reading = nil
            readTranscripts()
        }
    }

    /// Asks the history for everything the panel shows.
    private func update() async {
        readCompactWindow()
        guard let recorder else { return }
        do {
            let now = Date()
            try await recorder.record(statusLines.values.flatMap(\.limits) + newAccountReadings())
            let status = try await recorder.limits()
            limits = Self.limits(status, now: now)
            schedule(status.nextChange(after: now))

            let today = UsagePeriod.day.period(containing: now, calendar: UsagePeriod.calendar())
            let used = status.lastReply == nil ? nil : try await recorder.totals(in: today)
            if used?.tokens != tokensToday { tokensToday = used?.tokens }
            if used?.knownCost != costToday { costToday = used?.knownCost }
            for id in sessions.keys {
                let new = try await recorder.totals(session: id)
                if new != totals[id] { totals[id] = new }
            }
            for range in UsageRange.allCases { try await load(range) }
        } catch {
            NSLog("Claude Watch could not read its usage history: %@", String(describing: error))
        }
    }

    // MARK: - Limits

    /// `/autocompact` saves to the settings file.
    private func readCompactWindow() {
        let file = settingsFile()
        let changed = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        guard changed != settingsChangedAt else { return }
        settingsChangedAt = changed
        let new = (try? Data(contentsOf: file)).map(CompactWindow.init(settings:)) ?? CompactWindow()
        if new != compactWindow { compactWindow = new }
    }

    /// What Claude Code itself last fetched, when that file has changed.
    private func newAccountReadings() async -> [LimitReading] {
        let file = accountFile
        guard let changed = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date,
              changed != accountFileChangedAt else { return [] }
        accountFileChangedAt = changed
        return await Task.detached { AccountLimits.readings(in: file) }.value
    }

    private static func isBusy(_ session: Session) -> Bool { [.working, .needsYou, .waiting].contains(session.state) }

    /// During a long turn too, or the warning at 90% would come late.
    private func followLimits(isBusy: Bool) {
        guard isBusy != (busyLimits != nil) else { return }
        busyLimits?.cancel()
        busyLimits = nil
        guard isBusy else { return }
        busyLimits = Task { [weak self] in
            while !Task.isCancelled {
                self?.askForLimits(olderThan: 290)
                try? await Task.sleep(for: .seconds(300), tolerance: .seconds(10))
            }
        }
    }

    /// After a failure, such as being offline, it waits ten minutes.
    private func askForLimits(olderThan age: TimeInterval = 0) {
        guard preferences.liveLimits, recorder != nil, asking == nil,
              -askedAt.timeIntervalSinceNow >= (askFailed ? max(age, 600) : age) else { return }
        askedAt = Date()
        asking = Task {
            let answered = await requestLimits()
            guard !Task.isCancelled else { return }
            askFailed = !answered
            asking = nil
            await update()
        }
    }

    /// For tests.
    func forgetLastRequest() { askedAt = .distantPast }

    static func limits(_ status: LimitStatus, now: Date) -> Limits? {
        func window(_ kind: LimitKind) -> RateLimit.Window? {
            switch kind {
            case .fiveHour: .fiveHour
            case .weekly: .weekly
            // One model's own weekly limit stops you just the same.
            case .other(let name): name.hasPrefix("seven_day") ? .weekly : nil
            }
        }
        func limit(_ kind: LimitKind) -> RateLimit? {
            guard let reading = status.reading(kind, at: now), let window = window(kind) else { return nil }
            return RateLimit(window: window, usedPercent: reading.usedPercent, resetsAt: reading.resetsAt,
                             seenAt: reading.seenAt)
        }
        let reached = status.reached(at: now)
        let blocked = reached.flatMap { reached in
            window(reached.kind).map { RateLimit(window: $0, usedPercent: 100, resetsAt: reached.resetsAt) }
        }
        // A refusal says more than the last figure an idle session reported.
        let result = Limits(fiveHour: reached?.kind == .fiveHour ? blocked : limit(.fiveHour),
                            weekly: reached?.kind == .weekly ? blocked : limit(.weekly), blockedBy: blocked,
                            updatedAt: status.readings.map(\.seenAt).max())
        return result.fiveHour == nil && result.weekly == nil && blocked == nil ? nil : result
    }

    /// A window ends without anything being reported, so look again then.
    private func schedule(_ date: Date?) {
        limitTimer?.cancel()
        guard let date else { limitTimer = nil; return }
        limitTimer = Task {
            try? await Task.sleep(for: .seconds(max(date.timeIntervalSinceNow, 0) + 1), tolerance: .seconds(2))
            guard !Task.isCancelled else { return }
            await update()
            askForLimits(olderThan: 5)
        }
    }

    // MARK: - One session

    func metrics(for sessionID: String) -> SessionMetrics? {
        let line = statusLines[sessionID], total = totals[sessionID], activity = activities[sessionID]
        guard line != nil || total != nil || activity != nil else { return nil }
        let used = total.flatMap { $0.replies > 0 ? $0 : nil }
        // Without a status line, as in VS Code, the transcript has the figures.
        let hasContext = line?.contextSize != nil
        let tokens = hasContext ? line?.contextTokens : activity?.contextTokens
        // The status line's own percentage is of the auto-compact window.
        let window = hasContext
            ? line?.modelID.flatMap { compactWindow.size($0, used: tokens ?? 0) } ?? line?.contextSize
            : activity?.model.flatMap { compactWindow.full($0, used: tokens ?? 0) }
        let percent: Double? = if hasContext { line?.contextPercent } else if let tokens, let window {
            min(Double(tokens) / Double(window) * 100, 100)
        } else { nil }
        // The status line leaves out what shell commands changed.
        let reported = (line?.linesAdded ?? 0) + (line?.linesRemoved ?? 0)
        let seen = activity.map { $0.linesAdded + $0.linesRemoved }
        let useSeen = seen.map { $0 > reported || line?.linesAdded == nil } ?? false
        return SessionMetrics(
            model: (line?.modelID ?? activity?.model).map(ModelPrices.displayName) ?? line?.modelName,
            mode: activity?.mode, modeAt: activity?.modeAt,
            costUSD: Self.cost(reported: line?.costUSD, counted: used),
            contextPercent: percent,
            contextTokens: tokens,
            contextWindow: window,
            inputTokens: used?.input,
            outputTokens: used?.output,
            linesAdded: useSeen ? activity?.linesAdded : line?.linesAdded,
            linesRemoved: useSeen ? activity?.linesRemoved : line?.linesRemoved,
            filesChanged: activity?.filesChanged,
            updatedAt: line?.at)
    }

    /// Both are estimates at list prices and both can miss something: Claude
    /// Code's figure can start over partway through a session, and transcripts
    /// leave out its small background requests. So the larger is the closer one.
    static func cost(reported: Double?, counted: UsageStore.Totals?) -> Double? {
        guard let counted else { return reported }
        // Some of it could not be priced, so our own sum is known to be short.
        if counted.unpriced > 0 { return reported }
        return max(reported ?? 0, counted.cost)
    }

    func detail(for sessionID: String) -> SessionDetail? {
        activities[sessionID].map { activity in
            SessionDetail(
                startedAt: activity.startedAt, prompt: activity.prompt, promptCount: activity.promptCount,
                files: activity.files.map { .init(id: $0.path, added: $0.added, removed: $0.removed) },
                tasks: activity.tasks.map { task in
                    let status: SessionDetail.Task.Status = switch task.status {
                    case .todo: .todo
                    case .inProgress: .inProgress
                    case .done: .done
                    }
                    return .init(id: task.id, title: task.title, status: status)
                },
                subagents: activity.subagents.map {
                    .init(id: $0.id, name: $0.name, depth: $0.depth, startedAt: $0.startedAt, endedAt: $0.endedAt)
                },
                activity: activity.events.enumerated().map { .init(id: $0.offset, text: $0.element.text, date: $0.element.at) })
        }
    }

    /// Keeps one session's detail up to date until the task is cancelled,
    /// which happens when its screen goes away.
    func follow(_ sessionID: String) async {
        while !Task.isCancelled {
            await readActivity(sessionID)
            try? await Task.sleep(for: .seconds(1), tolerance: .milliseconds(200))
        }
    }

    /// Keeps the figures up to date while the list or the usage screen is open.
    func followList() async {
        while !Task.isCancelled {
            askForLimits(olderThan: 60)
            readCompactWindow()
            for session in sessions.values where activities[session.id] == nil || !TranscriptMonitor.quiet.contains(session.state) {
                await readActivity(session.id)
                if !session.transcriptPath.isEmpty { toRead[session.id] = session.transcriptPath }
            }
            readTranscripts()
            let changed = (try? FileManager.default.attributesOfItem(atPath: accountFile.path))?[.modificationDate] as? Date
            if changed != accountFileChangedAt { await update() }
            try? await Task.sleep(for: .seconds(2), tolerance: .milliseconds(300))
        }
    }

    /// Reads what is new in one transcript. The reader must not be entered
    /// twice at once, and stopping halfway would lose its place.
    private func readActivity(_ id: String) async {
        guard let path = sessions[id]?.transcriptPath, !path.isEmpty, FileManager.default.fileExists(atPath: path),
              busyReaders.insert(id).inserted else { return }
        defer { busyReaders.remove(id) }
        let reader = readers[id] ?? SessionTranscriptReader(path: path)
        readers[id] = reader
        let activity = try? await Task { try await reader.refresh() }.value
        guard let activity, sessions[id] != nil, activity != activities[id] else { return }
        activities[id] = activity
    }

    // MARK: - Reports

    func report(_ range: UsageRange) -> UsageReport? { reports[range] }

    private func load(_ range: UsageRange) async throws {
        guard let recorder else { return }
        let calendar = UsagePeriod.calendar()
        let period: UsagePeriod = switch range {
        case .day: .day
        case .week: .week
        case .month: .month
        }
        let figures = try await recorder.figures(period, now: Date(), calendar: calendar)
        guard try await recorder.limits().lastReply != nil else {
            if reports[range] != nil { reports[range] = nil }
            return
        }
        let report = UsageReport(
            range: range, costUSD: figures.current.knownCost, unpricedModels: figures.unpricedModels,
            tokens: figures.current.tokens,
            bars: figures.bars.map { .init(start: $0.start, costUSD: $0.totals.knownCost, tokens: $0.totals.tokens) },
            days: figures.days.map { .init(start: $0.start, costUSD: $0.totals.knownCost, tokens: $0.totals.tokens) },
            projects: figures.projects.map { .init(id: $0.id, name: $0.name, tokens: $0.tokens, costUSD: $0.cost) },
            models: figures.models.map { .init(id: $0.id, name: $0.name, tokens: $0.tokens, costUSD: $0.cost) })
        if report != reports[range] { reports[range] = report }
    }

    // MARK: - Import

    func startImport() {
        if case .running = importState { return }
        guard recorder != nil else { return }
        importState = .running(0)
        runImport(quietly: false)
    }

    func cancelImport() {
        importing?.cancel()
    }

    private func runImport(quietly: Bool) {
        guard importing == nil, let recorder else { return }
        let folder = projectsFolder()
        importing = Task(priority: .utility) {
            do {
                try await recorder.importAll(from: folder) { [weak self] progress in
                    guard !quietly else { return }
                    Task { @MainActor in
                        guard let self, case .running(let shown) = self.importState else { return }
                        self.importState = .running(max(shown, progress))
                    }
                }
                guard self.recorder === recorder else { return }
                preferences.hasImportedUsage = true
                importState = .finished
            } catch is CancellationError {
                // What was read stays, and the next import carries on from there.
                guard self.recorder === recorder else { return }
                if !quietly { importState = .notStarted }
            } catch {
                if !quietly { importState = .failed(error.localizedDescription) }
                NSLog("Claude Watch could not import past usage: %@", String(describing: error))
            }
            guard self.recorder === recorder else { return }
            importing = nil
            await update()
        }
    }

    enum DeleteFailure: LocalizedError {
        case notOpen
        var errorDescription: String? { "The usage history could not be opened, so nothing was deleted." }
    }

    func deleteHistory() async throws {
        guard let recorder else { throw DeleteFailure.notOpen }
        importing?.cancel()
        await importing?.value
        // Read the open sessions to their end first. What they used until now
        // then counts as deleted and does not come back later.
        for session in sessions.values where !session.transcriptPath.isEmpty { toRead[session.id] = session.transcriptPath }
        readTranscripts()
        while let task = reading {
            await task.value
            if reading == task { break }
        }
        try await recorder.deleteHistory()
        preferences.hasImportedUsage = false
        importState = .notStarted
        await update()
    }
}
