import AppKit

/// Terminals that can be picked as the default.
struct TerminalApp: Hashable, Sendable {
    let name: String
    let bundleID: String

    static let known = [
        TerminalApp(name: "iTerm", bundleID: "com.googlecode.iterm2"),
        TerminalApp(name: "Terminal", bundleID: "com.apple.Terminal"),
        TerminalApp(name: "Ghostty", bundleID: "com.mitchellh.ghostty"),
        TerminalApp(name: "Warp", bundleID: "dev.warp.Warp-Stable"),
        TerminalApp(name: "kitty", bundleID: "net.kovidgoyal.kitty"),
        TerminalApp(name: "WezTerm", bundleID: "com.github.wez.wezterm"),
        TerminalApp(name: "Alacritty", bundleID: "org.alacritty"),
    ]
    static var installed: [TerminalApp] {
        known.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleID) != nil }
    }
}
