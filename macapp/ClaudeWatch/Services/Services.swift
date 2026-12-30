import Foundation

/// The parts of the app that do the work, behind the protocols the screens use.
///
/// `context` gives the app's context once it exists; it is nil while the
/// services are being made.
@MainActor
struct Services {
    var data: any SessionDataSource
    var usage: any UsageSource
    var permissions: any PermissionAnswering
    var alerts: any AlertPresenting
    var updates: any Updating
    var shortcuts: any ShortcutRegistering
    var background: [any BackgroundTask] = []
    /// nil in tests about something else.
    var phone: PhoneService?

    static func live(_ context: @escaping @MainActor () -> AppContext?) -> Services {
        let data = DataService()
        let phone = PhoneService(context: context, nudger: PhoneNudger())
        return Services(
            data: data,
            usage: data,
            permissions: PermissionCenter(questions: phone.questions, onResumed: { context()?.actions.markResumed($0) }),
            alerts: NotificationAlerts(context: context),
            updates: AppUpdater(),
            shortcuts: GlobalShortcuts(),
            background: [HookRepair { context()?.actions.hooksChanged() }, phone],
            phone: phone
        )
    }

    func start() {
        data.start()
        usage.start()
        permissions.start()
        alerts.start()
        updates.start()
        background.forEach { $0.start() }
    }

    func stop() {
        data.stop()
        usage.stop()
        permissions.stop()
        alerts.stop()
        updates.stop()
        shortcuts.stop()
        background.forEach { $0.stop() }
    }
}
