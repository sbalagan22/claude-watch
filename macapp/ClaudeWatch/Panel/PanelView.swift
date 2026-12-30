import Combine
import SwiftUI

/// The panel. It shows the list, or one of the screens reached from it.
struct PanelView: View {
    @Bindable var context: AppContext
    @State private var isOpen = false
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        CappedHeight(maximum: Self.maximumHeight) {
            Group {
                if let phone = context.services.phone, let request = phone.nearby {
                    NearbyPairingCard(request: request) { phone.answerNearby($0) }
                } else {
                    switch context.route {
                    case .sessions:              SessionList(context: context)
                    case .detail(let sessionID): SessionDetailView(context: context, sessionID: sessionID)
                    case .review(let askID):     PermissionReviewView(context: context, askID: askID).id(askID)
                    case .usage:                 UsageView(context: context)
                    }
                }
            }
            .frame(width: Metrics.panelWidth)
            .offset(y: isOpen || reduceMotion ? 0 : -6)
        }
        .onAppear { withAnimation(.easeOut(duration: Motion.open)) { isOpen = true } }
        .font(Typography.body)
        .foregroundStyle(Palette.text)
        .background(Palette.panel)
        .overlay(RoundedRectangle(cornerRadius: Metrics.panelCorner).strokeBorder(Palette.text.opacity(0.1)))
        .preferredColorScheme(.dark)
    }

    /// The design's height, or what the screen has room for.
    private static var maximumHeight: CGFloat {
        let screen = NSScreen.main?.visibleFrame.height ?? .infinity
        return min(Metrics.panelMaxHeight, screen - Metrics.panelGap - Metrics.screenMargin)
    }
}

/// Search, the sessions, and the footer.
struct SessionList: View {
    @Bindable var context: AppContext

    @State private var query = ""
    /// The empty limit meters were clicked.
    @State private var explainsLimits = false
    @State private var now = Date()
    @State private var hooksInstalled = HookInstaller.isInstalled
    @FocusState private var isSearching: Bool
    /// One timer for every row's elapsed time. It exists only while the panel does.
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var matches: [Session] { Self.filter(context.sessions, query) }

    static func filter(_ sessions: [Session], _ query: String) -> [Session] {
        let words = query.split(separator: " ")
        return sessions.filter { session in
            let text = [session.displayName, session.projectName, session.branch, session.environment.label]
                .joined(separator: " ")
            return words.allSatisfy { text.localizedCaseInsensitiveContains($0) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if explainsLimits, context.services.data.limits == nil {
                PanelHeader(onBack: { explainsLimits = false }) { EmptyView() }
                NoLimitDataCard(context: context)
            } else {
                header
                content
            }
            PanelFooter(data: context.services.data, limit: context.reachedLimit) { explainsLimits = true }
        }
        .onReceive(tick) { now = $0 }
        // Ends when the list goes away.
        .task { await (context.services.data as? DataService)?.followList() }
        .onChange(of: context.searchRequests) { isSearching = true }
    }

    private var header: some View {
        HStack(spacing: Metrics.space4) {
            HStack(spacing: 7) {
                Icon(.search, size: Metrics.smallIconSize)
                TextField("", text: $query)
                    .textFieldStyle(.plain)
                    .background(alignment: .leading) {
                        // The system draws its own prompt too bright.
                        if query.isEmpty { Text("Search sessions").foregroundStyle(Palette.muted).allowsHitTesting(false) }
                    }
                    .foregroundStyle(Palette.text)
                    .focused($isSearching)
                    .accessibilityLabel("Search sessions")
            }
            .foregroundStyle(Palette.muted)
            .padding(.horizontal, Metrics.space10)
            .frame(height: Metrics.iconButtonSize)
            .background(Palette.field, in: .rect(cornerRadius: Metrics.fieldCorner))
            .contentShape(.rect)
            .onTapGesture { isSearching = true }

            IconButton(icon: .usage, label: "Usage") { context.route = .usage }
            IconButton(icon: .settings, label: "Settings") { context.open(.settings) }
        }
        .padding(EdgeInsets(top: 10, leading: 10, bottom: Preferences.shared.rowSize == .compact ? 4 : 8, trailing: 10))
    }

    @ViewBuilder
    private var content: some View {
        let snapshot = context.model.snapshot
        if snapshot.isUnreadable {
            StateCard(icon: .failed, title: "Can’t read your sessions",
                      message: "Claude Watch lost access to its folder. Claude itself is fine.",
                      button: "Fix access") { context.fixAccess() }
        } else if !snapshot.isLoaded {
            SkeletonList()
        } else {
            sessionArea
        }
    }

    @ViewBuilder
    private var sessionArea: some View {
        let limit = context.reachedLimit
        if context.sessions.isEmpty, limit == nil {
            if hooksInstalled {
                NothingRunning()
            } else {
                StateCard(icon: .noSessions, title: "Not connected yet",
                          message: "Sessions show up here once Claude Watch is connected to Claude Code.",
                          button: "Set up") { context.open(.onboarding) }
            }
        } else if limit == nil, query.isEmpty, context.sessions.count == 1,
                  let only = context.sessions.first, only.state == .failed {
            SessionFailedCard(context: context, session: only)
        } else {
            ScrollView {
                VStack(spacing: 0) {
                    if let limit { LimitCard(context: context, limit: limit) }
                    if let near = context.nearLimit { NearLimitStrip(limit: near) }
                    // One flat list, so a row that changes group slides there
                    // instead of being taken out and put in again.
                    ForEach(ListItem.make(matches)) { item in
                        switch item {
                        case .heading(let title, let count):
                            GroupHeading(title: title, count: count)
                        case .row(let session):
                            SessionRow(context: context, session: session, now: now)
                        }
                    }
                    .transition(reduceMotion ? .identity : .opacity)
                    if matches.isEmpty, !query.isEmpty {
                        Text("No sessions match “\(query)”.")
                            .foregroundStyle(Palette.muted)
                            .padding(.vertical, 32)
                    }
                }
                .padding(EdgeInsets(top: 0, leading: 10, bottom: 10, trailing: 10))
                .motion(Motion.move, value: ListItem.make(matches).map(\.id))
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.never)
        }
    }
}

/// The list with its headings, in the order it is drawn.
enum ListItem: Identifiable {
    case heading(String, count: Int)
    case row(Session)

    var id: String {
        switch self {
        case .heading(let title, _): "group-\(title)"
        case .row(let session): session.id
        }
    }

    /// `sessions` is already sorted by state, so each group is one run.
    static func make(_ sessions: [Session]) -> [ListItem] {
        var items: [ListItem] = []
        var last: String?
        for session in sessions {
            let group = session.state.group
            if group != last {
                items.append(.heading(group, count: sessions.count { $0.state.group == group }))
                last = group
            }
            items.append(.row(session))
        }
        return items
    }
}

private struct GroupHeading: View {
    let title: String
    let count: Int

    var body: some View {
        HStack(spacing: Metrics.space6) {
            Text(title).foregroundStyle(Palette.muted)
            Text("\(count)").foregroundStyle(Palette.off).monospacedDigit()
            Spacer(minLength: 0)
        }
        .font(Typography.smallStrong)
        .padding(Preferences.shared.rowSize == .compact ? EdgeInsets(top: 7, leading: 12, bottom: 1, trailing: 12)
                 : EdgeInsets(top: 12, leading: 12, bottom: 4, trailing: 12))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// From 90% of a limit until it is reached or resets.
private struct NearLimitStrip: View {
    let limit: RateLimit

    var body: some View {
        HStack(spacing: Metrics.space8) {
            Text("\(Format.percent(limit.usedPercent)) of your \(limit.window.title.lowercased()) limit used")
                .font(Typography.smallStrong).foregroundStyle(Palette.warning).counts(limit.usedPercent)
            Spacer(minLength: 0)
            if let date = limit.resetsAt {
                Text("Resets \(Format.time(date))").font(Typography.small).foregroundStyle(Palette.muted)
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .padding(.horizontal, Metrics.space12)
        .frame(height: 32)
        .background(Palette.warning.opacity(0.1), in: .rect(cornerRadius: Metrics.fieldCorner))
        .accessibilityElement(children: .combine)
    }
}

private struct NothingRunning: View {
    @State private var copied = false

    var body: some View {
        StateCard(icon: .noSessions, title: "Nothing running",
                  message: "Start Claude Code in any terminal and it shows up here.",
                  button: copied ? "Copied" : "Copy “claude”") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("claude", forType: .string)
            copied = true
        }
    }
}

private struct LimitCard: View {
    let context: AppContext
    let limit: RateLimit
    @State private var reminder: Bool?

    var body: some View {
        StateCard(icon: .limitReached, title: "\(limit.window.title) limit reached", message: message,
                  button: limit.resetsAt == nil ? nil : label) {
            guard let date = limit.resetsAt, reminder != true else { return }
            Task { reminder = await context.services.alerts.remind(at: date) }
        }
    }

    private var label: String {
        switch reminder {
        case nil:   "Remind me at reset"
        case true?: "Reminder set"
        default:    "Couldn’t set a reminder"
        }
    }

    private var message: String {
        let paused = context.sessions.count(where: \.isPausedByLimit)
        let lead = paused == 0 ? "" : paused == 1 ? "1 session is paused.\n" : "\(paused) sessions are paused.\n"
        return lead + (limit.resetsAt.map { "Claude is back at \(Format.time($0))." }
                       ?? "Claude did not say when it is back.")
    }
}

/// Today's tokens and the two limits: two lines with bars, or one with rings in
/// compact. The reset times and the age of the figures are in the tooltips.
struct PanelFooter: View {
    let data: any SessionDataSource
    let limit: RateLimit?
    var explainLimits: () -> Void = {}
    private var isCompact: Bool { Preferences.shared.rowSize == .compact }

    var body: some View {
        let known = data.limits == nil && limit == nil ? []
            : [gauge(.fiveHour, data.limits?.fiveHour), gauge(.weekly, data.limits?.weekly)]
        // Large amounts need the room of the word.
        Group {
            if isCompact {
                ViewThatFits(in: .horizontal) {
                    line(known, saysToday: true)
                    line(known, saysToday: false)
                }
            } else {
                HStack(spacing: Metrics.space16) {
                    if let tokens = data.tokensToday { today(tokens, saysToday: true) }
                    if known.isEmpty { noLimits } else { ForEach(known, id: \.window) { $0 } }
                }
            }
        }
        .font(Typography.small)
        .monospacedDigit()
        .lineLimit(1)
        .padding(.horizontal, Metrics.space16)
        .frame(height: isCompact ? 36 : 56)
        .background(Palette.footer)
        .overlay(alignment: .top) { Palette.line.frame(height: Metrics.hairline) }
    }

    private func line(_ known: [LimitGauge], saysToday: Bool) -> some View {
        HStack(spacing: 0) {
            if let tokens = data.tokensToday { today(tokens, saysToday: saysToday) }
            if known.isEmpty {
                noLimits
            } else {
                ForEach(known, id: \.window) { gauge in
                    if gauge.window == .weekly || data.tokensToday != nil { Spacer(minLength: Metrics.space10) }
                    gauge
                }
            }
        }
    }

    private var noLimits: some View {
        Button(action: explainLimits) {
            Text("Limits show after Claude reports them")
                .foregroundStyle(Palette.muted)
                .frame(maxWidth: .infinity, alignment: data.tokensToday == nil ? .leading : .trailing)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Explains when they appear")
    }

    private func today(_ tokens: Int, saysToday: Bool) -> some View {
        let cost = Preferences.shared.showCost ? data.costToday : nil
        let layout = isCompact ? AnyLayout(HStackLayout(spacing: Metrics.space6))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: Metrics.space2))
        return layout {
            if saysToday { Text("Today").foregroundStyle(Palette.muted) }
            HStack(alignment: .firstTextBaseline, spacing: Metrics.space6) {
                Text(TokenCount.short(tokens)).font(isCompact ? Typography.smallStrong : Typography.elapsed).counts(Double(tokens))
                if let cost { Text(Format.cost(cost)).foregroundStyle(Palette.muted).counts(cost) }
            }
        }
        .fixedSize()
        .contentShape(.rect)
        .help("Tokens used today" + (cost == nil ? "" : ", and their cost at Claude’s API prices"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Today \(TokenCount.short(tokens)) tokens" + (cost.map { ", \(Format.cost($0))" } ?? ""))
    }

    private func gauge(_ window: RateLimit.Window, _ value: RateLimit?) -> LimitGauge {
        let isReached = limit?.window == window
        let percent = isReached ? max(value?.usedPercent ?? 100, 100) : value?.usedPercent
        return LimitGauge(window: window, percent: percent, isReached: isReached, limit: value)
    }
}

/// How much is used, as a bar or in compact a ring, and how long until it
/// resets. Dimmed when the figure is old.
private struct LimitGauge: View {
    let window: RateLimit.Window
    /// nil when it isn't known.
    let percent: Double?
    let isReached: Bool
    let limit: RateLimit?
    private var isOld: Bool { limit?.age() != nil }
    /// The colour of a limit that is close or reached.
    private var alarm: Color? {
        isReached ? Palette.failedFill : (percent ?? 0) >= Limits.nearPercent ? Palette.warning : nil
    }
    private var fill: Color { alarm ?? (isOld ? Palette.off : Palette.fill) }

    var body: some View {
        Group {
            if Preferences.shared.rowSize == .compact {
                HStack(spacing: 5) {
                    Ring(percent: percent ?? 0, fill: fill, size: 13, lineWidth: 2.6)
                    name(window == .fiveHour ? "5h" : "Week")
                    used
                    timeLeft()
                }
                .fixedSize()
            } else {
                VStack(spacing: Metrics.space8) {
                    ViewThatFits(in: .horizontal) {
                        words(window.title)
                        words(window == .fiveHour ? "5h" : "Week", hasIcon: false)
                    }
                    Meter(percent: percent, fill: fill)
                }
            }
        }
        .contentShape(.rect)
        .help(spoken)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private func words(_ title: String, hasIcon: Bool = true) -> some View {
        HStack(spacing: 5) {
            name(title)
            used
            Spacer(minLength: 0)
            timeLeft(hasIcon: hasIcon)
        }
    }

    private func name(_ title: String) -> some View { Text(title).foregroundStyle(Palette.muted) }

    private var used: some View {
        Text(Format.percent(percent)).font(Typography.smallStrong)
            .foregroundStyle(alarm ?? (isOld ? Palette.muted : Palette.text)).counts(percent ?? 0)
    }

    @ViewBuilder
    private func timeLeft(hasIcon: Bool = true) -> some View {
        if let reset = limit?.resetsAt, reset > Date() {
            HStack(spacing: Metrics.space2) {
                if hasIcon { Image(systemName: "arrow.clockwise").font(.system(size: 8, weight: .semibold)) }
                Text(Format.remaining(reset.timeIntervalSinceNow))
            }
            .foregroundStyle(Palette.muted)
        }
    }

    private var spoken: String {
        ["\(window.title) limit: \(percent == nil ? "not known" : "\(Format.percent(percent)) used")",
         limit.map { $0.resetsAt.map { "resets \(Format.time($0))" } ?? "reset time unknown" }, limit?.age()]
            .compactMap(\.self).joined(separator: ", ")
    }
}
