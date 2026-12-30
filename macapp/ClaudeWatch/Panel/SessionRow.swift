import SwiftUI

/// One session in the list: the gem, then the chat, where it is and what runs it
/// on the left, and how long and how much on the right. Clicking it shows the
/// details, the arrow goes to the session, and the rest is in the menu. A session
/// that needs you also has the request and its buttons. `SessionSummary` draws the lines.
struct SessionRow: View {
    let context: AppContext
    let session: Session
    let now: Date

    @State private var isHovered = false
    private var needsYou: Bool { session.state == .needsYou }
    private var isPaused: Bool { session.isPausedByLimit && context.reachedLimit != nil }
    private var size: Preferences.RowSize { Preferences.shared.rowSize }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: showDetails) {
                SessionSummary(session: session, metrics: context.services.data.metrics(for: session.id), now: now,
                               size: size, isPaused: isPaused, isNearLimit: context.nearLimit != nil)
            }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint("Shows the details")
                .accessibilityAction(named: "Go to session") { context.jump(to: session) }
                // Beside the row's own button: one inside the other gets no clicks.
                .overlay(alignment: .topTrailing) {
                    JumpButton(app: session.environment.app, size: size) { context.jump(to: session) }
                }
            Group {
                if needsYou { RequestActions(context: context, session: session) }
                if let answer = context.sentAnswer(for: session.id) { SentLine(context: context, answer: answer) }
            }
            .padding(.leading, size.gem + size.gemGap)
        }
        .padding(.horizontal, Metrics.space12)
        .padding(.vertical, needsYou ? max(size.rowPadding, Metrics.space8) : size.rowPadding)
        .background(needsYou ? Palette.raised : isHovered ? Palette.field : .clear, in: .rect(cornerRadius: Metrics.cardCorner))
        .overlay {
            if needsYou { RoundedRectangle(cornerRadius: Metrics.cardCorner).strokeBorder(Palette.needsYouRing) }
        }
        .contentShape(.rect)
        .onHover { isHovered = $0 }
        .contextMenu { menu }
        .motion(value: isHovered)
        .motion(value: session.state)
        .padding(.bottom, needsYou ? Metrics.space6 : 0)
    }

    // MARK: - Actions

    private func showDetails() { context.route = .detail(sessionID: session.id) }

    @ViewBuilder
    private var menu: some View {
        Button("Go to session") { context.jump(to: session) }
        Button("Show details", action: showDetails)
        if let ask = context.asks(for: session.id).first {
            Button("Review request") { context.route = .review(askID: ask.id) }
        }
        Divider()
        Button("Show project in Finder", action: showFolder).disabled(session.cwd.isEmpty)
        Button("Copy project path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(session.cwd, forType: .string)
        }
        .disabled(session.cwd.isEmpty)
    }

    private func showFolder() {
        guard !session.cwd.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: session.cwd)])
    }
}

/// The arrow that goes to the chat, level with the time.
struct JumpButton: View {
    let app: String
    let size: Preferences.RowSize
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.up.forward")
                .font(.system(size: size == .compact ? 10 : 12, weight: .semibold))
                .foregroundStyle(isHovered ? Palette.text : Palette.muted)
                .frame(width: size.arrow, height: size.arrow)
                .background(isHovered ? Palette.buttonHover : size == .compact ? .clear : Palette.button,
                            in: .rect(cornerRadius: size == .compact ? 5 : Metrics.buttonCorner))
                .frame(height: size.head)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("Go to the chat in \(app)")
        .accessibilityLabel("Go to session")
    }
}

/// Project and branch. The branch gives way first, and goes altogether before
/// the project's name is cut.
struct SessionPlace: View {
    let session: Session
    /// How far a long branch may shrink. A short one keeps its own width.
    private var shortest: CGFloat? { session.branch.count > 7 ? 44 : nil }

    var body: some View {
        let project = HStack(spacing: Metrics.space4) {
            Image(systemName: "folder").font(.system(size: 10)).accessibilityHidden(true)
            Text(verbatim: session.projectName).truncationMode(.tail)
        }
        return ViewThatFits(in: .horizontal) {
            if !session.branch.isEmpty {
                HStack(spacing: Metrics.space8) {
                    project.fixedSize()
                    HStack(spacing: Metrics.space3) {
                        Icon(.branch, size: 11)
                        Text(verbatim: session.branch).truncationMode(.middle)
                            .frame(minWidth: shortest, idealWidth: shortest, alignment: .leading)
                    }
                }
            }
            project
        }
        .font(Typography.small)
        .foregroundStyle(Palette.muted)
        .help([session.cwd, session.branch].filter { !$0.isEmpty }.joined(separator: "\n"))
    }
}

/// The model, the permission mode, and an icon for the terminal or editor.
struct SessionOrigin: View {
    let session: Session
    let metrics: SessionMetrics?

    var body: some View {
        HStack(spacing: Metrics.space8) {
            if let model = metrics?.model { Text(verbatim: model).foregroundStyle(Palette.text).fixedSize() }
            if let mode = session.mode(metrics) { ModeTag(mode: mode) }
            SourceIcon(environment: session.environment)
        }
        .font(Typography.small)
    }
}

/// The permission mode. Red when Claude never asks at all.
struct ModeTag: View {
    let mode: PermissionMode

    var body: some View {
        Text(verbatim: mode.title)
            .font(Typography.badge)
            .foregroundStyle(mode == .bypass ? Palette.failedFill : Palette.muted)
            .padding(.horizontal, 5)
            .frame(height: 15)
            .background(Palette.button, in: .rect(cornerRadius: 4))
            .fixedSize()
            .help("Permission mode")
            .accessibilityLabel("\(mode.title) mode")
    }
}

/// Where the session runs. The name shows under the pointer.
private struct SourceIcon: View {
    let environment: Environment

    private var symbol: String {
        switch environment.kind {
        case .editorExtension: "puzzlepiece.extension"
        case .editorTerminal, .terminal: "terminal"
        case .desktop: "macwindow"
        case .remote: "cloud"
        }
    }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11))
            .foregroundStyle(Palette.muted)
            .help(environment.label)
            .accessibilityLabel(environment.label)
    }
}

/// One small pulse at the moment a session finishes.
struct DonePulse: ViewModifier {
    let doneAt: Date?
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.phaseAnimator([1.0, 1.25], trigger: doneAt) { view, scale in
            view.scaleEffect(reduceMotion || doneAt == nil ? 1 : scale)
        } animation: { _ in .easeInOut(duration: 0.15) }
    }
}

/// An answer given here: sent, and then confirmed once Claude Code used it.
private struct SentLine: View {
    let context: AppContext
    let answer: SentAnswer

    var body: some View {
        HStack(spacing: Metrics.space6) {
            if answer.confirmedAt != nil { Icon(.check, size: 12) }
            Text(answer.text)
            Text(context.services.permissions.summary(answer.ask))
                .font(Typography.code).foregroundStyle(Palette.muted).truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .font(Typography.small)
        .foregroundStyle(Palette.text)
        .lineLimit(1)
        .padding(.top, Metrics.space8)
        .accessibilityElement(children: .combine)
    }
}

/// The request of a session that needs you, and what can be done about it.
/// Allow is only offered here when the whole request is visible and nothing
/// about it is risky. Everything else goes through the review screen.
private struct RequestActions: View {
    let context: AppContext
    let session: Session
    private var isCompact: Bool { Preferences.shared.rowSize == .compact }

    var body: some View {
        let asks = context.asks(for: session.id)
        if let ask = asks.first {
            CodeBox(text: context.services.permissions.summary(ask)).padding(.top, isCompact ? Metrics.space6 : Metrics.space10)
            HStack(spacing: Metrics.space6) {
                if context.services.permissions.canAllowDirectly(ask) {
                    Button("Allow") { context.answer(ask, allow: true, from: .list) }.buttonStyle(.app(.primary))
                    deny(ask)
                    Button("Review") { context.route = .review(askID: ask.id) }.buttonStyle(.app)
                } else {
                    Button("Review") { context.route = .review(askID: ask.id) }.buttonStyle(.app(.primary))
                    deny(ask)
                }
                if asks.count > 1 {
                    Text("+\(asks.count - 1) more").font(Typography.small).foregroundStyle(Palette.muted)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, isCompact ? Metrics.space6 : Metrics.space8)
        } else if context.sentAnswer(for: session.id) == nil {
            Button("Answer in \(session.environment.app)") { context.jump(to: session) }
                .buttonStyle(.app(.primary))
                .padding(.top, Metrics.space8)
        }
    }

    private func deny(_ ask: PermissionAsk) -> some View {
        Button("Deny") { context.answer(ask, allow: false, from: .list) }.buttonStyle(.app)
    }
}
