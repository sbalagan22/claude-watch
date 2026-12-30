import ActivityKit
import Foundation
import WatchLink

/// The menu bar's gem, in the Dynamic Island and on the lock screen: the session
/// that matters most, and how many there are. Names only, never what was said.
struct WatchActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var state: SessionState
        var isPaused = false
        var sessionID: String?
        var title: String
        var place: String
        /// When what it is doing began.
        var since: Date?
        var working = 0
        var needsYou = 0
        var fiveHour: Int?
        var weekly: Int?
    }
    var macName: String
}

extension WatchActivity.ContentState {
    init(_ link: LinkState) {
        let order: [SessionState] = [.needsYou, .working, .failed, .waiting, .done]
        let top = order.lazy.compactMap { state in
            link.sessions.filter { $0.state == state }.max { ($0.workingSince ?? $0.updatedAt) < ($1.workingSince ?? $1.updatedAt) }
        }.first
        self.init(state: top?.state ?? .idle, isPaused: top?.isPaused ?? false, sessionID: top?.id,
                  title: top?.name ?? "All quiet", place: top?.project ?? "Nothing is running",
                  since: top.map { $0.state == .working ? $0.workingSince ?? $0.updatedAt : $0.updatedAt },
                  working: link.sessions.count { $0.state == .working }, needsYou: link.sessions.count { $0.state == .needsYou },
                  fiveHour: link.limits?.fiveHour?.usedPercent.map { Int($0) }, weekly: link.limits?.weekly?.usedPercent.map { Int($0) })
    }

    var label: String {
        if isPaused { return "Paused" }
        if state == .needsYou, needsYou > 1 { return "\(needsYou) need you" }
        if state == .working, working > 1 { return "\(working) working" }
        return state.label
    }
    var isRunning: Bool { [.working, .needsYou, .waiting].contains(state) && !isPaused }
}
