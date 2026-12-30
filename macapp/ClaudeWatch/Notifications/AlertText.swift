import Foundation

/// The words and buttons of a notification.
struct AlertText: Equatable {
    enum Button: String, CaseIterable, Sendable {
        case allow, deny, review, jump, seeError, remind
        var title: String {
            switch self {
            case .allow:    "Allow"
            case .deny:     "Deny"
            case .review:   "Review"
            case .jump:     "Jump to terminal"
            case .seeError: "See error"
            case .remind:   "Remind me at reset"
            }
        }
    }

    var title: String
    var body: String
    var buttons: [Button]

    /// `ask` is set when the session is waiting on a permission we can answer.
    /// `canAllow` comes from the permission service, the same as in the list.
    @MainActor
    static func make(_ alert: Alert, ask: (summary: String, warning: String?, canAllow: Bool)? = nil,
                     showsCommand: Bool = false, used: String? = nil) -> AlertText {
        let name = alert.session?.displayName ?? ""
        switch alert.kind {
        case .needsYou:
            guard let ask else {
                return AlertText(title: "\(name) needs you", body: joined(alert.session?.projectName, "Waiting for your answer"),
                                 buttons: [.jump])
            }
            // Nobody can judge a command they can't see, so a hidden one is
            // never offered Allow, however harmless.
            let canAllow = ask.canAllow && ask.warning == nil && showsCommand
            return AlertText(title: "\(name) needs you",
                             body: ask.warning ?? (showsCommand ? ask.summary : "Waiting for your permission"),
                             buttons: canAllow ? [.allow, .deny] : [.review, .deny])
        case .done:
            return AlertText(title: "\(name) is done",
                             body: joined(alert.session?.projectName,
                                          alert.session?.lastTurnDuration.map { "took \(Format.duration($0))" }, used),
                             buttons: [.jump])
        case .failed:
            return AlertText(title: "\(name) failed",
                             body: joined(alert.session?.projectName, Format.failure(alert.session?.errorType ?? "")),
                             buttons: [.seeError])
        case .limitReached:
            let window = alert.limit?.window == .weekly ? "weekly" : "5 hour"
            return AlertText(title: "You hit your \(window) limit",
                             body: alert.limit?.resetsAt.map { "Resets at \(Format.time($0))" } ?? "Claude will say when it resets",
                             buttons: alert.limit?.resetsAt == nil ? [] : [.remind])
        case .limitNear:
            return AlertText(title: "Close to your \(alert.limit?.window == .weekly ? "weekly" : "5 hour") limit",
                             body: "\(Format.percent(alert.limit?.usedPercent)) used", buttons: [])
        case .limitReset:
            return AlertText(title: "Claude is back", body: "Your limit has reset.", buttons: [])
        case .waiting:
            return AlertText(title: "\(name) is waiting", body: joined(alert.session?.projectName, alert.session?.stateText),
                             buttons: [.jump])
        }
    }

    private static func joined(_ parts: String?...) -> String {
        parts.compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
