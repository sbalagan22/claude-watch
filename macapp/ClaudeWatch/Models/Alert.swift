import Foundation

/// Something that just happened and is worth a sound or a banner.
struct Alert: Equatable, Sendable {
    /// Most urgent first. When several arrive together only the first sounds.
    enum Kind: Int, CaseIterable, Sendable, Comparable {
        case needsYou, failed, limitReached, limitNear, done, limitReset, waiting
        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    var kind: Kind
    /// nil for the limit alerts, which are about every session.
    var session: Session?
    var limit: RateLimit?
}

extension Alert {
    /// What changed between two moments. Nothing is reported for a session
    /// that was already in its state at launch.
    static func changes(from old: SessionStore.Snapshot, to new: SessionStore.Snapshot,
                        oldLimit: RateLimit? = nil, newLimit: RateLimit? = nil) -> [Alert] {
        let before = Dictionary(uniqueKeysWithValues: old.sessions.map { ($0.id, $0) })
        var alerts: [Alert] = new.sessions.compactMap { session in
            let previous = before[session.id]
            guard previous?.state != session.state else { return nil }
            switch session.state {
            case .needsYou: return Alert(kind: .needsYou, session: session)
            // A limit stops every session at once and gets one alert of its own.
            case .failed:   return session.isPausedByLimit && newLimit != nil ? nil : Alert(kind: .failed, session: session)
            case .done:     return new.unseenDone.contains(session.id) ? Alert(kind: .done, session: session) : nil
            // The turn is over but background work goes on.
            case .waiting:  return previous?.state == .working || previous?.state == .needsYou
                ? Alert(kind: .waiting, session: session) : nil
            case .working, .scheduled, .idle: return nil
            }
        }
        if let newLimit, oldLimit?.window != newLimit.window {
            alerts.append(Alert(kind: .limitReached, limit: newLimit))
        }
        return alerts.sorted { $0.kind < $1.kind }
    }
}

/// Notices when a limit's reset time passes. The figures themselves just
/// disappear then, which can also have other reasons.
struct LimitResets {
    private var upcoming: [RateLimit.Window: RateLimit] = [:]

    /// The limits that have reset since the last call, each reported once.
    mutating func update(_ limits: Limits?, at now: Date) -> [Alert] {
        let passed = RateLimit.Window.allCases.compactMap { upcoming[$0] }.filter { $0.resetsAt! <= now }
        for limit in passed { upcoming[limit.window] = nil }
        for limit in [limits?.fiveHour, limits?.weekly].compactMap(\.self) where limit.resetsAt.map({ $0 > now }) ?? false {
            upcoming[limit.window] = limit
        }
        // Claude isn't back while the other limit still stops it.
        guard limits?.reached(at: now) == nil else { return [] }
        return passed.map { Alert(kind: .limitReset, limit: $0) }
    }
}
