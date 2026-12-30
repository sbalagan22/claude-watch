import Foundation

/// A Claude Code version, such as 2.1.335.
struct ClaudeVersion: Comparable, Sendable, CustomStringConvertible {
    let parts: [Int]

    static let interruptHook = HookEvent.interrupt.minimumVersion!

    /// The oldest release tested in which a waiting PermissionRequest hook
    /// leaves the terminal prompt usable.
    static let permissionWaitSafe = ClaudeVersion("2.1.322")!

    init?(_ text: some StringProtocol) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 3, !parts.contains(nil) else { return nil }
        self.parts = parts.compactMap(\.self)
    }

    var description: String { parts.map(String.init).joined(separator: ".") }

    static func < (a: Self, b: Self) -> Bool { a.parts.lexicographicallyPrecedes(b.parts) }

    /// The version an executable belongs to, read from its path or from the npm
    /// package it sits in. Nothing is launched.
    init?(executable path: String) {
        let url = URL(filePath: path).resolvingSymlinksInPath()
        for component in url.pathComponents.reversed() {
            if let version = ClaudeVersion(component) ?? ClaudeVersion(extensionFolder: component) {
                self = version
                return
            }
        }
        var folder = url.deletingLastPathComponent()
        for _ in 0..<4 {
            if let data = try? Data(contentsOf: folder.appending(path: "package.json")),
               let package = JSON.parse([UInt8](data)),
               package["name"]?.string?.hasPrefix("@anthropic-ai/claude-code") == true,
               let version = ClaudeVersion(package["version"]?.string ?? "") {
                self = version
                return
            }
            folder.deleteLastPathComponent()
        }
        return nil
    }

    /// "anthropic.claude-code-2.1.358-darwin-arm64"
    init?(extensionFolder name: String) {
        let prefix = "anthropic.claude-code-"
        guard name.hasPrefix(prefix) else { return nil }
        self.init(name.dropFirst(prefix.count).prefix { $0 != "-" })
    }

    /// The oldest Claude Code on this Mac, or nil when none is found or one
    /// cannot be identified. Every copy reads the same settings file, so the
    /// oldest decides which hooks are safe to register.
    static func oldestInstalled(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                system: [String] = ["/opt/homebrew/bin/claude", "/usr/local/bin/claude"],
                                running: [String] = []) -> ClaudeVersion? {
        let files = FileManager.default
        var found: [ClaudeVersion?] = []

        let commands = system + [".local/bin/claude", ".claude/local/claude", ".npm-global/bin/claude",
                                 ".bun/bin/claude", ".volta/bin/claude"].map { home.appending(path: $0).path }
        for path in commands + running where files.fileExists(atPath: path) {
            found.append(ClaudeVersion(executable: path))
        }

        // Editors keep old extension folders until they restart; the newest runs.
        for editor in [".vscode", ".vscode-insiders", ".cursor", ".windsurf", ".antigravity"] {
            let folder = home.appending(path: "\(editor)/extensions").path
            let versions = ((try? files.contentsOfDirectory(atPath: folder)) ?? [])
                .compactMap(ClaudeVersion.init(extensionFolder:))
            if let newest = versions.max() { found.append(newest) }
        }

        return found.contains(nil) ? nil : found.compactMap(\.self).min()
    }
}

extension HookEvent {
    /// The first release that knows the event, from the Claude Code changelog.
    /// nil for the ones version 1.0 already registered everywhere.
    var minimumVersion: ClaudeVersion? {
        switch self {
        case .interrupt:     ClaudeVersion("2.1.335")
        default: nil
        }
    }
}
