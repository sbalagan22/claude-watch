import Foundation
import Observation

// What the screens need, and nothing about how it is done. Each protocol has
// one line in `Services.live()`.
//
// Conforming classes are @Observable, so a view that reads a property through
// the protocol still updates when it changes.

/// Status line data, limits and the detail screen's events.
@MainActor
protocol SessionDataSource: AnyObject, Observable {
    var limits: Limits? { get }
    /// Today's use over every session, nil before there is any data.
    var tokensToday: Int? { get }
    /// The same at API prices.
    var costToday: Double? { get }
    func metrics(for sessionID: String) -> SessionMetrics?
    func detail(for sessionID: String) -> SessionDetail?
    /// "Check again" on the no limit data screen.
    func refresh()

    func start()
    func stop()
    func sessionsChanged(_ sessions: [Session])
}

/// History for the usage screen.
@MainActor
protocol UsageSource: AnyObject, Observable {
    /// nil when nothing has been recorded.
    func report(_ range: UsageRange) -> UsageReport?
    var importState: UsageImportState { get }
    func startImport()
    func cancelImport()
    /// Deletes everything recorded, and offers the import again. Done when it returns.
    func deleteHistory() async throws

    func start()
    func stop()
}

enum PermissionSource: Sendable { case list, review, notification }

enum PermissionOutcome: Equatable, Sendable {
    case sent
    /// Risky: armed, and a second click is needed.
    case needsConfirmation
    /// A click that came too fast to have been deliberate.
    case ignored
    /// The full request has to be seen on the Review screen.
    case needsReview
    /// Already answered, expired or withdrawn.
    case gone
}

/// The waiting permission requests. `answer` is the only way to answer one, so
/// the list, the review screen and notifications all follow the same rules.
/// Nothing else ever allows.
@MainActor
protocol PermissionAnswering: AnyObject, Observable {
    /// Oldest first.
    var pending: [PermissionAsk] { get }
    /// Answers given here, until Claude Code is known to have used them.
    var sent: [SentAnswer] { get }
    /// Whether Allow may be offered without the review screen.
    func canAllowDirectly(_ ask: PermissionAsk) -> Bool
    /// The one-line form for the list and notifications.
    func summary(_ ask: PermissionAsk) -> String
    @discardableResult
    func answer(_ id: String, allow: Bool, from source: PermissionSource) -> PermissionOutcome

    func start()
    func stop()
    func sessionsChanged(_ sessions: [Session])
}

/// Notification banners.
@MainActor
protocol AlertPresenting: AnyObject, Observable {
    /// Called once per change, already sorted, never at launch.
    func present(_ alerts: [Alert])
    /// "Remind me at reset". False when it could not be set.
    func remind(at date: Date) async -> Bool

    func start()
    func stop()
}

/// Checks for and installs new versions.
@MainActor
protocol Updating: AnyObject, Observable {
    /// False until an updater is built in. The menu then does not offer it.
    var isAvailable: Bool { get }
    func checkForUpdates()
    func start()
    func stop()
}

extension Updating {
    var isAvailable: Bool { false }
}

/// Anything else that has to run as long as the app does.
@MainActor
protocol BackgroundTask: AnyObject {
    func start()
    func stop()
}

/// The system-wide shortcuts.
@MainActor
protocol ShortcutRegistering: AnyObject {
    /// Calls `perform` for `.openPanel` and `.jumpToNext`. The other shortcuts
    /// work inside the panel only and are handled there.
    func start(perform: @escaping @MainActor (ShortcutAction) -> Void)
    func stop()
}
