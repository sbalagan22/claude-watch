import XCTest
@testable import ClaudeWatch

final class HookPlanTests: XCTestCase {
    private var folder: URL!
    private var installer: HookInstaller!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "plan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appending(path: "config"), withIntermediateDirectories: true)
        let helper = folder.appending(path: "bundled")
        try Data("helper".utf8).write(to: helper)
        installer = HookInstaller(settings: folder.appending(path: "config/settings.json"),
                                  support: folder.appending(path: "claude_watch"), bundledHelper: helper)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testNewFileListsEveryHookAndNoBackup() throws {
        let plan = try HookPlan.make(installer)
        XCTAssertFalse(plan.fileExists)
        XCTAssertEqual(plan.changes.count(where: \.isHook), plan.total)
        XCTAssertEqual(plan.changes.filter { !$0.isHook }.map(\.event), ["statusLine"])
        XCTAssertTrue(plan.changes.allSatisfy { $0.kind == .add })
        XCTAssertEqual(plan.groups.flatMap(\.changes).count, plan.changes.count, "every change is on the summary")
        XCTAssertFalse(FileManager.default.fileExists(atPath: installer.settings.path), "planning writes nothing")
    }

    func testThePlanIsExactlyWhatInstallWrites() throws {
        try Data(#"{"model":"opus","hooks":{"Stop":[{"hooks":[{"type":"command","command":"say hi"}]}]}}"#.utf8)
            .write(to: installer.settings)
        let plan = try HookPlan.make(installer)
        XCTAssertTrue(plan.fileExists)
        XCTAssertFalse(plan.lines.contains { $0.mark == .added && $0.text.contains("say hi") })
        try installer.install()
        let written = try XCTUnwrap(JSON.parse([UInt8](Data(contentsOf: installer.settings))))
        XCTAssertEqual(written.text(indent: "  "), plan.after)
        XCTAssertTrue(plan.after.contains("say hi"))
        let after = try HookPlan.make(installer)
        XCTAssertTrue(after.isInstalled)
    }

    func testDiffLinesRebuildTheNewFile() throws {
        try Data("{\n  \"model\": \"opus\"\n}".utf8).write(to: installer.settings)
        let plan = try HookPlan.make(installer)
        let shown = plan.lines.filter { $0.mark != .removed }.map(\.text)
        XCTAssertEqual(shown.joined(separator: "\n"), plan.after)
    }

    func testBrokenSettingsAreReportedNotPlanned() throws {
        try Data("{ nope".utf8).write(to: installer.settings)
        XCTAssertThrowsError(try HookPlan.make(installer))
    }

    func testAChangeOutsideTheHooksIsListedToo() {
        let old = JSON.parse([UInt8](#"{"model":"opus","statusLine":{"command":"mine"}}"#.utf8))!
        let new = JSON.parse([UInt8](#"{"model":"opus","statusLine":{"command":"ours mine"}}"#.utf8))!
        XCTAssertEqual(HookPlan.changes(from: old, to: new), [.init(event: "statusLine", kind: .update, isHook: false)])
    }

    @MainActor
    func testRepairPutsHooksBackButNeverUndoesAnUninstall() async throws {
        Preferences.shared.repairHooks = true
        let (installer, theirs) = (installer!, Data(#"{"model":"opus"}"#.utf8))
        var repaired = 0
        let repair = HookRepair(delay: .zero, settings: { installer.settings }, installer: { installer }) { repaired += 1 }

        try installer.install()
        await repair.check()
        XCTAssertEqual(repaired, 0, "nothing to repair")

        try theirs.write(to: installer.settings)
        await repair.check()
        XCTAssertEqual(repaired, 1)
        XCTAssertTrue(try HookPlan.make(installer).isInstalled)

        try installer.uninstall()
        await repair.check()
        XCTAssertEqual(repaired, 1)

        try installer.install()
        Preferences.shared.repairHooks = false
        try theirs.write(to: installer.settings)
        await repair.check()
        Preferences.shared.repairHooks = true
        XCTAssertEqual(repaired, 1, "switched off")
    }

    @MainActor
    func testRepairGivesUpOnAToolThatKeepsUndoingIt() async throws {
        Preferences.shared.repairHooks = true
        let installer = installer!
        var repaired = 0
        let repair = HookRepair(delay: .zero, settings: { installer.settings }, installer: { installer }) { repaired += 1 }
        try installer.install()
        for index in 0..<6 {
            try Data("{\"n\":\(index)}".utf8).write(to: installer.settings)
            await repair.check()
        }
        XCTAssertEqual(repaired, 3)
    }

    /// Through the real watcher: once rewritten in place, once replaced, and
    /// once more in place to show the new file is being watched.
    @MainActor
    func testRepairNoticesBothWaysOfWriting() async throws {
        Preferences.shared.repairHooks = true
        let installer = installer!
        try installer.install()
        var repaired = 0
        let repair = HookRepair(delay: .milliseconds(50), settings: { installer.settings }, installer: { installer }) { repaired += 1 }
        repair.start()
        defer { repair.stop() }
        try await Task.sleep(for: .milliseconds(600))
        for (index, options) in [Data.WritingOptions(), .atomic, []].enumerated() {
            try Data("{\"n\":\(index)}".utf8).write(to: installer.settings, options: options)
            for _ in 0..<60 where repaired <= index { try await Task.sleep(for: .milliseconds(50)) }
            XCTAssertEqual(repaired, index + 1, "write \(index)")
            XCTAssertTrue(try HookPlan.make(installer).isInstalled)
            try await Task.sleep(for: .milliseconds(400))
        }
    }
}
