import Foundation
import IOKit.pwr_mgt
import Observation

/// Keeps the screen on, and with it the Mac awake, while Claude works. Closing
/// the lid still sleeps the Mac.
///
/// It is let go some minutes after the last session finishes, as chosen in
/// Settings. macOS also lets go by itself if the app quits or crashes.
@MainActor
final class KeepAwake {
    private let grace: @MainActor () -> Duration
    private let isEnabled: @MainActor () -> Bool
    private let hold: @MainActor () -> IOPMAssertionID?
    private let letGo: @MainActor (IOPMAssertionID) -> Void
    private var assertion: IOPMAssertionID?
    private var countdown: Task<Void, Never>?
    private var isBusy = false
    /// When the last session finished. nil while one works, and before any did.
    private var finished: ContinuousClock.Instant?

    var isHolding: Bool { assertion != nil }

    init(grace: @escaping @MainActor () -> Duration = { .seconds(60 * Preferences.shared.keepAwakeMinutes) },
         isEnabled: @escaping @MainActor () -> Bool = { Preferences.shared.keepAwake },
         hold: @escaping @MainActor () -> IOPMAssertionID? = KeepAwake.systemHold,
         letGo: @escaping @MainActor (IOPMAssertionID) -> Void = { IOPMAssertionRelease($0) }) {
        self.grace = grace
        self.isEnabled = isEnabled
        self.hold = hold
        self.letGo = letGo
    }

    func update(_ sessions: [Session]) {
        let wasBusy = isBusy
        isBusy = sessions.contains { $0.state == .working || $0.state == .waiting }
        if isBusy { finished = nil } else if wasBusy { finished = .now }
        sync()
    }

    /// Also called when a setting changes, so a new length counts from when the
    /// last session finished.
    func sync() {
        let end = finished.map { $0 + grace() }
        guard isEnabled(), isBusy || end.map({ $0 > .now }) == true else { return stop() }
        countdown?.cancel()
        countdown = nil
        if assertion == nil { assertion = hold() }
        guard let end else { return }
        countdown = Task { [weak self] in
            try? await Task.sleep(until: end, clock: .continuous)
            if !Task.isCancelled { self?.stop() }
        }
    }

    func stop() {
        countdown?.cancel()
        countdown = nil
        if let assertion { letGo(assertion) }
        assertion = nil
    }

    private static func systemHold() -> IOPMAssertionID? {
        var id = IOPMAssertionID(0)
        let result = IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep as CFString,
                                                 IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                 "Claude is working" as CFString, &id)
        return result == kIOReturnSuccess ? id : nil
    }
}
