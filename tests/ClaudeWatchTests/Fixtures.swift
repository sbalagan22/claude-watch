import Foundation
import Observation
@testable import ClaudeWatch

/// Made-up data for tests and previews. It lives in the test bundle, so it can
/// never ship.
@MainActor
enum Fixture {
    static let now = Date()

    static func session(_ id: String, _ state: SessionState, name: String = "Chat", project: String = "webapp",
                        branch: String = "main", terminal: String = "iTerm", seconds: TimeInterval = 95,
                        error: String = "") -> Session {
        Session(id: id, state: state, chatName: name, projectName: project, cwd: "/Users/me/code/\(project)",
                branch: branch, ownerPID: 1,
                environment: terminal == "VS Code"
                    ? Environment(label: "VS Code extension", isEditor: true, isRemote: false, kind: .editorExtension, app: "VS Code")
                    : Environment(label: terminal, isEditor: false, isRemote: false),
                errorType: error, lastMessage: "", updatedAt: now.addingTimeInterval(-seconds),
                firstSeen: now.addingTimeInterval(-seconds), doneAt: state == .done ? now : nil,
                workingSince: state == .working || state == .needsYou ? now.addingTimeInterval(-seconds) : nil,
                lastTurnDuration: state == .done || state == .failed ? seconds : nil,
                permissionMode: ["a": "default", "b": "plan", "c": "acceptEdits", "d": "auto", "q": "auto", "w": "acceptEdits", "s": "bypassPermissions"][id] ?? "")
    }

    /// The sessions in frame 01.
    static let sessions = [
        session("a", .needsYou, name: "Add the migration", branch: "feat/billing-v2", seconds: 95),
        session("b", .needsYou, name: "Clean old builds", project: "infra", branch: "chore/cleanup",
                terminal: "Ghostty", seconds: 42),
        session("c", .working, name: "Refactor the parser", project: "api", branch: "refactor/parser",
                terminal: "VS Code", seconds: 320),
        session("d", .working, name: "Fix flaky auth test", project: "api", branch: "fix/flaky-auth",
                terminal: "Terminal", seconds: 1450),
        session("e", .done, name: "Write the README", project: "scratch", terminal: "Warp", seconds: 182),
    ]

    static let metrics: [String: SessionMetrics] = [
        "a": metrics("Opus 5.6", 1.84, 62), "b": metrics("Sonnet 5.6", 0.38, 31), "c": metrics("Sonnet 5.6", 0.96, 48),
        "d": metrics("Opus 5.6", 2.41, 81), "e": metrics("Haiku 5.5", 0.11, 12),
    ]

    private static func metrics(_ model: String, _ cost: Double, _ context: Double) -> SessionMetrics {
        SessionMetrics(model: model, costUSD: cost, contextPercent: context, contextTokens: Int(context) * 2000,
                       contextWindow: 200_000, inputTokens: 488_000, outputTokens: 31_000, linesAdded: 96,
                       linesRemoved: 12, filesChanged: 4, updatedAt: now)
    }

    static let limits = Limits(
        fiveHour: RateLimit(window: .fiveHour, usedPercent: 64, resetsAt: now.addingTimeInterval(7140)),
        weekly: RateLimit(window: .weekly, usedPercent: 38, resetsAt: now.addingTimeInterval(200_000)),
        updatedAt: now)

    static var limitsReached: Limits {
        var limits = limits
        limits.fiveHour?.usedPercent = 100
        limits.blockedBy = limits.fiveHour
        return limits
    }

    static let detail = SessionDetail(
        startedAt: now.addingTimeInterval(-7500), prompt: "Freeze the clock in the auth tests so they stop failing at midnight, then add the migration",
        promptCount: 14,
        files: [.init(id: "/Users/me/code/api/prisma/schema.prisma", added: 42, removed: 3),
                .init(id: "/Users/me/code/api/src/auth/session.test.ts", added: 31, removed: 9),
                .init(id: "/Users/me/code/api/src/auth/clock.ts", added: 18, removed: 0),
                .init(id: "/Users/me/code/api/README.md", added: 5, removed: 0)],
        tasks: [.init(id: "1", title: "Read the billing schema", status: .done),
                .init(id: "2", title: "Write the migration", status: .inProgress),
                .init(id: "3", title: "Backfill existing accounts", status: .todo)],
        subagents: [.init(id: "s", name: "schema-reader", startedAt: now.addingTimeInterval(-60),
                          endedAt: now.addingTimeInterval(-38))],
        activity: [.init(id: 2, text: "Asked to edit schema.prisma", date: now),
                   .init(id: 1, text: "Session started", date: now.addingTimeInterval(-300))])

    static func report(_ range: UsageRange) -> UsageReport {
        let day: TimeInterval = 86_400
        func bars(_ count: Int) -> [UsageReport.Bar] {
            (0..<count).map { .init(start: now.addingTimeInterval(-day * Double(count - 1 - $0)),
                                    costUSD: Double($0 * 37 % 15), tokens: $0 * 37 % 15 * 400_000) }
        }
        return UsageReport(range: range, costUSD: 7.42, tokens: 2_400_000, bars: bars(7), days: bars(140),
                           projects: [.init(id: "/a/webapp", name: "webapp", tokens: 1_400_000, costUSD: 4.2),
                                      .init(id: "/a/api", name: "api", tokens: 1_000_000, costUSD: 3.22)],
                           models: [.init(id: "opus", name: "Opus 5.6", tokens: 2_400_000, costUSD: 7.42)])
    }

    static func ask(_ id: String, session: String, command: String, warnings: [RiskWarning] = []) -> PermissionAsk {
        PermissionAsk(id: id, sessionID: session, agentID: "", tool: "Bash",
                      input: .object([.init(key: "command", value: .string(command))]),
                      cwd: "/Users/me/code/webapp", transcriptPath: "", receivedAt: now, warnings: warnings)
    }

    static let asks = [
        ask("1", session: "a", command: "pnpm prisma migrate dev"),
        ask("2", session: "b", command: "rm -rf ./dist ../shared/.cache",
            warnings: [.init(title: "Deletes files", detail: "Deleted files do not go to the Trash.")]),
    ]

    static func services(limits: Limits? = nil, metrics: [String: SessionMetrics] = [:], cost: Double? = nil,
                         asks: [PermissionAsk] = []) -> Services {
        Services(data: FixtureData(limits: limits, costToday: cost, metrics: metrics), usage: NoUsage(),
                 permissions: FixturePermissions(asks), alerts: FixtureAlerts(), updates: NoUpdates(),
                 shortcuts: NoShortcuts())
    }

    static func context(_ sessions: [Session], limits: Limits? = nil, metrics: [String: SessionMetrics] = [:],
                        cost: Double? = nil, asks: [PermissionAsk] = [], isLoaded: Bool = true,
                        isUnreadable: Bool = false) -> AppContext {
        let model = IconModel()
        model.apply(.init(sessions: sessions, isLoaded: isLoaded, isUnreadable: isUnreadable),
                    limit: limits?.reached(at: now))
        return AppContext(model: model, services: services(limits: limits, metrics: metrics, cost: cost, asks: asks),
                          sounds: SoundPlayer(output: { _ in }))
    }
}

@Observable
final class FixtureData: SessionDataSource {
    var limits: Limits?
    var costToday: Double?
    var tokensToday: Int? { costToday.map { Int($0 * 420_000) } }
    private let metrics: [String: SessionMetrics]

    init(limits: Limits?, costToday: Double?, metrics: [String: SessionMetrics]) {
        self.limits = limits
        self.costToday = costToday
        self.metrics = metrics
    }

    func metrics(for sessionID: String) -> SessionMetrics? { metrics[sessionID] }
    func detail(for sessionID: String) -> SessionDetail? { metrics[sessionID] == nil ? nil : Fixture.detail }
    func refresh() {}
    func start() {}
    func stop() {}
    func sessionsChanged(_ sessions: [Session]) {}
}

/// Answers at once, except that a risky request always needs the review screen.
@Observable
final class FixturePermissions: PermissionAnswering {
    private(set) var pending: [PermissionAsk]
    var sent: [SentAnswer] = []
    @ObservationIgnored private(set) var answers: [(id: String, allow: Bool, source: PermissionSource)] = []

    init(_ asks: [PermissionAsk]) { pending = asks }

    func canAllowDirectly(_ ask: PermissionAsk) -> Bool { !ask.isRisky }
    func summary(_ ask: PermissionAsk) -> String { "$ " + (ask.input["command"]?.string ?? ask.tool) }

    func answer(_ id: String, allow: Bool, from source: PermissionSource) -> PermissionOutcome {
        guard let ask = pending.first(where: { $0.id == id }) else { return .gone }
        if allow, ask.isRisky, source != .review { return .needsReview }
        answers.append((id, allow, source))
        pending.removeAll { $0.id == id }
        return .sent
    }

    func start() {}
    func stop() {}
    func sessionsChanged(_ sessions: [Session]) {}
}

@Observable
final class FixtureAlerts: AlertPresenting {
    private(set) var presented: [Alert] = []
    func present(_ alerts: [Alert]) { presented += alerts }
    func remind(at date: Date) async -> Bool { true }
    func start() {}
    func stop() {}
}
