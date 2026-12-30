import Foundation

/// Where things live on disk.
enum Paths {
    static let appSupportName = SupportFolder.name(suffix: BuildInfo.suffix)

    static var supportDirectory: URL {
        FileManager.default
            .homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/\(appSupportName)", directoryHint: .isDirectory)
    }

    static var sessionsDirectory: URL {
        supportDirectory.appending(path: SupportFolder.sessions, directoryHint: .isDirectory)
    }

    /// Claude Code's settings folder: `CLAUDE_CONFIG_DIR` if set, else the one
    /// the installer last used, else `~/.claude`.
    ///
    /// An app opened from Finder does not see variables set in a shell profile,
    /// so `make install-hooks` run from that shell records the folder it found.
    static var claudeConfigDirectory: URL {
        if let path = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], !path.isEmpty {
            return URL(filePath: (path as NSString).expandingTildeInPath, directoryHint: .isDirectory)
        }
        if let saved = try? String(contentsOf: savedConfigDirectoryFile, encoding: .utf8), !saved.isEmpty {
            return URL(filePath: saved, directoryHint: .isDirectory)
        }
        return defaultConfigDirectory
    }

    /// A development copy has its own, so it can never touch the real one.
    static var defaultConfigDirectory: URL {
        BuildInfo.isDevelopment
            ? supportDirectory.appending(path: "claude-config", directoryHint: .isDirectory)
            : realConfigDirectory
    }

    static var realConfigDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".claude", directoryHint: .isDirectory)
    }

    static var savedConfigDirectoryFile: URL {
        supportDirectory.appending(path: "claude-config-dir")
    }

    static var claudeSettings: URL {
        claudeConfigDirectory.appending(path: "settings.json")
    }

    /// Where Claude Code keeps what it knows about the account. It sits beside
    /// `~/.claude`, and inside any other settings folder.
    static var claudeState: URL {
        let folder = claudeConfigDirectory
        return (folder.standardizedFileURL.path == realConfigDirectory.standardizedFileURL.path
            ? folder.deletingLastPathComponent() : folder).appending(path: ".claude.json")
    }

    /// Short form for display: `~/.claude/settings.json`.
    static var claudeSettingsDisplay: String {
        (claudeSettings.path as NSString).abbreviatingWithTildeInPath
    }
}
