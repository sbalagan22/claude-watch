import SwiftUI

/// The measures of the two row sizes.
extension Preferences.RowSize {
    var gem: CGFloat { self == .compact ? 20 : Metrics.rowGemSize }
    var gemGap: CGFloat { self == .compact ? Metrics.space10 : Metrics.space12 }
    /// The lines the time and the arrow stand beside.
    var head: CGFloat { self == .compact ? 18 : Metrics.rowHeadHeight }
    var arrow: CGFloat { self == .compact ? 18 : 28 }
    var rowPadding: CGFloat { self == .compact ? 5 : Metrics.space10 }
}

/// The lines of a session in the list, also drawn by the preview in Settings.
///
/// Comfortable shows everything on three lines. Compact gives a running session
/// two and one at rest a single line; what it leaves out is in the tooltip.
struct SessionSummary: View {
    let session: Session
    let metrics: SessionMetrics?
    let now: Date
    let size: Preferences.RowSize
    var isPaused = false
    var isNearLimit = false

    private let prefs = Preferences.shared
    private var needsYou: Bool { session.state == .needsYou }
    private var isRunning: Bool { [.working, .needsYou, .waiting].contains(session.state) }

    var body: some View {
        Group {
            if size == .compact { compact } else { comfortable }
        }
        .font(Typography.small)
        .monospacedDigit()
        .lineLimit(1)
        .contentShape(.rect)
    }

    // MARK: - Comfortable

    private var comfortable: some View {
        HStack(spacing: size.gemGap) {
            stateIcon
            VStack(alignment: .leading, spacing: Metrics.space3) {
                HStack(spacing: Metrics.space10) {
                    VStack(alignment: .leading, spacing: Metrics.space3) {
                        title
                        SessionPlace(session: session)
                    }
                    Spacer(minLength: 0)
                    clock
                    arrowRoom
                }
                .frame(height: size.head)
                HStack(spacing: Metrics.space10) {
                    SessionOrigin(session: session, metrics: metrics)
                    Spacer(minLength: 0)
                    figures
                }
            }
        }
    }

    /// How long, as tall as the two lines beside it. With a note it is one of two.
    private var clock: some View {
        let isBig = isRunning && note == nil
        return VStack(alignment: .trailing, spacing: 1) {
            Text(time).font(isBig ? Typography.rowTime : Typography.rowTimeSmall)
                .foregroundStyle(isRunning ? Palette.text : Palette.muted)
            if let note {
                Text(note).foregroundStyle(isPaused ? Palette.failed : Palette.muted).contentTransition(.opacity)
            }
        }
        .fixedSize()
    }

    // MARK: - Compact

    private var compact: some View {
        HStack(alignment: .top, spacing: size.gemGap) {
            stateIcon.frame(height: size.head)
            VStack(alignment: .leading, spacing: Metrics.space2) {
                HStack(spacing: Metrics.space8) {
                    title.layoutPriority(1)
                    if !isRunning {
                        // Whole or not at all, after a long name.
                        ViewThatFits(in: .horizontal) {
                            Text(verbatim: session.projectName).foregroundStyle(Palette.muted)
                            Color.clear.frame(width: 0, height: 0)
                        }
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: Metrics.space8) {
                        if !isRunning { context }
                        // How long the turn took can wait for the tooltip.
                        if let note, session.state != .done || isPaused {
                            Text(note).foregroundStyle(isPaused ? Palette.failed : Palette.muted)
                        }
                        Text(time).font(isRunning ? Typography.rowTimeCompact : Typography.small)
                            .foregroundStyle(isRunning ? Palette.text : Palette.muted)
                    }
                    .fixedSize()
                    arrowRoom
                }
                .frame(height: size.head)
                if isRunning {
                    HStack(spacing: Metrics.space8) {
                        SessionPlace(session: session)
                        if let model = metrics?.model { Text(verbatim: model).foregroundStyle(Palette.muted).fixedSize() }
                        // The one mode worth a warning.
                        if session.mode(metrics) == .bypass { ModeTag(mode: .bypass) }
                        Spacer(minLength: 0)
                        figures
                    }
                }
            }
        }
        .help(everything)
    }

    /// All that comfortable shows, for the pointer.
    private var everything: String {
        let use = [metrics?.model, session.mode(metrics)?.title, session.environment.label].compactMap(\.self)
        let figures = [prefs.showCost ? metrics?.costUSD.map { Format.cost($0) } : nil,
                       metrics?.tokens.map { "\(TokenCount.short($0)) tokens" },
                       metrics?.contextPercent.map { "\(Format.percent($0)) context" }].compactMap(\.self)
        let place = [session.projectName, session.branch, note ?? ""].filter { !$0.isEmpty }
        return [[session.displayName], place, use, figures].filter { !$0.isEmpty }
            .map { $0.joined(separator: " · ") }.joined(separator: "\n")
    }

    // MARK: - Parts

    private var title: some View {
        Text(verbatim: session.displayName).font(size == .compact ? Typography.rowTitleCompact : Typography.rowTitle)
            .tracking(-0.13).truncationMode(.tail)
    }

    /// The arrow lies over this.
    private var arrowRoom: some View { Color.clear.frame(width: size.arrow) }

    /// What the session used, and how full its context is.
    @ViewBuilder
    private var figures: some View {
        if let metrics {
            HStack(spacing: size == .compact ? Metrics.space8 : Metrics.space10) {
                if prefs.showCost, let cost = metrics.costUSD {
                    Text(Format.cost(cost)).counts(cost).help("At Claude’s API prices")
                }
                if let tokens = metrics.tokens {
                    Text(TokenCount.short(tokens) + (size == .compact ? "" : " tokens")).counts(Double(tokens))
                        .help("Tokens this session used, with what Claude read from its cache")
                        .accessibilityLabel("\(TokenCount.short(tokens)) tokens")
                }
                context
            }
            .foregroundStyle(Palette.muted)
            .fixedSize()
        }
    }

    @ViewBuilder
    private var context: some View {
        if prefs.showContextMeter, let percent = metrics?.contextPercent {
            HStack(spacing: Metrics.space4) {
                ContextRing(percent: percent)
                Text(Format.percent(percent)).counts(percent)
                    .foregroundStyle(size == .compact && !isRunning ? Palette.muted : Palette.text)
            }
            .help("Context window used")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Context \(Format.percent(percent)) used")
        }
    }

    /// The working gem and the needs-you dot move; the rest is still, apart
    /// from one pulse when a session finishes.
    private var stateIcon: some View {
        let icon = isPaused ? IconState.limitReached : session.state.icon
        return Group {
            switch session.state {
            case .working, .needsYou:
                MovingIcon(state: icon, size: size.gem, ground: needsYou ? Palette.raised : Palette.panel,
                           tint: session.state == .working && isNearLimit ? Palette.warning : nil)
            case .waiting, .scheduled, .idle:
                Icon(icon, size: size.gem).foregroundStyle(Palette.muted)
            case .done, .failed:
                Icon(icon, size: size.gem).foregroundStyle(icon.color)
            }
        }
        .frame(width: size.gem, height: size.gem)
        .modifier(DonePulse(doneAt: session.doneAt))
        .accessibilityElement()
        .accessibilityLabel(isPaused ? "Paused" : session.stateText)
    }

    /// What the group's heading doesn't say.
    private var note: String? {
        if isPaused { return "Paused" }
        return switch session.state {
        case .waiting where session.backgroundTasks > 1: "\(session.backgroundTasks) tasks"
        case .scheduled: session.state.label
        case .done: session.lastTurnDuration.map { "took \(Format.duration($0))" }
        default: nil
        }
    }

    /// How long it has been at it; for a session at rest, when that began.
    private var time: String {
        switch session.state {
        case .working:            Format.duration(now.timeIntervalSince(session.workingSince ?? session.updatedAt))
        case .needsYou, .waiting: Format.duration(now.timeIntervalSince(session.updatedAt))
        case .done, .failed, .scheduled, .idle: Format.ago(now.timeIntervalSince(session.updatedAt))
        }
    }
}
