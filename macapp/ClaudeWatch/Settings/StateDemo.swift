import SwiftUI

/// Everything the gem can say: how it looks in the menu bar, what it means and
/// how it sounds.
enum GemState: CaseIterable {
    case working, waiting, needsYou, done, failed, limitNear, limitReached, limitReset, idle, noSessions

    var title: String {
        switch self {
        case .working:      "Working"
        case .waiting:      "Waiting"
        case .needsYou:     "Needs you"
        case .done:         "Done"
        case .failed:       "Failed"
        case .limitNear:    "90% used"
        case .limitReached: "Limit"
        case .limitReset:   "Reset"
        case .idle:         "Idle"
        case .noSessions:   "No sessions"
        }
    }

    var meaning: String {
        switch self {
        case .working:      "Claude is working"
        case .waiting:      "The turn ended, but background work is still running"
        case .needsYou:     "Claude is waiting for your answer or permission"
        case .done:         "A session finished and you haven’t looked yet"
        case .failed:       "A turn stopped on an error"
        case .limitNear:    "You’ve used 90% of your 5 hour or weekly limit"
        case .limitReached: "You hit a limit. This counts down to the reset"
        case .limitReset:   "Your limit has reset and Claude is back"
        case .idle:         "Sessions are open, but nothing is running"
        case .noSessions:   "Claude Code isn’t running"
        }
    }

    var icon: IconState {
        switch self {
        case .working, .limitNear: .working
        case .waiting:             .waiting
        case .needsYou:            .needsYou
        case .done:                .doneUnseen
        case .failed:              .failed
        case .limitReached:        .limitReached
        case .limitReset, .idle:   .idle
        case .noSessions:          .noSessions
        }
    }

    /// As `StatusText` writes it.
    var text: String {
        switch self {
        case .working:      "3 Working"
        case .waiting:      "Waiting"
        case .needsYou:     "2 Needs you"
        case .done:         "Done"
        case .failed:       "Failed"
        case .limitNear:    "3 Working · 92%"
        case .limitReached: "1h 59m"
        case .limitReset, .idle, .noSessions: ""
        }
    }

    /// nil for the states that come and go in silence.
    var sound: SoundPlayer.Sound? {
        switch self {
        case .waiting:      .waiting
        case .needsYou:     .needsYou
        case .done:         .done
        case .failed:       .failed
        case .limitNear:    .limitNear
        case .limitReached: .limitReached
        case .limitReset:   .limitReset
        case .working, .idle, .noSessions: nil
        }
    }
}

/// Pick a state, see it in the menu bar and hear it. Also in onboarding, there
/// without sound.
struct StateDemo: View {
    var sounds: SoundPlayer?
    @State var state = GemState.working
    /// Goes up with every click, so that a second one plays it again.
    @State private var plays = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Metrics.space6) {
                MenuBarGem(state: state.icon, isNearLimit: state == .limitNear).id(plays)
                if !state.text.isEmpty {
                    Text(state.text).font(Font(Typography.statusBar)).monospacedDigit().foregroundStyle(Palette.text)
                }
            }
            .frame(height: 24)
            .padding(.top, 14)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Menu bar shows \(state.text.isEmpty ? "the gem" : state.text)")
            HStack(spacing: Metrics.space8) {
                Text(state.meaning).kitSub()
                if let sounds { SoundTag(sound: state.sound) { sounds.preview(state.sound) } }
            }
            .frame(height: 22)
            .padding(.top, 4).padding(.bottom, 10)
            KitSegments(label: "State", titles: GemState.allCases.map(\.title), perLine: 5, selection: Binding(
                get: { GemState.allCases.firstIndex(of: state)! }, set: { show(GemState.allCases[$0]) }))
                .padding(.horizontal, 6).padding(.bottom, 6)
        }
        .frame(maxWidth: .infinity)
        .kitSurface(Palette.well)
        .onDisappear { sounds?.preview(nil) }
    }

    private func show(_ new: GemState) {
        state = new
        plays += 1
        sounds?.preview(new.sound)
    }
}

/// Plays the sound again, and says when it is switched off.
private struct SoundTag: View {
    let sound: SoundPlayer.Sound?
    let play: () -> Void

    var body: some View {
        if let sound {
            let prefs = Preferences.shared
            let isOff = !prefs.soundsEnabled || prefs.mutedSounds.contains(sound.rawValue)
            Button(action: play) {
                HStack(spacing: Metrics.space4) {
                    Image(systemName: isOff ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.system(size: 9))
                    Text(isOff ? "Off in Notifications" : "Play again")
                }
                .font(Typography.badge)
                .foregroundStyle(Palette.muted)
                .padding(.horizontal, 7).frame(height: 18)
                .background(Palette.button, in: .capsule)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isOff ? "Play the sound. It is off in Notifications" : "Play the sound again")
        } else {
            Text("No sound").font(Typography.badge).foregroundStyle(Palette.off)
        }
    }
}

/// The menu bar's own pictures at its own speed, done's two pulses included.
private struct MenuBarGem: View {
    let state: IconState
    let isNearLimit: Bool
    @State private var index = 0
    @State private var isResting = false
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isAnimating: Bool {
        state.animates && !isResting && !reduceMotion && Preferences.shared.animationEnabled
    }

    var body: some View {
        let frame = TrayFrame(state: state, index: index, isAnimating: isAnimating, isNearLimit: isNearLimit)
        Group {
            if let image = TrayIcon.image(frame, appearance: NSAppearance(named: .darkAqua)!, scale: 2) {
                Image(decorative: image, scale: 2)
            }
        }
        .frame(width: Metrics.statusIconSize, height: Metrics.statusIconSize)
        .task(id: isAnimating) {
            guard isAnimating else { return }
            let (count, duration) = state.frames
            var shown = 0
            while (try? await Task.sleep(for: .seconds(duration))) != nil {
                shown += 1
                if state == .doneUnseen, shown >= count * 2 { isResting = true; return }
                index = shown % count
            }
        }
    }
}
