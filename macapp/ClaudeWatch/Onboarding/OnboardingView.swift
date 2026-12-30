import AppKit
import SwiftUI

/// The four setup screens. Nothing is written to Claude Code's settings until
/// the change has been shown and "Install hooks" is clicked.
struct OnboardingView: View {
    enum Step: Int, CaseIterable { case welcome, connect, permissions, first }

    let context: AppContext
    @State private var step: Step
    @State private var plan: HookPlan?
    @State private var problem: String?
    @State private var isInstalling = false
    @State private var showsLines = false
    @State private var notifications: SystemNotifications.Access = .notAsked
    @State private var automation: AutomationAccess.Status = .notAsked
    @State private var copied = false

    /// Someone who has been here before only needs the hooks.
    init(context: AppContext, step: Step? = nil, plan: HookPlan? = nil) {
        self.context = context
        _step = State(initialValue: step ?? (Preferences.shared.hasSeenOnboarding ? .connect : .welcome))
        _plan = State(initialValue: plan)
    }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch step {
                case .welcome:     welcome
                case .connect:     connect
                case .permissions: permissions
                case .first:       first
                }
            }
            .padding(.top, 40).padding(.horizontal, 44)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            footer
        }
        .frame(width: 772, height: 552)
        .closesWithKeyboard(escape: false)
        .ignoresSafeArea()
        .task { if plan == nil { await reload() } }
        .task(id: step) { await refreshAccess() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refreshAccess() }
        }
        .onDisappear { Preferences.shared.hasSeenOnboarding = true }
    }

    // MARK: - 1

    private var welcome: some View {
        VStack(spacing: 0) {
            BrandMark(size: 136).frame(height: 116)
            Text("Is Claude done yet?").font(.system(size: 34, weight: .semibold)).kerning(-1.2)
                .foregroundStyle(Palette.text).padding(.top, 18).accessibilityAddTraits(.isHeader)
            Text("You’ll know from the menu bar. Tap\na state to see what it looks like.").modifier(Lead(size: 15))
            StateDemo().frame(width: 480).padding(.top, 22)
        }
    }

    // MARK: - 2

    private var connect: some View {
        HStack(spacing: 36) {
            VStack(alignment: .leading, spacing: 0) {
                heading("Connect to\nClaude Code")
                Text(connectLead).modifier(Lead(alignment: .leading))
                VStack(alignment: .leading, spacing: 12) {
                    if plan?.fileExists != false { CheckLine(text: "Your settings are backed up first") }
                    CheckLine(text: "Your existing hooks stay untouched")
                    CheckLine(text: "Remove them any time in Settings")
                }
                .padding(.top, 22)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            changes.frame(width: 372)
        }
    }

    private var connectLead: String {
        guard let plan else { return "Small hooks tell Claude Watch when a session starts, stops or needs you." }
        let count = NumberFormatter.localizedString(from: plan.total as NSNumber, number: .spellOut).capitalized
        return "\(count) small hooks tell Claude Watch when a session starts, stops or needs you."
    }

    private var changes: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(Paths.claudeSettingsDisplay).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(changesTitle).fontWeight(.semibold).foregroundStyle(plan?.isInstalled == true ? Palette.ok : Palette.accentText)
            }
            .padding(.horizontal, 14).frame(height: 37)
            Palette.line.frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: showsLines ? 0 : 14) {
                    if let problem {
                        Text(problem).foregroundStyle(Palette.failedFill).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    } else if let plan {
                        if plan.isInstalled {
                            Text("Everything is in place. There is nothing to change.").foregroundStyle(Palette.muted)
                        } else if showsLines {
                            ForEach(Array(plan.lines.enumerated()), id: \.offset) { _, line in
                                Text("\(line.mark.rawValue) \(line.text)").foregroundStyle(color(line.mark))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .textSelection(.enabled)
                        } else {
                            ForEach(plan.groups, id: \.title) { group in
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(group.title).foregroundStyle(Palette.muted)
                                    ForEach(rows(group.changes), id: \.self) { Text($0).foregroundStyle(Palette.added) }
                                }
                            }
                        }
                    } else {
                        Text("Reading your settings…").foregroundStyle(Palette.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
            .frame(height: 262)
            .scrollBounceBehavior(.basedOnSize)
            if plan?.isInstalled == false, problem == nil {
                Palette.line.frame(height: 1)
                Button(showsLines ? "Show the summary" : "Show the exact lines") { showsLines.toggle() }
                    .buttonStyle(.app(.ghost)).padding(6)
            }
        }
        .font(.system(size: 12, design: .monospaced))
        .kitSurface(Palette.code)
    }

    private var changesTitle: String {
        guard problem == nil else { return "Not changed" }
        guard let plan else { return "" }
        if plan.isInstalled { return "Installed" }
        return plan.changes.allSatisfy { $0.kind == .add && $0.isHook }
            ? "\(plan.changes.count) hooks to add" : "\(plan.changes.count) changes"
    }

    private func color(_ mark: HookPlan.Line.Mark) -> Color {
        switch mark {
        case .same:    Palette.muted
        case .added:   Palette.added
        case .removed: Palette.failedFill
        }
    }

    /// "+ SessionStart  SessionEnd", as many as fit on a line.
    private func rows(_ changes: [HookPlan.Change]) -> [String] {
        var rows: [String] = []
        for (kind, sign) in [(HookPlan.Kind.add, "+"), (.update, "~"), (.remove, "-")] {
            var row = ""
            for change in changes where change.kind == kind {
                if row.count + change.event.count > 42 { rows.append(row); row = "" }
                row = row.isEmpty ? "\(sign) \(change.event)" : "\(row)  \(change.event)"
            }
            if !row.isEmpty { rows.append(row) }
        }
        return rows
    }

    // MARK: - 3

    private var permissions: some View {
        VStack(spacing: 0) {
            heading("Two permissions, both optional")
            Text("macOS asks you to confirm each one.").modifier(Lead())
            HStack(spacing: 14) {
                card(.notifications, "Notifications", "Get a banner when Claude needs you, finishes or fails, even with the panel closed.",
                     notifications == .denied ? "Open System Settings" : "Allow notifications", isAllowed: notifications == .allowed) {
                    Task { notifications = await SystemNotifications.shared.request() }
                }
                card(.terminal, "Automation", automation.note ?? "Jump straight to the right terminal tab. Without it, only the app comes forward.",
                     automation == .denied ? "Open System Settings" : "Allow automation", isAllowed: automation == .allowed) {
                    Task { automation = await AutomationAccess.request() }
                }
            }
            .padding(.top, 26)
        }
    }

    private func card(_ icon: UIIcon, _ title: String, _ text: String, _ button: String, isAllowed: Bool,
                      action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Icon(icon, size: 20).foregroundStyle(Palette.accentText)
                .frame(width: 40, height: 40).background(Palette.skeleton, in: .rect(cornerRadius: 10))
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.text).padding(.top, 10)
            Text(text).font(.system(size: 13)).lineSpacing(4).foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true).frame(minHeight: 58, alignment: .top)
            Button(isAllowed ? "✓ Allowed" : button, action: action)
                .buttonStyle(.app(isAllowed ? .ghost : .normal, big: true)).disabled(isAllowed)
                .accessibilityLabel(isAllowed ? "\(title) allowed" : button)
                .padding(.top, 8)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .kitSurface(Palette.card, radius: 14, line: isAllowed ? Palette.ok.opacity(0.4) : Palette.line)
    }

    // MARK: - 4

    private var first: some View {
        let session = context.sessions.first
        return VStack(spacing: 0) {
            Group {
                if session == nil { Icon(.noSessions, size: 72).foregroundStyle(Palette.off) }
                else { MovingIcon(state: .doneUnseen, size: 72) }
            }
            heading(session == nil ? "Start your first session" : "You’re connected").padding(.top, 20)
            Text(session == nil ? "Run this in any terminal. The gem\nwakes up when Claude does."
                                : "Claude Watch sees your session.\nYou can close this window.").modifier(Lead())
            HStack(spacing: 10) {
                if let session {
                    Icon(session.state == .working ? .working : .idle, size: 20).foregroundStyle(Palette.text)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(session.displayName).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.text).lineLimit(1)
                        Text("\(session.projectName) · \(session.environment.label)").kitSub().lineLimit(1)
                    }
                    Spacer()
                    Text(session.state.label).font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.text(for: session.state)).padding(.trailing, 8)
                } else {
                    Text("\(Text("$ ").foregroundStyle(Palette.muted))claude").font(.system(size: 14, design: .monospaced))
                        .foregroundStyle(Palette.text).accessibilityLabel("Command: claude")
                    Spacer()
                    Button(copied ? "Copied, listening…" : "Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("claude", forType: .string)
                        copied = true
                    }
                    .buttonStyle(.app)
                }
            }
            .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 8)
            .frame(width: 420).frame(minHeight: 52)
            .kitSurface(Palette.well)
            .padding(.top, 24)
            HStack(spacing: 6) {
                Text("Open the panel from anywhere with").font(.system(size: 13)).foregroundStyle(Palette.muted)
                KeyCaps(keys: Preferences.shared.shortcut(.openPanel).symbols, spoken: Preferences.shared.shortcut(.openPanel).spoken)
            }
            .accessibilityElement(children: .combine)
            .padding(.top, 18)
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                ForEach(Step.allCases, id: \.self) { item in
                    Capsule()
                        .fill(item == step ? Palette.accent : item.rawValue < step.rawValue ? Palette.heat[2] : Palette.ringTrack)
                        .frame(width: item == step ? 22 : 6, height: 6)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Step \(step.rawValue + 1) of \(Step.allCases.count)")
            Spacer()
            if step != .welcome {
                Button { move(-1) } label: { WindowButtonLabel("Back") }.windowButton(.ghost).keyboardShortcut("[", modifiers: .command)
            }
            Button(action: next) { WindowButtonLabel(nextTitle) }
                .windowButton(isSkip ? .normal : .primary)
                .keyboardShortcut(.defaultAction)
                .disabled(isInstalling || (step == .connect && plan == nil && problem == nil))
        }
        .padding(.horizontal, 24).frame(height: 72)
    }

    private var needsInstall: Bool { step == .connect && plan?.isInstalled != true }
    private var isSkip: Bool { step == .permissions && notifications != .allowed && automation != .allowed }
    private var nextTitle: String {
        switch step {
        case .welcome:     "Set up"
        case .connect:     problem != nil ? "Try again" : needsInstall ? "Install hooks" : "Continue"
        case .permissions: isSkip ? "Skip for now" : "Continue"
        case .first:       "Open Claude Watch"
        }
    }

    private func next() {
        if step == .first {
            context.windows.close(.onboarding)
            context.actions.openPanel(.sessions)
        } else if needsInstall {
            install()
        } else {
            move(1)
        }
    }

    private func move(_ by: Int) { step = Step(rawValue: step.rawValue + by) ?? step }

    private func install() {
        guard let shown = plan, problem == nil else { Task { await reload() }; return }
        isInstalling = true
        Task {
            let failure = await Task.detached { () -> String? in
                do {
                    let installer = HookInstaller.current()
                    // The file may have changed since it was shown. Then show
                    // the new change instead of making one nobody saw.
                    if try HookPlan.make(installer) == shown { try installer.install() }
                    return nil
                } catch { return error.localizedDescription }
            }.value
            await reload()
            if let failure { problem = failure }
            context.actions.hooksChanged()
            isInstalling = false
        }
    }

    private func reload() async {
        let result = await Task.detached { Result { try HookPlan.make(.current()) } }.value
        switch result {
        case .success(let new): plan = new; problem = nil
        case .failure(let error): plan = nil; problem = error.localizedDescription
        }
    }

    private func refreshAccess() async {
        guard step == .permissions else { return }
        notifications = await SystemNotifications.shared.access()
        automation = await AutomationAccess.status()
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.system(size: 27, weight: .semibold)).kerning(-0.8).foregroundStyle(Palette.text)
            .accessibilityAddTraits(.isHeader)
    }

    private struct Lead: ViewModifier {
        var size: CGFloat = 14.5
        var alignment: TextAlignment = .center
        func body(content: Content) -> some View {
            content.font(.system(size: size)).lineSpacing(4).foregroundStyle(Palette.muted)
                .multilineTextAlignment(alignment).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
        }
    }
}
