import AppKit
import Observation

/// What the panel is showing.
enum PanelRoute: Equatable, Sendable {
    case sessions
    case detail(sessionID: String)
    case review(askID: String)
    case usage
}

/// Handed to every screen: the live sessions, the services, and what a button
/// can do. Screens never reach for the status item or another window.
@MainActor
@Observable
final class AppContext {
    let model: IconModel
    @ObservationIgnored let services: Services
    @ObservationIgnored let windows = WindowManager()
    @ObservationIgnored let sounds: SoundPlayer

    /// Resets to the list when the panel closes.
    var route: PanelRoute = .sessions

    /// Goes up when the search shortcut is pressed; the list then takes focus.
    private(set) var searchRequests = 0

    /// Filled in by the status item, which owns the panel and the store.
    @ObservationIgnored var actions = Actions()

    struct Actions {
        var openPanel: @MainActor (PanelRoute) -> Void = { _ in }
        var closePanel: @MainActor () -> Void = {}
        var clearFinished: @MainActor () -> Void = {}
        /// The permission was answered here, so the session is working again.
        var markResumed: @MainActor (_ sessionID: String) -> Void = { _ in }
        /// Checks the hooks again, after installing or removing them.
        var hooksChanged: @MainActor () -> Void = {}
        /// Reads the sessions folder again.
        var reload: @MainActor () -> Void = {}
    }

    init(model: IconModel, services: Services, sounds: SoundPlayer? = nil) {
        self.sounds = sounds ?? SoundPlayer()
        self.model = model
        self.services = services
    }

    var sessions: [Session] { model.snapshot.sessions }
    func session(_ id: String) -> Session? { sessions.first { $0.id == id } }
    /// The limit holding Claude back right now.
    var reachedLimit: RateLimit? { services.data.limits?.reached(at: Date()) }

    var nearLimit: RateLimit? { services.data.limits?.near(at: Date()) }

    /// Requests from one session, oldest first.
    func asks(for sessionID: String) -> [PermissionAsk] {
        services.permissions.pending.filter { $0.sessionID == sessionID }
    }

    /// The newest answer given here for a session.
    func sentAnswer(for sessionID: String) -> SentAnswer? {
        services.permissions.sent.last { $0.ask.sessionID == sessionID }
    }

    // MARK: - Actions

    func jump(to session: Session) {
        SessionFocuser.focus(session)
        actions.closePanel()
    }

    /// The session that has needed you longest.
    var nextNeedingYou: Session? {
        sessions.filter { $0.state == .needsYou }.min { $0.updatedAt < $1.updatedAt }
    }

    func jumpToNext() {
        if let session = nextNeedingYou { jump(to: session) }
    }

    func open(_ window: AppWindow) {
        actions.closePanel()
        windows.open(window, context: self)
    }

    func quit() { NSApp.terminate(nil) }

    /// The one path for every Allow and Deny button, in the panel and in
    /// notifications. Opens the review screen when a request can't be allowed
    /// from where the click came from.
    @discardableResult
    func answer(_ ask: PermissionAsk, allow: Bool, from source: PermissionSource) -> PermissionOutcome {
        let outcome = services.permissions.answer(ask.id, allow: allow, from: source)
        switch outcome {
        case .sent:
            sounds.play(allow ? .approve : .deny)
            if asks(for: ask.sessionID).isEmpty { actions.markResumed(ask.sessionID) }
            if route == .review(askID: ask.id) { route = .sessions }
        case .needsReview:
            actions.openPanel(.review(askID: ask.id))
        case .needsConfirmation, .ignored, .gone:
            break
        }
        return outcome
    }

    /// Makes the data folder readable again if that is what went wrong.
    func fixAccess() {
        for folder in [Paths.supportDirectory, Paths.sessionsDirectory] {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        }
        actions.reload()
    }

    // MARK: - Shortcuts

    func perform(_ action: ShortcutAction) {
        switch action {
        case .openPanel:  actions.openPanel(.sessions)
        case .jumpToNext: jumpToNext()
        case .search:
            route = .sessions
            searchRequests += 1
        case .allow, .deny:
            // Only on the review screen, where the whole request is visible.
            guard case .review(let id) = route,
                  let ask = services.permissions.pending.first(where: { $0.id == id }) else { return }
            answer(ask, allow: action == .allow, from: .review)
        }
    }

    /// A key pressed while the panel is open. True when it was used.
    func handleKey(_ event: NSEvent) -> Bool {
        if let action = ShortcutAction.allCases.first(where: {
            !$0.isGlobal && Preferences.shared.shortcut($0).matches(event)
        }) {
            // Holding ⌘↩ must not count as the second, deliberate press.
            if !event.isARepeat { perform(action) }
            return true
        }
        guard event.modifierFlags.intersection(KeyCombo.allModifiers) == .command else { return false }
        switch event.charactersIgnoringModifiers {
        case ",": open(.settings)
        case "q": quit()
        default: return false
        }
        return true
    }

    /// Esc: back to the list, or false when already there.
    func goBack() -> Bool {
        guard route != .sessions else { return false }
        route = .sessions
        return true
    }
}
