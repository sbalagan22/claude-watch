import ActivityKit
import SwiftUI
import WatchLink
import WidgetKit

@main
struct IslandWidgets: WidgetBundle {
    var body: some Widget { IslandWidget() }
}

struct IslandWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WatchActivity.self) { context in
            LockScreenCard(state: context.state, macName: context.attributes.macName, isOld: context.isStale)
                .activityBackgroundTint(Palette.panel).activitySystemActionForegroundColor(Palette.text)
                .widgetURL(context.state.link)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Gem(state: state, size: 40).padding(.leading, 6).padding(.top, 4) }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.title).font(.headline).lineLimit(1)
                        Text("\(state.label) · \(state.place)").font(.caption).foregroundStyle(state.color).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.trailing) { Clock(state: state).font(.title2.weight(.bold)).frame(maxWidth: 76).padding(.top, 8) }
                DynamicIslandExpandedRegion(.bottom) { Limits(state: state).padding(.horizontal, 6).padding(.top, 6) }
            } compactLeading: {
                Gem(state: state, size: 21).padding(.leading, 2)
            } compactTrailing: {
                Group {
                    if state.isRunning { Clock(state: state).frame(maxWidth: 44) } else { Text(state.isPaused ? "Paused" : state.short) }
                }
                .font(.footnote.weight(.semibold)).foregroundStyle(state.color)
            } minimal: {
                Gem(state: state, size: 20)
            }
            .widgetURL(state.link)
            .keylineTint(state.color)
        }
    }
}

private struct LockScreenCard: View {
    let state: WatchActivity.ContentState
    let macName: String
    let isOld: Bool

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                Gem(state: state, size: 42, ground: Palette.panel)
                VStack(alignment: .leading, spacing: 3) {
                    Text(state.title).font(.headline).lineLimit(1)
                    Text("\(state.label) · \(state.place)").font(.subheadline).foregroundStyle(state.color).lineLimit(1)
                    if isOld { Text("No news from \(macName) for a while").font(.caption).foregroundStyle(Palette.muted) }
                }
                Spacer(minLength: 0)
                Clock(state: state).font(.title.weight(.bold)).frame(maxWidth: 96)
            }
            Limits(state: state)
        }
        .padding(16).foregroundStyle(Palette.text).opacity(isOld ? 0.7 : 1)
    }
}

/// Counts by itself; iOS draws it without waking the app.
private struct Clock: View {
    let state: WatchActivity.ContentState
    var body: some View {
        if state.isRunning, let since = state.since {
            Text(timerInterval: since...since.addingTimeInterval(86_400), countsDown: false)
                .monospacedDigit().multilineTextAlignment(.trailing).lineLimit(1).minimumScaleFactor(0.6)
        }
    }
}

private struct Gem: View {
    let state: WatchActivity.ContentState
    let size: CGFloat
    var ground = Color.black
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The always-on screen, where timers stand still.
    @Environment(\.isLuminanceReduced) private var isDimmed

    var body: some View {
        Group {
            if state.state == .working, !state.isPaused, !reduceMotion, !isDimmed {
                TurningGem(size: size, ground: ground)
            } else {
                Image(name).renderingMode(.template).resizable().scaledToFit().frame(width: size, height: size).contentTransition(.opacity)
            }
        }
        .foregroundStyle(state.color).accessibilityElement(children: .ignore).accessibilityLabel(state.label)
    }
    private var name: String {
        if state.isPaused { return "still/limit-reached" }
        return switch state.state {
        case .needsYou: "still/needs-you"
        case .failed: "still/failed"
        case .working: "still/working"
        case .done: "still/done"
        case .waiting, .scheduled, .idle: "still/idle"
        }
    }
}

private struct Limits: View {
    let state: WatchActivity.ContentState
    var body: some View {
        if state.fiveHour != nil || state.weekly != nil {
            HStack(spacing: 18) { bar("5h", state.fiveHour); bar("Week", state.weekly) }.font(.caption2)
        }
    }
    private func bar(_ name: String, _ percent: Int?) -> some View {
        HStack(spacing: 6) {
            Text(name).foregroundStyle(Palette.muted)
            Capsule().fill(Palette.track).frame(height: 4)
                .overlay {
                    GeometryReader { space in
                        if let percent { Capsule().fill(percent >= 90 ? Palette.warning : Palette.fill).frame(width: space.size.width * CGFloat(min(max(percent, 0), 100)) / 100) }
                    }
                }
            Text(percent.map { "\($0)%" } ?? "—").monospacedDigit().foregroundStyle((percent ?? 0) >= 90 ? Palette.warning : Palette.text)
        }
        .accessibilityElement(children: .combine)
    }
}

private extension WatchActivity.ContentState {
    var color: Color { isPaused ? Palette.failed : Palette.text(for: state) }
    var short: String {
        switch state {
        case .done: "Done"
        case .failed: "Failed"
        case .scheduled: "Later"
        default: ""
        }
    }
    /// Opens the session it is about.
    var link: URL? {
        var parts = URLComponents()
        (parts.scheme, parts.host) = ("claudewatch", "session")
        parts.queryItems = [URLQueryItem(name: "id", value: sessionID)]
        return sessionID == nil ? URL(string: "claudewatch://home") : parts.url
    }
}
