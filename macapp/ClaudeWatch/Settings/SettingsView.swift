import SwiftUI

enum SettingsTab: String, CaseIterable {
    case general, notifications, appearance, shortcuts, integrations, iPhone

    var title: String { self == .iPhone ? "iPhone" : rawValue.capitalized }
    var icon: UIIcon {
        switch self {
        case .general:       .settings
        case .notifications: .notifications
        case .appearance:    .appearance
        case .shortcuts:     .shortcuts
        case .integrations:  .integrations
        case .iPhone:        .phone
        }
    }
}

struct SettingsView: View {
    let context: AppContext
    @State var tab: SettingsTab = .general

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(tab.title).font(.system(size: 22, weight: .bold)).kerning(-0.44).foregroundStyle(Palette.text)
                        .padding(.bottom, 4).accessibilityAddTraits(.isHeader)
                    switch tab {
                    case .general:       GeneralSettings()
                    case .notifications: NotificationSettings()
                    case .appearance:    AppearanceSettings(sounds: context.sounds)
                    case .shortcuts:     ShortcutSettings(shortcuts: context.services.shortcuts as? GlobalShortcuts)
                    case .integrations:  IntegrationSettings(context: context)
                    case .iPhone:        PhoneSettings(phone: context.services.phone)
                    }
                }
                .padding(.horizontal, 28).padding(.vertical, 22)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(width: 772, height: 552)
        .closesWithKeyboard()
        .ignoresSafeArea()
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(SettingsTab.allCases.enumerated()), id: \.element) { index, item in
                Button { tab = item } label: {
                    HStack(spacing: 10) {
                        Icon(item.icon)
                        Text(item.title).font(.system(size: 13))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(item == tab ? Palette.text : Palette.muted)
                    .padding(.horizontal, 10).frame(height: 34)
                    .background(item == tab ? Palette.track : .clear, in: .rect(cornerRadius: 8))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                .accessibilityAddTraits(item == tab ? .isSelected : [])
            }
            Spacer()
            Button {
                context.windows.close(.settings)
                context.actions.openPanel(.sessions)
            } label: {
                HStack(spacing: 6) { Icon(.back, size: 12); Text("Back to panel") }
            }
            .buttonStyle(.app(.ghost))
            .padding(.bottom, 12)
        }
        .padding(.top, 48).padding(.horizontal, 10)
        .frame(width: 208)
        .frame(maxHeight: .infinity)
        .background(Palette.footer)
        .overlay(alignment: .trailing) { Palette.line.frame(width: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings sections")
    }
}

/// A line under a card, for something that went wrong.
struct SettingsProblem: View {
    let text: String?
    var body: some View {
        if let text {
            HStack(alignment: .top, spacing: 8) {
                Icon(.warning, size: 14)
                Text(text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            .foregroundStyle(Palette.failedFill)
            .padding(.horizontal, 4)
            .accessibilityElement(children: .combine)
        }
    }
}

struct GeneralSettings: View {
    @Bindable private var preferences = Preferences.shared
    @State private var launches = LaunchAtLogin.isEnabled
    @State private var problem: String?

    var body: some View {
        KitCard {
            KitToggleRow(title: "Launch at login", isFirst: true, isOn: Binding(get: { launches }, set: {
                LaunchAtLogin.set($0)
                // What the system says, not what was asked for.
                launches = LaunchAtLogin.isEnabled
                problem = launches == $0 ? nil : "macOS didn’t change this. Check Login Items in System Settings."
            }))
            KitToggleRow(title: "Keep the screen on while Claude is working",
                         note: "Your Mac stays awake too, unless you close the lid",
                         isOn: $preferences.keepAwake)
            KitRow(title: "Keep it on afterwards", note: "Once all sessions finish") {
                HStack(spacing: 10) {
                    Slider(value: Binding(get: { Double(preferences.keepAwakeMinutes) }, set: {
                        let minutes = Int($0.rounded())
                        if minutes != preferences.keepAwakeMinutes { preferences.keepAwakeMinutes = minutes }
                    }), in: Double(Preferences.keepAwakeRange.lowerBound)...Double(Preferences.keepAwakeRange.upperBound))
                        .tint(Palette.accent)
                        .frame(width: 150)
                        .accessibilityLabel("Keep the screen on afterwards")
                        .accessibilityValue("\(preferences.keepAwakeMinutes) minutes")
                    Text("\(preferences.keepAwakeMinutes) min").font(.system(size: 13)).monospacedDigit()
                        .foregroundStyle(Palette.text).frame(width: 48, alignment: .trailing)
                        .accessibilityHidden(true)
                }
            }
            .disabled(!preferences.keepAwake)
            .opacity(preferences.keepAwake ? 1 : 0.45)
            KitToggleRow(title: "Text beside the gem", note: "What your sessions are doing, such as “2 Working”", isOn: $preferences.showStatusText)
            KitToggleRow(title: "5 hour limit beside the gem",
                         note: "A ring that turns yellow at 50%, orange at 75% and red at 90%",
                         isOn: $preferences.showLimitRing)
            KitToggleRow(title: "Show cost", note: "What your tokens would cost at Claude’s API prices", isOn: $preferences.showCost)
            KitRow(title: "Default terminal", note: "Used when Claude Watch can’t tell which one") {
                KitSelect(label: "Default terminal", value: $preferences.defaultTerminal,
                          options: [("", "None")] + TerminalApp.installed.map { ($0.bundleID, $0.name) })
            }
        }
        SettingsProblem(text: problem)
    }
}

struct NotificationSettings: View {
    @Bindable private var preferences = Preferences.shared
    @State private var access: SystemNotifications.Access?
    private let player = SoundPlayer()

    var body: some View {
        if let access, access != .allowed {
            HStack(spacing: 14) {
                Icon(.notifications, size: 24).foregroundStyle(Palette.accentText).frame(width: 32)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Banners are off").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.text)
                    Text(access == .denied ? "Turn them on in System Settings" : "macOS asks you to confirm").kitSub()
                }
                Spacer()
                Button(access == .denied ? "Open System Settings" : "Allow notifications") {
                    Task { self.access = await SystemNotifications.shared.request() }
                }
                .buttonStyle(.app)
            }
            .padding(16)
            .kitSurface(Palette.card, radius: 11)
        }
        KitCard {
            HStack(spacing: 16) {
                Text("Alert").frame(maxWidth: .infinity, alignment: .leading)
                Text("Banner").frame(width: 44)
                Text("Sound").frame(width: 44)
            }
            .kitSub().frame(height: 34).accessibilityHidden(true)
            row("Needs you", "Claude is waiting for an answer", $preferences.notifyNeedsYou, .needsYou)
            row("Done", "A session finished its turn", $preferences.notifyDone, .done)
            row("Failed", "A turn stopped on an error", $preferences.notifyFailed, .failed)
            row("Limit reached", "You hit your 5 hour or weekly limit", $preferences.notifyLimit, .limitReached)
        }
        KitCard {
            KitToggleRow(title: "Sounds", note: preferences.soundsEnabled ? "Turns off every sound at once" : "Every sound is off",
                         isFirst: true, isOn: $preferences.soundsEnabled)
            soundRow("At 90% of a limit", .limitNear)
            soundRow("When a limit resets", .limitReset)
            soundRow("When Claude waits on background work", .waiting)
            soundRow("When you allow", .approve)
            soundRow("When you deny", .deny)
            KitToggleRow(title: "Show commands in banners",
                         note: "Needed to allow from a banner. Commands can contain secrets.",
                         isOn: $preferences.showCommandsInBanners)
            KitRow(title: "Pause notifications", note: pauseNote) {
                Button(preferences.isPaused ? "Resume" : "Pause for 1 hour") {
                    preferences.pausedUntil = preferences.isPaused ? nil : Date().addingTimeInterval(3600)
                }
                .buttonStyle(.app)
            }
        }
        .task { access = await SystemNotifications.shared.access() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { access = await SystemNotifications.shared.access() }
        }
    }

    private var pauseNote: String {
        guard preferences.isPaused, let until = preferences.pausedUntil else { return "Banners and sounds" }
        return "Paused until \(until.formatted(date: .omitted, time: .shortened))"
    }

    private func row(_ title: String, _ note: String, _ banner: Binding<Bool>, _ sound: SoundPlayer.Sound) -> some View {
        KitRow(title: title, note: note) {
            HStack(spacing: 16) {
                Toggle("\(title) banner", isOn: banner).toggleStyle(KitSwitchStyle()).frame(width: 44)
                soundToggle("\(title) sound", sound).frame(width: 44)
            }
        }
    }

    private func soundRow(_ title: String, _ sound: SoundPlayer.Sound) -> some View {
        KitRow(title: title, note: "Sound only") { soundToggle(title, sound) }
    }

    /// Off while the switch for all sounds is off, because nothing plays then.
    /// The choice itself is kept.
    private func soundToggle(_ label: String, _ sound: SoundPlayer.Sound) -> some View {
        Toggle(label, isOn: Binding(get: { preferences.soundsEnabled && !preferences.mutedSounds.contains(sound.rawValue) }, set: {
            preferences.setPlays(sound, $0)
            if $0 { player.preview(sound) }
        }))
        .toggleStyle(KitSwitchStyle())
        .disabled(!preferences.soundsEnabled)
        .opacity(preferences.soundsEnabled ? 1 : 0.45)
    }
}

struct AppearanceSettings: View {
    let sounds: SoundPlayer
    @Bindable private var preferences = Preferences.shared
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        StateDemo(sounds: sounds)
        VStack(spacing: 0) {
            KitRow(title: "Session list", note: preferences.rowSize.note, isFirst: true) {
                KitSegments(label: "Session list", titles: Preferences.RowSize.allCases.map(\.title), selection: Binding(
                    get: { Preferences.RowSize.allCases.firstIndex(of: preferences.rowSize)! },
                    set: { preferences.rowSize = Preferences.RowSize.allCases[$0] }))
                    .frame(width: 208)
            }
            .padding(.horizontal, 16)
            PanelPreview().padding([.horizontal, .bottom], 12)
        }
        .kitSurface(Palette.card)
        .motion(Motion.move, value: preferences.rowSize)
        KitCard {
            KitToggleRow(title: "Animate the gem",
                         note: reduceMotion ? "Off while Reduce Motion is on in System Settings" : "Rests below 20% battery",
                         isFirst: true, isOn: $preferences.animationEnabled)
                .disabled(reduceMotion)
            KitToggleRow(title: "Hide when nothing is running", note: hideNote, isOn: $preferences.hideWhenEmpty)
            KitToggleRow(title: "Show context", note: "How full Claude’s memory is, as a ring in each row",
                         isOn: $preferences.showContextMeter)
        }
    }

    private var hideNote: String {
        "Open it again with \(Preferences.shared.shortcut(.openPanel).display)"
    }
}

struct ShortcutSettings: View {
    let shortcuts: GlobalShortcuts?
    @State private var problem: String?

    var body: some View {
        card(ShortcutAction.allCases.filter(\.isGlobal), note: "Works in every app")
        card(ShortcutAction.allCases.filter { !$0.isGlobal }, note: "While the panel is open")
        SettingsProblem(text: problem ?? refusal)
        Button("Restore defaults") {
            ShortcutAction.allCases.forEach { Preferences.shared.setShortcut(nil, for: $0) }
            problem = nil
        }
        .buttonStyle(.app)
        .disabled(ShortcutAction.allCases.allSatisfy { Preferences.shared.shortcut($0) == $0.defaultCombo })
    }

    private var refusal: String? {
        guard let action = shortcuts?.refused.first else { return nil }
        return "Another app already uses \(Preferences.shared.shortcut(action).display). Pick another one."
    }

    private func card(_ actions: [ShortcutAction], note: String) -> some View {
        KitCard {
            ForEach(actions, id: \.self) { action in
                KitRow(title: action.title, note: note, isFirst: action == actions.first) {
                    ShortcutRecorder(action: action, shortcuts: shortcuts) { problem = $0 }
                }
            }
        }
    }
}

struct IntegrationSettings: View {
    let context: AppContext
    @Bindable private var preferences = Preferences.shared
    @State private var plan: HookPlan?
    @State private var problem: String?
    @State private var isBusy = false
    @State private var keptHistory = false
    @State private var asksToDelete = false
    /// Apart from `problem`, which every reload clears, also the one after the alert closes.
    @State private var deleteProblem: String?

    var body: some View {
        HStack(spacing: 14) {
            Icon(icon, size: 32).foregroundStyle(icon.color)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.text)
                Text(detail).kitSub()
            }
            .accessibilityElement(children: .combine)
            Spacer()
            if let plan, plan.isInstalled {
                Button("Remove hooks") {
                    change({ _ = try $0.uninstall() }) { keptHistory = UsageHistory(support: Paths.supportDirectory).exists }
                }
                .buttonStyle(.app).disabled(isBusy)
            } else {
                // Onboarding's second step shows what will change first.
                Button("Review and install") { context.open(.onboarding) }.buttonStyle(.app(.primary)).disabled(isBusy)
            }
        }
        .padding(16)
        .kitSurface(Palette.card, radius: 11)
        .task { await reload() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            Task { await reload() }
        }
        SettingsProblem(text: problem ?? deleteProblem)
        if keptHistory, plan?.isInstalled == false {
            KitCard {
                KitRow(title: UsageHistory.notice, note: "Your past cost and tokens, on this Mac only", isFirst: true) {
                    Button("Delete history") { asksToDelete = true }.buttonStyle(.app).disabled(isBusy)
                }
            }
            .alert("Delete your usage history?", isPresented: $asksToDelete) {
                Button("Keep", role: .cancel) {}
                Button("Delete", role: .destructive, action: deleteHistory)
            } message: {
                Text("This can’t be undone.")
            }
        }
        KitCard {
            KitToggleRow(title: "Answer permissions from the panel", note: "Claude waits for your click",
                         isFirst: true, isOn: $preferences.answerPermissions)
            KitToggleRow(title: "Repair hooks automatically", note: "If another tool overwrites them",
                         isOn: $preferences.repairHooks)
            KitToggleRow(title: "Keep limits up to date",
                         note: "Claude Code looks them up online with your login. Uses no tokens.",
                         isOn: $preferences.liveLimits)
            KitToggleRow(title: "Read cost and limits", note: "Through Claude Code’s status line. Yours keeps showing.",
                         isOn: Binding(get: { preferences.statusLineEnabled }, set: {
                preferences.statusLineEnabled = $0
                if plan?.isInstalled == true { change({ _ = try $0.install() }) }
            }))
        }
    }

    private var icon: IconState { problem != nil ? .failed : plan?.isInstalled == true ? .idle : .noSessions }
    private var title: String {
        guard let plan else { return problem == nil ? "Checking Claude Code" : "Can’t read Claude Code’s settings" }
        return plan.isInstalled ? "Claude Code is connected" : plan.isPartial ? "Some hooks need repair" : "Claude Code isn’t connected"
    }
    private var detail: String {
        guard let plan else { return Paths.claudeSettingsDisplay }
        return plan.isInstalled ? "\(plan.total) hooks in \(Paths.claudeSettingsDisplay)"
            : "\(plan.changes.count) changes to make in \(Paths.claudeSettingsDisplay)"
    }

    private func reload() async {
        let result = await Task.detached { Result { try HookPlan.make(.current()) } }.value
        plan = try? result.get()
        if case .failure(let error) = result { problem = error.localizedDescription } else { problem = nil }
    }

    private func deleteHistory() {
        isBusy = true
        deleteProblem = nil
        Task {
            do {
                try await context.services.usage.deleteHistory()
                keptHistory = false
            } catch {
                deleteProblem = error.localizedDescription
            }
            isBusy = false
        }
    }

    private func change(_ work: @escaping @Sendable (HookInstaller) throws -> Void, then: @escaping () -> Void = {}) {
        isBusy = true
        Task {
            let result = await Task.detached { Result { try work(.current()) } }.value
            await reload()
            if case .failure(let error) = result { problem = error.localizedDescription } else { then() }
            context.actions.hooksChanged()
            isBusy = false
        }
    }
}
