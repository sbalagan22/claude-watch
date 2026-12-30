import Foundation
import WatchLink

/// The app's own models, in the form they travel to the phone.
@MainActor
enum PhoneState {
    static func make(_ context: AppContext, questions: [LinkQuestion], preferences: Preferences = .shared) -> LinkState {
        let data = context.services.data, permissions = context.services.permissions
        let isLimited = context.reachedLimit != nil
        let snapshot = context.model.snapshot
        return LinkState(
            sessions: snapshot.sessions.map { session($0, metrics: data.metrics(for: $0.id), isLimited: isLimited) },
            asks: permissions.pending.map { ask in
                LinkAsk(id: ask.id, sessionID: ask.sessionID, title: title(ask), summary: String(permissions.summary(ask).prefix(300)),
                        receivedAt: ask.receivedAt, isRisky: ask.isRisky)
            },
            questions: questions,
            limits: data.limits.map(limits) ?? context.reachedLimit.map { limits(Limits(blockedBy: $0)) },
            tokensToday: data.tokensToday,
            costToday: preferences.showCost ? data.costToday : nil,
            macAlerts: LinkMacAlerts(needsYou: preferences.notifyNeedsYou, done: preferences.notifyDone,
                                     failed: preferences.notifyFailed, limit: preferences.notifyLimit),
            problem: snapshot.isUnreadable ? "Claude Watch on your Mac can’t read its sessions folder."
                : snapshot.sessions.isEmpty && !HookInstaller.isInstalled ? "Claude Watch on your Mac isn’t connected to Claude Code yet." : nil)
    }

    static func session(_ session: Session, metrics: SessionMetrics?, isLimited: Bool) -> LinkSession {
        let source: LinkSession.Source = switch session.environment.kind {
        case .editorExtension: .editorExtension
        case .editorTerminal: .editorTerminal
        case .terminal: .terminal
        case .desktop: .desktop
        case .remote: .remote
        }
        return LinkSession(
            id: session.id, name: session.displayName, project: session.projectName, branch: session.branch,
            state: session.state, stateText: session.stateText, source: source, sourceName: session.environment.label,
            mode: session.mode(metrics)?.title, model: metrics?.model, contextPercent: metrics?.contextPercent,
            tokens: metrics?.tokens, costUSD: Preferences.shared.showCost ? metrics?.costUSD : nil,
            updatedAt: session.updatedAt, workingSince: session.workingSince, lastTurnDuration: session.lastTurnDuration,
            backgroundTasks: session.backgroundTasks, isPaused: isLimited && session.isPausedByLimit,
            failure: session.state == .failed ? Format.failure(session.errorType) : nil,
            cannotSend: SessionInbox.obstacle(session))
    }

    static func limits(_ limits: Limits) -> LinkLimits {
        func link(_ limit: RateLimit?) -> LinkLimit? {
            limit.map { LinkLimit(usedPercent: $0.usedPercent, resetsAt: $0.resetsAt, seenAt: $0.seenAt) }
        }
        let reached = limits.reached(at: Date())
        return LinkLimits(fiveHour: link(reached?.window == .fiveHour ? reached : limits.fiveHour),
                          weekly: link(reached?.window == .weekly ? reached : limits.weekly),
                          reached: reached.map { $0.window == .fiveHour ? .fiveHour : .weekly })
    }

    static func review(_ ask: PermissionAsk, content: ReviewContent) -> LinkReview {
        LinkReview(askID: ask.id, tool: RiskRules.visible(ask.tool),
                   folder: RiskRules.visible((ask.cwd as NSString).abbreviatingWithTildeInPath),
                   lines: content.lines.map { line in
                       let kind: LinkReview.Kind = switch line.kind {
                       case .plain: .plain
                       case .added: .added
                       case .removed: .removed
                       case .note: .note
                       }
                       return .init(kind: kind, text: line.text)
                   },
                   warnings: ask.warnings.map { .init(title: $0.title, detail: $0.detail) })
    }

    static func title(_ ask: PermissionAsk) -> String {
        switch ask.tool {
        case "Bash": "Run this command?"
        case "Edit", "MultiEdit", "NotebookEdit": "Edit this file?"
        case "Write": "Write this file?"
        default: "Allow \(RiskRules.visible(ask.tool))?"
        }
    }

    static func usage(_ report: UsageReport, range: LinkRange, showsCost: Bool) -> LinkUsage {
        func bar(_ bar: UsageReport.Bar) -> LinkUsage.Bar { .init(start: bar.start, tokens: bar.tokens, costUSD: showsCost ? bar.costUSD : nil) }
        func share(_ share: UsageReport.Share) -> LinkUsage.Share {
            .init(id: share.id, name: share.name, tokens: share.tokens, costUSD: showsCost ? share.costUSD : nil)
        }
        return LinkUsage(range: range, tokens: report.tokens, costUSD: showsCost ? report.costUSD : nil,
                         unpricedModels: showsCost ? report.unpricedModels : [], change: report.change,
                         bars: report.bars.map(bar), days: report.days.map(bar),
                         projects: report.projects.map(share), models: report.models.map(share))
    }
}
