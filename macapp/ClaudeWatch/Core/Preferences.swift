import Foundation
import Observation

/// Every setting, kept in UserDefaults. Settings screens bind to these; the
/// code that acts on one reads it from here.
@MainActor
@Observable
final class Preferences {
    /// Tests run inside the real app, and macOS keeps its preferences in the real
    /// home folder even when tests are given another. So tests get a file of their own.
    static let shared = Preferences(defaults: ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
        ? .standard : UserDefaults(suiteName: Paths.supportDirectory.appending(path: "test-preferences").path)!)

    // General. Launch at login is not here: the system keeps it (`LaunchAtLogin`).
    var showStatusText: Bool { didSet { save(showStatusText, "showStatusText") } }
    /// The 5 hour limit as a ring to the left of the gem.
    var showLimitRing: Bool { didSet { save(showLimitRing, "showLimitRing") } }
    var showCost: Bool { didSet { save(showCost, "showCost") } }
    var keepAwake: Bool { didSet { save(keepAwake, "keepAwake") } }
    /// How long the screen stays on after the last session finishes.
    var keepAwakeMinutes: Int { didSet { save(keepAwakeMinutes, "keepAwakeMinutes") } }
    static let keepAwakeRange = 1...60
    /// Bundle ID of the terminal to open when a session's own is unknown.
    /// "" means none was chosen.
    var defaultTerminal: String { didSet { save(defaultTerminal, "defaultTerminal") } }

    // Notifications
    var notifyNeedsYou: Bool { didSet { save(notifyNeedsYou, "notifyNeedsYou") } }
    var notifyDone: Bool { didSet { save(notifyDone, "notifyDone") } }
    var notifyFailed: Bool { didSet { save(notifyFailed, "notifyFailed") } }
    var notifyLimit: Bool { didSet { save(notifyLimit, "notifyLimit") } }
    /// Off by default: commands can contain secrets.
    var showCommandsInBanners: Bool { didSet { save(showCommandsInBanners, "showCommandsInBanners") } }
    /// "Pause notifications for 1 hour". Covers sounds too.
    var pausedUntil: Date? { didSet { save(pausedUntil, "pausedUntil") } }

    /// The switch for all sounds; `mutedSounds` holds the single ones. The
    /// alerts start on, the two click sounds off.
    var soundsEnabled: Bool { didSet { save(soundsEnabled, "soundsEnabled") } }
    var mutedSounds: Set<String> { didSet { save(mutedSounds.sorted(), "mutedSounds") } }

    // Appearance
    /// Off shows each state's still picture. Reduce Motion always does.
    var animationEnabled: Bool { didSet { save(animationEnabled, "animationEnabled") } }
    var rowSize: RowSize { didSet { save(rowSize.rawValue, "rowSize") } }
    var showContextMeter: Bool { didSet { save(showContextMeter, "showContextMeter") } }
    var hideWhenEmpty: Bool { didSet { save(hideWhenEmpty, "hideWhenEmpty") } }

    // Shortcuts. An action without an entry uses its default.
    private var shortcuts: [String: String] { didSet { save(shortcuts, "shortcuts") } }

    // Integrations
    var answerPermissions: Bool { didSet { save(answerPermissions, "answerPermissions") } }
    var repairHooks: Bool { didSet { save(repairHooks, "repairHooks") } }
    /// Has Claude Code fetch the limits now and then.
    var liveLimits: Bool { didSet { save(liveLimits, "liveLimits") } }
    var statusLineEnabled: Bool { didSet { save(statusLineEnabled, "statusLineEnabled") } }

    // iPhone
    /// Off means that nothing listens on the network.
    var phoneAccess: Bool { didSet { save(phoneAccess, "phoneAccess") } }
    /// How a phone finds this Mac again. Random, and made once.
    @ObservationIgnored let macID: String

    // Not settings, just things to remember.
    var hasSeenOnboarding: Bool { didSet { save(hasSeenOnboarding, "hasSeenOnboarding") } }
    var hasRequestedAccessibility: Bool { didSet { save(hasRequestedAccessibility, "hasRequestedAccessibility") } }
    /// When the limits warned about at 90% reset, by window.
    @ObservationIgnored private var warnedLimits: [String: Double] { didSet { save(warnedLimits, "warnedLimits") } }
    var hasImportedUsage: Bool { didSet { save(hasImportedUsage, "hasImportedUsage") } }

    enum RowSize: String, CaseIterable, Sendable {
        case comfortable, compact
        var title: String { self == .comfortable ? "Comfortable" : "Compact" }
        var note: String {
            self == .comfortable ? "Three lines for every session" : "Two lines while running, one at rest"
        }
    }

    private static let initiallyMuted = [SoundPlayer.Sound.approve, .deny].map(\.rawValue)

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func bool(_ key: String, _ fallback: Bool) -> Bool { defaults.object(forKey: key) as? Bool ?? fallback }
        func choice<T: RawRepresentable<String>>(_ key: String, _ fallback: T) -> T {
            defaults.string(forKey: key).flatMap { T(rawValue: $0) } ?? fallback
        }

        showStatusText = bool("showStatusText", true)
        showLimitRing = bool("showLimitRing", false)
        showCost = bool("showCost", true)
        keepAwake = bool("keepAwake", true)
        let minutes = defaults.object(forKey: "keepAwakeMinutes") as? Int ?? 5
        keepAwakeMinutes = min(max(minutes, Self.keepAwakeRange.lowerBound), Self.keepAwakeRange.upperBound)
        defaultTerminal = defaults.string(forKey: "defaultTerminal") ?? ""

        notifyNeedsYou = bool("notifyNeedsYou", true)
        notifyDone = bool("notifyDone", true)
        notifyFailed = bool("notifyFailed", true)
        notifyLimit = bool("notifyLimit", true)
        showCommandsInBanners = bool("showCommandsInBanners", false)
        pausedUntil = defaults.object(forKey: "pausedUntil") as? Date
        // Version 1.0 had one switch, on by default. Whoever turned it off
        // stays in silence.
        soundsEnabled = bool("soundsEnabled", bool("playSoundOnDone", true))
        mutedSounds = Set(defaults.stringArray(forKey: "mutedSounds") ?? Self.initiallyMuted)

        animationEnabled = bool("animationEnabled", true)
        rowSize = choice("rowSize", .comfortable)
        showContextMeter = bool("showContextMeter", true)
        hideWhenEmpty = bool("hideWhenEmpty", false)

        shortcuts = defaults.dictionary(forKey: "shortcuts") as? [String: String] ?? [:]

        answerPermissions = bool("answerPermissions", true)
        repairHooks = bool("repairHooks", true)
        statusLineEnabled = bool("statusLineEnabled", true)
        liveLimits = bool("liveLimits", true)

        phoneAccess = bool("phoneAccess", false)
        macID = defaults.string(forKey: "macID") ?? UUID().uuidString
        defaults.set(macID, forKey: "macID")
        hasSeenOnboarding = bool("hasSeenOnboarding", false)
        hasRequestedAccessibility = bool("hasRequestedAccessibility", false)
        hasImportedUsage = bool("hasImportedUsage", false)
        warnedLimits = defaults.dictionary(forKey: "warnedLimits") as? [String: Double] ?? [:]
    }

    private func save(_ value: (any Sendable)?, _ key: String) { defaults.set(value, forKey: key) }

    // MARK: - Shortcuts

    func shortcut(_ action: ShortcutAction) -> KeyCombo {
        shortcuts[action.rawValue].flatMap(KeyCombo.init(stored:)) ?? action.defaultCombo
    }

    /// nil goes back to the default.
    func setShortcut(_ combo: KeyCombo?, for action: ShortcutAction) {
        shortcuts[action.rawValue] = combo?.stored
    }

    // MARK: - Alerts

    /// True once for each limit until it resets, also across launches.
    func shouldWarn(about limit: RateLimit) -> Bool {
        let resets = limit.resetsAt?.timeIntervalSince1970 ?? 0
        // The reported time can differ by a few seconds.
        if let warned = warnedLimits[limit.window.rawValue], abs(warned - resets) < 3600 { return false }
        warnedLimits[limit.window.rawValue] = resets
        return true
    }

    var isPaused: Bool { pausedUntil.map { $0 > Date() } ?? false }

    func plays(_ sound: SoundPlayer.Sound) -> Bool {
        soundsEnabled && !isPaused && !mutedSounds.contains(sound.rawValue)
    }

    func setPlays(_ sound: SoundPlayer.Sound, _ on: Bool) {
        if on { mutedSounds.remove(sound.rawValue) } else { mutedSounds.insert(sound.rawValue) }
    }
}
