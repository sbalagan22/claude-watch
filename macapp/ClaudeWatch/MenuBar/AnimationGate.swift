import AppKit
import Foundation
import IOKit.ps
import Observation

/// Decides whether the menu bar icon is allowed to animate right now.
///
/// Menu bar animation runs constantly and shows up in Activity Monitor's energy
/// column. Users of a free utility notice that and post about it. So animation
/// stops when it cannot be seen or cannot be afforded:
///
///   * the system Reduce Motion setting is on (state changes become static),
///   * the user turned animation off in settings,
///   * the display is asleep or the screen is locked,
///   * the menu bar is hidden (auto-hide, or a full-screen app covering it),
///   * the machine is on battery below a threshold.
@MainActor
@Observable
final class AnimationGate {
    private(set) var isAllowed: Bool = true
    private(set) var reduceMotion: Bool = false

    private var displayAsleep = false
    private var menuBarHidden = false
    private var lowBattery = false
    private var batteryTimer: Timer?
    private var observers: [any NSObjectProtocol] = []
    private var screenObserver: (any NSObjectProtocol)?

    /// Called when `isAllowed` flips, so a running animation stops at once
    /// rather than at the next session event.
    var onChange: (() -> Void)?

    /// Whether the icon is in a state that animates. The battery is only
    /// checked while it is.
    var isNeeded = false {
        didSet {
            guard isNeeded != oldValue else { return }
            batteryTimer?.invalidate()
            batteryTimer = isNeeded ? makeBatteryTimer() : nil
            if isNeeded {
                refreshBattery()
                recompute()
            }
        }
    }

    init() {
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        observe()
        recompute()
    }

    // No deinit: `batteryTimer` is main-actor isolated and deinit is not, so
    // touching it there is a Swift 6 isolation error. The timer holds only a
    // weak reference to self, so once this object goes away the tick is a
    // no-op; `invalidate()` on teardown is done by `stop()` instead.
    func stop() {
        batteryTimer?.invalidate()
        batteryTimer = nil
        let center = NSWorkspace.shared.notificationCenter
        for observer in observers { center.removeObserver(observer) }
        observers.removeAll()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
    }

    private func observe() {
        let workspace = NSWorkspace.shared.notificationCenter
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.recompute() } }

        // Reduce Motion can change while the app runs.
        observers.append(workspace.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                self.recompute()
            }
        })

        for name in [NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.willSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.displayAsleep = true
                    self?.recompute()
                }
            })
        }
        for name in [NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.didWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.displayAsleep = false
                    self?.refreshBattery()
                    self?.recompute()
                }
            })
        }

    }

    /// Battery state changes rarely; a slow timer is cheaper than an IOKit
    /// run-loop source and precise enough for a 20% threshold.
    private func makeBatteryTimer() -> Timer {
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshBattery()
                self?.recompute()
            }
        }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    /// Called by the controller when it notices the menu bar is not visible.
    func setMenuBarHidden(_ hidden: Bool) {
        guard menuBarHidden != hidden else { return }
        menuBarHidden = hidden
        recompute()
    }

    private func refreshBattery() {
        lowBattery = Self.isOnBatteryBelow(Metrics.lowBatteryThreshold)
    }

    private func recompute() {
        let wasAllowed = isAllowed
        isAllowed = Preferences.shared.animationEnabled
            && !reduceMotion
            && !displayAsleep
            // Each display has a menu bar of its own, and only one of them
            // reports here, so with several a hidden one proves nothing.
            && !(menuBarHidden && !Self.hasSeveralMenuBars)
            && !lowBattery
        if isAllowed != wasAllowed { onChange?() }
    }

    static var hasSeveralMenuBars: Bool { NSScreen.screens.count > 1 && NSScreen.screensHaveSeparateSpaces }

    /// Re-read settings after the user changes them.
    func settingsChanged() { recompute() }

    /// True when running on battery with charge below `threshold`.
    nonisolated static func isOnBatteryBelow(_ threshold: Double) -> Bool {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        else { return false }

        for source in sources {
            guard let desc = IOPSGetPowerSourceDescription(blob, source)?
                .takeUnretainedValue() as? [String: Any] else { continue }
            let state = desc[kIOPSPowerSourceStateKey] as? String
            guard state == kIOPSBatteryPowerValue else { continue }
            if let current = desc[kIOPSCurrentCapacityKey] as? Double,
               let max = desc[kIOPSMaxCapacityKey] as? Double, max > 0 {
                return (current / max) < threshold
            }
        }
        return false
    }
}
