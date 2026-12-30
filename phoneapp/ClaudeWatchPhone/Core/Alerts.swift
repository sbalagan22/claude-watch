import Foundation
import UserNotifications
import WatchLink

/// How an alert gets to the owner of the phone.
///
/// `LocalAlerts` is the only one there is: the app has to be running, or be
/// woken for a moment by the Mac over Bluetooth, to notice anything. Real push would be a second
/// one. It needs a paid Apple Developer account for the push entitlement and a
/// key, a small relay server that holds that key, and the Mac telling the relay
/// that something happened (never what: the relay should not learn any names).
/// The phone would hand its device token to the Mac when it connects.
@MainActor
protocol AlertDelivery: AnyObject {
    func deliver(_ alert: LinkAlert)
}

@MainActor
final class LocalAlerts: NSObject, AlertDelivery, @preconcurrency UNUserNotificationCenterDelegate {
    /// A banner was tapped.
    var open: (String) -> Void = { _ in }
    /// The chat on screen right now needs no banner.
    var visibleSession: () -> String? = { nil }

    private var center: UNUserNotificationCenter { .current() }

    func start() { center.delegate = self }

    func isAllowed() async -> Bool? {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: nil
        case .denied: false
        default: true
        }
    }

    func ask() async -> Bool { (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false }

    /// The Mac's own sounds.
    private static func sound(_ kind: LinkAlert.Kind) -> UNNotificationSound {
        let name = switch kind {
        case .needsYou: "needs-you"
        case .done: "done"
        case .failed: "failed"
        case .limit: "limit-reached"
        }
        return UNNotificationSound(named: .init("\(name).wav"))
    }

    /// In a few seconds, so there is time to lock the phone.
    func test(_ kind: LinkAlert.Kind) {
        let content = UNMutableNotificationContent()
        content.title = LinkAlert.title(kind)
        content.body = "This is a test"
        content.sound = Self.sound(kind)
        center.add(UNNotificationRequest(identifier: "test", content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: 4, repeats: false)))
    }

    func deliver(_ alert: LinkAlert) {
        guard PhoneSettings.shared.alertsOn, PhoneSettings.shared.alerts.contains(alert.kind), alert.sessionID == nil || alert.sessionID != visibleSession() else { return }
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.subtitle = alert.subtitle
        content.body = alert.body
        content.sound = Self.sound(alert.kind)
        if let id = alert.sessionID {
            content.userInfo = ["session": id]
            content.threadIdentifier = id
        }
        if alert.kind == .needsYou { content.interruptionLevel = .active }
        // One banner per session and kind: the newest replaces the last.
        center.add(UNNotificationRequest(identifier: "\(alert.kind.rawValue) \(alert.sessionID ?? "")", content: content, trigger: nil))
    }

    /// Answered or gone: an old "needs you" would only mislead.
    func clearNeedsYou(except waiting: Set<String>) {
        Task {
            let old = await center.deliveredNotifications().map(\.request.identifier).filter { $0.hasPrefix("\(LinkAlert.Kind.needsYou.rawValue) ") }
            center.removeDeliveredNotifications(withIdentifiers: old.filter { !waiting.contains(String($0.dropFirst(LinkAlert.Kind.needsYou.rawValue.count + 1))) })
        }
    }

    func clearAll() { center.removeAllDeliveredNotifications() }

    // With completion handlers, not async: iOS has to be answered on the main
    // thread, and the async versions answer from another one, which ends the app.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .sound, .list])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        if let id = response.notification.request.content.userInfo["session"] as? String { open(id) }
        done()
    }
}
