import ActivityKit
import Foundation
import WatchLink

/// Keeps the Dynamic Island and the lock screen up to date. iOS only lets it
/// begin while the app is open; after that every wake-up can change it. iOS ends
/// it by itself after 8 hours, and opening the app begins a new one.
@MainActor
final class Island {
    private var shown: WatchActivity.ContentState?
    private var work: Task<Void, Never>?

    func update(_ link: LinkState, macName: String, mayBegin: Bool) {
        guard PhoneSettings.shared.showsIsland else { return end() }
        let new = WatchActivity.ContentState(link)
        // Without word from the Mac for this long it says that it is old.
        let content = ActivityContent(state: new, staleDate: Date(timeIntervalSinceNow: 3600))
        let running = Activity<WatchActivity>.activities.filter { $0.activityState == .active || $0.activityState == .stale }
        if let current = running.first(where: { $0.attributes.macName == macName }) {
            guard new != shown || current.activityState == .stale else { return }
            shown = new
            let id = current.id
            queue { await Self.change(id, to: content) }
        } else if mayBegin, ActivityAuthorizationInfo().areActivitiesEnabled {
            end()
            shown = new
            queue { _ = try? Activity.request(attributes: WatchActivity(macName: macName), content: content) }
        }
    }

    func end() {
        shown = nil
        guard !Activity<WatchActivity>.activities.isEmpty else { return }
        queue { await Self.change(nil, to: nil) }
    }

    /// Before iOS puts the app to sleep again.
    func finish() async { await work?.value }

    /// Updates the one with this id and ends every other.
    nonisolated private static func change(_ id: String?, to content: ActivityContent<WatchActivity.ContentState>?) async {
        for activity in Activity<WatchActivity>.activities {
            if activity.id == id, let content { await activity.update(content) } else { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// One after the other, so that an old state never lands last.
    private func queue(_ step: @escaping @MainActor () async -> Void) {
        let earlier = work
        work = Task { await earlier?.value; await step() }
    }
}
