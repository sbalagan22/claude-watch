import Foundation

enum LimitKind: Hashable, Sendable {
    case fiveHour
    case weekly
    /// A limit this version does not know, under the name Claude Code gave it.
    case other(String)

    init(name: String) {
        self = switch name {
        case "five_hour": .fiveHour
        case "seven_day": .weekly
        default: .other(name)
        }
    }

    var name: String {
        switch self {
        case .fiveHour: "five_hour"
        case .weekly: "seven_day"
        case .other(let name): name
        }
    }
}

/// How much of one limit is used, as the status line reported it.
struct LimitReading: Equatable, Sendable {
    var kind: LimitKind
    /// 0 to 100.
    var usedPercent: Double
    var resetsAt: Date
    var seenAt: Date
    var session: String

    /// Limits belong to the account, but each session reports what it saw at
    /// its own last reply. An idle session repeats old figures, so the newest
    /// report is not always the newest figure.
    func isNewer(than old: LimitReading) -> Bool {
        let drift = resetsAt.timeIntervalSince(old.resetsAt)
        if abs(drift) > 600 { return drift > 0 }
        // Within a window use only goes up. A drop is believed only from the
        // session that reported the higher figure.
        return usedPercent >= old.usedPercent || (session == old.session && seenAt > old.seenAt)
    }
}

/// Claude refused a request because a limit was used up.
struct LimitRefusal: Equatable, Sendable {
    var kind: LimitKind
    var at: Date
    var resetsAt: Date?
}

/// Everything known about limits. Missing means missing: a plan without limits,
/// an API key, or no reply yet all report nothing.
struct LimitStatus: Equatable, Sendable {
    struct Reached: Equatable, Sendable {
        var kind: LimitKind
        var resetsAt: Date?
    }

    var readings: [LimitReading] = []
    var refusals: [LimitRefusal] = []
    /// A reply after the limit was hit means Claude is working again, because
    /// of extra usage, an upgrade or an early reset.
    var lastReply: Date?

    /// nil when unknown, including after the window it described has ended.
    func reading(_ kind: LimitKind, at now: Date) -> LimitReading? {
        readings.first { $0.kind == kind && $0.resetsAt > now }
    }

    /// The limit that is stopping Claude now. With several, the one that lasts
    /// longest. Only a refusal counts: with extra usage turned on, Claude keeps
    /// working at 100%.
    func reached(at now: Date) -> Reached? {
        refusals
            // Without a reset time there is no telling how long a refusal holds.
            .filter { ($0.resetsAt ?? $0.at.addingTimeInterval(300)) > now }
            .filter { refusal in !(lastReply.map { $0 > refusal.at } ?? false) }
            .map { Reached(kind: $0.kind, resetsAt: $0.resetsAt) }
            .max { ($0.resetsAt ?? .distantPast) < ($1.resetsAt ?? .distantPast) }
    }

    /// When something above changes by itself.
    func nextChange(after now: Date) -> Date? {
        (readings.map(\.resetsAt) + refusals.map { $0.resetsAt ?? $0.at.addingTimeInterval(300) }).filter { $0 > now }.min()
    }
}
