import Foundation

/// The words beside the menu bar icon.
@MainActor
enum StatusText {
    /// "Working" for one session, "2 Working" for more. Idle says nothing.
    static func text(_ model: IconModel, now: Date = Date()) -> String {
        let snapshot = model.snapshot
        func counted(_ count: Int, _ label: String) -> String { count > 1 ? "\(count) \(label)" : label }
        switch model.iconState {
        case .needsYou:     return counted(snapshot.count(.needsYou), "Needs you")
        case .failed:       return snapshot.isUnreadable ? "" : counted(snapshot.count(.failed), "Failed")
        case .limitReached: return model.limit?.resetsAt.map { Format.remaining($0.timeIntervalSince(now)) } ?? "Limit"
        case .working:      let text = counted(snapshot.workingCount, "Working")
                        // The ring already says it.
            if Preferences.shared.showLimitRing, model.nearLimit?.window == .fiveHour { return text }
            return model.nearLimit.map { "\(text) · \(Format.percent($0.usedPercent))" } ?? text
        case .waiting:      return counted(snapshot.count(.waiting), "Waiting")
        case .doneUnseen:   return counted(snapshot.unseenDone.count, "Done")
        case .noSessions, .idle: return ""
        }
    }

    static func spoken(_ state: IconState) -> String {
        switch state {
        case .noSessions:   "no sessions"
        case .idle:         "idle"
        case .working:      "working"
        case .waiting:      "waiting on background work"
        case .needsYou:     "a session needs you"
        case .doneUnseen:   "a session is done"
        case .failed:       "a session failed"
        case .limitReached: "limit reached"
        }
    }
}
