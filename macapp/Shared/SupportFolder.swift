/// The app's folder in Application Support. A development copy has a suffix, so
/// it shares nothing with the installed app.
enum SupportFolder {
    static let name = "claude_watch"
    static let sessions = "sessions"
    static let statusLine = "statusline"

    static func name(suffix: String) -> String { name + suffix }

    /// Whether a folder name is one of ours, with or without a suffix.
    static func isOurs(_ folder: some StringProtocol) -> Bool {
        folder == name || folder.hasPrefix(name + "-")
    }
}
