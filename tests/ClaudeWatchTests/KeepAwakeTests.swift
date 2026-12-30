import XCTest
@testable import ClaudeWatch

@MainActor
final class KeepAwakeTests: XCTestCase {
    private var held = 0
    private var isOn = true
    private var changedGrace: Duration?

    private func make(grace: Duration) -> KeepAwake {
        KeepAwake(grace: { [unowned self] in changedGrace ?? grace }, isEnabled: { [unowned self] in isOn },
                  hold: { [unowned self] in held += 1; return 7 }, letGo: { [unowned self] _ in held -= 1 })
    }

    func testOnlyWorkAndBackgroundWorkHoldIt() {
        for state in SessionState.allCases {
            let awake = make(grace: .seconds(60))
            awake.update([Fixture.session("a", state)])
            XCTAssertEqual(awake.isHolding, state == .working || state == .waiting, "\(state)")
            awake.stop()
            XCTAssertEqual(held, 0)
        }
    }

    func testCountdownIsCancelledWhenWorkRestarts() async throws {
        let awake = make(grace: .milliseconds(150))
        awake.update([Fixture.session("a", .working)])
        awake.update([Fixture.session("a", .done)])
        XCTAssertTrue(awake.isHolding, "held for the countdown")
        awake.update([Fixture.session("a", .working)])
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(awake.isHolding)
        awake.update([])
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(awake.isHolding)
        XCTAssertEqual(held, 0)
    }

    func testNewLengthCountsFromWhenWorkFinished() async throws {
        let awake = make(grace: .seconds(60))
        awake.sync()
        XCTAssertFalse(awake.isHolding, "nothing has worked yet")
        awake.update([Fixture.session("a", .working)])
        awake.update([])
        try await Task.sleep(for: .milliseconds(100))
        changedGrace = .milliseconds(50)
        awake.sync()
        XCTAssertFalse(awake.isHolding, "that time has already passed")
        changedGrace = .milliseconds(600)
        awake.sync()
        XCTAssertTrue(awake.isHolding, "dragged back up")
        try await Task.sleep(for: .milliseconds(900))
        XCTAssertFalse(awake.isHolding)
        XCTAssertEqual(held, 0)
    }

    func testMinutesAreKeptWithinRange() throws {
        let name = "keep-awake-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(Preferences(defaults: defaults).keepAwakeMinutes, 5)
        Preferences(defaults: defaults).keepAwakeMinutes = 45
        XCTAssertEqual(Preferences(defaults: defaults).keepAwakeMinutes, 45)
        defaults.set(500, forKey: "keepAwakeMinutes")
        XCTAssertEqual(Preferences(defaults: defaults).keepAwakeMinutes, 60)
    }

    func testTurningItOffLetsGoAtOnce() {
        let awake = make(grace: .seconds(60))
        awake.update([Fixture.session("a", .working)])
        isOn = false
        awake.sync()
        XCTAssertFalse(awake.isHolding)
    }
}
