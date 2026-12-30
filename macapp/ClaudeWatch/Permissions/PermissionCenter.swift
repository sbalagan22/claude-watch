import AppKit
import Observation

/// Holds the waiting requests and is the only way to answer one. The panel and
/// notifications both go through `answer`, so the same rules apply to both.
///
/// Nothing here ever allows by itself: every other path drops the request, which
/// leaves Claude Code's own prompt in charge.
@MainActor
@Observable
final class PermissionCenter: PermissionAnswering {
    static let confirmDelay: TimeInterval = 1.0
    static let confirmReset: TimeInterval = 5.0
    /// In the list, rows move when requests come and go. A click right after a
    /// move may have been aimed at another row.
    static let settleDelay: TimeInterval = 0.5

    /// How long a confirmed answer stays on screen.
    static let confirmedFor: TimeInterval = 4

    private(set) var pending: [PermissionAsk] = []
    private(set) var sent: [SentAnswer] = []
    private(set) var armed: (id: String, at: Date)?

    @ObservationIgnored private var replies: [String: @MainActor (String) -> Bool] = [:]
    @ObservationIgnored private var watches: [String: TranscriptWatch] = [:]
    @ObservationIgnored private var contents: [String: ReviewContent] = [:]
    /// Calls already matched to an answer given here.
    @ObservationIgnored private var claimed: Set<String> = []
    @ObservationIgnored private var changedAt = Date.distantPast
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let isEnabled: @MainActor () -> Bool
    @ObservationIgnored private let socketPath: String?
    @ObservationIgnored private let isRunning: (String, pid_t, Date) -> Bool
    /// The last request of a session was answered in the terminal.
    @ObservationIgnored private let onResumed: @MainActor (String) -> Void
    @ObservationIgnored private var server: PermissionServer?
    @ObservationIgnored private let questions: QuestionCenter?
    @ObservationIgnored private var sessions: [Session] = []

    /// `socketPath` nil serves the app's own folder.
    init(now: @escaping () -> Date = Date.init,
         isEnabled: @escaping @MainActor () -> Bool = { Preferences.shared.answerPermissions },
         socketPath: String? = nil,
         isRunning: @escaping (String, pid_t, Date) -> Bool = CommandWatch.isRunning,
         questions: QuestionCenter? = nil,
         onResumed: @escaping @MainActor (String) -> Void = { _ in }) {
        self.questions = questions
        self.now = now
        self.isEnabled = isEnabled
        self.socketPath = socketPath
        self.isRunning = isRunning
        self.onResumed = onResumed
    }

    func start() {
        guard server == nil else { return }
        let server = PermissionServer(path: socketPath ?? PermissionServer.defaultPath, center: self, questions: questions) { [weak self] in
            self?.accepts($0) ?? false
        }
        self.server = server
        server.start()
    }

    func stop() {
        server?.stop()
        server = nil
        sent = []
        withdrawAll()
    }

    /// False sends the request straight back to the terminal.
    func accepts(_ ask: PermissionAsk) -> Bool {
        guard isEnabled() else { return false }
        // Waiting is only known not to block the terminal from this release.
        guard let version = sessions.first(where: { $0.id == ask.sessionID })?.claudeVersion else { return true }
        return version >= .permissionWaitSafe
    }

    func summary(_ ask: PermissionAsk) -> String { PermissionLine.text(ask) }

    // MARK: - Arriving and leaving

    /// `reply` sends a decision and says whether it could be delivered.
    func add(_ ask: PermissionAsk, reply: @escaping @MainActor (String) -> Bool) {
        // A second message with a known id is ignored.
        guard replies[ask.id] == nil else { return }
        replies[ask.id] = reply
        pending.append(ask)
        changedAt = now()
        var watch = TranscriptWatch(ask: ask)
        _ = watch.isOver()
        watches[ask.id] = watch
        startTimer()
    }

    /// The helper disconnected, the terminal answered or the wait ran out.
    func withdraw(_ id: String) {
        guard let reply = take(id) else { return }
        _ = reply("none")
    }

    func withdrawAll() {
        pending.map(\.id).forEach(withdraw)
    }

    /// A turn that ended, or a session that is gone, has nothing left to ask.
    func sessionsChanged(_ sessions: [Session]) {
        let gone = Set(self.sessions.map(\.id)).subtracting(sessions.map(\.id))
        gone.forEach(sessionEnded)
        self.sessions = sessions
        for ask in pending {
            guard let session = sessions.first(where: { $0.id == ask.sessionID }) else { continue }
            let over = [.done, .failed, .idle, .scheduled].contains(session.state)
            if over, session.updatedAt.timeIntervalSince(ask.receivedAt) > 1 { withdraw(ask.id) }
        }
        // The turn is over, so whether an answer counted no longer matters.
        for answer in sent where answer.confirmedAt == nil {
            guard let session = sessions.first(where: { $0.id == answer.ask.sessionID }) else { continue }
            guard [.done, .failed, .idle, .scheduled].contains(session.state), session.updatedAt > answer.sentAt else { continue }
            follow(answer, at: now())
            if sent.contains(where: { $0.id == answer.id && $0.confirmedAt == nil }) { forget(answer.id) }
        }
    }

    func sessionEnded(_ id: String) {
        pending.filter { $0.sessionID == id }.map(\.id).forEach(withdraw)
        sent.filter { $0.ask.sessionID == id }.map(\.id).forEach(forget)
    }

    private func take(_ id: String) -> (@MainActor (String) -> Bool)? {
        guard let reply = replies.removeValue(forKey: id) else { return nil }
        pending.removeAll { $0.id == id }
        watches[id] = nil
        contents[id] = nil
        if armed?.id == id { armed = nil }
        changedAt = now()
        stopTimerIfIdle()
        return reply
    }

    private func forget(_ id: String) {
        sent.removeAll { $0.id == id }
        watches[id] = nil
        stopTimerIfIdle()
    }

    private func stopTimerIfIdle() {
        if pending.isEmpty, sent.isEmpty { timer?.invalidate(); timer = nil; claimed = [] }
    }

    /// Built once per request: the Review screen redraws every second.
    func content(for ask: PermissionAsk) -> ReviewContent {
        if let content = contents[ask.id] { return content }
        let content = ReviewContent(ask)
        contents[ask.id] = content
        return content
    }

    // MARK: - Answering

    /// Whether the list and notifications may offer Allow.
    func canAllowDirectly(_ ask: PermissionAsk) -> Bool {
        !ask.isRisky && PermissionLine.fits(ask)
    }

    @discardableResult
    func answer(_ id: String, allow: Bool, from source: PermissionSource) -> PermissionOutcome {
        guard let ask = pending.first(where: { $0.id == id }) else { return .gone }
        let time = now()
        if allow {
            if source != .review, !canAllowDirectly(ask) { return .needsReview }
            if source == .list, time.timeIntervalSince(changedAt) < Self.settleDelay { return .ignored }
            if ask.isRisky {
                let since = armed.flatMap { $0.id == id ? time.timeIntervalSince($0.at) : nil }
                guard let since, since < Self.confirmReset else {
                    armed = (id, time)
                    return .needsConfirmation
                }
                if since < Self.confirmDelay { return .ignored }
            }
        }
        let watch = watches[id]
        guard let reply = take(id), reply(allow ? "allow" : "deny") else { return .gone }
        sent.append(SentAnswer(ask: ask, allow: allow, sentAt: time))
        watches[id] = watch
        startTimer()
        return .sent
    }

    // MARK: - While something is waiting

    private func startTimer() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func check() {
        if !isEnabled() { return withdrawAll() }
        let time = now()
        if let armed, time.timeIntervalSince(armed.at) >= Self.confirmReset { self.armed = nil }
        for ask in pending {
            if time.timeIntervalSince(ask.receivedAt) >= PermissionWire.appWaitSeconds
                || watches[ask.id]?.isOver() == true {
                withdraw(ask.id)
            } else if hasStarted(ask) {
                withdraw(ask.id)
                if !pending.contains(where: { $0.sessionID == ask.sessionID }) { onResumed(ask.sessionID) }
            }
        }
        for answer in sent { follow(answer, at: time) }
    }

    private func follow(_ answer: SentAnswer, at time: Date) {
        if let confirmed = answer.confirmedAt {
            if time.timeIntervalSince(confirmed) >= Self.confirmedFor { forget(answer.id) }
            return
        }
        let isOver = watches[answer.id]?.isOver() == true
        // Two answers to identical requests each need a decision of their own.
        if let call = watches[answer.id]?.decided.first(where: { $0.value == answer.allow && !claimed.contains($0.key) })?.key,
           let index = sent.firstIndex(where: { $0.id == answer.id }) {
            claimed.insert(call)
            sent[index].confirmedAt = time
        } else if isOver || time.timeIntervalSince(answer.sentAt) >= PermissionWire.appWaitSeconds {
            // The terminal was first, or this Claude Code doesn't say.
            forget(answer.id)
        }
    }

    /// Whether the command of this request is running. Two requests for the same
    /// command can't be told apart this way, so then the transcript decides.
    private func hasStarted(_ ask: PermissionAsk) -> Bool {
        guard let command = ask.command,
              let session = sessions.first(where: { $0.id == ask.sessionID }) else { return false }
        let same = (pending + sent.map(\.ask)).count { $0.sessionID == ask.sessionID && $0.command == command }
        return same == 1 && isRunning(command, session.ownerPID, ask.receivedAt)
    }
}

/// The one-line form shown in the list.
@MainActor
enum PermissionLine {
    static var font: NSFont { Typography.codeNS }
    /// Inside the list card's code box: the card less its padding and the box's.
    static let width: CGFloat = Metrics.commandWidth

    static func text(_ ask: PermissionAsk) -> String {
        if let command = ask.command { return "$ " + RiskRules.visible(command) }
        let detail = ask.filePath.map { ($0 as NSString).lastPathComponent } ?? ask.input["url"]?.string ?? ""
        return RiskRules.visible("\(ask.tool) \(detail)")
    }

    /// Only a Bash command can be shown in full here: one line of plain ASCII,
    /// with no setting that changes how it runs, narrower than the box.
    static func fits(_ ask: PermissionAsk) -> Bool {
        let harmless: Set<String> = ["command", "description", "timeout", "run_in_background"]
        guard let command = ask.command, !command.isEmpty,
              ask.input.members?.allSatisfy({ harmless.contains($0.key) }) == true,
              command.utf8.count <= 200,
              command.utf8.allSatisfy({ (0x20...0x7E).contains($0) }) else { return false }
        return (text(ask) as NSString).size(withAttributes: [.font: font]).width <= width
    }
}
