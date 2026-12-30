import Foundation

/// What Claude Code's status line reports about one session. Every field is
/// optional: older versions leave some out, and nothing arrives before the
/// first reply. Missing values show as "—", never as zero.
struct SessionMetrics: Equatable, Sendable {
    var model: String?
    /// The permission mode of the last prompt, and when that was.
    var mode: String?
    var modeAt: Date?
    /// At API prices, not what a plan is billed.
    var costUSD: Double?
    /// 0...100
    var contextPercent: Double?
    var contextTokens: Int?
    var contextWindow: Int?
    var inputTokens: Int?
    var outputTokens: Int?
    var tokens: Int? { inputTokens.map { $0 + (outputTokens ?? 0) } }
    var linesAdded: Int?
    var linesRemoved: Int?
    var filesChanged: Int?
    var updatedAt: Date?
}

/// One of the plan's limits. Only some plans have them.
struct RateLimit: Equatable, Sendable {
    enum Window: String, CaseIterable, Sendable {
        case fiveHour, weekly
        var title: String { self == .fiveHour ? "5 hour" : "Weekly" }
    }

    var window: Window
    /// 0...100
    var usedPercent: Double
    /// Can be missing, so every screen needs a way to say so.
    var resetsAt: Date?
    /// When this was true. Limits belong to the account, so it can come from
    /// any session, and from a while ago.
    var seenAt: Date?

    /// "as of 2h ago", once that matters.
    func age(at now: Date = Date()) -> String? {
        guard let seenAt, now.timeIntervalSince(seenAt) > 15 * 60 else { return nil }
        return "as of \(Format.ago(now.timeIntervalSince(seenAt)))"
    }
}

struct Limits: Equatable, Sendable {
    var fiveHour: RateLimit?
    var weekly: RateLimit?
    /// The limit named by a refused request. 100% used is not enough: people
    /// with extra usage turned on keep working past it. The data source clears
    /// this when Claude replies again.
    var blockedBy: RateLimit?
    var updatedAt: Date?

    static let nearPercent = 90.0

    /// The fullest limit from 90% on. An old figure still counts: until the
    /// reset, use only goes up.
    func near(at now: Date) -> RateLimit? {
        guard reached(at: now) == nil else { return nil }
        return [fiveHour, weekly].compactMap(\.self)
            .filter { $0.usedPercent >= Self.nearPercent && $0.resetsAt.map { $0 > now } ?? true }
            .max { $0.usedPercent < $1.usedPercent }
    }

    /// The limit holding Claude back, nil once its reset time has passed.
    func reached(at now: Date) -> RateLimit? {
        guard let blockedBy, blockedBy.resetsAt.map({ $0 > now }) ?? true else { return nil }
        return blockedBy
    }
}

/// The parts of the detail screen that come from hook events.
struct SessionDetail: Equatable, Sendable {
    struct Task: Identifiable, Equatable, Sendable {
        enum Status: Sendable { case todo, inProgress, done }
        var id: String
        var title: String
        var status: Status
    }

    struct Subagent: Identifiable, Equatable, Sendable {
        var id: String
        var name: String
        /// 0 for one started by the main agent.
        var depth: Int = 0
        var startedAt: Date
        var endedAt: Date?
    }

    struct Event: Identifiable, Equatable, Sendable {
        var id: Int
        var text: String
        var date: Date
    }

    struct File: Identifiable, Equatable, Sendable {
        /// The full path.
        var id: String
        var added: Int
        var removed: Int
    }

    var startedAt: Date?
    /// What the user last asked for, and how often they asked something.
    var prompt: String?
    var promptCount = 0
    /// Changed files, the latest first.
    var files: [File] = []
    var tasks: [Task] = []
    var subagents: [Subagent] = []
    /// Newest first.
    var activity: [Event] = []
}
