import UserNotifications
import XCTest
@testable import ClaudeWatch

/// Stands in for the permission service. It answers by the shared rules: only
/// what `direct` lists may be allowed without the review screen.
@MainActor
@Observable
final class FakePermissions: PermissionAnswering {
    var pending: [PermissionAsk] = []
    var sent: [SentAnswer] = []
    var direct: Set<String> = []
    private(set) var answers: [String] = []

    func canAllowDirectly(_ ask: PermissionAsk) -> Bool { direct.contains(ask.id) }
    func summary(_ ask: PermissionAsk) -> String { ask.input["command"]?.string ?? ask.tool }
    func answer(_ id: String, allow: Bool, from source: PermissionSource) -> PermissionOutcome {
        guard pending.contains(where: { $0.id == id }) else { return .gone }
        if allow, !direct.contains(id) { return .needsReview }
        answers.append("\(allow ? "allow" : "deny") \(id)")
        pending.removeAll { $0.id == id }
        return .sent
    }
    func start() {}
    func stop() {}
    func sessionsChanged(_ sessions: [Session]) {}
}

@MainActor
final class FakeCenter: NotificationPosting {
    var posted: [UNNotificationRequest] = []
    var removed: [String] = []
    var allowed = true
    func add(_ request: UNNotificationRequest) async -> Bool { posted.append(request); return true }
    func remove(_ ids: [String]) { removed += ids }
    func setCategories(_ categories: Set<UNNotificationCategory>) {}
    func isAuthorized() async -> Bool { allowed }
}

@MainActor
final class NotificationTests: XCTestCase {
    private let permissions = FakePermissions()
    private let center = FakeCenter()
    private var context: AppContext!
    private var alerts: NotificationAlerts!
    private var opened: [PanelRoute] = []

    override func setUp() async throws {
        let model = IconModel()
        model.apply(SessionStore.Snapshot(sessions: [Self.session(.needsYou)]))
        context = AppContext(model: model, services: Services(
            data: NoSessionData(), usage: NoUsage(), permissions: permissions,
            alerts: NoAlerts(), updates: NoUpdates(), shortcuts: NoShortcuts()))
        context.actions.openPanel = { [unowned self] in opened.append($0) }
        alerts = NotificationAlerts(center: center) { [unowned self] in context }
        Preferences.shared.showCommandsInBanners = true
        Preferences.shared.pausedUntil = nil
    }

    override func tearDown() async throws {
        Preferences.shared.showCommandsInBanners = false
        Preferences.shared.pausedUntil = nil
        Preferences.shared.notifyDone = true
    }

    static func session(_ state: SessionState, error: String = "") -> Session {
        Session(id: "s1", state: state, chatName: "Clean old builds", projectName: "infra", cwd: "/tmp",
                ownerPID: 1, environment: Environment(label: "iTerm", isEditor: false, isRemote: false),
                errorType: error, lastMessage: "", updatedAt: Date(), firstSeen: Date(), lastTurnDuration: 182)
    }

    static func ask(_ command: String, warning: String? = nil) -> PermissionAsk {
        PermissionAsk(id: "a1", sessionID: "s1", agentID: "", tool: "Bash",
                      input: .object([.init(key: "command", value: .string(command))]), cwd: "/tmp",
                      transcriptPath: "", receivedAt: Date(),
                      warnings: warning.map { [RiskWarning(title: $0, detail: "")] } ?? [])
    }

    private func text(_ ask: (String, String?, Bool), shows: Bool = true) -> AlertText {
        AlertText.make(Alert(kind: .needsYou, session: Self.session(.needsYou)),
                       ask: (summary: ask.0, warning: ask.1, canAllow: ask.2), showsCommand: shows)
    }

    func testAllowIsOnlyOfferedForAShortSafeVisibleCommand() {
        XCTAssertEqual(text(("npm test", nil, true)).buttons, [.allow, .deny])
        XCTAssertEqual(text(("npm test", nil, true)).body, "npm test")
        XCTAssertEqual(text(("a long one…", nil, false)).buttons, [.review, .deny])
        XCTAssertEqual(text(("rm -rf x", "Deletes files outside infra", true)).buttons, [.review, .deny])
        let hidden = text(("npm test", nil, true), shows: false)
        XCTAssertEqual(hidden.buttons, [.review, .deny])
        XCTAssertFalse(hidden.body.contains("npm"))
    }

    func testWordsForTheOtherAlerts() {
        let done = AlertText.make(Alert(kind: .done, session: Self.session(.done)), used: "519k tokens")
        XCTAssertEqual(done.title, "Clean old builds is done")
        XCTAssertEqual(done.body, "infra · took 3:02 · 519k tokens")
        XCTAssertEqual(done.buttons, [.jump])
        XCTAssertEqual(AlertText.make(Alert(kind: .failed, session: Self.session(.failed, error: "server_error"))).buttons, [.seeError])
        let limit = RateLimit(window: .fiveHour, usedPercent: 100, resetsAt: nil)
        XCTAssertEqual(AlertText.make(Alert(kind: .limitReached, limit: limit)).title, "You hit your 5 hour limit")
        XCTAssertEqual(AlertText.make(Alert(kind: .limitReached, limit: limit)).buttons, [])
    }

    func testAllowGoesThroughTheServiceAndARefusalOpensReview() {
        permissions.pending = [Self.ask("npm test")]
        let info: [AnyHashable: Any] = ["session": "s1", "ask": "a1", "kind": Alert.Kind.needsYou.rawValue]
        alerts.handle(.allow, info: info)
        XCTAssertEqual(permissions.answers, [])
        XCTAssertEqual(opened, [.review(askID: "a1")])

        permissions.direct = ["a1"]
        alerts.handle(.allow, info: info)
        XCTAssertEqual(permissions.answers, ["allow a1"])
        // The same banner clicked again: already answered.
        alerts.handle(.allow, info: info)
        XCTAssertEqual(permissions.answers, ["allow a1"])
    }

    func testDenyAnswers() {
        permissions.pending = [Self.ask("npm test")]
        alerts.handle(.deny, info: ["session": "s1", "ask": "a1"])
        XCTAssertEqual(permissions.answers, ["deny a1"])
    }

    func testPauseAndSwitchesSilenceBanners() async {
        Preferences.shared.notifyDone = false
        alerts.present([Alert(kind: .done, session: Self.session(.done))])
        Preferences.shared.pausedUntil = Date().addingTimeInterval(60)
        alerts.present([Alert(kind: .failed, session: Self.session(.failed))])
        await settle()
        XCTAssertEqual(center.posted.count, 0)
        Preferences.shared.pausedUntil = Date().addingTimeInterval(-1)
        alerts.present([Alert(kind: .failed, session: Self.session(.failed))])
        await settle()
        XCTAssertEqual(center.posted.map(\.content.title), ["Clean old builds failed"])
    }

    /// The request often arrives a moment after the state change.
    func testBannerFollowsTheRequest() async {
        alerts.start()
        alerts.present([Alert(kind: .needsYou, session: Self.session(.needsYou))])
        await settle()
        XCTAssertEqual(center.posted.last?.content.categoryIdentifier, "jump")
        permissions.direct = ["a1"]
        permissions.pending = [Self.ask("npm test")]
        await settle()
        XCTAssertEqual(center.posted.last?.content.categoryIdentifier, "allow-deny")
        context.model.apply(SessionStore.Snapshot(sessions: [Self.session(.working)]))
        await settle()
        XCTAssertEqual(center.removed, ["needs-s1"])
        alerts.stop()
    }

    func testReminderNeedsAFutureTimeAndPermission() async {
        let past = await alerts.remind(at: Date().addingTimeInterval(-5))
        XCTAssertFalse(past)
        let future = await alerts.remind(at: Date().addingTimeInterval(500))
        XCTAssertTrue(future)
        center.allowed = false
        let refused = await alerts.remind(at: Date().addingTimeInterval(500))
        XCTAssertFalse(refused)
    }

    func testMenuListsWhoNeedsYouAndShowsTheShortcut() throws {
        permissions.pending = [Self.ask("npm test")]
        let menu = StatusMenu.make(context)
        XCTAssertEqual(menu.items.filter { !$0.isSeparatorItem }.map(\.title), [
            "Clean old builds needs you", "Open panel", "Usage", "Pause notifications for 1 hour",
            "Settings…", "About Claude Watch", "Quit"])
        XCTAssertEqual(menu.items[0].keyEquivalent, "j")
        XCTAssertEqual(menu.items[0].keyEquivalentModifierMask, [.command, .option])
        menu.performActionForItem(at: 0)
        XCTAssertEqual(opened, [.review(askID: "a1")])
    }

    private func settle() async { try? await Task.sleep(for: .milliseconds(150)) }
}
