import AppKit

/// The alert sounds. They follow the system's output device and volume.
@MainActor
final class SoundPlayer {
    enum Sound: String, CaseIterable {
        case needsYou = "needs-you", done, failed, limitReached = "limit-reached", limitNear = "limit-near", limitReset = "limit-reset", waiting, approve, deny
    }

    private var playing: NSSound?
    private var playedAt = Date.distantPast
    private let prefs: Preferences
    /// Tests listen here instead of to the speakers.
    private let output: (@MainActor (Sound) -> Void)?

    init(prefs: Preferences = .shared, output: (@MainActor (Sound) -> Void)? = nil) {
        self.prefs = prefs
        self.output = output
    }

    /// One sound for the most urgent alert, however many arrive together.
    /// A second one within a second is dropped, because sessions that finish
    /// together are still reported a moment apart.
    func play(_ alerts: [Alert], at now: Date = Date()) {
        guard now.timeIntervalSince(playedAt) > 1,
              let sound = alerts.sorted(by: { $0.kind < $1.kind }).lazy.compactMap({ Self.sound(for: $0.kind) })
                  .first(where: prefs.plays) else { return }
        playedAt = now
        start(sound)
    }

    /// Feedback for a click, so never dropped.
    func play(_ sound: Sound) {
        if prefs.plays(sound) { start(sound) }
    }

    /// For the settings screen, where a sound is heard whether it is on or not.
    /// nil only ends the one before.
    func preview(_ sound: Sound?) {
        playing?.stop()
        if let sound { start(sound) }
    }

    private func start(_ sound: Sound) {
        if let output { return output(sound) }
        playing?.stop()
        guard let url = Bundle.main.url(forResource: "claude-watch-sounds/\(sound.rawValue)", withExtension: "wav") else { return }
        playing = NSSound(contentsOf: url, byReference: true)
        playing?.play()
    }

    private static func sound(for kind: Alert.Kind) -> Sound? {
        switch kind {
        case .needsYou: .needsYou
        case .failed: .failed
        case .limitReached: .limitReached
        case .limitNear: .limitNear
        case .done: .done
        case .limitReset: .limitReset
        case .waiting: .waiting
        }
    }
}
