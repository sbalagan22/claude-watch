import XCTest
@testable import ClaudeWatch

/// Figures for sessions without a status line, such as those in VS Code.
final class LocalFiguresTests: XCTestCase {
    func testLimitsClaudeCodeKeptOnDisk() throws {
        let file = #"{"numStartups":3,"cachedUsageUtilization":{"fetchedAtMs":1798475915613,"accountUuid":"x","utilization":{"five_hour":{"utilization":10,"utilization_precise":9.4,"resets_at":"2026-12-28T20:50:00+00:00"},"seven_day":{"utilization":5,"resets_at":"2027-01-03T12:00:00+00:00"},"seven_day_opus":null}}}"#
        let readings = AccountLimits.readings(Data(file.utf8))
        XCTAssertEqual(readings.map(\.kind), [.fiveHour, .weekly])
        XCTAssertEqual(readings.map(\.usedPercent), [10, 5])
        XCTAssertEqual(readings.first?.resetsAt, Date(timeIntervalSince1970: 1_798_491_000))
        XCTAssertEqual(try XCTUnwrap(readings.first).seenAt.timeIntervalSince1970, 1_798_475_915.613, accuracy: 0.01)
        for unknown in ["{}", "", #"{"cachedUsageUtilization":null}"#, #"{"cachedUsageUtilization":{"fetchedAtMs":1,"utilization":{"five_hour":null}}}"#] {
            XCTAssertEqual(AccountLimits.readings(Data(unknown.utf8)), [], "never 0 for unknown")
        }
    }

    @MainActor
    func testWarnsOnceWhenALimitIsNearlyUsedUp() throws {
        let now = Date(), reset = now.addingTimeInterval(3600)
        func limits(_ used: Double, resets: Date = reset) -> Limits {
            Limits(fiveHour: RateLimit(window: .fiveHour, usedPercent: used, resetsAt: resets),
                   weekly: RateLimit(window: .weekly, usedPercent: 40, resetsAt: now.addingTimeInterval(400_000)))
        }
        XCTAssertNil(limits(89.9).near(at: now))
        XCTAssertNil(limits(95, resets: now.addingTimeInterval(-1)).near(at: now), "it has reset")
        var reached = limits(100)
        reached.blockedBy = reached.fiveHour
        XCTAssertNil(reached.near(at: now))
        let near = try XCTUnwrap(limits(90).near(at: now))
        XCTAssertEqual(near.window, .fiveHour)

        let suite = "near-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(Preferences(defaults: defaults).shouldWarn(about: near))
        XCTAssertFalse(Preferences(defaults: defaults).shouldWarn(about: near), "not again after a relaunch")
        var next = near
        next.resetsAt = reset.addingTimeInterval(5 * 3600)
        XCTAssertTrue(Preferences(defaults: defaults).shouldWarn(about: next))

        let model = IconModel()
        model.apply(.init(sessions: [Fixture.session("a", .working)], isLoaded: true), near: near)
        XCTAssertEqual(StatusText.text(model), "Working · 90%")
        XCTAssertNotNil(Bundle.main.url(forResource: "claude-watch-sounds/limit-near", withExtension: "wav"))
    }

    func testAgeIsOnlyMentionedWhenOld() {
        let now = Date()
        func age(_ seconds: TimeInterval) -> String? {
            RateLimit(window: .weekly, usedPercent: 5, seenAt: now.addingTimeInterval(-seconds)).age(at: now)
        }
        XCTAssertNil(age(60))
        XCTAssertEqual(age(3 * 3600), "as of 3h ago")
    }

    func testCalendarColours() {
        func level(_ tokens: Int) -> Int { UsageCalendar.level(.init(start: Date(), tokens: tokens), step: 5000) }
        XCTAssertEqual([0, 1, 5000, 5001, 14_000, 300_000].map(level), [0, 1, 1, 2, 3, 4])
        XCTAssertEqual(UsageCalendar.step(Array(repeating: 12_000, count: 20) + [900_000]), 5000, "one busy day changes nothing")
        XCTAssertEqual(UsageCalendar.step([]), 1000)
        XCTAssertEqual(UsageCalendar.step([2_000_000_000]), 1_000_000_000)
    }

    func testChangeFromThePeriodBefore() {
        func change(_ tokens: [Int]) -> Double? {
            UsageReport(range: .day, tokens: tokens.last ?? 0,
                        bars: tokens.map { .init(start: Date(), tokens: $0) }, days: [], projects: [], models: []).change
        }
        XCTAssertEqual(change([1, 4, 6]), 0.5)
        XCTAssertNil(change([0, 6]), "nothing to compare with")
        XCTAssertNil(change([6]))
    }

    func testContextIsMeasuredAgainstTheCompactWindow() {
        let standard = CompactWindow()
        XCTAssertEqual(standard.full("claude-opus-5-6", used: 188_000), 367_000, "where Claude Code compacts")
        XCTAssertEqual(standard.full("claude-haiku-4-5"), 167_000)
        XCTAssertEqual(standard.size("claude-opus-5-6", used: 450_000), 1_000_000, "raised for this conversation")
        XCTAssertNil(standard.full("some-other-model"))

        let set = CompactWindow(settings: Data(#"{"autoCompactWindow":300000,"modelSettings":{"claude-opus-5-6":{"autoCompactWindow":500000},"claude-fable-5":{"autoCompactWindow":"auto"},"claude-sonnet-5-6":{"effortLevel":"high"}}}"#.utf8))
        XCTAssertEqual(set.size("claude-opus-5-6[1m]"), 500_000)
        XCTAssertEqual(set.size("claude-fable-5"), 400_000)
        XCTAssertEqual(set.size("claude-sonnet-5-6"), 300_000)
        XCTAssertEqual(CompactWindow(settings: Data(#"{"autoCompactEnabled":false}"#.utf8)).size("claude-opus-5-6"), 1_000_000)
        XCTAssertEqual(CompactWindow(settings: Data(#"{"env":{"CLAUDE_CODE_AUTO_COMPACT_WINDOW":"200000"}}"#.utf8)).size("claude-opus-5-6"), 200_000)
    }

    func testContextWindows() {
        XCTAssertEqual(ModelPrices.contextWindow("claude-opus-5-6"), 1_000_000)
        XCTAssertEqual(ModelPrices.contextWindow("claude-haiku-4-5-20251001"), 200_000)
        XCTAssertEqual(ModelPrices.contextWindow("claude-sonnet-4-5", used: 300_000), 1_000_000)
        XCTAssertNil(ModelPrices.contextWindow("some-other-model"))
    }

    func testContextAndLinesFromTheTranscript() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "cw-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        func reply(_ id: String, _ tokens: Int, side: Bool = false, file: String = "/a") -> String {
            #"{"type":"assistant","isSidechain":\#(side),"timestamp":"2026-12-28T10:00:00.000Z","message":{"model":"claude-opus-5-6","usage":{"input_tokens":2,"cache_creation_input_tokens":1000,"cache_read_input_tokens":\#(tokens)},"content":[{"type":"tool_use","id":"\#(id)","name":"Edit","input":{"file_path":"\#(file)"}}]}}"#
        }
        func result(_ id: String, _ result: String) -> String {
            #"{"type":"user","timestamp":"2026-12-28T10:00:01.000Z","message":{"content":[{"type":"tool_result","tool_use_id":"\#(id)"}]},"toolUseResult":\#(result)}"#
        }
        let lines = [reply("1", 50_000), result("1", ##"{"structuredPatch":[{"lines":[" a","-b","+c","+d"]}]}"##),
                     reply("2", 98_998, file: "/b"), result("2", #"{"type":"create","structuredPatch":[],"content":"one\ntwo\n"}"#),
                     reply("3", 5, side: true),
                     #"{"type":"user","permissionMode":"plan","timestamp":"2026-12-28T10:00:02.000Z","message":{"content":"Plan it"}}"#,
                     #"{"type":"user","timestamp":"2026-12-28T10:00:03.000Z","message":{"content":"<system-reminder>not the user</system-reminder>"}}"#,
                     #"{"type":"assistant","timestamp":"2026-12-28T10:00:04.000Z","message":{"model":"claude-opus-5-6","content":[{"type":"tool_use","id":"b","name":"Bash","input":{"command":"x && y","description":"Run the tests"}}]}}"#]
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        let activity = try await SessionTranscriptReader(path: url.path).refresh()
        XCTAssertEqual(activity.contextTokens, 100_000, "a subagent's reply says nothing about the main context")
        XCTAssertEqual(activity.linesAdded, 4)
        XCTAssertEqual(activity.linesRemoved, 1)
        XCTAssertEqual(activity.filesChanged, 2)
        XCTAssertEqual(activity.files.map(\.path), ["/b", "/a"], "the latest first")
        XCTAssertEqual(activity.files.map(\.added), [2, 2])
        XCTAssertEqual(activity.prompt, "Plan it")
        XCTAssertEqual(activity.promptCount, 1)
        XCTAssertEqual(activity.events.first?.text, "Run the tests", "in words, not the command")
        XCTAssertEqual(activity.mode, "plan")
        XCTAssertNotNil(activity.modeAt)
    }

    /// The newer of the last hook event and the last prompt.
    @MainActor func testPermissionMode() {
        var session = Fixture.session("m", .working)
        XCTAssertNil(session.mode(nil))
        var metrics = SessionMetrics(mode: "plan", modeAt: session.updatedAt - 5)
        XCTAssertEqual(session.mode(metrics), .plan, "the event didn't say")
        session.permissionMode = "acceptEdits"
        XCTAssertEqual(session.mode(metrics), .acceptEdits)
        metrics.modeAt = session.updatedAt + 5
        XCTAssertEqual(session.mode(metrics), .plan)
        XCTAssertEqual(PermissionMode("default")?.title, "Manual")
        XCTAssertEqual(PermissionMode("somethingNew")?.title, "somethingNew")
    }

    func testShellEditsAndQueuedPrompts() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "cw-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let lines = [
            #"{"type":"user","timestamp":"2026-12-28T10:00:00.000Z","message":{"content":[{"type":"text","text":"First"}]}}"#,
            #"{"type":"user","timestamp":"2026-12-28T10:00:01.000Z","message":{"content":[{"type":"tool_result","tool_use_id":"1"}]},"toolUseResult":{"stdout":"","bashEditDiff":{"files":[{"filePath":"/a","hunks":[{"lines":[" x","+y","+z","-w"]}]}],"changedFiles":["/a","/b"]}}}"#,
            #"{"type":"attachment","timestamp":"2026-12-28T10:00:02.000Z","attachment":{"type":"queued_command","commandMode":"task-notification","prompt":"done"}}"#,
            #"{"type":"attachment","timestamp":"2026-12-28T10:00:03.000Z","attachment":{"type":"queued_command","commandMode":"prompt","prompt":[{"type":"text","text":"<ide_opened_file>x</ide_opened_file>"},{"type":"text","text":"Also this"}]}}"#,
        ]
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        let activity = try await SessionTranscriptReader(path: url.path).refresh()
        XCTAssertEqual(Set(activity.files.map(\.path)), ["/a", "/b"])
        XCTAssertEqual([activity.linesAdded, activity.linesRemoved], [2, 1])
        XCTAssertEqual(activity.prompt, "Also this")
        XCTAssertEqual(activity.promptCount, 2)
    }
}
