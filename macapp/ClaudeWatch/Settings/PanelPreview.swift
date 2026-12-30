import Observation
import SwiftUI

/// Made-up sessions in the panel's own rows and footer, so every setting that
/// changes them shows here at once.
struct PanelPreview: View {
    @State private var sample = PanelSample()

    var body: some View {
        let size = Preferences.shared.rowSize
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                ForEach(sample.sessions) { session in
                    SessionSummary(session: session, metrics: sample.metrics(for: session.id), now: sample.now, size: size)
                        .overlay(alignment: .topTrailing) { JumpButton(app: session.environment.app, size: size) {} }
                        .padding(.horizontal, Metrics.space12)
                        .padding(.vertical, size.rowPadding)
                }
            }
            .padding(EdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10))
            PanelFooter(data: sample, limit: nil)
        }
        .frame(width: Metrics.panelWidth)
        .foregroundStyle(Palette.text)
        .background(Palette.panel)
        .clipShape(.rect(cornerRadius: Metrics.cardCorner))
        .overlay { RoundedRectangle(cornerRadius: Metrics.cardCorner).strokeBorder(Palette.line) }
        .frame(maxWidth: .infinity)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of the session list, \(size.title.lowercased())")
    }
}

@Observable
private final class PanelSample: SessionDataSource {
    let now = Date()
    let sessions: [Session]
    let limits: Limits?
    let tokensToday: Int? = 3_100_000
    let costToday: Double? = 7.42

    init() {
        let now = now
        func session(_ id: String, _ state: SessionState, _ name: String, _ project: String, _ branch: String,
                     _ seconds: TimeInterval) -> Session {
            let since = now.addingTimeInterval(-seconds)
            return Session(id: id, state: state, chatName: name, projectName: project, cwd: "", branch: branch, ownerPID: 0,
                           environment: Environment(label: "Terminal", isEditor: false, isRemote: false),
                           errorType: "", lastMessage: "", updatedAt: since, firstSeen: since, doneAt: nil,
                           workingSince: state == .working ? since : nil,
                           lastTurnDuration: state == .done ? 182 : nil, permissionMode: "auto")
        }
        sessions = [session("1", .working, "Refactor the parser", "api", "refactor/parser", 324),
                    session("2", .waiting, "Run the full test suite", "webapp", "main", 75),
                    session("3", .done, "Write the README", "scratch", "main", 190)]
        limits = Limits(fiveHour: RateLimit(window: .fiveHour, usedPercent: 64, resetsAt: now.addingTimeInterval(7140)),
                        weekly: RateLimit(window: .weekly, usedPercent: 38, resetsAt: now.addingTimeInterval(200_000)))
    }

    func metrics(for sessionID: String) -> SessionMetrics? {
        switch sessionID {
        case "1": SessionMetrics(model: "Opus 5.6", costUSD: 0.96, contextPercent: 48, inputTokens: 519_000)
        case "2": SessionMetrics(model: "Sonnet 5.6", costUSD: 0.38, contextPercent: 31, inputTokens: 204_000)
        default:  SessionMetrics(model: "Haiku 5.5", costUSD: 0.11, contextPercent: 12, inputTokens: 88_000)
        }
    }
    func detail(for sessionID: String) -> SessionDetail? { nil }
    func refresh() {}
    func start() {}
    func stop() {}
    func sessionsChanged(_ sessions: [Session]) {}
}
