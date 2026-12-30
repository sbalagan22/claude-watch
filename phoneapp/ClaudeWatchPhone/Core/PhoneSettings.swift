import Foundation
import Observation
import WatchLink

/// What is set on this phone. The Mac has its own.
@MainActor
@Observable
final class PhoneSettings {
    static let shared = PhoneSettings()
    private let defaults = UserDefaults.standard

    /// All of them at once. Which kinds are chosen stays as it is.
    var alertsOn: Bool { didSet { defaults.set(alertsOn, forKey: "alertsOn") } }
    var alerts: Set<LinkAlert.Kind> { didSet { defaults.set(alerts.map(\.rawValue).sorted(), forKey: "alerts") } }
    var readsAloud: Bool { didSet { defaults.set(readsAloud, forKey: "readsAloud") } }
    /// The Dynamic Island and the lock screen.
    var showsIsland: Bool { didSet { defaults.set(showsIsland, forKey: "showsIsland") } }
    var locksApp: Bool { didSet { defaults.set(locksApp, forKey: "locksApp") } }

    init() {
        alertsOn = defaults.object(forKey: "alertsOn") as? Bool ?? true
        alerts = Set((defaults.stringArray(forKey: "alerts")).map { $0.compactMap(LinkAlert.Kind.init) } ?? LinkAlert.Kind.allCases)
        readsAloud = defaults.bool(forKey: "readsAloud")
        showsIsland = defaults.object(forKey: "showsIsland") as? Bool ?? true
        locksApp = defaults.bool(forKey: "locksApp")
    }
}
