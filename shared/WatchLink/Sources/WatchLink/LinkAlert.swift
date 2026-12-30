import Foundation

/// Something the phone tells its owner about. Never the command or the chat:
/// this ends up on the lock screen.
public struct LinkAlert: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Codable, Sendable { case needsYou, done, failed, limit }
    public var kind: Kind
    public var sessionID: String?
    /// The session, when it is about one.
    public var subtitle: String
    public var body: String
    public var title: String { Self.title(kind) }

    public init(kind: Kind, sessionID: String?, subtitle: String = "", body: String) {
        self.kind = kind; self.sessionID = sessionID; self.subtitle = subtitle; self.body = body
    }

    /// Whose alert it is and what happened, first.
    public static func title(_ kind: Kind) -> String {
        let what = switch kind {
        case .needsYou: "Needs you"
        case .done: "Done"
        case .failed: "Failed"
        case .limit: "Limit reached"
        }
        return "Claude Watch · \(what)"
    }

    /// For when only the kind is known.
    public static func unnamed(_ kind: Kind) -> LinkAlert {
        let body = switch kind {
        case .needsYou: "A session is waiting for you"
        case .done: "A session has finished"
        case .failed: "A session stopped with an error"
        case .limit: "Your sessions are paused"
        }
        return .init(kind: kind, sessionID: nil, body: body)
    }

    /// What happened between two states. Nothing without an earlier one, or
    /// everything would be news when the app first connects.
    public static func changes(from old: LinkState?, to new: LinkState) -> [LinkAlert] {
        guard let old else { return [] }
        let before = Dictionary(old.sessions.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        let known = Set(old.asks.map(\.id) + old.questions.map(\.id))
        var alerts: [LinkAlert] = new.sessions.compactMap { session in
            let previous = before[session.id]
            let hasNewRequest = new.asks.contains { $0.sessionID == session.id && !known.contains($0.id) }
                || new.questions.contains { $0.sessionID == session.id && !known.contains($0.id) }
            if session.state == .needsYou, previous?.state != .needsYou || hasNewRequest {
                let isPermission = new.asks.contains { $0.sessionID == session.id }
                return .init(kind: .needsYou, sessionID: session.id, subtitle: session.name,
                             body: isPermission ? "Waiting for your permission" : "Waiting for your answer")
            }
            guard let previous, previous.state != session.state else { return nil }
            switch session.state {
            case .done: return .init(kind: .done, sessionID: session.id, subtitle: session.name, body: "Finished in \(session.project)")
            // A limit stops every session at once and is one alert.
            case .failed where !session.isPaused:
                return .init(kind: .failed, sessionID: session.id, subtitle: session.name, body: session.failure ?? session.project)
            default: return nil
            }
        }
        if let window = new.limits?.reached, old.limits?.reached != window {
            alerts.append(.init(kind: .limit, sessionID: nil, body: "You hit your \(window == .weekly ? "weekly" : "5 hour") limit. Your sessions are paused."))
        }
        return alerts
    }
}
