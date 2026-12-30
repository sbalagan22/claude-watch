import SwiftUI
import WatchLink

enum Screen: Hashable { case chat(String), usage, settings }

/// The Mac's panel, as large as the phone: what is going on, the sessions, and
/// today's figures at the bottom.
struct HomeView: View {
    @Environment(PhoneModel.self) private var model
    @State private var query = ""
    @State private var path: [Screen] = []
    @State private var reviewing: LinkAsk?
    @State private var isPairing = false
    @FocusState private var isSearching: Bool
    @Namespace private var zoom

    /// One flat list, so a session that changes group slides there.
    private enum Item: Identifiable {
        case heading(String, Int), row(LinkSession, Int)
        var id: String {
            switch self {
            case .heading(let title, _): "group-\(title)"
            case .row(let session, _): session.id
            }
        }
    }

    private var items: [Item] {
        let found = query.isEmpty ? model.sessions : model.sessions.filter { $0.matches(query) }
        var items: [Item] = [], last: String?
        for session in found {
            let group = session.state.group
            if group != last { items.append(.heading(group, found.count { $0.state.group == group })) }
            last = group
            items.append(.row(session, items.count))
        }
        return items
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 0) {
                    if !isSearching { Hero { isPairing = true }.transition(.move(edge: .top).combined(with: .opacity)) }
                    // The line under the gem says it while it is only connecting.
                    if model.phase != .connecting { ConnectionBanner().padding(.bottom, 8) }
                    if let limits = model.state?.limits { LimitStrip(limits: limits) }
                    content
                }
                .padding(.horizontal, 12).padding(.bottom, 16)
                .animation(Motion.move, value: items.map(\.id))
                .animation(Motion.move, value: model.phase == .connected)
                .animation(Motion.move, value: isSearching)
            }
            .scrollIndicators(.never)
            .scrollDismissesKeyboard(.immediately)
            .refreshable { model.reconnect() }
            .safeAreaInset(edge: .top, spacing: 0) { header }
            .safeAreaInset(edge: .bottom, spacing: 0) { if !isSearching { Footer { path.append(.usage) } } }
            .background { Aura(color: model.mood.color, isAlive: model.isConnected) }
            .screen()
            .toolbarVisibility(.hidden, for: .navigationBar)
            .navigationDestination(for: Screen.self) { screen in
                switch screen {
                case .chat(let id): ChatView(id: id).navigationTransition(.zoom(sourceID: id, in: zoom))
                case .usage: UsageView()
                case .settings: SettingsView()
                }
            }
        }
        .sheet(isPresented: $isPairing) { PairView(isExtra: true) }
        .sheet(item: $reviewing) { ReviewView(ask: $0) }
        .onChange(of: model.requestedSession, initial: true) { _, id in
            guard let id else { return }
            reviewing = nil
            path = [.chat(id)]
            model.requestedSession = nil
        }
        // Felt as well as seen.
        .sensoryFeedback(trigger: model.mood) { old, new in
            switch (old, new) {
            case (_, .needsYou): .warning
            case (.working, .done): .success
            case (_, .failed): .error
            default: nil
            }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            HStack(spacing: 9) {
                Glyph("ui/search", size: 17)
                TextField("", text: $query, prompt: Text("Search sessions").foregroundStyle(Palette.muted))
                    .foregroundStyle(Palette.text).focused($isSearching).autocorrectionDisabled().submitLabel(.done)
                if !query.isEmpty || isSearching {
                    Button { query = ""; isSearching = false } label: { Image(systemName: "xmark.circle.fill") }.accessibilityLabel("End the search")
                }
            }
            .foregroundStyle(Palette.muted).padding(.horizontal, 13).frame(height: 44)
            .background(Palette.menu, in: .rect(cornerRadius: 12))
            bell
            button("ui/usage", "Usage") { path.append(.usage) }
            button("ui/settings", "Settings") { path.append(.settings) }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background { LinearGradient(colors: [Palette.panel, Palette.panel.opacity(0.85), .clear], startPoint: .top, endPoint: .bottom).ignoresSafeArea() }
    }

    /// Every notification on this iPhone, on or off.
    private var bell: some View {
        let settings = PhoneSettings.shared
        return Button { settings.alertsOn.toggle() } label: {
            Image(systemName: settings.alertsOn ? "bell" : "bell.slash.fill").font(.system(size: 18, weight: .medium))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(settings.alertsOn ? Palette.muted : Palette.warning)
                .frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .sensoryFeedback(.selection, trigger: settings.alertsOn)
        .accessibilityLabel("Notifications").accessibilityValue(settings.alertsOn ? "On" : "Off").accessibilityAddTraits(.isToggle)
    }

    private func button(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Glyph(icon, size: 21).foregroundStyle(Palette.muted).frame(width: 44, height: 44).contentShape(.rect) }
            .buttonStyle(PressStyle()).accessibilityLabel(label)
    }

    @ViewBuilder
    private var content: some View {
        if model.state == nil {
            if model.phase == .connecting { SkeletonRows() }
        } else if let problem = model.state?.problem, model.sessions.isEmpty {
            Message(icon: "still/failed", title: "Nothing to show", text: problem)
        } else if model.sessions.isEmpty {
            Message(icon: "still/no-sessions", title: "Nothing running", text: "Start Claude Code on your Mac and it shows up here.")
        } else if items.isEmpty {
            Message(icon: "still/no-sessions", title: "No matches", text: "No session has “\(query)” in its name, project, branch or app.")
        } else {
            ForEach(items) { item in
                switch item {
                case .heading(let title, let count):
                    HStack(spacing: 6) {
                        Text(title).foregroundStyle(Palette.muted)
                        Text("\(count)").foregroundStyle(Palette.off).monospacedDigit().counts(Double(count))
                        Spacer()
                    }
                    .font(.footnote.weight(.semibold)).padding(.horizontal, 10).padding(.top, 16).padding(.bottom, 4)
                    .accessibilityAddTraits(.isHeader)
                    .transition(.opacity)
                case .row(let session, let index):
                    SessionRow(session: session, open: { path.append(.chat(session.id)) }, review: { reviewing = $0 })
                        .matchedTransitionSource(id: session.id, in: zoom) { $0.background(Palette.panel).clipShape(.rect(cornerRadius: 16)) }
                        .entrance(index)
                        .transition(.asymmetric(insertion: .scale(scale: 0.94).combined(with: .opacity), removal: .opacity))
                }
            }
        }
    }
}

extension LinkAsk: @retroactive Identifiable {}

/// What matters most right now, over all sessions.
enum Mood: Equatable {
    case needsYou, failed, working, waiting, done, quiet
    var color: Color {
        switch self {
        case .needsYou, .done: Palette.accent
        case .failed: Palette.failed
        case .working: Palette.fill
        case .waiting, .quiet: Palette.off.opacity(0.6)
        }
    }
    var state: SessionState {
        switch self {
        case .needsYou: .needsYou
        case .failed: .failed
        case .working: .working
        case .waiting: .waiting
        case .done: .done
        case .quiet: .idle
        }
    }
}

extension PhoneModel {
    var mood: Mood {
        let states = Set(sessions.map(\.state))
        if states.contains(.needsYou) { return .needsYou }
        if states.contains(.working) { return .working }
        if states.contains(.failed) { return .failed }
        if states.contains(.done) { return .done }
        return states.contains(.waiting) ? .waiting : .quiet
    }
}

/// The big gem and one sentence.
private struct Hero: View {
    @Environment(PhoneModel.self) private var model
    let addMac: () -> Void

    var body: some View {
        let working = model.sessions.count { $0.state == .working }, needs = model.sessions.count { $0.state == .needsYou }
        HStack(spacing: 16) {
            StateGem(state: model.mood.state, isPaused: model.state?.limits?.reached != nil && model.mood == .failed, size: 58, ground: Palette.panel)
            VStack(alignment: .leading, spacing: 4) {
                Text(title(working, needs)).font(.title2.weight(.bold)).contentTransition(.numericText()).lineLimit(2).minimumScaleFactor(0.8)
                Menu {
                    Picker("Mac", selection: Binding(get: { model.mac?.phoneID }, set: { id in model.macs.first { $0.phoneID == id }.map(model.select) })) {
                        ForEach(model.macs, id: \.phoneID) { Label($0.name, systemImage: "laptopcomputer").tag(Optional($0.phoneID)) }
                    }
                    Button("Pair another Mac", systemImage: "plus", action: addMac)
                } label: {
                    HStack(spacing: 6) {
                        LiveDot(isOn: model.isConnected)
                        Text(line).lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
                    }
                    .font(.footnote).foregroundStyle(Palette.muted).frame(minHeight: 28).contentShape(.rect)
                }
                .accessibilityHint("Chooses the Mac")
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).padding(.top, 14).padding(.bottom, 12)
        .animation(Motion.move, value: title(working, needs))
        .sensoryFeedback(.selection, trigger: model.mac?.phoneID)
    }

    private var line: String {
        let name = model.mac?.name ?? "your Mac"
        return model.isConnected ? "Live from \(name)" : model.phase == .connecting ? "Connecting to \(name)" : "\(name) isn’t connected"
    }

    private func title(_ working: Int, _ needs: Int) -> String {
        if model.state == nil { return "Claude Watch" }
        if needs > 0 { return needs == 1 ? "Claude needs you" : "\(needs) sessions need you" }
        if working > 0 { return working == 1 ? "Claude is working" : "\(working) sessions working" }
        return switch model.mood {
        case .failed: "Something failed"
        case .done: "All done"
        case .waiting: "Waiting"
        default: "All quiet"
        }
    }
}

private struct LiveDot: View {
    let isOn: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Circle().fill(isOn ? Palette.ok : Palette.off).frame(width: 7, height: 7)
            .background {
                if isOn, !reduceMotion {
                    TimelineView(.animation(minimumInterval: 1 / 30)) { time in
                        let at = time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.8) / 1.8
                        Circle().fill(Palette.ok.opacity(0.5 * (1 - at))).scaleEffect(1 + 1.8 * at)
                    }
                }
            }
    }
}

private struct SkeletonRows: View {
    var body: some View {
        VStack(spacing: 26) {
            ForEach(0..<4, id: \.self) { index in
                HStack(spacing: 14) {
                    GemShape().fill(Palette.skeleton).frame(width: 38, height: 38)
                    VStack(alignment: .leading, spacing: 9) {
                        Capsule().fill(Palette.skeleton).frame(width: [170, 130, 190, 150][index], height: 12)
                        Capsule().fill(Palette.skeleton).frame(width: [110, 150, 90, 120][index], height: 9)
                    }
                    Spacer()
                }
            }
        }
        .modifier(Shimmer(strength: 0.12)).padding(.horizontal, 10).padding(.top, 26).accessibilityLabel("Loading")
    }
}

/// From 90% of a limit on, and when it is reached.
private struct LimitStrip: View {
    let limits: LinkLimits

    var body: some View {
        if let window = limits.reached {
            let limit = window == .weekly ? limits.weekly : limits.fiveHour
            strip("\(window.title) limit reached", limit?.resetsAt.map { "Back at \(Format.time($0))" }, Palette.failedFill)
        } else if let near = [(LinkLimits.Window.fiveHour, limits.fiveHour), (.weekly, limits.weekly)].first(where: { ($0.1?.usedPercent ?? 0) >= 90 }) {
            strip("\(Format.percent(near.1?.usedPercent)) of your \(near.0.title.lowercased()) limit used", near.1?.resetsAt.map { "Resets \(Format.time($0))" }, Palette.warning)
        }
    }

    private func strip(_ text: String, _ note: String?, _ color: Color) -> some View {
        HStack {
            Text(text).fontWeight(.semibold).foregroundStyle(color)
            Spacer(minLength: 8)
            if let note { Text(note).foregroundStyle(Palette.muted) }
        }
        .font(.footnote).monospacedDigit().padding(.horizontal, 12).frame(minHeight: 40)
        .background(color.opacity(0.1), in: .rect(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }
}

/// The gem, then the chat, where it is and what runs it; how long and how much
/// on the right. The same three lines as on the Mac.
struct SessionRow: View {
    @Environment(PhoneModel.self) private var model
    let session: LinkSession
    let open: () -> Void
    let review: (LinkAsk) -> Void

    private var ask: LinkAsk? { model.state?.asks.first { $0.sessionID == session.id } }
    private var question: LinkQuestion? { model.state?.questions.first { $0.sessionID == session.id } }
    private var needsYou: Bool { session.state == .needsYou }
    private var isNearLimit: Bool {
        [model.state?.limits?.fiveHour, model.state?.limits?.weekly].contains { ($0?.usedPercent ?? 0) >= 90 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: open) { summary }.buttonStyle(PressStyle())
            if needsYou { request.padding(.leading, 52).padding(.top, 10) }
        }
        .padding(.horizontal, 10).padding(.vertical, 12)
        .background(needsYou ? Palette.raised : .clear, in: .rect(cornerRadius: 16))
        .overlay { if needsYou { RoundedRectangle(cornerRadius: 16).strokeBorder(Palette.needsYouRing) } }
        .animation(Motion.move, value: session.state)
        .padding(.bottom, needsYou ? 6 : 0)
    }

    private var summary: some View {
        HStack(alignment: .top, spacing: 14) {
            StateGem(state: session.state, isPaused: session.isPaused, isNearLimit: isNearLimit, ground: needsYou ? Palette.raised : Palette.panel)
                .padding(.top, 3)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(session.name).font(.body.weight(.semibold)).lineLimit(1)
                        place
                    }
                    Spacer(minLength: 0)
                    TimelineView(.periodic(from: .now, by: 1)) { SessionClock(session: session, now: $0.date) }
                }
                HStack(spacing: 8) {
                    if let model = session.model { Text(model).foregroundStyle(Palette.text).fixedSize() }
                    if let mode = session.mode { ModeTag(mode: mode) }
                    Image(systemName: symbol).foregroundStyle(Palette.muted).accessibilityLabel(session.sourceName)
                    Spacer(minLength: 0)
                    if let cost = session.costUSD { Text(Format.cost(cost)).counts(cost) }
                    if let tokens = session.tokens { Text(TokenCount.short(tokens)).counts(Double(tokens)).accessibilityLabel("\(TokenCount.short(tokens)) tokens") }
                    if let percent = session.contextPercent {
                        HStack(spacing: 4) {
                            ContextRing(percent: percent)
                            Text(Format.percent(percent)).foregroundStyle(Palette.text).counts(percent)
                        }
                        .accessibilityElement(children: .ignore).accessibilityLabel("Context \(Format.percent(percent)) used")
                    }
                }
                .font(.caption).monospacedDigit().foregroundStyle(Palette.muted).lineLimit(1)
                if session.state == .failed, let failure = session.failure {
                    Text(failure).font(.footnote).foregroundStyle(Palette.failedFill).lineLimit(2).padding(.top, 2)
                }
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the chat")
    }

    private var place: some View {
        HStack(spacing: 4) {
            Image(systemName: "folder").imageScale(.small).accessibilityHidden(true)
            Text(session.project).layoutPriority(1)
            if !session.branch.isEmpty { Glyph("ui/branch", size: 12).padding(.leading, 5); Text(session.branch).truncationMode(.middle) }
        }
        .font(.footnote).foregroundStyle(Palette.muted).lineLimit(1)
    }

    @ViewBuilder
    private var request: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let ask {
                Text(ask.summary).font(.footnote.monospaced()).lineLimit(3)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.code, in: .rect(cornerRadius: 10))
                HStack(spacing: 8) {
                    Button("Review") { review(ask) }.buttonStyle(.kit(.primary))
                    Button("Deny") { model.deny(ask) }.buttonStyle(.kit()).disabled(!model.isConnected)
                }
            } else if let question {
                Text(question.items.first?.text ?? "").font(.subheadline).lineLimit(3)
                Button(question.canAnswer ? "Answer" : "Show", action: open).buttonStyle(.kit(.primary))
            } else {
                Button("Show", action: open).buttonStyle(.kit(.primary))
            }
        }
    }

    private var symbol: String {
        switch session.source {
        case .editorExtension: "puzzlepiece.extension"
        case .editorTerminal, .terminal: "terminal"
        case .desktop: "macwindow"
        case .remote: "cloud"
        }
    }
}

struct ModeTag: View {
    let mode: String
    var body: some View {
        Text(mode).font(.caption2.weight(.medium)).foregroundStyle(mode == "Bypass" ? Palette.failedFill : Palette.muted)
            .padding(.horizontal, 6).padding(.vertical, 2).background(Palette.button, in: .rect(cornerRadius: 5)).fixedSize()
            .accessibilityLabel("\(mode) mode")
    }
}

struct SessionClock: View {
    let session: LinkSession
    let now: Date
    var isSmall = false

    var body: some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(time).font(isSmall ? .subheadline.weight(.semibold) : isRunning && note == nil ? .title.weight(.bold) : .body.weight(.semibold))
                .foregroundStyle(isRunning ? Palette.text : Palette.muted)
                .contentTransition(.numericText()).animation(Motion.quick, value: time)
            if let note, !isSmall { Text(note).font(.caption).foregroundStyle(session.isPaused ? Palette.failed : Palette.muted) }
        }
        .monospacedDigit().fixedSize()
    }
    private var isRunning: Bool { [.working, .needsYou, .waiting].contains(session.state) }
    private var time: String {
        switch session.state {
        case .working: Format.duration(now.timeIntervalSince(session.workingSince ?? session.updatedAt))
        case .needsYou, .waiting: Format.duration(now.timeIntervalSince(session.updatedAt))
        case .done, .failed, .scheduled, .idle: Format.ago(now.timeIntervalSince(session.updatedAt))
        }
    }
    private var note: String? {
        if session.isPaused { return "Paused" }
        return switch session.state {
        case .waiting where session.backgroundTasks > 1: "\(session.backgroundTasks) tasks"
        case .scheduled: "Scheduled"
        case .done: session.lastTurnDuration.map { "took \(Format.duration($0))" }
        default: nil
        }
    }
}

/// Today's tokens and the two limits, always in reach.
private struct Footer: View {
    @Environment(PhoneModel.self) private var model
    let open: () -> Void

    var body: some View {
        if let state = model.state {
            Button(action: open) {
                HStack(spacing: 18) {
                    if let tokens = state.tokensToday {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Today").foregroundStyle(Palette.muted)
                            Text(TokenCount.short(tokens)).font(.headline).counts(Double(tokens))
                        }
                        .fixedSize()
                    }
                    if state.limits?.fiveHour == nil, state.limits?.weekly == nil {
                        Text("Limits show after Claude reports them").foregroundStyle(Palette.muted).frame(maxWidth: .infinity, alignment: .trailing)
                    } else {
                        gauge("5h", state.limits?.fiveHour, state.limits?.reached == .fiveHour)
                        gauge("Week", state.limits?.weekly, state.limits?.reached == .weekly)
                    }
                }
                .font(.caption).monospacedDigit().lineLimit(1)
                .padding(.horizontal, 20).padding(.vertical, 12).contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .background { Palette.footer.ignoresSafeArea() }
            .overlay(alignment: .top) { Palette.line.frame(height: 1) }
            .accessibilityHint("Opens usage")
        }
    }

    private func gauge(_ name: String, _ limit: LinkLimit?, _ isReached: Bool) -> some View {
        let percent = isReached ? max(limit?.usedPercent ?? 100, 100) : limit?.usedPercent
        let alarm: Color? = isReached ? Palette.failedFill : (percent ?? 0) >= 90 ? Palette.warning : nil
        return VStack(spacing: 8) {
            HStack(spacing: 5) {
                Text(name).foregroundStyle(Palette.muted)
                Text(Format.percent(percent)).fontWeight(.semibold).foregroundStyle(alarm ?? Palette.text).counts(percent ?? 0)
                Spacer(minLength: 0)
                if let reset = limit?.resetsAt, reset > Date() { Text(Format.remaining(reset.timeIntervalSinceNow)).foregroundStyle(Palette.muted).minimumScaleFactor(0.8) }
            }
            Bar(percent: percent, fill: alarm ?? Palette.fill)
        }
        .accessibilityElement(children: .combine)
    }
}
