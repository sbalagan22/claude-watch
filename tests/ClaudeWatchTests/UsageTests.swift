import XCTest
@testable import ClaudeWatch

final class UsageTests: XCTestCase {
    private var folder: URL!
    private var recorder: UsageRecorder!
    private let noon = Timestamp.parse("2026-12-27T17:00:00.000Z")!
    private let calendar = UsagePeriod.calendar(timeZone: TimeZone(identifier: "America/Toronto")!)

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "cw-usage-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        recorder = try UsageRecorder(file: folder.appending(path: "usage.db"))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    // MARK: - Fixtures

    private func reply(_ id: String, session: String = "s1", at: String = "2026-12-27T17:00:00.000Z",
                       model: String = "claude-opus-5-6", input: Int = 1000, output: Int = 100, read: Int = 0,
                       cwd: String = "/code/api", side: Bool = false) -> String {
        """
        {"parentUuid":null,"isSidechain":\(side),"type":"assistant","uuid":"\(UUID())","timestamp":"\(at)",\
        "sessionId":"\(session)","cwd":"\(cwd)","message":{"id":"\(id)","model":"\(model)","content":[{"type":"text","text":"hi"}],\
        "usage":{"input_tokens":\(input),"output_tokens":\(output),"cache_read_input_tokens":\(read),\
        "cache_creation_input_tokens":0,"cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":0},"speed":"standard"}}}
        """
    }

    private func write(_ text: String, to name: String = "s1.jsonl") throws -> String {
        let url = folder.appending(path: name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url.path
    }

    private func append(_ text: String, to path: String) throws {
        let handle = try XCTUnwrap(FileHandle(forWritingAtPath: path))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }

    // MARK: - Counting once

    func testRepeatedRepliesCountOnceAtTheirLargest() async throws {
        let path = try write([reply("m1", output: 5), reply("m1", output: 100), reply("m1", output: 100),
                              reply("m2", output: 50)].joined(separator: "\n") + "\n")
        try await recorder.read(transcript: path)
        let totals = try await recorder.totals(session: "s1")
        XCTAssertEqual(totals.replies, 2)
        XCTAssertEqual(totals.input, 2000)
        XCTAssertEqual(totals.output, 150)
    }

    func testCopiesOfAReplySplitOverTwoReadsCountOnce() async throws {
        let path = try write(reply("m1", output: 5) + "\n")
        try await recorder.read(transcript: path)
        try append(reply("m1", output: 100) + "\n", to: path)
        try await recorder.read(transcript: path)
        let totals = try await recorder.totals(session: "s1")
        XCTAssertEqual(totals.output, 100)
        XCTAssertEqual(totals.replies, 1)
    }

    func testAResumedChatCopiedToANewFileCountsOnce() async throws {
        try await recorder.read(transcript: try write(reply("m1") + "\n"))
        try await recorder.read(transcript: try write(reply("m1", session: "s2") + "\n" + reply("m2", session: "s2") + "\n", to: "s2.jsonl"))
        let first = try await recorder.totals(session: "s1"), second = try await recorder.totals(session: "s2")
        XCTAssertEqual([first.replies, second.replies], [1, 1])
    }

    func testSubagentsCountOnceAndBelongToTheirSession() async throws {
        // The parent's record of the finished agent repeats its totals.
        let result = #"{"type":"user","timestamp":"2026-12-27T17:00:01.000Z","sessionId":"s1","toolUseResult":{"status":"completed","totalTokens":999999,"usage":{"input_tokens":999999,"output_tokens":9}},"message":{"content":[]}}"#
        let path = try write(reply("m1") + "\n" + result + "\n")
        _ = try write(reply("a1", input: 300, output: 30, cwd: "/code/api/sub", side: true) + "\n", to: "s1/subagents/agent-1.jsonl")
        try await recorder.read(transcript: path)
        try await recorder.read(transcript: path)
        let totals = try await recorder.totals(session: "s1")
        XCTAssertEqual(totals.input, 1300)
        XCTAssertEqual(totals.output, 130)
        let figures = try await recorder.figures(.day, now: noon, calendar: calendar)
        XCTAssertEqual(figures.projects.map(\.name), ["api"])
    }

    // MARK: - Broken and unfinished files

    func testOnlyNewLinesAreRead() async throws {
        let path = try write(reply("m1") + "\n")
        try await recorder.read(transcript: path)
        let size = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: path)[.size] as? UInt64)
        let position = try await recorder.position(path)
        let reader = try XCTUnwrap(LineReader(path: path, resume: position))
        XCTAssertEqual(reader.offset, size)
        XCTAssertFalse(reader.readChunk { _ in XCTFail("read an old line") })
    }

    func testHalfWrittenLineIsReadOnceItIsComplete() async throws {
        let line = reply("m2", output: 77)
        let path = try write(reply("m1") + "\n" + line.prefix(150))
        try await recorder.read(transcript: path)
        var totals = try await recorder.totals(session: "s1")
        XCTAssertEqual(totals.replies, 1)
        try append(line.dropFirst(150) + "\n", to: path)
        try await recorder.read(transcript: path)
        totals = try await recorder.totals(session: "s1")
        XCTAssertEqual(totals.replies, 2)
        XCTAssertEqual(totals.output, 177)
    }

    func testAWholeLastLineWithoutItsNewlineCountsOnce() async throws {
        let path = try write(reply("m1"))
        try await recorder.read(transcript: path)
        try append("\n" + reply("m2") + "\n", to: path)
        try await recorder.read(transcript: path)
        let totals = try await recorder.totals(session: "s1")
        XCTAssertEqual(totals.replies, 2)
    }

    func testDamagedLinesAreSkipped() async throws {
        var data = Data()
        for junk in ["", "{", "null", "[]", #"{"type":"assistant"}"#, #"{"type":"assistant","message":{"usage":{"input_tokens":"many"}}}"#,
                     String(repeating: "[", count: 5000), #""type":"assistant""#,
                     reply("m1", input: -5, output: 10), reply("huge").replacingOccurrences(of: ":1000,", with: ":99999999999999999999999,")] {
            data.append(Data(junk.utf8)); data.append(0x0A)
        }
        data.append(contentsOf: [0xFF, 0xFE, 0x00, 0x80, 0x0A])
        data.append(Data((reply("m2") + "\r\n").utf8))
        let url = folder.appending(path: "s1.jsonl")
        try data.write(to: url)
        try await recorder.read(transcript: url.path)
        let totals = try await recorder.totals(session: "s1")
        XCTAssertEqual(totals.replies, 2)
        XCTAssertEqual(totals.input, 1000, "a negative count is not subtracted")
    }

    func testAShorterFileIsReadAgainWithoutCountingTwice() async throws {
        let path = try write(reply("m1") + "\n" + reply("m2") + "\n")
        try await recorder.read(transcript: path)
        _ = try write(reply("m3") + "\n")
        try await recorder.read(transcript: path)
        let totals = try await recorder.totals(session: "s1")
        XCTAssertEqual(totals.replies, 3)
    }

    func testLinesLongerThanAChunkAndTheLimit() throws {
        let long = String(repeating: "x", count: LineReader.chunkSize * 2 + 7)
        let tooLong = String(repeating: "y", count: LineReader.chunkSize * 5)
        let path = try write("a\n\(long)\n\(tooLong)\nb\n")
        let reader = try XCTUnwrap(LineReader(path: path, longestLine: LineReader.chunkSize * 4))
        var lengths: [Int] = []
        while reader.readChunk({ lengths.append($0.count) }) {}
        XCTAssertEqual(lengths, [1, long.count, 1])
        XCTAssertEqual(reader.skippedLines, 1)
        XCTAssertEqual(reader.offset, reader.size)
    }

    func testMissingFileIsNotAnError() async throws {
        try await recorder.read(transcript: "/nowhere/x.jsonl")
    }

    // MARK: - Import

    func testImportResumesAfterCancelling() async throws {
        for i in 0..<20 {
            _ = try write((0..<50).map { reply("m\(i)-\($0)", session: "s\(i)") }.joined(separator: "\n") + "\n", to: "p/s\(i).jsonl")
        }
        let recorder = recorder!, projects = folder.appending(path: "p")
        let task = Task { try await recorder.importAll(from: projects) { _ in withUnsafeCurrentTask { $0?.cancel() } } }
        do { try await task.value; XCTFail("was not cancelled") } catch is CancellationError {}
        for _ in 0..<2 { try await recorder.importAll(from: projects) { _ in } }
        let totals = try await recorder.totals(in: DateInterval(start: noon - 10, end: noon + 10))
        XCTAssertEqual(totals.replies, 1000)
    }

    /// 400 MB with long lines in it. Memory may not grow with the file.
    func testImportKeepsMemoryFlat() async throws {
        let url = folder.appending(path: "p/big.jsonl")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        let filler = #"{"type":"user","timestamp":"2026-12-27T17:00:00.000Z","toolUseResult":""# + String(repeating: "z", count: 3 << 20) + "\"}\n"
        for i in 0..<130 {
            try autoreleasepool {
                try handle.write(contentsOf: Data(((0..<50).map { reply("m\(i)-\($0)") }.joined(separator: "\n") + "\n" + filler).utf8))
            }
        }
        try handle.close()

        let before = Self.memory()
        let peak = Peak()
        try await recorder.importAll(from: url.deletingLastPathComponent()) { _ in peak.note(Self.memory()) }
        let growth = Double(peak.value - before) / 1_048_576
        print("import of 400 MB: memory grew \(growth) MB")
        XCTAssertLessThan(growth, 40)
        let totals = try await recorder.totals(session: "s1")
        XCTAssertEqual(totals.replies, 6500)
    }

    private final class Peak: @unchecked Sendable {   // only touched from the import
        var value: UInt64 = 0
        func note(_ now: UInt64) { value = max(value, now) }
    }

    private static func memory() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return info.phys_footprint
    }

    // MARK: - Storage

    func testDamagedHistoryIsMovedAsideAndANewerOneIsLeftAlone() throws {
        let file = folder.appending(path: "old.db")
        try Data(String(repeating: "not a database ", count: 500).utf8).write(to: file)
        XCTAssertNoThrow(try UsageStore(file: file))
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path + ".damaged"))

        let newer = folder.appending(path: "newer.db")
        try SQLite(path: newer.path).execute("PRAGMA user_version = 99; CREATE TABLE x (y)")
        let before = try Data(contentsOf: newer)
        XCTAssertThrowsError(try UsageStore(file: newer))
        XCTAssertEqual(try Data(contentsOf: newer), before)
    }

    func testHistoryIsPrivate() throws {
        let mode = try FileManager.default.attributesOfItem(atPath: folder.appending(path: "usage.db").path)[.posixPermissions]
        XCTAssertEqual(mode as? Int, 0o600)
    }

    // MARK: - Prices

    func testPrices() throws {
        func cost(_ model: String?, _ change: (inout MessageUsage) -> Void = { _ in }) -> Double? {
            var usage = MessageUsage(id: "", session: "", at: noon, model: model)
            usage.input = 100_000
            change(&usage)
            return ModelPrices.cost(of: usage)
        }
        XCTAssertEqual(try XCTUnwrap(cost("claude-opus-5-6")), 0.4, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(cost("claude-opus-5-6[1m]")), 0.4, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(cost("claude-haiku-4-5-20251001")), 0.1, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(cost("claude-opus-5-6") { $0.isFast = true }), 0.8, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(cost("claude-opus-5-6") { $0.isUSOnly = true }), 0.44, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(cost("claude-opus-5-6") { $0.input = 0; $0.cacheWrite5m = 1_000_000; $0.cacheWrite1h = 1_000_000; $0.cacheRead = 1_000_000; $0.output = 1_000_000 }), 33.2, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(cost("claude-haiku-5-5")), 0.01, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(cost("claude-haiku-5-5") { $0.input = 100_001 }), 0.0500005, accuracy: 1e-9)
        for unknown in ["claude-opus-6", "claude-opus-5-7", "gpt-5", "us.anthropic.claude-opus-5-6-v1:0", nil] {
            XCTAssertNil(cost(unknown), unknown ?? "nil")
        }
        XCTAssertNil(cost("claude-sonnet-5-6") { $0.isFast = true }, "no fast price is published")
        XCTAssertEqual(ModelPrices.displayName("claude-opus-5-6"), "Opus 5.6")
        XCTAssertEqual(ModelPrices.displayName("my-model"), "my-model")
    }

    /// The figure Claude Code worked out itself for a real session.
    func testAgreesWithClaudeCodesOwnEstimate() throws {
        var usage = MessageUsage(id: "", session: "", at: noon, model: "claude-sonnet-5-5")
        usage.input = 3120; usage.output = 59290; usage.cacheRead = 4_518_526; usage.cacheWrite1h = 116_652
        XCTAssertEqual(try XCTUnwrap(ModelPrices.cost(of: usage)), 1.5176006, accuracy: 1e-7)
    }

    func testUnknownModelsAreLeftOutAndNamed() async throws {
        let path = try write(reply("m1", input: 1_000_000, output: 0) + "\n" + reply("m2", model: "claude-next-9") + "\n")
        try await recorder.read(transcript: path)
        let figures = try await recorder.figures(.day, now: noon, calendar: calendar)
        XCTAssertEqual(try XCTUnwrap(figures.current.knownCost), 4, accuracy: 1e-9)
        XCTAssertEqual(figures.unpricedModels, ["Next 9"])
        XCTAssertNil(try XCTUnwrap(figures.models.first { $0.id == "claude-next-9" }).cost)
        XCTAssertEqual(figures.current.tokens, 1_001_100, "tokens are still counted")
    }

    // MARK: - Reports

    func testDaysFollowLocalTimeAndDaylightSaving() throws {
        // Clocks went back on 1 November 2026 in Toronto.
        let now = try XCTUnwrap(Timestamp.parse("2026-11-03T03:00:00Z"))   // Monday evening there
        let days = UsagePeriod.day.periods(endingAt: now, calendar: calendar)
        XCTAssertEqual(days.count, 7)
        XCTAssertEqual(days.map { $0.duration / 3600 }, [24, 24, 24, 24, 24, 25, 24])
        for (a, b) in zip(days, days.dropFirst()) { XCTAssertEqual(a.end, b.start) }
        XCTAssertTrue(try XCTUnwrap(days.last).contains(now))
        XCTAssertEqual(UsagePeriod.heatmapDays(endingAt: now, calendar: calendar).count, 19 * 7 + 1)
        XCTAssertEqual(UsagePeriod.month.periods(endingAt: now, calendar: calendar).count, 6)
    }

    func testProjectsWithTheSameNameStayApart() {
        XCTAssertEqual(UsageRecorder.folderNames(["/a/api", "/b/api", "/b/web", ""]),
                       ["/a/api": "a/api", "/b/api": "b/api", "/b/web": "web", "": "Unknown folder"])
    }

    // MARK: - Limits

    private func reading(_ used: Double, resets: TimeInterval = 3600, seen: TimeInterval = 0, session: String = "a") -> LimitReading {
        LimitReading(kind: .fiveHour, usedPercent: used, resetsAt: noon + resets, seenAt: noon + seen, session: session)
    }

    func testAnIdleSessionDoesNotBringBackOldFigures() async throws {
        try await recorder.record([reading(60, session: "a"), reading(20, seen: 5, session: "idle")])
        var limits = try await recorder.limits()
        XCTAssertEqual(limits.reading(.fiveHour, at: noon)?.usedPercent, 60)
        try await recorder.record([reading(1, resets: 5 * 3600, seen: 10, session: "idle")])
        limits = try await recorder.limits()
        XCTAssertEqual(limits.reading(.fiveHour, at: noon)?.usedPercent, 1, "a new window starts over")
        XCTAssertNil(limits.reading(.weekly, at: noon), "never reported")
        XCTAssertNil(limits.reading(.fiveHour, at: noon + 6 * 3600), "its window has ended")
    }

    func testLimitReachedFromTheTranscriptUntilClaudeReplies() async throws {
        let refusal = #"{"type":"assistant","timestamp":"2026-12-27T17:00:00.000Z","sessionId":"s1","error":"rate_limit","quotaLimits":{"status":"rejected","rateLimitType":"five_hour","resetsAt":\#(Int(noon.timeIntervalSince1970) + 7200)},"message":{"id":"x","model":"<synthetic>","usage":{"input_tokens":0,"output_tokens":0}}}"#
        let path = try write(refusal + "\n")
        try await recorder.read(transcript: path)
        var limits = try await recorder.limits()
        XCTAssertEqual(limits.reached(at: noon + 1), .init(kind: .fiveHour, resetsAt: noon + 7200))
        XCTAssertNil(limits.reached(at: noon + 7201))
        let totals = try await recorder.totals(session: "s1")
        XCTAssertEqual(totals.replies, 0)

        try append(reply("m1", at: "2026-12-27T17:10:00.000Z") + "\n", to: path)
        try await recorder.read(transcript: path)
        limits = try await recorder.limits()
        XCTAssertNil(limits.reached(at: noon + 700))
    }

    @MainActor func testTheReachedLimitReplacesAnOlderFigure() throws {
        var status = LimitStatus(readings: [reading(3, resets: 5 * 3600)])
        XCTAssertEqual(DataService.limits(status, now: noon)?.fiveHour?.usedPercent, 3)
        status.refusals = [LimitRefusal(kind: .fiveHour, at: noon, resetsAt: noon + 7200)]
        let limits = try XCTUnwrap(DataService.limits(status, now: noon + 1))
        XCTAssertEqual(limits.fiveHour, limits.blockedBy)
        XCTAssertEqual(limits.fiveHour?.usedPercent, 100)
        XCTAssertNil(limits.weekly)
    }

    func testStatuslineReport() throws {
        let json = #"{"session_id":"s1","updated_at":1798390800,"model":{"id":"claude-opus-5-6","display_name":"Opus 5.6"},"cost":{"total_cost_usd":2.41,"total_lines_added":184,"total_lines_removed":37},"context_window":{"total_input_tokens":162000,"context_window_size":200000,"used_percentage":81},"rate_limits":{"five_hour":{"used_percentage":64,"resets_at":1798397600},"spend_limit":{"used_percentage":10,"resets_at":1798397600}}}"#
        let report = try XCTUnwrap(StatuslineReport(Array(json.utf8)))
        XCTAssertEqual(report.contextTokens, 162_000)
        XCTAssertEqual(report.limits.map(\.kind), [.fiveHour])
        let early = try XCTUnwrap(StatuslineReport(Array(#"{"session_id":"s1","updated_at":1,"context_window":{"used_percentage":null,"total_input_tokens":0}}"#.utf8)))
        XCTAssertNil(early.costUSD)
        XCTAssertNil(early.contextPercent)
        XCTAssertNil(early.contextTokens)
        XCTAssertNil(StatuslineReport(Array("{".utf8)))
    }

    // MARK: - Status line hook

    func testStatuslineIsChainedAndRestoredExactly() throws {
        let commands = ["~/.claude/line.sh", "jq -r '.model' # note", "echo 'a\"b'; exit 3", "{ echo x\n}", "cat <<EOF\nhi\nEOF"]
        for command in commands {
            let before = JSON.object([.init(key: "a", value: .number("1")),
                .init(key: "statusLine", value: .object([.init(key: "type", value: .string("command")),
                    .init(key: "padding", value: .number("0")), .init(key: "command", value: .string(command))])),
                .init(key: "z", value: .null)])
            let once = StatusLineSetting.wrapping(before, helper: "/A b/it's/claude-watch-hook")
            XCTAssertNotEqual(once, before)
            XCTAssertEqual(StatusLineSetting.wrapping(once, helper: "/A b/it's/claude-watch-hook"), once)
            XCTAssertEqual(StatusLineSetting.unwrapping(StatusLineSetting.wrapping(once, helper: "/new/it's/claude-watch-hook"), helper: "/new/it's/claude-watch-hook"), before)
        }
        let none = JSON.object([.init(key: "a", value: .number("1"))])
        XCTAssertEqual(StatusLineSetting.unwrapping(StatusLineSetting.wrapping(none, helper: "/x/claude-watch-hook"), helper: "/x/claude-watch-hook"), none)

        let theirs = JSON.object([.init(key: "statusLine", value: .object([
            .init(key: "type", value: .string("command")), .init(key: "command", value: .string("'/x/claude-watch-hook' mine | tee log"))]))])
        XCTAssertEqual(StatusLineSetting.unwrapping(theirs, helper: "/x/claude-watch-hook"), theirs)
    }

    func testTwoCopiesOfTheAppShareOneStatusLine() {
        let line = JSON.object([.init(key: "type", value: .string("command")), .init(key: "command", value: .string("mine"))])
        for before in [JSON.object([]), .object([.init(key: "statusLine", value: line)])] {
            let a = "/s/claude_watch/claude-watch-hook", b = "/s/claude_watch-x/claude-watch-hook"
            let onlyA = StatusLineSetting.wrapping(before, helper: a), onlyB = StatusLineSetting.wrapping(before, helper: b)
            let both = StatusLineSetting.wrapping(onlyA, helper: b)
            XCTAssertEqual(StatusLineSetting.wrapping(both, helper: a), both, "nothing to repair")
            XCTAssertEqual(StatusLineSetting.unwrapping(both, helper: b), onlyA)
            XCTAssertEqual(StatusLineSetting.unwrapping(both, helper: a), onlyB)
            XCTAssertEqual(StatusLineSetting.unwrapping(onlyA, helper: b), onlyA)
            XCTAssertEqual(StatusLineSetting.unwrapping(onlyB, helper: b), before)
        }
    }

    /// The wrapped command must behave exactly like the bare one.
    func testChainedCommandSeesTheSameInputAndKeepsItsExitStatus() throws {
        let helper = folder.appending(path: "claude-watch-hook").path
        try Data("#!/bin/sh\nexec cat\n".utf8).write(to: URL(filePath: helper))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper)
        for path in [helper, "/deleted/claude-watch-hook"] {
            let settings = JSON.object([.init(key: "statusLine", value: .object([
                .init(key: "type", value: .string("command")), .init(key: "command", value: .string("cat; echo err >&2; exit 3 # x"))]))])
            let command = try XCTUnwrap(StatusLineSetting.wrapping(settings, helper: path)["statusLine"]?["command"]?.string)
            let process = Process(), input = Pipe(), output = Pipe()
            process.executableURL = URL(filePath: "/bin/sh")
            process.arguments = ["-c", command]
            process.standardInput = input; process.standardOutput = output; process.standardError = FileHandle.nullDevice
            try process.run()
            let sent = Data("{\"é\":\"\\u001b[31m\"} no newline".utf8)
            try input.fileHandleForWriting.write(contentsOf: sent)
            try input.fileHandleForWriting.close()
            XCTAssertEqual(try output.fileHandleForReading.readToEnd(), sent)
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 3)
        }
    }

    // MARK: - Session detail

    func testSessionDetail() async throws {
        func line(_ type: String, _ second: Int, _ content: String, _ extra: String = "") -> String {
            #"{"type":"\#(type)","timestamp":"2026-12-27T17:00:\#(String(format: "%02d", second)).000Z","gitBranch":"fix/auth"\#(extra),"message":{"model":"claude-opus-5-6","content":[\#(content)]}}"#
        }
        func use(_ id: String, _ name: String, _ input: String) -> String { #"{"type":"tool_use","id":"\#(id)","name":"\#(name)","input":\#(input)}"# }
        func result(_ id: String, error: Bool = false) -> String { #"{"type":"tool_result","tool_use_id":"\#(id)","is_error":\#(error),"content":"ok"}"# }
        let edit = line("assistant", 2, use("t2", "Edit", #"{"file_path":"/code/api/tests/auth.ts"}"#))
        let path = try write([
            line("user", 0, #"{"type":"text","text":"go"}"#),
            line("assistant", 1, use("t1", "TaskCreate", #"{"subject":"Freeze the clock"}"#)),
            line("user", 1, result("t1"), #","toolUseResult":{"task":{"id":"1"}}"#),
            line("assistant", 1, use("t1b", "TaskUpdate", #"{"taskId":"1","status":"in_progress"}"#)),
            edit, edit, line("user", 3, result("t2")),
            line("assistant", 4, use("t3", "Write", #"{"file_path":"/x/no"}"#)), line("user", 4, result("t3", error: true)),
            line("assistant", 5, use("t4", "Agent", #"{"description":"test-runner"}"#)),
            line("user", 5, result("t4"), #","toolUseResult":{"status":"async_launched"}"#),
            line("assistant", 6, use("t5", "Agent", #"{"description":"explore"}"#)), line("user", 9, result("t5")),
            line("assistant", 10, use("t6", "Bash", #"{"command":"pnpm install"}"#)),
            line("user", 11, result("t6"), #","permissionDecision":{"decision":"accept","source":"user_temporary"}"#),
            line("assistant", 12, use("t7", "Bash", #"{"command":"pnpm test"}"#)),
        ].joined(separator: "\n") + "\n")
        _ = try write(line("assistant", 7, use("n1", "Agent", #"{"description":"log-reader"}"#)) + "\n", to: "s1/subagents/agent-1.jsonl")
        _ = try write(#"{"toolUseId":"t4"}"#, to: "s1/subagents/agent-1.meta.json")

        let reader = SessionTranscriptReader(path: path)
        var detail = try await reader.refresh()
        XCTAssertEqual(detail.branch, "fix/auth")
        XCTAssertEqual(detail.filesChanged, 1, "the failed write changed nothing")
        XCTAssertEqual(detail.tasks, [.init(id: "1", title: "Freeze the clock", status: .inProgress)])
        XCTAssertEqual(detail.subagents.map(\.name), ["test-runner", "log-reader", "explore"])
        XCTAssertEqual(detail.subagents.map(\.depth), [0, 1, 0])
        XCTAssertEqual(detail.subagents.map { $0.endedAt?.timeIntervalSince($0.startedAt) }, [nil, nil, 3])
        XCTAssertEqual(detail.events.map(\.text),
                       ["Running pnpm test", "You allowed pnpm install", "Started explore", "Started test-runner",
                        "Wrote x/no", "Edited tests/auth.ts", "Session started"])

        try append(#"{"type":"queue-operation","timestamp":"2026-12-27T17:00:45.000Z","content":"<task-notification>\n<tool-use-id>t4</tool-use-id>\n<status>completed</status>"}"# + "\n" + line("user", 46, result("t7")) + "\n", to: path)
        detail = try await reader.refresh()
        XCTAssertEqual(detail.subagents.first?.endedAt, noon + 45)
        XCTAssertEqual(detail.events.first?.text, "Ran pnpm test")
    }
}

private extension UsageRecorder {
    func position(_ path: String) throws -> (offset: UInt64, inode: UInt64)? { try store.position(of: path) }
}
