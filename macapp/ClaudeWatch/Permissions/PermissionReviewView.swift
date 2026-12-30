import Combine
import SwiftUI

/// Frames 03 and 04: the full command or diff, with the answer buttons.
/// ⌘↩ and ⌘⌫ arrive through `AppContext.handleKey`.
struct PermissionReviewView: View {
    let context: AppContext
    let askID: String

    @State private var now = Date()
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var ask: PermissionAsk? { context.services.permissions.pending.first { $0.id == askID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelHeader(onBack: back) { EmptyView() }
            if let ask {
                // The request scrolls; the buttons stay.
                ScrollView { details(ask) }
                    .scrollBounceBehavior(.basedOnSize)
                buttons(ask)
            }
        }
        .onReceive(tick) { now = $0 }
        // Answered elsewhere, or withdrawn.
        .onChange(of: ask == nil, initial: true) { _, isGone in
            if isGone { back() }
        }
    }

    private func back() { context.route = .sessions }

    private func details(_ ask: PermissionAsk) -> some View {
        let center = context.services.permissions as? PermissionCenter
        let content = center?.content(for: ask) ?? ReviewContent(ask)
        let session = context.session(ask.sessionID)
        return VStack(alignment: .leading, spacing: Metrics.space12) {
            HStack(spacing: Metrics.space12) {
                Icon(IconState.needsYou, size: 34).foregroundStyle(IconState.needsYou.color)
                VStack(alignment: .leading, spacing: Metrics.space2) {
                    Text(title(ask)).font(Typography.title)
                    Text("\(RiskRules.visible(session?.displayName ?? "Session")) · waiting \(Format.duration(now.timeIntervalSince(ask.receivedAt)))")
                        .font(Typography.secondary).foregroundStyle(Palette.muted)
                        .lineLimit(1)
                }
            }

            if content.added + content.removed > 0 {
                HStack(spacing: Metrics.space6) {
                    Spacer()
                    Text("+\(content.added)").foregroundStyle(Palette.ok)
                    Text("−\(content.removed)").foregroundStyle(Palette.failed)
                }
                .font(Typography.code)
            }
            ReviewText(lines: content.lines)
                .clipShape(.rect(cornerRadius: Metrics.codeCorner))
                .overlay(RoundedRectangle(cornerRadius: Metrics.codeCorner).strokeBorder(Palette.line))

            ForEach(ask.warnings, id: \.title) { warning in
                HStack(alignment: .top, spacing: Metrics.space10) {
                    Icon(.warning)
                    VStack(alignment: .leading, spacing: Metrics.space2) {
                        Text(warning.title).font(Typography.buttonStrong)
                        Text(warning.detail).font(Typography.secondary).foregroundStyle(Palette.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .foregroundStyle(Palette.failed)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Metrics.space12)
                .background(Palette.failed.opacity(0.12), in: .rect(cornerRadius: Metrics.cardCorner))
                .overlay(RoundedRectangle(cornerRadius: Metrics.cardCorner).strokeBorder(Palette.failed.opacity(0.35)))
            }

            Grid(alignment: .leading, horizontalSpacing: Metrics.space18, verticalSpacing: Metrics.space6) {
                row("Tool", ask.tool)
                row("Runs in", (ask.cwd as NSString).abbreviatingWithTildeInPath)
                if let session, !session.branch.isEmpty { row("Branch", session.branch) }
                if let session { row("Terminal", session.environment.label) }
            }
            .font(Typography.secondary)
        }
        .padding(.horizontal, Metrics.space16)
        .padding(.bottom, Metrics.space12)
    }

    private func buttons(_ ask: PermissionAsk) -> some View {
        let isArmed = (context.services.permissions as? PermissionCenter)?.armed?.id == ask.id
        return VStack(spacing: Metrics.space8) {
            HStack(spacing: Metrics.space10) {
                Button("Deny  \(Preferences.shared.shortcut(.deny).display)") {
                    context.answer(ask, allow: false, from: .review)
                }
                .buttonStyle(.app(.normal, big: true))
                Button(isArmed ? "Click again to allow" : "Allow once  \(Preferences.shared.shortcut(.allow).display)") {
                    context.answer(ask, allow: true, from: .review)
                }
                .buttonStyle(.app(.primary, big: true))
            }
            if let session = context.session(ask.sessionID) {
                Button { context.jump(to: session) } label: {
                    IconLabel(icon: .terminal, text: "Answer in terminal")
                }
                .buttonStyle(.app(.ghost))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(Metrics.space12)
        .overlay(alignment: .top) { Palette.line.frame(height: Metrics.hairline) }
    }

    private func title(_ ask: PermissionAsk) -> String {
        switch ask.tool {
        case "Bash": "Run this command?"
        case "Edit", "MultiEdit", "NotebookEdit": "Edit this file?"
        case "Write": "Write this file?"
        default: "Allow \(RiskRules.visible(ask.tool))?"
        }
    }

    private func row(_ name: String, _ value: String) -> some View {
        GridRow {
            Text(name).foregroundStyle(Palette.muted)
            Text(RiskRules.visible(value)).lineLimit(2).truncationMode(.middle)
        }
    }
}
