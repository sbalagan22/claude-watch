import SwiftUI

/// Everything about one session. Sections without data are left out.
struct SessionDetailView: View {
    let context: AppContext
    let sessionID: String

    private var data: any SessionDataSource { context.services.data }

    var body: some View {
        if let session = context.session(sessionID) {
            VStack(spacing: 0) {
                PanelHeader(onBack: { context.route = .sessions }) {
                    Button { context.jump(to: session) } label: { HStack(spacing: Metrics.space6) {
                            Text("Open in \(session.environment.app)")
                            Image(systemName: "arrow.up.forward").font(.system(size: 10, weight: .semibold))
                        } }
                        .buttonStyle(.app)
                }
                ScrollView {
                    // Once a second, for the running times.
                    TimelineView(.periodic(from: .now, by: 1)) { timeline in
                        content(session, now: timeline.date)
                    }
                    .padding(EdgeInsets(top: 4, leading: 16, bottom: 16, trailing: 16))
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            // Ends when the screen goes away.
            .task(id: sessionID) { await (data as? DataService)?.follow(sessionID) }
        } else {
            VStack(spacing: 0) {
                PanelHeader(onBack: { context.route = .sessions }) {}
                StateCard(icon: .noSessions, title: "Session ended", message: "Claude Code is no longer running here.")
            }
        }
    }

    private func content(_ session: Session, now: Date) -> some View {
        let metrics = data.metrics(for: sessionID), detail = data.detail(for: sessionID)
        return VStack(alignment: .leading, spacing: Metrics.space16) {
            heading(session, metrics, now: now)
            if session.state == .needsYou { request(session) }
            if session.state == .failed { problem(session) }
            if let prompt = detail?.prompt { lastPrompt(prompt) }
            if metrics?.contextPercent != nil || metrics?.contextTokens != nil { contextCard(metrics) }
            stats(metrics, detail, now: now)
            if let tasks = detail?.tasks, !tasks.isEmpty { taskList(tasks) }
            if let agents = detail?.subagents, !agents.isEmpty { subagentList(agents, now: now) }
            if let files = detail?.files, !files.isEmpty { fileList(files, in: session.cwd) }
            if let events = detail?.activity, !events.isEmpty { activityList(events, color: Palette.text(for: session.state)) }
        }
        .foregroundStyle(Palette.text)
        .font(Typography.body)
    }

    // MARK: - Heading

    private func heading(_ session: Session, _ metrics: SessionMetrics?, now: Date) -> some View {
        let time = session.workingSince.map { now.timeIntervalSince($0) } ?? session.lastTurnDuration
        return HStack(spacing: Metrics.space12) {
            MovingIcon(state: session.state.icon, size: 40, ground: Palette.panel,
                       tint: session.state == .working && context.nearLimit != nil ? Palette.warning : nil)
                .opacity([.waiting, .scheduled, .idle].contains(session.state) ? 0.65 : 1)
            VStack(alignment: .leading, spacing: Metrics.space4) {
                HStack(alignment: .firstTextBaseline, spacing: Metrics.space10) {
                    Text(verbatim: session.displayName).font(Typography.title).tracking(-0.25).lineLimit(2)
                    Spacer(minLength: 0)
                    if let time { Text(Format.duration(time)).font(Typography.rowTime).monospacedDigit().fixedSize() }
                }
                SessionPlace(session: session).lineLimit(1)
                HStack(spacing: Metrics.space8) {
                    SessionOrigin(session: session, metrics: metrics)
                    Spacer(minLength: 0)
                    Text(session.stateText).font(Typography.smallStrong)
                        .foregroundStyle(Palette.text(for: session.state)).fixedSize()
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Answering happens where the whole request can be read.
    private func request(_ session: Session) -> some View {
        let ask = context.asks(for: session.id).first
        return HStack(spacing: Metrics.space10) {
            Text("Claude is waiting for your answer")
            Spacer(minLength: 0)
            if let ask {
                Button("Review") { context.route = .review(askID: ask.id) }.buttonStyle(.app(.primary))
            } else {
                Button("Answer") { context.jump(to: session) }.buttonStyle(.app(.primary))
            }
        }
        .cardSurface()
    }

    private func problem(_ session: Session) -> some View {
        HStack(alignment: .top, spacing: Metrics.space8) {
            Icon(.warning, size: 14).padding(.top, 1)
            VStack(alignment: .leading, spacing: Metrics.space2) {
                Text(Format.failure(session.errorType))
                if !session.errorDetails.isEmpty {
                    Text(verbatim: session.errorDetails).font(Typography.small).foregroundStyle(Palette.muted)
                        .lineLimit(3).textSelection(.enabled)
                }
            }
        }
        .foregroundStyle(Palette.failedFill)
        .cardSurface()
        .accessibilityElement(children: .combine)
    }

    private func lastPrompt(_ prompt: String) -> some View {
        VStack(alignment: .leading, spacing: Metrics.space3) {
            Text("You asked").font(Typography.small).foregroundStyle(Palette.muted)
            Text(verbatim: prompt).lineLimit(2).textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Figures

    private func contextCard(_ metrics: SessionMetrics?) -> some View {
        let percent = metrics?.contextPercent, isHigh = (percent ?? 0) >= 85
        return VStack(alignment: .leading, spacing: Metrics.space8) {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.space6) {
                Text("Context").font(Typography.section)
                if let used = metrics?.contextTokens {
                    Text(TokenCount.short(used) + (metrics?.contextWindow.map { " of \(TokenCount.short($0))" } ?? " tokens"))
                        .font(Typography.small).foregroundStyle(Palette.muted)
                }
                Spacer(minLength: 0)
                Text(Format.percent(percent)).font(Typography.stat).counts(percent ?? 0)
                    .foregroundStyle(isHigh ? Palette.accentText : Palette.text)
            }
            .monospacedDigit()
            Meter(percent: percent, fill: isHigh ? Palette.accent : Palette.fill)
        }
        .cardSurface()
        .help("When it is full, Claude compacts the conversation")
        .accessibilityElement(children: .combine)
    }

    private func stats(_ metrics: SessionMetrics?, _ detail: SessionDetail?, now: Date) -> some View {
        VStack(spacing: Metrics.space12) {
            HStack(alignment: .top, spacing: Metrics.space12) {
                if Preferences.shared.showCost {
                    stat("Cost", Format.cost(metrics?.costUSD), "at API prices")
                }
                stat("Tokens", TokenCount.short(metrics?.tokens),
                     metrics?.inputTokens.map { "\(TokenCount.short($0)) in, \(TokenCount.short(metrics?.outputTokens)) out" })
                    .help("In counts everything Claude read, including what came from its cache.")
                stat("Started", detail?.startedAt.map { Format.time($0, now: now) } ?? Format.missing,
                     detail?.startedAt.map { Format.ago(now.timeIntervalSince($0)) })
            }
            Rectangle().fill(Palette.line).frame(height: Metrics.hairline)
            HStack(alignment: .top, spacing: Metrics.space12) {
                stat("Lines changed", metrics?.linesAdded.map { _ in "" } ?? Format.missing) {
                    if let added = metrics?.linesAdded { LineCounts(added: added, removed: metrics?.linesRemoved ?? 0) }
                }
                stat("Files changed", metrics?.filesChanged.map(String.init) ?? Format.missing)
                stat("Your prompts", detail.map { String($0.promptCount) } ?? Format.missing)
            }
        }
        .cardSurface()
    }

    private func stat(_ title: String, _ value: String, _ note: String? = nil,
                      @ViewBuilder figure: () -> some View = { EmptyView() }) -> some View {
        VStack(alignment: .leading, spacing: Metrics.space2) {
            Text(title).font(Typography.small).foregroundStyle(Palette.muted)
            HStack(spacing: 0) {
                if !value.isEmpty { Text(value) }
                figure()
            }
            .font(Typography.stat).monospacedDigit()
            if let note { Text(note).font(Typography.badge).foregroundStyle(Palette.off).monospacedDigit() }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Lists

    private static let shownRows = 6

    private func section(_ title: String, _ count: String? = nil, hidden: Int = 0,
                         @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Metrics.space6) {
            HStack(spacing: Metrics.space10) {
                Text(title).font(Typography.section)
                if let count { Text(count).font(Typography.secondary).foregroundStyle(Palette.muted) }
            }
            VStack(spacing: 0) { rows() }
            if hidden > 0 { Text("and \(hidden) more").font(Typography.small).foregroundStyle(Palette.off) }
        }
    }

    private func taskList(_ tasks: [SessionDetail.Task]) -> some View {
        section("Tasks", "\(tasks.count { $0.status == .done }) of \(tasks.count)") {
            ForEach(tasks) { task in
                let (icon, status): (UIIcon, String) = switch task.status {
                case .todo: (.todo, "To do")
                case .inProgress: (.inProgress, "In progress")
                case .done: (.check, "Done")
                }
                HStack(spacing: Metrics.space10) {
                    Icon(icon, size: 15)
                    Text(verbatim: task.title).lineLimit(2)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(task.status == .inProgress ? Palette.text : Palette.muted)
                .frame(minHeight: 26)
                .accessibilityElement(children: .combine)
                .accessibilityValue(status)
            }
        }
    }

    private func subagentList(_ agents: [SessionDetail.Subagent], now: Date) -> some View {
        // A long session can have dozens. The running ones and the latest matter.
        let latest = Set(agents.suffix(Self.shownRows).map(\.id))
        let shown = agents.filter { $0.endedAt == nil || latest.contains($0.id) }
        return section("Subagents", "\(agents.count)", hidden: agents.count - shown.count) {
            ForEach(shown) { agent in
                HStack(spacing: Metrics.space8) {
                    Icon(agent.endedAt == nil ? .inProgress : .check, size: 14)
                        .foregroundStyle(agent.endedAt == nil ? Palette.text : Palette.muted)
                    Text(verbatim: agent.name).font(Typography.code).lineLimit(1)
                    Spacer(minLength: Metrics.space8)
                    Text(Self.short((agent.endedAt ?? now).timeIntervalSince(agent.startedAt)))
                        .font(Typography.small).monospacedDigit().foregroundStyle(Palette.muted)
                }
                .padding(.leading, CGFloat(min(agent.depth, 4)) * 22)
                .frame(minHeight: 26)
                .accessibilityElement(children: .combine)
                .accessibilityValue(agent.endedAt == nil ? "Running" : "Finished")
            }
        }
    }

    private func fileList(_ files: [SessionDetail.File], in folder: String) -> some View {
        section("Files", "\(files.count)", hidden: max(0, files.count - Self.shownRows)) {
            ForEach(files.prefix(Self.shownRows)) { file in
                let inside = file.id.hasPrefix(folder + "/") ? String(file.id.dropFirst(folder.count + 1))
                    : (file.id as NSString).abbreviatingWithTildeInPath
                let parent = (inside as NSString).deletingLastPathComponent
                HStack(spacing: Metrics.space8) {
                    Image(systemName: "doc.text").font(.system(size: 11)).foregroundStyle(Palette.muted).frame(width: 15)
                        .accessibilityHidden(true)
                    Text(verbatim: (inside as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle).layoutPriority(1)
                    Text(verbatim: parent).font(Typography.small).foregroundStyle(Palette.off).lineLimit(1).truncationMode(.head)
                    Spacer(minLength: Metrics.space4)
                    // Nothing when only the name is known.
                    if file.added + file.removed > 0 {
                        LineCounts(added: file.added, removed: file.removed).font(Typography.small).fixedSize()
                    }
                }
                .frame(minHeight: 26)
                .help(file.id)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func activityList(_ events: [SessionDetail.Event], color: Color) -> some View {
        section("Activity") {
            ForEach(events) { event in
                HStack(spacing: Metrics.space10) {
                    Circle().fill(event.id == events.first?.id ? color : Palette.switchOff)
                        .frame(width: 7, height: 7).frame(width: 9, alignment: .leading)
                    Text(verbatim: event.text).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                    Text(event.date.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute().second()))
                        .font(Typography.small).monospacedDigit().foregroundStyle(Palette.muted)
                        .fixedSize()
                }
                .frame(minHeight: 26)
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// 48s, 2:14
    static func short(_ seconds: TimeInterval) -> String {
        seconds < 60 ? "\(max(0, Int(seconds)))s" : Format.duration(seconds)
    }
}

/// +96 −12
private struct LineCounts: View {
    let added: Int
    let removed: Int

    var body: some View {
        HStack(spacing: Metrics.space6) {
            Text("+\(added)").foregroundStyle(added > 0 ? Palette.ok : Palette.muted)
            Text("−\(removed)").foregroundStyle(removed > 0 ? Palette.failedFill : Palette.muted)
        }
        .monospacedDigit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(added) lines added, \(removed) removed")
    }
}
