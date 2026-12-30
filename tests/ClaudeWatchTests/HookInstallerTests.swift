import XCTest
@testable import ClaudeWatch

/// The user's own settings and hooks must survive every install, upgrade and
/// uninstall.
final class HookInstallerTests: XCTestCase {
    private var root: URL!
    private var installer: HookInstaller!

    /// Unusual key order, numbers and characters, plus hooks on events we use too.
    private let theirs = #"""
    {
      "zeta": 1.50,
      "theme": "dark",
      "note": "café / \"quoted\" 😀",
      "hooks": {
        "Stop": [
          {
            "hooks": [
              {
                "type": "command",
                "command": "bash ~/their-stop.sh"
              }
            ]
          }
        ],
        "PreToolUse": [
          {
            "matcher": "Write|Edit",
            "hooks": [
              {
                "type": "command",
                "command": "node guard.js",
                "timeout": 5
              }
            ]
          }
        ]
      },
      "alpha": []
    }

    """#

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "cw-installer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appending(path: "config"), withIntermediateDirectories: true)
        installer = HookInstaller(settings: root.appending(path: "config/settings.json"),
                                  support: root.appending(path: "support dir's"),
                                  bundledHelper: Bundle.main.url(forAuxiliaryExecutable: HookInstaller.helperName),
                                  claudeVersion: ClaudeVersion("2.1.358"))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    func testInstallThenUninstallRestoresTheFileExactly() throws {
        try write(theirs)
        XCTAssertTrue(try installer.install())
        XCTAssertTrue(installer.isInstalled)
        XCTAssertEqual(ourCommands().count, HookEvent.allCases.count)
        XCTAssertTrue(try text().contains("node guard.js"))

        XCTAssertTrue(try installer.uninstall())
        XCTAssertEqual(try text(), theirs)
        XCTAssertFalse(installer.isInstalled)
    }

    func testInstallingAgainChangesNothing() throws {
        try write(theirs)
        try installer.install()
        let first = try text()
        XCTAssertFalse(try installer.install())
        XCTAssertEqual(try text(), first)
        XCTAssertEqual(try backups().count, 1, "no change, no new backup")
        XCTAssertEqual(try String(contentsOf: XCTUnwrap(backups().first), encoding: .utf8), theirs)
    }

    /// The exact hooks version 1.0 wrote, beside the user's own.
    func testUpgradesFromVersion1() throws {
        var settings = try XCTUnwrap(JSON.parse([UInt8](theirs.utf8)))
        var hooks = try XCTUnwrap(settings["hooks"])
        for event in ["SessionStart", "UserPromptSubmit", "Stop", "SubagentStop", "StopFailure", "PreToolUse",
                      "PostToolUse", "PermissionRequest", "Notification", "SessionEnd"] {
            let old = JSON.parse([UInt8](#"{"matcher":"x","hooks":[{"type":"command","command":"bash \"/Users/me/Library/Application Support/claude_watch/claude-watch-status.sh\" \#(event)","async":true}]}"#.utf8))!
            hooks[event] = .array((hooks[event]?.array ?? []) + [old])
        }
        settings["hooks"] = hooks
        try write(settings.text(indent: "  ") + "\n")
        let script = installer.support.appending(path: HookInstaller.legacyScriptName)
        try FileManager.default.createDirectory(at: installer.support, withIntermediateDirectories: true)
        try "echo old".write(to: script, atomically: true, encoding: .utf8)

        XCTAssertTrue(try installer.install())
        XCTAssertFalse(try text().contains(HookInstaller.legacyScriptName))
        XCTAssertEqual(ourCommands().count, HookEvent.allCases.count, "no duplicates")
        XCTAssertTrue(try String(contentsOf: script, encoding: .utf8).contains(HookInstaller.helperName),
                      "sessions still using the old script reach the new helper")

        try installer.uninstall()
        XCTAssertEqual(try text(), theirs)
        XCTAssertFalse(FileManager.default.fileExists(atPath: script.path))
    }

    /// The registered command line, run the way Claude Code runs it.
    func testRegisteredCommandWorksAndSurvivesAMissingHelper() throws {
        try installer.install()
        let command = try XCTUnwrap(ourCommands().first { $0.contains(" Stop ") })
        let payload = #"{"session_id":"cmd","cwd":"/tmp/demo"}"#
        XCTAssertEqual(try shell("printf '%s' '\(payload)' | \(command)"), 0)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: root.appending(path: "Library/Application Support/claude_watch/sessions/cmd.json").path))

        try FileManager.default.removeItem(at: installer.support.appending(path: HookInstaller.helperName))
        XCTAssertEqual(try shell(command), 0)
    }

    func testInterruptHookFollowsTheClaudeVersion() throws {
        for (version, expected) in [("2.1.334", false), ("2.1.335", true), (nil, false), ("2.1.400", true)] {
            installer.claudeVersion = version.flatMap { ClaudeVersion($0) }
            try installer.install()
            XCTAssertEqual(try text().contains("\"Interrupt\""), expected, version ?? "unknown")
        }
    }

    /// Every event the installed Claude Code versions know, and no other.
    func testOlderVersionsGetOnlyTheEventsTheyKnow() {
        let new: Set<HookEvent> = [.interrupt]
        installer.claudeVersion = nil
        XCTAssertEqual(Set(installer.events), Set(HookEvent.allCases).subtracting(new))
        installer.claudeVersion = ClaudeVersion("2.1.272")
        XCTAssertEqual(Set(installer.events), Set(HookEvent.allCases).subtracting([.interrupt]))
    }

    /// A normal tool call starts no helper. Tool events are for questions only.
    func testNoHookRunsOnEveryToolCall() throws {
        let groups = Dictionary(uniqueKeysWithValues: installer.desiredGroups.map { ($0.event, $0.group) })
        for event in ["PreToolUse", "PostToolUse"] {
            XCTAssertEqual(groups[event]?["matcher"], .string("AskUserQuestion"), event)
        }
        XCTAssertEqual(Set(groups.keys), [
            "SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest", "Notification",
            "Stop", "StopFailure", "SessionEnd", "Interrupt",
        ])
    }

    /// The set an earlier 2.0 build registered: tool events for every tool, and
    /// three events that are gone.
    func testUpdatesTheHooksOfAnEarlierBuild() throws {
        try write(theirs)
        try installer.install()
        let current = try text()
        var settings = try XCTUnwrap(JSON.parse([UInt8](current.utf8)))
        var hooks = try XCTUnwrap(settings["hooks"])
        let stop = try XCTUnwrap(hooks["Stop"]?.array?.last)
        for event in ["PreToolUse", "PostToolUse"] {
            hooks[event] = .array((hooks[event]?.array ?? []).dropLast() + [stop])
        }
        for event in ["PostToolUseFailure", "SubagentStart", "SubagentStop", "TaskCreated", "TaskCompleted"] { hooks[event] = .array([stop]) }
        settings["hooks"] = hooks
        try write(settings.text(indent: "  ") + "\n")

        XCTAssertTrue(try installer.install())
        XCTAssertEqual(try text(), current)
    }

    // MARK: - Usage history

    func testUninstallKeepsTheHistoryUnlessAsked() throws {
        let suite = "cw-history-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "hasImportedUsage")
        let history = UsageHistory(support: installer.support)
        func finish(_ requested: Bool = false, running: Bool = false, _ confirm: (() -> Bool)? = nil) throws -> String? {
            try history.afterUninstall(deleteRequested: requested, appIsRunning: running, defaults: defaults, confirm: confirm)
        }
        try installer.install()
        XCTAssertNil(try finish(true), "no history, nothing to say")

        let reports = installer.support.appending(path: SupportFolder.statusLine)
        try FileManager.default.createDirectory(at: reports, withIntermediateDirectories: true)
        for name in ["usage.db", "usage.db-wal", "usage.db.damaged", "other.txt"] {
            try "x".write(to: installer.support.appending(path: name), atomically: true, encoding: .utf8)
        }
        try installer.uninstall()
        XCTAssertTrue(history.exists, "uninstalling alone deletes no history")
        XCTAssertTrue(try XCTUnwrap(finish()).contains("--delete-history"))
        XCTAssertTrue(try XCTUnwrap(finish { false }).hasPrefix(UsageHistory.notice))
        XCTAssertTrue(try XCTUnwrap(finish(true, running: true) { true }).contains("quit Claude Watch"))
        XCTAssertTrue(history.exists)
        XCTAssertTrue(defaults.bool(forKey: "hasImportedUsage"))

        XCTAssertEqual(try finish { true }, "Deleted your usage history.")
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: installer.support.path)),
                       ["sessions", "other.txt"], "only the history goes")
        XCTAssertFalse(defaults.bool(forKey: "hasImportedUsage"), "the import can be offered again")
    }

    /// Only these two may hold Claude Code up.
    func testEverythingElseRunsInTheBackground() throws {
        for (event, group) in installer.desiredGroups {
            let hook = try XCTUnwrap(group["hooks"]?.array?.first)
            let isWaitedFor = ["PermissionRequest", "SessionEnd"].contains(event)
            XCTAssertEqual(hook["async"] == .bool(true), !isWaitedFor, event)
            XCTAssertEqual(hook["timeout"] != nil, isWaitedFor, event)
        }
    }

    /// Two copies sharing one settings file leave each other alone.
    func testDevelopmentCopyLeavesTheOtherCopyAlone() throws {
        var normal = installer!
        normal.support = root.appending(path: "claude_watch")
        try normal.install()
        let before = try text()

        var copy = installer!
        copy.support = root.appending(path: "claude_watch-x")
        copy.isDevelopment = true
        XCTAssertFalse(copy.isInstalled)
        try copy.install()
        XCTAssertTrue(copy.isInstalled)
        XCTAssertTrue(normal.isInstalled)
        XCTAssertEqual(ourCommands().count, 2 * HookEvent.allCases.count)
        XCTAssertFalse(try normal.install(), "nothing to repair")
        try copy.uninstall()
        XCTAssertEqual(try text(), before)
    }

    func testDevelopmentCopyRefusesTheRealSettings() {
        installer.isDevelopment = true
        installer.settings = Paths.realConfigDirectory.appending(path: "settings.json")
        XCTAssertThrowsError(try installer.install()) {
            XCTAssertEqual($0 as? HookInstaller.Failure, .developmentCopy)
        }
        XCTAssertThrowsError(try installer.uninstall())
    }

    func testKeepsAHookAddedToOurGroup() throws {
        try installer.install()
        var settings = try XCTUnwrap(JSON.parse([UInt8](text().utf8)))
        var hooks = settings["hooks"]!
        var group = hooks["Stop"]!.array![0]
        group["hooks"] = .array(group["hooks"]!.array! + [JSON.parse([UInt8](#"{"type":"command","command":"mine"}"#.utf8))!])
        hooks["Stop"] = .array([group])
        settings["hooks"] = hooks
        try write(settings.text())

        try installer.install()
        XCTAssertEqual(ourCommands().count, HookEvent.allCases.count)
        XCTAssertTrue(try text().contains("\"mine\""))
        XCTAssertFalse(try installer.install(), "settles after one repair")
        try installer.uninstall()
        XCTAssertTrue(try text().contains("\"mine\""))
    }

    func testRefusesFilesItDoesNotUnderstand() throws {
        for bad in ["{ not json", "[]", #"{"hooks":[]}"#, #"{"hooks":{"Stop":{}}}"#, "{} // comment"] {
            try write(bad)
            XCTAssertThrowsError(try installer.install(), bad)
            XCTAssertEqual(try text(), bad)
        }
    }

    func testStartsFromNoFileOrAnEmptyOne() throws {
        try installer.install()
        XCTAssertEqual(ourCommands().count, HookEvent.allCases.count)
        try write("")
        try installer.install()
        XCTAssertEqual(ourCommands().count, HookEvent.allCases.count)
    }

    func testKeepsLinksPermissionsAndIndentation() throws {
        let real = root.appending(path: "dotfiles.json")
        try "{\n\t\"a\": 1\n}\n".write(to: real, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: real.path)
        try FileManager.default.createSymbolicLink(at: installer.settings, withDestinationURL: real)
        try installer.install()

        let files = FileManager.default
        XCTAssertNoThrow(try files.destinationOfSymbolicLink(atPath: installer.settings.path))
        XCTAssertEqual(try files.attributesOfItem(atPath: real.path)[.posixPermissions] as? Int, 0o640)
        XCTAssertTrue(try String(contentsOf: real, encoding: .utf8).contains("\n\t\"hooks\""))
    }

    // MARK: - Helpers

    private func write(_ text: String) throws { try Data(text.utf8).write(to: installer.settings) }
    private func text() throws -> String { try String(contentsOf: installer.settings, encoding: .utf8) }

    private func backups() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: root.appending(path: "config"), includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.contains("backup") }
    }

    private func ourCommands() -> [String] {
        let hooks = (try? text()).flatMap { JSON.parse([UInt8]($0.utf8)) }?["hooks"]
        return (hooks?.members ?? []).flatMap { $0.value.array ?? [] }.flatMap { $0["hooks"]?.array ?? [] }
            .compactMap { $0["command"]?.string }.filter { $0.contains(HookInstaller.helperName) }
    }

    private func shell(_ command: String) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", command]
        process.environment = ["HOME": root.path, "PATH": "/usr/bin:/bin"]
        process.standardInput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }
}
