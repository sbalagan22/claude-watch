import AppKit
import XCTest
@testable import ClaudeWatch

@MainActor
final class BaseTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "cw-tests"

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    // MARK: - Alerts and sounds

    private func snapshot(_ sessions: [Session]) -> SessionStore.Snapshot {
        .init(sessions: sessions, unseenDone: Set(sessions.filter { $0.state == .done }.map(\.id)), isLoaded: true)
    }

    func testAlertsReportOnlyWhatChanged() {
        let working = snapshot([Fixture.session("a", .working), Fixture.session("b", .needsYou)])
        XCTAssertTrue(Alert.changes(from: working, to: working).isEmpty)

        let later = snapshot([Fixture.session("a", .done), Fixture.session("b", .failed), Fixture.session("c", .needsYou)])
        XCTAssertEqual(Alert.changes(from: working, to: later).map(\.kind), [.needsYou, .failed, .done])
    }

    func testALimitIsOneAlertHoweverManySessionsItStops() {
        let limit = Fixture.limitsReached.reached(at: Fixture.now)
        let before = snapshot([Fixture.session("a", .working), Fixture.session("b", .working)])
        let after = snapshot([Fixture.session("a", .failed, error: "rate_limit"),
                              Fixture.session("b", .failed, error: "rate_limit")])
        XCTAssertEqual(Alert.changes(from: before, to: after, newLimit: limit).map(\.kind), [.limitReached])
        XCTAssertEqual(Alert.changes(from: after, to: after, oldLimit: limit, newLimit: limit), [])
        XCTAssertEqual(Alert.changes(from: after, to: after, oldLimit: limit), [], "a reply on extra usage is not a reset")
    }

    func testAResetIsReportedOnce() {
        var resets = LimitResets()
        let end = Fixture.limits.fiveHour!.resetsAt!
        XCTAssertEqual(resets.update(Fixture.limits, at: Fixture.now), [])
        XCTAssertEqual(resets.update(nil, at: Fixture.now), [], "figures that go away are not a reset")
        XCTAssertEqual(resets.update(Fixture.limits, at: end).map(\.limit?.window), [.fiveHour], "even before new figures arrive")
        XCTAssertEqual(resets.update(Fixture.limits, at: end.addingTimeInterval(1)), [])
    }

    func testAResetIsQuietWhileAnotherLimitStopsClaude() {
        var resets = LimitResets(), limits = Fixture.limits
        limits.blockedBy = limits.weekly
        _ = resets.update(limits, at: Fixture.now)
        XCTAssertEqual(resets.update(limits, at: limits.fiveHour!.resetsAt!), [])
        XCTAssertEqual(resets.update(limits, at: limits.weekly!.resetsAt!).map(\.limit?.window), [.weekly])
    }

    func testWaitingIsReportedWhenATurnLeavesWorkRunning() {
        let waiting = snapshot([Fixture.session("a", .waiting)])
        XCTAssertEqual(Alert.changes(from: snapshot([Fixture.session("a", .working)]), to: waiting).map(\.kind), [.waiting])
        XCTAssertEqual(Alert.changes(from: snapshot([Fixture.session("a", .scheduled)]), to: waiting), [])
        XCTAssertEqual(Alert.changes(from: snapshot([]), to: waiting), [])
    }

    func testSoundsDoNotStack() {
        var played: [SoundPlayer.Sound] = []
        let player = SoundPlayer(prefs: Preferences(defaults: defaults)) { played.append($0) }
        let now = Date()
        player.play([Alert(kind: .done), Alert(kind: .needsYou), Alert(kind: .done)], at: now)
        XCTAssertEqual(played, [.needsYou], "one sound, for the most urgent")
        player.play([Alert(kind: .done)], at: now.addingTimeInterval(0.5))
        XCTAssertEqual(played, [.needsYou])
        player.play([Alert(kind: .done)], at: now.addingTimeInterval(2))
        XCTAssertEqual(played, [.needsYou, .done])
    }

    func testEachSoundCanBeTurnedOff() {
        let prefs = Preferences(defaults: defaults)
        var played: [SoundPlayer.Sound] = []
        let player = SoundPlayer(prefs: prefs) { played.append($0) }
        prefs.setPlays(.needsYou, false)
        player.play([Alert(kind: .needsYou), Alert(kind: .done)])
        XCTAssertEqual(played, [.done], "a muted alert does not silence the others")
        prefs.setPlays(.approve, true)
        prefs.pausedUntil = Date().addingTimeInterval(60)
        player.play(.approve)
        prefs.pausedUntil = nil
        prefs.soundsEnabled = false
        player.play(.approve)
        XCTAssertEqual(played, [.done])
    }

    func testEverySoundIsBundled() {
        for sound in SoundPlayer.Sound.allCases {
            let url = Bundle.main.url(forResource: "claude-watch-sounds/\(sound.rawValue)", withExtension: "wav")
            XCTAssertNotNil(url.flatMap { NSSound(contentsOf: $0, byReference: true) }, sound.rawValue)
        }
    }

    func testEveryIconIsBundled() {
        for name in UIIcon.allCases.map({ "ui/\($0.rawValue)" }) + IconState.allCases.map({ "still/\($0.assetName)" }) {
            let url = Bundle.main.url(forResource: name, withExtension: "svg")
            XCTAssertNotNil(url.flatMap(NSImage.init(contentsOf:)), name)
        }
    }

    // MARK: - Preferences

    func testPreferencesAreKept() {
        let prefs = Preferences(defaults: defaults)
        prefs.rowSize = .compact
        prefs.setPlays(.done, false)
        prefs.setShortcut(KeyCombo(keyCode: 49, modifiers: [.command, .shift], key: "Space"), for: .openPanel)
        let again = Preferences(defaults: defaults)
        XCTAssertEqual(again.rowSize, .compact)
        XCTAssertFalse(again.plays(.done))
        XCTAssertEqual(again.shortcut(.openPanel).display, "⇧⌘Space")
        again.setShortcut(nil, for: .openPanel)
        XCTAssertEqual(again.shortcut(.openPanel).display, "⌥⌘C")
    }

    /// Someone who turned the 1.0 sound off must not start hearing 2.0's.
    func testVersion1SoundSettingCarriesOver() {
        XCTAssertTrue(Preferences(defaults: defaults).soundsEnabled)
        defaults.set(false, forKey: "playSoundOnDone")
        XCTAssertFalse(Preferences(defaults: defaults).soundsEnabled)
    }

    func testEveryAlertSoundCanBeHeardInSettings() {
        XCTAssertEqual(Set(GemState.allCases.compactMap(\.sound)), Set(SoundPlayer.Sound.allCases).subtracting([.approve, .deny]))
        let prefs = Preferences(defaults: defaults)
        prefs.soundsEnabled = false
        var played: [SoundPlayer.Sound] = []
        let player = SoundPlayer(prefs: prefs) { played.append($0) }
        for state in GemState.allCases { player.preview(state.sound) }
        XCTAssertEqual(played, [.waiting, .needsYou, .done, .failed, .limitNear, .limitReached, .limitReset], "also while sounds are off")
    }

    func testAlertsStartOnAndClickSoundsOff() {
        let prefs = Preferences(defaults: defaults)
        XCTAssertEqual(SoundPlayer.Sound.allCases.filter(prefs.plays), [.needsYou, .done, .failed, .limitReached, .limitNear, .limitReset, .waiting])
        prefs.setPlays(.approve, true)
        XCTAssertEqual(SoundPlayer.Sound.allCases.filter(Preferences(defaults: defaults).plays),
                       [.needsYou, .done, .failed, .limitReached, .limitNear, .limitReset, .waiting, .approve], "a choice is kept")
    }

    func testVersion1SilenceCoversEverySound() {
        defaults.set(false, forKey: "playSoundOnDone")
        XCTAssertEqual(SoundPlayer.Sound.allCases.filter(Preferences(defaults: defaults).plays), [])
    }

    func testShortcutsMatchTheDesign() {
        XCTAssertEqual(ShortcutAction.allCases.map(\.defaultCombo.display), ["⌥⌘C", "⌥⌘J", "⌘↩", "⌘⌫", "⌘F"])
    }

    // MARK: - Permissions

    func testAllowGoesToReviewWhenItMust() throws {
        let context = Fixture.context(Fixture.sessions, asks: Fixture.asks)
        let permissions = try XCTUnwrap(context.services.permissions as? FixturePermissions)
        var opened: [PanelRoute] = [], resumed: [String] = []
        context.actions.openPanel = { opened.append($0) }
        context.actions.markResumed = { resumed.append($0) }

        XCTAssertEqual(context.answer(Fixture.asks[1], allow: true, from: .notification), .needsReview)
        XCTAssertEqual(opened, [.review(askID: "2")])
        XCTAssertTrue(permissions.answers.isEmpty)

        XCTAssertEqual(context.answer(Fixture.asks[0], allow: true, from: .list), .sent)
        XCTAssertEqual(resumed, ["a"])
        XCTAssertEqual(context.answer(Fixture.asks[0], allow: true, from: .list), .gone)
    }

    /// ⌘↩ in the list could hit a request nobody has read.
    func testShortcutsAnswerOnlyOnTheReviewScreen() throws {
        let context = Fixture.context(Fixture.sessions, asks: Fixture.asks)
        let permissions = try XCTUnwrap(context.services.permissions as? FixturePermissions)
        context.perform(.allow)
        context.perform(.deny)
        XCTAssertTrue(permissions.answers.isEmpty)
        context.route = .review(askID: "1")
        context.perform(.deny)
        XCTAssertEqual(permissions.answers.map(\.id), ["1"])
        XCTAssertEqual(context.route, .sessions)
    }

    func testWithoutAServiceNothingIsAnswered() {
        let context = AppContext(model: IconModel(), services: .live { nil })
        XCTAssertTrue(context.services.permissions.pending.isEmpty)
        XCTAssertEqual(context.services.permissions.answer("1", allow: true, from: .review), .gone)
    }

    // MARK: - Values

    func testLimits() {
        XCTAssertNil(Fixture.limits.reached(at: Fixture.now))
        XCTAssertEqual(Fixture.limitsReached.reached(at: Fixture.now)?.window, .fiveHour)
        XCTAssertNil(Fixture.limitsReached.reached(at: Fixture.now.addingTimeInterval(8000)), "over once it has reset")
        var full = Fixture.limits
        full.fiveHour?.usedPercent = 100
        XCTAssertNil(full.reached(at: Fixture.now), "extra usage keeps working at 100%")
        full.blockedBy = RateLimit(window: .weekly, usedPercent: 100)
        XCTAssertNotNil(full.reached(at: Fixture.now), "no known reset time")
    }

    func testFormats() {
        XCTAssertEqual(Format.duration(95), "1:35")
        XCTAssertEqual(Format.duration(3730), "1:02:10")
        XCTAssertEqual(Format.remaining(20), "1m")
        XCTAssertEqual(Format.remaining(7139), "1h 59m")
        XCTAssertEqual(Format.remaining(187_200), "2d 4h")
        XCTAssertEqual(Format.cost(nil), "—")
        XCTAssertEqual(Format.cost(1234.5), "$1,234.50")
        XCTAssertEqual(Format.percent(99.9), "99%", "never rounds up to a full limit")
    }

    func testSearch() {
        func ids(_ query: String) -> [String] { SessionList.filter(Fixture.sessions, query).map(\.id) }
        XCTAssertEqual(ids(""), ["a", "b", "c", "d", "e"])
        XCTAssertEqual(ids("API"), ["c", "d"])
        XCTAssertEqual(ids("api flaky"), ["d"])
        XCTAssertEqual(ids("ghostty"), ["b"])
        XCTAssertEqual(ids("zzz"), [])
    }

    func testGitBranch() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "cw-branch-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: file) }
        func branch(_ lines: [String]) throws -> String? {
            try lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
            return GitBranch.current(transcript: file.path)
        }
        let old = #"{"type":"user","gitBranch":"main"}"#
        XCTAssertEqual(try branch([old, #"{"type":"user","gitBranch":"feat/billing"}"#]), "feat/billing", "the last one counts")
        XCTAssertEqual(try branch([old, #"{"text":"\"gitBranch\":\"fake\""}"#]), "main", "text in a chat doesn't")
        XCTAssertEqual(try branch([old, #"{"gitBranch":"HEAD"}"#]), "")
        XCTAssertNil(try branch([old, String(repeating: "x", count: 200_000)]), "too far back to tell")
        XCTAssertNil(GitBranch.current(transcript: "/nowhere.jsonl"))
    }

    func testFixturesDecode() throws {
        for event in HookEvent.allCases {
            let url = Bundle(for: Self.self).url(forResource: event.rawValue, withExtension: "json", subdirectory: "Fixtures/hooks")
            let payload = try JSON.parse([UInt8](Data(contentsOf: XCTUnwrap(url, event.rawValue))))
            XCTAssertEqual(payload?["hook_event_name"]?.string, event.rawValue)
        }
    }
}
