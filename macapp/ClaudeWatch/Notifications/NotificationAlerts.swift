import AppKit
import Observation
import UserNotifications

/// What `NotificationAlerts` needs from the system, so tests can stand in.
@MainActor
protocol NotificationPosting: AnyObject {
    func add(_ request: UNNotificationRequest) async -> Bool
    func remove(_ ids: [String])
    func setCategories(_ categories: Set<UNNotificationCategory>)
    func isAuthorized() async -> Bool
}

/// The four native banners, and what their buttons do.
///
/// Allow never decides anything here: it goes through
/// `PermissionAnswering.answer`, which can refuse, and a refusal opens Review.
@MainActor
@Observable
final class NotificationAlerts: AlertPresenting {
    @ObservationIgnored private let context: @MainActor () -> AppContext?
    @ObservationIgnored private let center: any NotificationPosting
    @ObservationIgnored private var isRunning = false
    /// Session id to the request its banner shows ("" while there is none).
    @ObservationIgnored private var shown: [String: String] = [:]

    init(center: any NotificationPosting = SystemNotifications.shared, context: @escaping @MainActor () -> AppContext?) {
        self.center = center
        self.context = context
    }

    func start() {
        isRunning = true
        center.setCategories(Set(Self.buttonSets.map(Self.category)))
        SystemNotifications.shared.onAction = { [weak self] in self?.handle($0, info: $1) }
        watch()
    }

    func stop() { isRunning = false }

    // MARK: - Posting

    func present(_ alerts: [Alert]) {
        for alert in alerts where Self.isWanted(alert.kind, Preferences.shared) { post(alert) }
    }

    static func isWanted(_ kind: Alert.Kind, _ preferences: Preferences) -> Bool {
        guard !preferences.isPaused else { return false }
        return switch kind {
        case .needsYou:                  preferences.notifyNeedsYou
        case .done:                      preferences.notifyDone
        case .failed:                    preferences.notifyFailed
        case .limitReached:              preferences.notifyLimit
        // A sound and the amber gem say it.
        case .limitNear:                 false
        // Only for people who asked to be reminded: `remind(at:)`.
        case .limitReset:                false
        // Nothing to do, so only a sound.
        case .waiting:                   false
        }
    }

    private func post(_ alert: Alert) {
        guard let context = context() else { return }
        let ask = alert.session.flatMap { context.asks(for: $0.id).first }
        let permissions = context.services.permissions
        let metrics = alert.session.flatMap { context.services.data.metrics(for: $0.id) }
        let used = [metrics?.tokens.map { "\(TokenCount.short($0)) tokens" },
                    Preferences.shared.showCost ? metrics?.costUSD.map { Format.cost($0) } : nil].compactMap(\.self)
        let text = AlertText.make(alert, ask: ask.map {
            (permissions.summary($0), $0.warnings.first?.title, permissions.canAllowDirectly($0))
        }, showsCommand: Preferences.shared.showCommandsInBanners, used: used.isEmpty ? nil : used.joined(separator: " · "))

        let content = UNMutableNotificationContent()
        content.title = text.title
        content.body = text.body
        content.categoryIdentifier = Self.identifier(text.buttons)
        content.threadIdentifier = alert.session?.id ?? "limits"
        content.interruptionLevel = alert.kind == .needsYou ? .timeSensitive : .active
        content.userInfo = ["session": alert.session?.id ?? "", "ask": ask?.id ?? "", "kind": alert.kind.rawValue,
                            "resetsAt": alert.limit?.resetsAt?.timeIntervalSince1970 ?? 0]
        if let icon = AlertIcon.attachment(for: alert.kind) { content.attachments = [icon] }

        let id = Self.id(alert)
        if alert.kind == .needsYou, let session = alert.session { shown[session.id] = ask?.id ?? "" }
        let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        Task { _ = await center.add(request) }
    }

    func remind(at date: Date) async -> Bool {
        let wait = date.timeIntervalSinceNow
        guard wait > 0, await center.isAuthorized() else { return false }
        let text = AlertText.make(Alert(kind: .limitReset))
        let content = UNMutableNotificationContent()
        content.title = text.title
        content.body = text.body
        // The app's own sounds can't play this one: nothing happens in the app.
        if Preferences.shared.soundsEnabled { content.sound = .default }
        // The same id each time, so asking twice sets one reminder.
        return await center.add(UNNotificationRequest(identifier: "limit-reminder", content: content,
                                                      trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)))
    }

    // MARK: - Keeping banners true

    /// The request can arrive just after the state change, and an answer in
    /// the terminal makes a banner's buttons useless. Both are put right here.
    private func watch() {
        guard isRunning, let context = context() else { return }
        withObservationTracking {
            sync(context)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.watch() }
        }
    }

    private func sync(_ context: AppContext) {
        let pending = context.services.permissions.pending
        let sessions = context.sessions
        for (sessionID, askID) in shown {
            guard let session = sessions.first(where: { $0.id == sessionID }), session.state == .needsYou else {
                shown[sessionID] = nil
                center.remove(["needs-\(sessionID)"])
                continue
            }
            let current = pending.first { $0.sessionID == sessionID }?.id ?? ""
            if current != askID { post(Alert(kind: .needsYou, session: session)) }
        }
    }

    // MARK: - Buttons

    func handle(_ button: AlertText.Button?, info: [AnyHashable: Any]) {
        guard let context = context() else { return }
        let session = (info["session"] as? String).flatMap(context.session)
        let askID = info["ask"] as? String ?? ""
        let isWaiting = context.services.permissions.pending.contains { $0.id == askID }

        switch button {
        case .allow, .deny:
            // `answer` plays the sound, and opens Review when this can't be
            // allowed from a banner.
            guard let ask = context.services.permissions.pending.first(where: { $0.id == askID }) else { return }
            context.answer(ask, allow: button == .allow, from: .notification)
        case .review where isWaiting:
            context.actions.openPanel(.review(askID: askID))
        case .jump:
            if let session { context.jump(to: session) }
        case .seeError:
            context.actions.openPanel(session.map { .detail(sessionID: $0.id) } ?? .sessions)
        case .remind:
            guard let time = info["resetsAt"] as? Double, time > 0 else { return }
            Task { _ = await remind(at: Date(timeIntervalSince1970: time)) }
        case .review, nil:
            // The banner itself was clicked.
            switch (info["kind"] as? Int).flatMap(Alert.Kind.init) {
            case .needsYou where isWaiting:       context.actions.openPanel(.review(askID: askID))
            case .needsYou, .done:
                if let session { context.jump(to: session) } else { context.actions.openPanel(.sessions) }
            case .failed where session != nil:    context.actions.openPanel(.detail(sessionID: session?.id ?? ""))
            case .limitReached:                   context.actions.openPanel(.usage)
            default:                              context.actions.openPanel(.sessions)
            }
        }
    }

    // MARK: - Categories

    private static let buttonSets: [[AlertText.Button]] = [[.allow, .deny], [.review, .deny], [.jump], [.seeError], [.remind]]

    private static func identifier(_ buttons: [AlertText.Button]) -> String { buttons.map(\.rawValue).joined(separator: "-") }

    private static func category(_ buttons: [AlertText.Button]) -> UNNotificationCategory {
        UNNotificationCategory(identifier: identifier(buttons), actions: buttons.map {
            // Nobody should be able to allow a command from a locked screen.
            UNNotificationAction(identifier: $0.rawValue, title: $0.title,
                                 options: $0 == .allow ? [.authenticationRequired] : [])
        }, intentIdentifiers: [])
    }

    private static func id(_ alert: Alert) -> String {
        switch alert.kind {
        case .needsYou:     "needs-\(alert.session?.id ?? "")"
        case .done:         "done-\(alert.session?.id ?? "")"
        case .failed:       "failed-\(alert.session?.id ?? "")"
        case .limitReached, .limitNear: "limit"
        case .limitReset:   "limit-reminder"
        case .waiting:      "waiting-\(alert.session?.id ?? "")"
        }
    }
}

/// The real notification centre.
@MainActor
final class SystemNotifications: NSObject, NotificationPosting, UNUserNotificationCenterDelegate {
    static let shared = SystemNotifications()
    var onAction: (AlertText.Button?, [AnyHashable: Any]) -> Void = { _, _ in }
    private var center: UNUserNotificationCenter { .current() }

    override private init() {
        super.init()
        center.delegate = self
    }

    enum Access: Sendable { case notAsked, allowed, denied }

    func access() async -> Access {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: .notAsked
        case .denied:        .denied
        default:             .allowed
        }
    }
    func isAuthorized() async -> Bool { await access() == .allowed }

    /// Shows the system's question the first time; after that only System
    /// Settings can change the answer.
    func request() async -> Access {
        if await access() == .denied { Self.openSystemSettings() }
        else { _ = try? await center.requestAuthorization(options: [.alert, .sound]) }
        return await access()
    }

    static func openSystemSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") {
            NSWorkspace.shared.open(url)
        }
    }

    func add(_ request: UNNotificationRequest) async -> Bool {
        guard await isAuthorized() else { return false }
        return (try? await center.add(request)) != nil
    }
    func remove(_ ids: [String]) { center.removeDeliveredNotifications(withIdentifiers: ids) }
    func setCategories(_ categories: Set<UNNotificationCategory>) { center.setNotificationCategories(categories) }

    // Without this macOS hides banners while one of our windows is in front.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
        async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        let action = response.actionIdentifier
        let session = info["session"] as? String ?? "", ask = info["ask"] as? String ?? ""
        let kind = info["kind"] as? Int ?? -1, resetsAt = info["resetsAt"] as? Double ?? 0
        guard action != UNNotificationDismissActionIdentifier else { return }
        await MainActor.run {
            onAction(AlertText.Button(rawValue: action),
                     ["session": session, "ask": ask, "kind": kind, "resetsAt": resetsAt])
        }
    }
}
