import XCTest
@testable import ClaudeWatch

/// From what Claude Code writes to what the screens read, with the real helper.
@MainActor
final class DataServiceTests: XCTestCase {
    private var home: URL!
    private var service: DataService!
    private var preferences: Preferences!
    private var statusLineChanges = 0

    override func setUp() async throws {
        home = FileManager.default.temporaryDirectory.appending(path: "cw-data-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let suite = "cw-data-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        preferences = Preferences(defaults: defaults)
        service = makeService()
    }

    override func tearDown() async throws {
        service.stop()
        try? FileManager.default.removeItem(at: home)
    }

    private var support: URL { home.appending(path: "Library/Application Support/claude_watch") }
    private var statusLines: URL { support.appending(path: SupportFolder.statusLine) }

    private func makeService() -> DataService {
        let projects = home.appending(path: "projects")
        return DataService(historyFile: support.appending(path: "usage.db"), statusLineFolder: statusLines,
                           projectsFolder: { projects }, preferences: preferences,
                           applyStatusLine: { [unowned self] in statusLineChanges += 1 })
    }

    /// Runs a status line the way Claude Code does. Gives what it printed.
    @discardableResult
    private func runStatusLine(_ payload: String, original: String?) throws -> (output: Data, status: Int32) {
        let helper = try XCTUnwrap(Bundle.main.url(forAuxiliaryExecutable: "claude-watch-hook"))
        let settings = JSON.object(original.map {
            [.init(key: "statusLine", value: .object([.init(key: "type", value: .string("command")), .init(key: "command", value: .string($0))]))]
        } ?? [])
        let command = try XCTUnwrap(StatusLineSetting.wrapping(settings, helper: helper.path)["statusLine"]?["command"]?.string)
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", command]
        process.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        // Off this thread: a payload larger than a pipe would block otherwise.
        let writer = input.fileHandleForWriting, data = Data(payload.utf8)
        DispatchQueue.global().async { try? writer.write(contentsOf: data); try? writer.close() }
        let printed = try output.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        return (printed, process.terminationStatus)
    }

    private func payload(used: Double = 64, cost: Double = 2.41, transcript: String = "", padding: Int = 0) -> String {
        let resets = Int(Date().timeIntervalSince1970) + 3600
        return #"{"session_id":"s1","transcript_path":"\#(transcript)","workspace":{"x":"\#(String(repeating: "p", count: padding))"},"model":{"id":"claude-opus-5-6"},"cost":{"total_cost_usd":\#(cost),"total_lines_added":1,"total_lines_removed":0},"context_window":{"total_input_tokens":162000,"context_window_size":200000,"used_percentage":81},"rate_limits":{"five_hour":{"used_percentage":\#(used),"resets_at":\#(resets)}}}"#
    }

    private func reply(_ id: String, output: Int = 1_000_000, session: String = "s1") -> String {
        let now = Date().formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        return #"{"type":"assistant","timestamp":"\#(now)","sessionId":"\#(session)","cwd":"/code/api","message":{"id":"\#(id)","model":"claude-opus-5-6","usage":{"input_tokens":0,"output_tokens":\#(output)}}}"# + "\n"
    }

    private func write(_ text: String, session: String = "s1") throws -> String {
        let url = home.appending(path: "projects/p/\(session).jsonl")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url.path
    }

    private func session(_ path: String, id: String = "s1") -> Session {
        Session(id: id, state: .working, chatName: "", projectName: "api", cwd: "/code/api", transcriptPath: path,
                ownerPID: 1, environment: .init(label: "Terminal", isEditor: false, isRemote: false),
                errorType: "", lastMessage: "", updatedAt: Date(), firstSeen: Date())
    }

    private func wait(_ what: String, until done: () -> Bool) async throws {
        for _ in 0..<100 where !done() { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(done(), what)
    }

    // MARK: - The helper

    func testTheUsersStatusLineIsUntouched() throws {
        let sent = payload(padding: 300_000)
        let result = try runStatusLine(sent, original: "cat; exit 7")
        XCTAssertEqual(result.output, Data(sent.utf8))
        XCTAssertEqual(result.status, 7)
        let saved = try Data(contentsOf: statusLines.appending(path: "s1.json"))
        XCTAssertLessThan(saved.count, 1000, "only the figures are kept")
        XCTAssertEqual(StatuslineReport([UInt8](saved))?.costUSD, 2.41)
        XCTAssertFalse(FileManager.default.fileExists(atPath: support.appending(path: "sessions").path))
    }

    func testWithoutAStatusLineNothingIsPrinted() throws {
        let result = try runStatusLine(payload(), original: nil)
        XCTAssertEqual(result.output, Data())
        XCTAssertEqual(result.status, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: statusLines.appending(path: "s1.json").path))
    }

    func testBadInputStillReachesTheUsersStatusLine() throws {
        for bad in ["", "not json", #"{"session_id":"../../evil"}"#] {
            XCTAssertEqual(try runStatusLine(bad, original: "cat").output, Data(bad.utf8))
        }
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: statusLines.path)) ?? [], [])
    }

    func testUnchangedFiguresDoNotRewriteTheFile() throws {
        let sent = payload(), file = statusLines.appending(path: "s1.json").path
        func inode() throws -> Int? { try FileManager.default.attributesOfItem(atPath: file)[.systemFileNumber] as? Int }
        try runStatusLine(sent, original: nil)
        let first = try inode()
        try runStatusLine(sent, original: nil)
        XCTAssertEqual(try inode(), first)
        try runStatusLine(payload(cost: 3), original: nil)
        XCTAssertNotEqual(try inode(), first)
    }

    // MARK: - The service

    func testStatusLineAndTranscriptReachTheScreens() async throws {
        let path = try write(reply("m1") + reply("m1"))
        service.sessionsChanged([session(path)])
        service.start()
        try await wait("today's cost") { service.costToday == 20 }
        XCTAssertNil(service.limits, "nothing has reported limits yet")
        XCTAssertNil(service.metrics(for: "s1")?.contextPercent)

        try runStatusLine(payload(transcript: path), original: nil)
        try await wait("limits") { service.limits?.fiveHour?.usedPercent == 64 }
        let metrics = try XCTUnwrap(service.metrics(for: "s1"))
        XCTAssertEqual(metrics.contextPercent, 81)
        XCTAssertEqual(metrics.outputTokens, 1_000_000)
        XCTAssertEqual(metrics.costUSD, 20, "Claude Code's counter had started over")
        XCTAssertEqual(metrics.model, "Opus 5.6")
        XCTAssertNil(service.limits?.weekly)
        XCTAssertNil(service.limits?.reached(at: Date()))
        XCTAssertEqual(service.report(.day)?.projects.map(\.name), ["api"])
        XCTAssertEqual(service.report(.month)?.costUSD, 20)
    }

    /// During a long turn no hook fires, but the tokens still go up.
    func testTokensGoUpWhileTheListIsOpen() async throws {
        let path = try write(reply("m1"))
        service.sessionsChanged([session(path)])
        service.start()
        try await wait("ready") { service.tokensToday == 1_000_000 }
        let open = Task { await service.followList() }
        defer { open.cancel() }
        _ = try write(reply("m1") + reply("m2", output: 500_000))
        try await wait("the new reply") { service.tokensToday == 1_500_000 }
        // These follow a moment later.
        try await wait("the session's own") { service.metrics(for: "s1")?.tokens == 1_500_000 }
        try await wait("the project's") { service.report(.day)?.projects.first?.tokens == 1_500_000 }
    }

    func testLimitsAreFetchedWhenASessionFinishes() async throws {
        let account = home.appending(path: "account.json")
        func save(_ used: Double) throws {
            let now = Date(), reset = now.addingTimeInterval(9000).formatted(.iso8601)
            try Data(#"{"cachedUsageUtilization":{"fetchedAtMs":\#(now.timeIntervalSince1970 * 1000),"utilization":{"five_hour":{"utilization":\#(used),"resets_at":"\#(reset)"}}}}"#.utf8).write(to: account)
        }
        try save(4)
        let (asked, ask) = AsyncStream.makeStream(of: Void.self)
        func make() -> DataService {
            DataService(historyFile: home.appending(path: "limits.db"), statusLineFolder: statusLines, accountFile: account,
                        requestLimits: { ask.yield(); try? await Task.sleep(for: .milliseconds(50)); return true },
                        preferences: preferences, applyStatusLine: {})
        }
        preferences.liveLimits = false
        let silent = make()
        silent.start()
        try await wait("the saved figure") { silent.limits?.fiveHour?.usedPercent == 4 }
        silent.stop()

        preferences.liveLimits = true
        let live = make()
        defer { live.stop() }
        live.start()
        var requests = asked.makeAsyncIterator()
        await requests.next()
        try save(16)
        try await wait("the new figure") { live.limits?.fiveHour?.usedPercent == 16 }
        var working = session("")
        live.sessionsChanged([working, session("", id: "s2")])
        // More than the ten seconds between two requests.
        live.forgetLastRequest()
        try save(17)
        working.state = .done
        live.sessionsChanged([working, session("", id: "s2")])
        await requests.next()
        try await wait("after one of two sessions finished") { live.limits?.fiveHour?.usedPercent == 17 }
    }

    func testLimitsAnswer() {
        XCTAssertEqual(LimitsRequest.isAnswer(Data(#"{"type":"control_response","response":{"subtype":"success","request_id":"limits","response":{}}}"#.utf8)), true)
        XCTAssertEqual(LimitsRequest.isAnswer(Data(#"{"type":"control_response","response":{"subtype":"error","request_id":"limits","error":"x"}}"#.utf8)), false)
        XCTAssertNil(LimitsRequest.isAnswer(Data(#"{"type":"control_response","response":{"subtype":"success","request_id":"1"}}"#.utf8)))
        XCTAssertNil(LimitsRequest.isAnswer(Data("noise".utf8)))
        XCTAssertFalse(LimitsRequest.ask("/usr/bin/true"), "it quit without an answer")
    }

    func testSwitchingTheStatusLineOffForgetsWhatItSaid() async throws {
        service.start()
        try runStatusLine(payload(), original: nil)
        try await wait("a report") { service.metrics(for: "s1")?.contextPercent == 81 }
        preferences.statusLineEnabled = false
        try await wait("forgotten") { service.metrics(for: "s1")?.contextPercent == nil && statusLineChanges == 1 }
        preferences.statusLineEnabled = true
        try await wait("back") { service.metrics(for: "s1")?.contextPercent == 81 && statusLineChanges == 2 }
    }

    /// The shape in Claude Code's documentation.
    func testDocumentedStatusLine() throws {
        let file = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "full", withExtension: "json", subdirectory: "Fixtures/statusline"))
        var text = try String(contentsOf: file, encoding: .utf8)
        text = text.replacingOccurrences(of: "abc123...", with: "abc123")
        XCTAssertEqual(try runStatusLine(text, original: "cat").output, Data(text.utf8))
        let report = try XCTUnwrap(StatuslineReport([UInt8](Data(contentsOf: statusLines.appending(path: "abc123.json")))))
        XCTAssertEqual(report.costUSD, 0.01234)
        XCTAssertEqual(report.linesAdded, 156)
        XCTAssertEqual(report.contextPercent, 8)
        XCTAssertEqual(report.limits.map(\.usedPercent), [23.5, 41.2])
    }

    func testFullUseIsNotALimitReached() async throws {
        service.start()
        try runStatusLine(payload(used: 100), original: nil)
        try await wait("limits") { service.limits?.fiveHour?.usedPercent == 100 }
        XCTAssertNil(service.limits?.reached(at: Date()), "extra usage may be on")
    }

    func testDetailFollowsTheTranscript() async throws {
        let path = try write(reply("m1"))
        service.sessionsChanged([session(path)])
        let following = Task { await service.follow("s1") }
        try await wait("detail") { service.detail(for: "s1") != nil }
        XCTAssertEqual(service.detail(for: "s1")?.activity.count, 1, "only its start")
        let handle = try XCTUnwrap(FileHandle(forWritingAtPath: path))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((#"{"type":"assistant","timestamp":"2026-12-28T10:00:00.000Z","message":{"model":"claude-opus-5-6","content":[{"type":"tool_use","id":"t","name":"Bash","input":{"command":"make test"}}]}}"# + "\n").utf8))
        try handle.close()
        try await wait("the command") { service.detail(for: "s1")?.activity.first?.text == "Running make test" }
        following.cancel()
    }

    func testImportHappensOnceAndThenKeepsUp() async throws {
        _ = try write(reply("m1", session: "old"), session: "old")
        service.start()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(service.importState, .notStarted)
        XCTAssertNil(service.report(.day), "nothing is read without asking")
        service.startImport()
        try await wait("import") { service.importState == .finished && service.costToday == 20 }

        service.stop()
        _ = try write(reply("m2", session: "later"), session: "later")
        service = makeService()
        service.start()
        try await wait("what was used while the app was closed") { service.costToday == 40 }
        XCTAssertEqual(service.importState, .finished)
    }

    func testDeletedHistoryIsGoneAndStaysGone() async throws {
        let live = try write(reply("m1"))
        _ = try write(reply("old1", session: "old"), session: "old")
        service.sessionsChanged([session(live)])
        service.start()
        try await wait("ready") { service.costToday == 20 }
        service.startImport()   // still running when the history is deleted
        try await service.deleteHistory()

        XCTAssertNil(service.costToday)
        XCTAssertNil(service.report(.day))
        XCTAssertNil(service.metrics(for: "s1")?.costUSD)
        XCTAssertEqual(service.importState, .notStarted)
        XCTAssertFalse(preferences.hasImportedUsage)
        for suffix in ["", "-wal"] {
            let bytes = (try? Data(contentsOf: support.appending(path: "usage.db" + suffix))) ?? Data()
            XCTAssertNil(bytes.range(of: Data("/code/api".utf8)), "still in the file\(suffix)")
        }

        // The open session goes on: only what is new counts.
        let handle = try XCTUnwrap(FileHandle(forWritingAtPath: live))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(reply("m2", output: 500_000).utf8))
        try handle.close()
        service.refresh()
        try await wait("new use") { service.costToday == 10 }

        service.startImport()
        try await wait("everything again") { service.importState == .finished && service.costToday == 50 }
    }

    /// Something else holds the database: nothing is deleted, and it says so.
    func testDeletingWhileTheDatabaseIsInUse() async throws {
        service.sessionsChanged([session(try write(reply("m1")))])
        service.start()
        try await wait("ready") { service.costToday == 20 }
        preferences.hasImportedUsage = true
        let file = support.appending(path: "usage.db").path

        let writer = try SQLite(path: file)
        try writer.execute("BEGIN IMMEDIATE")
        do { try await service.deleteHistory(); XCTFail("it was locked") } catch {}
        XCTAssertEqual(service.costToday, 20)
        XCTAssertTrue(preferences.hasImportedUsage, "still the same history")
        try writer.execute("ROLLBACK")

        // Only being read: deleted at once, and cleared out of the file later.
        try writer.execute("BEGIN")
        try writer.run("SELECT count(*) FROM messages")
        try await service.deleteHistory()
        XCTAssertNil(service.costToday)
        XCTAssertFalse(preferences.hasImportedUsage)
        try writer.execute("COMMIT")
        service.stop()
        _ = try UsageStore(file: URL(filePath: file))
        for suffix in ["", "-wal"] {
            let bytes = (try? Data(contentsOf: URL(filePath: file + suffix))) ?? Data()
            XCTAssertNil(bytes.range(of: Data("/code/api".utf8)), "still in the file\(suffix)")
        }
    }

    /// A chat never read before, and one whose file was written anew, both hold
    /// use from before the deletion.
    func testOldUseDoesNotComeBackFromSessionsOpenedLater() async throws {
        let live = try write(reply("m1"))
        let resumed = try write(reply("old1", session: "old"), session: "old")
        service.sessionsChanged([session(live)])
        service.start()
        try await wait("ready") { service.costToday == 20 }
        try await service.deleteHistory()
        try await Task.sleep(for: .milliseconds(20))

        let old = try String(contentsOfFile: live, encoding: .utf8)
        try FileManager.default.removeItem(atPath: live)
        _ = try write(old + reply("m2", output: 500_000))
        service.sessionsChanged([session(live), session(resumed, id: "old")])
        try await wait("only the new reply") { service.costToday == 10 }
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(service.costToday, 10)
    }

    func testDeletingWithoutAHistoryIsAnError() async {
        do { try await service.deleteHistory(); XCTFail("nothing was open") } catch {}
    }

    func testOldStatusLineFilesAreCleared() async throws {
        try FileManager.default.createDirectory(at: statusLines, withIntermediateDirectories: true)
        let old = statusLines.appending(path: "gone.json")
        try Data(#"{"session_id":"gone","updated_at":1000}"#.utf8).write(to: old)
        service.start()
        try await wait("cleared") { !FileManager.default.fileExists(atPath: old.path) }
    }
}
