import AppKit
import Foundation

/// Adds Claude Watch's hooks to Claude Code's settings.json, and takes them out.
///
/// The user's own settings and hooks are never touched: ours are recognised by
/// the helper's file name, replaced in place, and everything else is written
/// back in its original order. A file that does not parse is left alone.
struct HookInstaller: Sendable {
    static let helperName = "claude-watch-hook"
    /// Version 1.0 used a shell script.
    static let legacyScriptName = "claude-watch-status.sh"

    var settings: URL
    var support: URL
    /// The helper inside the app. It is copied to `support`, so hooks keep
    /// working when the app is moved or updated.
    var bundledHelper: URL?
    /// The oldest Claude Code that reads these settings; nil when unknown.
    var claudeVersion: ClaudeVersion?
    var isDevelopment = false
    /// Off takes our part of the status line out and leaves the user's.
    var statusLineEnabled = true

    static func current() -> HookInstaller {
        HookInstaller(settings: Paths.claudeSettings,
                      support: Paths.supportDirectory,
                      bundledHelper: Bundle.main.url(forAuxiliaryExecutable: helperName),
                      claudeVersion: ClaudeVersion.oldestInstalled(running: runningClaudePaths()),
                      isDevelopment: BuildInfo.isDevelopment,
                      // Read directly, because this also runs off the main thread.
                      statusLineEnabled: UserDefaults.standard.object(forKey: "statusLineEnabled") as? Bool ?? true)
    }

    enum Failure: LocalizedError, Equatable {
        case unreadable(String)
        case notAnObject(String)
        case helperMissing
        case keptChanging
        case developmentCopy

        var errorDescription: String? {
            switch self {
            case .unreadable(let path):  "\(path) is not valid JSON, so it was left alone. Fix or move it, then try again."
            case .notAnObject(let what): "\(what) has an unexpected shape, so it was left alone."
            case .helperMissing:         "The hook helper is missing from the app. Download Claude Watch again."
            case .keptChanging:          "The settings file kept changing while it was being updated. Try again."
            case .developmentCopy:       "A development copy never changes your real Claude Code settings. Set CLAUDE_CONFIG_DIR to a test folder."
            }
        }
    }

    // MARK: - What gets registered

    /// The events to register. Older versions of Claude Code can show a warning
    /// at every start about an event they don't know.
    var events: [HookEvent] {
        HookEvent.allCases.filter { event in
            guard let minimum = event.minimumVersion else { return true }
            return claudeVersion.map { $0 >= minimum } ?? false
        }
    }

    var registersInterrupt: Bool { events.contains(.interrupt) }

    /// Event name and the hook group registered for it.
    var desiredGroups: [(event: String, group: JSON)] {
        events.map { event in
            var hook: [JSON.Member] = [
                .init(key: "type", value: .string("command")),
                .init(key: "command", value: .string(command(for: event.rawValue))),
            ]
            if let timeout = event.timeout {
                hook.append(.init(key: "timeout", value: .number(String(timeout))))
            } else {
                hook.append(.init(key: "async", value: .bool(true)))
            }
            var members: [JSON.Member] = []
            if let matcher = event.matcher { members.append(.init(key: "matcher", value: .string(matcher))) }
            members.append(.init(key: "hooks", value: .array([.object(hook)])))
            return (event.rawValue, .object(members))
        }
    }

    private var installedHelper: URL { support.appending(path: Self.helperName) }
    private var legacyScript: URL { support.appending(path: Self.legacyScriptName) }

    /// `|| true` keeps the exit status at 0 even if the helper has been deleted.
    private func command(for event: String) -> String {
        "'\(Self.escaped(installedHelper.path))' \(event) 2>/dev/null || true"
    }

    private static func escaped(_ path: String) -> String { path.replacingOccurrences(of: "'", with: "'\\''") }

    /// The JSON that will be merged in, for showing before the change.
    func preview() -> String {
        JSON.object([.init(key: "hooks", value: .object(desiredGroups.map {
            .init(key: $0.event, value: .array([$0.group]))
        }))]).text(indent: "  ")
    }

    // MARK: - Status

    /// Whether this copy's hooks are in Claude Code's settings.
    static var isInstalled: Bool {
        HookInstaller(settings: Paths.claudeSettings, support: Paths.supportDirectory,
                      isDevelopment: BuildInfo.isDevelopment).isInstalled
    }

    var isInstalled: Bool {
        guard let data = try? Data(contentsOf: settings), let root = JSON.parse([UInt8](data)) else { return false }
        return (root["hooks"]?.members ?? []).contains { event in
            (event.value.array ?? []).contains { ($0["hooks"]?.array ?? []).contains(where: isOurs) }
        }
    }

    /// Matches on the data folder too, so two copies of the app never take
    /// each other's hooks for their own.
    private func isOurs(_ hook: JSON) -> Bool {
        guard let command = hook["command"]?.string else { return false }
        let folder = Self.escaped(support.lastPathComponent)
        return command.contains("/\(folder)/\(Self.helperName)'")
            || (!isDevelopment && command.contains(Self.legacyScriptName))
    }

    // MARK: - Install and uninstall

    /// Installs or repairs. Returns false when settings.json was already right,
    /// in which case it is not rewritten and no backup is made.
    @discardableResult
    func install() throws -> Bool {
        try refuseRealSettings()
        try installHelper()
        let changed = try rewriteSettings { try merged(into: $0) }
        try replaceLegacyScript()
        return changed
    }

    /// Removes our hooks and files, and nothing else. The usage history stays;
    /// see `UsageHistory` for offering to delete it.
    @discardableResult
    func uninstall() throws -> Bool {
        try refuseRealSettings()
        let changed = try rewriteSettings { removingOurs(from: $0) }
        for file in [installedHelper, legacyScript, support.appending(path: "claude-config-dir")] {
            try? FileManager.default.removeItem(at: file)
        }
        return changed
    }

    private func refuseRealSettings() throws {
        let real = Paths.realConfigDirectory.appending(path: "settings.json")
        if isDevelopment, settings.resolvingSymlinksInPath().path == real.resolvingSymlinksInPath().path {
            throw Failure.developmentCopy
        }
    }

    /// Copy beside the old one and rename over it. Overwriting a signed binary
    /// in place can get the next launch killed.
    private func installHelper() throws {
        guard let bundledHelper, let data = try? Data(contentsOf: bundledHelper) else { throw Failure.helperMissing }
        let files = FileManager.default
        try files.createDirectory(at: support.appending(path: "sessions"), withIntermediateDirectories: true,
                                  attributes: [.posixPermissions: 0o700])
        if (try? Data(contentsOf: installedHelper)) != data {
            try data.write(to: installedHelper, options: .atomic)
        }
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: installedHelper.path)
    }

    /// Sessions that were open during the upgrade may still call the 1.0
    /// script, so it becomes a one-line hand-off to the helper.
    private func replaceLegacyScript() throws {
        guard FileManager.default.fileExists(atPath: legacyScript.path) else { return }
        let handOff = """
        #!/bin/bash
        # Replaced by \(Self.helperName). Kept for sessions started before the upgrade.
        "$(dirname "$0")/\(Self.helperName)" "$1" 2>/dev/null
        exit 0

        """
        if (try? String(contentsOf: legacyScript, encoding: .utf8)) != handOff {
            try handOff.write(to: legacyScript, atomically: true, encoding: .utf8)
        }
    }

    // MARK: - Merging

    func merged(into root: JSON) throws -> JSON {
        var root = root
        let existing = root["hooks"] ?? .object([])
        guard case .object(var events) = existing else { throw Failure.notAnObject("\"hooks\" in settings.json") }
        let desired = desiredGroups

        // Events we no longer use, such as SubagentStop from 1.0.
        events = events.compactMap { event in
            desired.contains { $0.event == event.key } ? event : removingOurs(from: event)
        }
        for (name, group) in desired {
            guard let index = events.firstIndex(where: { $0.key == name }) else {
                events.append(.init(key: name, value: .array([group])))
                continue
            }
            guard let groups = events[index].value.array else {
                throw Failure.notAnObject("\"hooks.\(name)\" in settings.json")
            }
            let ours = groups.filter { ($0["hooks"]?.array ?? []).contains(where: isOurs) }
            if ours == [group] { continue }
            events[index].value = .array(groups.compactMap { removingOurs(from: $0) } + [group])
        }
        root["hooks"] = .object(events)
        return statusLineEnabled ? StatusLineSetting.wrapping(root, helper: installedHelper.path)
            : StatusLineSetting.unwrapping(root, helper: installedHelper.path)
    }

    func removingOurs(from root: JSON) -> JSON {
        var root = StatusLineSetting.unwrapping(root, helper: installedHelper.path)
        guard let events = root["hooks"]?.members else { return root }
        let kept = events.compactMap { removingOurs(from: $0) }
        if kept != events { root["hooks"] = kept.isEmpty ? nil : .object(kept) }
        return root
    }

    /// nil when nothing but our hooks was registered for the event.
    private func removingOurs(from event: JSON.Member) -> JSON.Member? {
        guard let groups = event.value.array else { return event }
        let kept: [JSON] = groups.compactMap { removingOurs(from: $0) }
        if kept == groups { return event }
        return kept.isEmpty ? nil : .init(key: event.key, value: .array(kept))
    }

    /// nil when the group held only our hooks.
    private func removingOurs(from group: JSON) -> JSON? {
        guard let hooks = group["hooks"]?.array, hooks.contains(where: isOurs) else { return group }
        let kept = hooks.filter { !isOurs($0) }
        if kept.isEmpty { return nil }
        var group = group
        group["hooks"] = .array(kept)
        return group
    }

    // MARK: - The file

    private func rewriteSettings(_ change: (JSON) throws -> JSON) throws -> Bool {
        // Dotfile setups link settings.json elsewhere; replace the real file, not the link.
        let file = settings.resolvingSymlinksInPath()
        let files = FileManager.default

        for _ in 0..<3 {
            let original = files.fileExists(atPath: file.path) ? try Data(contentsOf: file) : nil
            let text = String(decoding: original ?? Data(), as: UTF8.self)
            let isBlank = text.allSatisfy(\.isWhitespace)
            guard let root = isBlank ? .object([]) : JSON.parse([UInt8](original ?? Data())) else {
                throw Failure.unreadable(settings.path)
            }
            guard root.members != nil else { throw Failure.notAnObject(settings.path) }

            let updated = try change(root)
            if updated == root { return false }

            let folder = file.deletingLastPathComponent()
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            if original != nil { try backUp(file) }

            let temporary = folder.appending(path: ".settings.json.claude_watch-\(UUID().uuidString)")
            defer { try? files.removeItem(at: temporary) }
            try Data((updated.text(indent: Self.indentation(of: text)) + "\n").utf8).write(to: temporary)
            let mode = original == nil ? 0o600
                : try files.attributesOfItem(atPath: file.path)[.posixPermissions] ?? 0o600
            try files.setAttributes([.posixPermissions: mode], ofItemAtPath: temporary.path)

            // Claude Code writes this file too. If it did just now, start over.
            guard (try? Data(contentsOf: file)) == original else { continue }
            guard rename(temporary.path, file.path) == 0 else {
                throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: file.path])
            }
            return true
        }
        throw Failure.keptChanging
    }

    private func backUp(_ file: URL) throws {
        let base = "\(settings.path).claude_watch-backup-\(Int(Date().timeIntervalSince1970))"
        var path = base
        var number = 2
        while FileManager.default.fileExists(atPath: path) {
            path = "\(base)-\(number)"
            number += 1
        }
        try FileManager.default.copyItem(atPath: file.path, toPath: path)
    }

    /// Whatever the file already uses; two spaces, like Claude Code, if unclear.
    private static func indentation(of text: String) -> String {
        for line in text.split(separator: "\n").dropFirst() {
            let space = line.prefix { $0 == " " || $0 == "\t" }
            if !space.isEmpty, space.count < line.count { return String(space) }
        }
        return "  "
    }
}

// MARK: - Entry points

extension HookInstaller {
    /// At every launch: bring hooks we installed earlier up to date. This is
    /// how 1.0 users move over, and how the Interrupt hook appears once Claude
    /// Code is new enough. Does nothing if the user never installed them.
    static func refresh() -> Bool {
        let installer = current()
        guard installer.isInstalled else { return false }
        do {
            try installer.install()
        } catch {
            NSLog("Claude Watch could not update its hooks: %@", error.localizedDescription)
        }
        return installer.registersInterrupt
    }

    /// Runs `--install-hooks`, `--uninstall-hooks` or `--print-hooks` and gives
    /// the exit status, or nil when this is a normal launch.
    static func runCommand(_ arguments: [String]) -> Int32? {
        guard let command = arguments.dropFirst().first(where: {
            ["--install-hooks", "--uninstall-hooks", "--print-hooks"].contains($0)
        }) else { return nil }

        let installer = current()
        do {
            switch command {
            case "--print-hooks":
                print(installer.preview())
            case "--uninstall-hooks":
                let changed = try installer.uninstall()
                print(changed ? "Removed Claude Watch's hooks from \(installer.settings.path)."
                              : "No Claude Watch hooks in \(installer.settings.path).")
                let canAsk = isatty(STDIN_FILENO) == 1
                let message = try UsageHistory(support: installer.support).afterUninstall(
                    deleteRequested: arguments.contains("--delete-history"),
                    appIsRunning: UsageHistory.appIsRunning,
                    confirm: canAsk ? { UsageHistory.askInTerminal() } : nil)
                if let message { print(message) }
            default:
                let changed = try installer.install()
                try rememberConfigDirectory()
                print(changed ? "Added \(installer.desiredGroups.count) hooks to \(installer.settings.path). Your other hooks are unchanged."
                              : "The hooks in \(installer.settings.path) are already up to date.")
                if !installer.registersInterrupt {
                    print("The Interrupt hook needs Claude Code \(ClaudeVersion.interruptHook) or later (oldest found: \(installer.claudeVersion?.description ?? "unknown")). Claude Watch reads the transcript instead.")
                }
            }
            return 0
        } catch {
            FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
            return 1
        }
    }

    /// See `Paths.claudeConfigDirectory`.
    private static func rememberConfigDirectory() throws {
        guard let path = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], !path.isEmpty else { return }
        try Paths.claudeConfigDirectory.path
            .write(to: Paths.savedConfigDirectoryFile, atomically: true, encoding: .utf8)
    }

    /// Executables of the sessions on record, which finds unusual installs.
    static func runningClaudePaths() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: Paths.sessionsDirectory,
                                                                  includingPropertiesForKeys: nil)) ?? []
        let paths = files.filter { $0.pathExtension == "json" }
            .compactMap { try? Data(contentsOf: $0) }
            .compactMap { JSON.parse([UInt8]($0))?["claude_path"]?.string }
            .filter { $0.contains("claude") }
        return Array(Set(paths))
    }
}
