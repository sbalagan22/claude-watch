import XCTest
@testable import ClaudeWatch

/// Runs the real helper from the app bundle with the payloads documented at
/// code.claude.com/docs/en/hooks, saved in tests/Fixtures/hooks.
final class HookHelperTests: XCTestCase {
    private var home: URL!
    /// The one in the app bundle, unless a test sets another.
    private var helper: URL?

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appending(path: "cw-helper-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: home)
    }

    // MARK: - States

    func testDocumentedPayloadsSetTheRightState() throws {
        for (event, expected) in [
            ("SessionStart", "idle"), ("UserPromptSubmit", "working"), ("PermissionRequest", "needs_you"),
            ("Notification", "needs_you"), ("StopFailure", "failed"), ("Interrupt", "idle"),
        ] {
            try send(event)
            XCTAssertEqual(session()?["state"]?.string, expected, event)
        }
        try send("Stop", ["permission_mode": .string("acceptEdits")])
        XCTAssertEqual(session()?["permission_mode"]?.string, "acceptEdits")
        try send("SessionEnd")
        XCTAssertNil(session(), "SessionEnd removes the file")
    }

    /// Bug: the script read `error_type`; the documented field is `error`.
    func testFailureReasonIsRecorded() throws {
        try send("StopFailure")
        XCTAssertEqual(session()?["error_type"]?.string, "rate_limit")
        XCTAssertEqual(session()?["error_details"]?.string, "429 Too Many Requests")
        XCTAssertEqual(session()?["last_message"]?.string, "API Error: Rate limit reached")
    }

    /// Bug: a finished subagent marked the whole session done.
    func testSubagentStopLeavesTheMainAgentWorking() throws {
        try send("UserPromptSubmit")
        let before = session()
        try send("SubagentStop", fixture: "Stop")
        XCTAssertEqual(session(), before)
    }

    /// Bug: the idle reminder turned a finished session into "Needs you".
    func testIdleReminderDoesNotDisturbAFinishedSession() throws {
        for event in ["Stop", "StopFailure", "PermissionRequest"] {
            try send(event)
            let before = session()
            try send("Notification", ["notification_type": .string("idle_prompt")])
            XCTAssertEqual(session(), before, event)
        }
    }

    func testIdleReminderClearsASessionStuckOnWorking() throws {
        try send("UserPromptSubmit")
        try send("Notification", ["notification_type": .string("idle_prompt")])
        XCTAssertEqual(session()?["state"]?.string, "idle")
    }

    /// Bug: automatic compaction, mid-turn, made a working session look idle.
    func testCompactionKeepsTheState() throws {
        try send("UserPromptSubmit")
        try send("SessionStart", ["source": .string("compact")])
        XCTAssertEqual(session()?["state"]?.string, "working")
    }

    func testQuestionsNeedYouUntilAnswered() throws {
        let question: [String: JSON] = ["tool_name": .string("AskUserQuestion")]
        try send("UserPromptSubmit")
        try send("PreToolUse", question)
        XCTAssertEqual(session()?["state"]?.string, "needs_you")
        try send("PostToolUse", question)
        XCTAssertEqual(session()?["state"]?.string, "working")
    }

    func testStopIsDoneOnlyWhenNothingIsLeft() throws {
        func stop(_ statuses: [String], cron: Bool) throws -> JSON? {
            try send("Stop", ["background_tasks": .array(statuses.map {
                .object([.init(key: "type", value: .string("shell")), .init(key: "status", value: .string($0))])
            }), "session_crons": .array(cron ? [.object([.init(key: "id", value: .string("c"))])] : [])])
            return session()
        }
        let waiting = try stop(["running", "completed", "running"], cron: true)
        XCTAssertEqual(waiting?["state"]?.string, "waiting")
        XCTAssertEqual(waiting?["background_tasks"]?.int, 2)
        XCTAssertEqual(try stop(["completed"], cron: true)?["state"]?.string, "scheduled")
        XCTAssertEqual(try stop(["completed"], cron: false)?["state"]?.string, "done")
    }

    func testUnrelatedEventsAreIgnored() throws {
        try send("Stop")
        let before = session()
        try send("Notification", ["notification_type": .string("agent_completed")])
        try send("Notification", ["notification_type": .string("auth_success")])
        try send("PreToolUse")   // the documented payload is a Bash call
        try send("SomethingNew", fixture: "Stop")
        XCTAssertEqual(session(), before)
    }

    /// The retired events can still arrive from a session that was open during
    /// an update.
    func testRetiredEventsLeaveTheStateAlone() throws {
        try send("UserPromptSubmit")
        let before = session()
        for event in ["SubagentStart", "SubagentStop", "PostToolUseFailure", "TaskCreated", "TaskCompleted"] {
            try send(event, fixture: "Stop")
            XCTAssertEqual(session(), before, event)
        }
    }

    /// An installed helper writes beside itself, so a development copy never
    /// writes into the real app's folder.
    func testInstalledCopyUsesItsOwnFolder() throws {
        let folder = home.appending(path: "elsewhere/claude_watch-x")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appending(path: HookInstaller.helperName)
        try FileManager.default.copyItem(
            at: XCTUnwrap(Bundle.main.url(forAuxiliaryExecutable: HookInstaller.helperName)), to: copy)
        helper = copy
        try send("Stop")
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appending(path: "sessions/abc123.json").path))
        XCTAssertNil(session(), "nothing in the normal folder")
    }

    // MARK: - Never breaks Claude Code

    func testAlwaysExitsZeroAndPrintsNothing() throws {
        let deep = String(repeating: "[", count: 200_000)
        let inputs = ["", "garbage", #"{"session_id":"#, #"{"session_id":null}"#, #"{"session_id":"../../x"}"#,
                      #"{"session_id":".."}"#, #"{"session_id":"a;b"}"#, "[]", "\u{0}\u{1}", deep, "{\"session_id\":\(deep)"]
        for input in inputs {
            for event in ["Stop", "PermissionRequest", "SessionEnd", ""] {
                let result = try run(event, Data(input.utf8))
                XCTAssertEqual(result.status, 0, "\(event): \(input.prefix(40))")
                XCTAssertEqual(result.output, "")
            }
        }
        let written = FileManager.default.subpaths(atPath: home.path) ?? []
        XCTAssertFalse(written.contains { $0.hasSuffix(".json") }, "\(written)")
    }

    func testExitsZeroWhenNothingCanBeWritten() throws {
        try Data().write(to: home.appending(path: "Library"))   // a file where a folder must go
        XCTAssertEqual(try run("Stop", fixtureData("Stop")).status, 0)
    }

    func testExitsZeroWhenCrashedOrStopped() throws {
        for signal in [SIGTERM, SIGILL, SIGTRAP, SIGSEGV, SIGABRT] {
            let (process, input) = try launch("Stop")
            usleep(100_000)
            kill(process.processIdentifier, signal)
            process.waitUntilExit()
            try? input.close()
            XCTAssertEqual(process.terminationReason, .exit, "signal \(signal)")
            XCTAssertEqual(process.terminationStatus, 0, "signal \(signal)")
        }
    }

    func testGivesUpWhenInputNeverEnds() throws {
        let started = Date()
        let (process, input) = try launch("Stop")
        process.waitUntilExit()
        try? input.close()
        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertLessThan(Date().timeIntervalSince(started), 4)
    }

    func testFilesArePrivate() throws {
        try send("Stop")
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
    }

    // MARK: - Names

    func testChatNameFollowsTheTranscript() throws {
        let transcript = home.appending(path: "t.jsonl")
        func add(_ line: String) throws {
            let old = (try? Data(contentsOf: transcript)) ?? Data()
            try (old + Data((line + "\n").utf8)).write(to: transcript)
            try send("Stop", ["transcript_path": .string(transcript.path), "cwd": .string("/tmp/my project")])
        }
        func name() -> String? { session()?["chat_name"]?.string }

        try add(#"{"type":"system"}"#)
        XCTAssertEqual(name(), "my project")
        try add(#"{"type":"user","message":{"content":"<command-name>/clear</command-name>"}}"#)
        XCTAssertEqual(name(), "my project", "injected text is not a prompt")
        try add(#"{"type":"user","message":{"content":[{"type":"text","text":"Fix the\n parser"}]}}"#)
        XCTAssertEqual(name(), "Fix the parser")
        try add(#"{"type":"ai-title","aiTitle":"Parser \u00e9\ud83d\ude00 \"fix\""}"#)
        XCTAssertEqual(name(), "Parser é😀 \"fix\"")
        try add(#"{"type":"assistant","message":{"content":"{\"type\":\"ai-title\",\"aiTitle\":\"Quoted\"}"}}"#)
        XCTAssertEqual(name(), "Parser é😀 \"fix\"", "a title quoted inside a message is not a title")
        try add(#"{"type":"custom-title","customTitle":"My name"}"#)
        try add(#"{"type":"ai-title","aiTitle":"Generated later"}"#)
        XCTAssertEqual(name(), "My name", "a title you set wins")
    }

    // MARK: - The app reads what the helper writes

    func testSessionFileDecodes() throws {
        try send("StopFailure")
        let decoded = try JSONDecoder().decode(SessionFile.self, from: Data(contentsOf: file))
        let session = try XCTUnwrap(decoded.session(previous: nil))
        XCTAssertEqual(session.state, .failed)
        XCTAssertEqual(session.errorType, "rate_limit")
        XCTAssertGreaterThan(session.ownerPID, 1)
        XCTAssertLessThan(abs(session.updatedAt.timeIntervalSinceNow), 5)
    }

    // MARK: - Helpers

    private var file: URL {
        home.appending(path: "Library/Application Support/claude_watch/sessions/abc123.json")
    }

    private func session() -> JSON? {
        (try? Data(contentsOf: file)).flatMap { JSON.parse([UInt8]($0)) }
    }

    private func fixtureData(_ name: String) throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle(for: Self.self)
            .url(forResource: name, withExtension: "json", subdirectory: "Fixtures/hooks")))
    }

    private func send(_ event: String, _ changes: [String: JSON] = [:], fixture: String? = nil) throws {
        var payload = try XCTUnwrap(JSON.parse([UInt8](fixtureData(fixture ?? event))))
        for (key, value) in changes { payload[key] = value }
        let result = try run(event, Data(payload.text().utf8))
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.output, "")
    }

    private func run(_ event: String, _ input: Data) throws -> (status: Int32, output: String) {
        let source = home.appending(path: "input")
        try input.write(to: source)
        let output = Pipe()
        let process = try makeProcess(event)
        process.standardInput = try FileHandle(forReadingFrom: source)
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    /// Starts the helper with an input that stays open.
    private func launch(_ event: String) throws -> (Process, FileHandle) {
        let input = Pipe()
        let process = try makeProcess(event)
        process.standardInput = input
        try process.run()
        return (process, input.fileHandleForWriting)
    }

    private func makeProcess(_ event: String) throws -> Process {
        let process = Process()
        process.executableURL = try XCTUnwrap(helper ?? Bundle.main.url(forAuxiliaryExecutable: HookInstaller.helperName))
        process.arguments = [event]
        process.environment = ["HOME": home.path]
        return process
    }
}
