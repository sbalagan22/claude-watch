import AppKit
import Foundation

/// Jumping for tmux, Warp and Ghostty, tried before the general tiers.
///
/// How exact each is:
/// - tmux: the pane is exact. The terminal window showing it is exact in
///   Terminal and iTerm (found by tty); elsewhere only the app comes forward.
/// - Warp: exact pane through the link Warp puts in `WARP_FOCUS_URL`. Older
///   Warp has no link, so only the app comes forward.
/// - Ghostty (1.3 or later): terminals can be told apart only by folder and
///   title, so two in one folder with similar titles may pick the wrong one.
@MainActor
enum TerminalJump {
    struct Hints: Equatable {
        var tmux = ""      // TMUX: "socket,server pid,session"
        var tmuxPane = ""  // TMUX_PANE: "%3"
        var warpURL = ""

        init(json: JSON?) {
            tmux = json?["tmux"]?.string ?? ""
            tmuxPane = json?["tmux_pane"]?.string ?? ""
            warpURL = json?["warp_focus_url"]?.string ?? ""
        }

        /// The socket and server pid, when the pane id is well formed.
        var tmuxTarget: (socket: String, server: pid_t)? {
            let parts = tmux.split(separator: ",", omittingEmptySubsequences: false)
            guard parts.count >= 3, parts[0].hasPrefix("/"), let pid = pid_t(parts[1]),
                  tmuxPane.hasPrefix("%"), Int(tmuxPane.dropFirst()) != nil else { return nil }
            return (String(parts[0]), pid)
        }

        /// Only Warp's own "session" links are ever opened.
        var warpLink: URL? {
            guard warpURL.range(of: "^warp(preview|dev|oss|local)?://session/[0-9a-fA-F-]{32,36}$",
                                options: .regularExpression) != nil else { return nil }
            return URL(string: warpURL)
        }
    }

    struct Client: Equatable {
        var tty: String
        var pid: pid_t
        var session: String
        var activity: Int
    }

    static func focus(_ session: Session) -> Bool {
        let file = Paths.sessionsDirectory.appending(path: "\(session.id).json")
        let hints = Hints(json: (try? Data(contentsOf: file)).flatMap { JSON.parse([UInt8]($0)) })
        // Under tmux the terminal's own variables are stale, so tmux goes first.
        if !hints.tmux.isEmpty { return focusTmux(hints) }
        // Editors started from Warp inherit its link.
        if !session.environment.isEditor, session.environment.label == "Warp", let link = hints.warpLink {
            return NSWorkspace.shared.open(link)
        }
        if session.environment.label == "Ghostty" { return focusGhostty(session) }
        return false
    }

    // MARK: - tmux

    private static func focusTmux(_ hints: Hints) -> Bool {
        guard let target = hints.tmuxTarget, let tmux = tmuxPath(server: target.server) else { return false }
        let base = ["-S", target.socket]
        guard let ids = output(tmux, base + ["display-message", "-p", "-t", hints.tmuxPane, "#{session_id} #{window_id}"])?
            .split(whereSeparator: \.isWhitespace), ids.count == 2,
              let list = output(tmux, base + ["list-clients", "-F",
                                              "#{client_tty}\t#{client_pid}\t#{session_id}\t#{client_activity}"])
        else { return false }
        let session = String(ids[0])
        // Detached: nothing on screen to show.
        guard let client = bestClient(clients(list), for: session) else { return false }
        if client.session != session { _ = output(tmux, base + ["switch-client", "-c", client.tty, "-t", session]) }
        _ = output(tmux, base + ["select-window", "-t", String(ids[1])])
        _ = output(tmux, base + ["select-pane", "-t", hints.tmuxPane])
        return focusTerminal(of: client)
    }

    static func clients(_ list: String) -> [Client] {
        list.split(separator: "\n").compactMap {
            let f = $0.split(separator: "\t", omittingEmptySubsequences: false)
            guard f.count == 4, let pid = pid_t(f[1]) else { return nil }
            return Client(tty: String(f[0]), pid: pid, session: String(f[2]), activity: Int(f[3]) ?? 0)
        }
    }

    /// One already showing the session, else the one used most recently.
    static func bestClient(_ all: [Client], for session: String) -> Client? {
        let showing = all.filter { $0.session == session }
        return (showing.isEmpty ? all : showing).max { $0.activity < $1.activity }
    }

    private static func focusTerminal(of client: Client) -> Bool {
        let app = SessionFocuser.windowOwner(from: client.pid)
        let name = client.tty.replacingOccurrences(of: "/dev/", with: "")
        if SessionFocuser.isPlain(name) {
            let containers: [String: String] = [
                "com.apple.Terminal": """
                repeat with w in windows
                    repeat with t in tabs of w
                        if tty of t is "/dev/\(name)" then
                            set selected tab of w to t
                            set index of w to 1
                            activate
                            return true
                        end if
                    end repeat
                end repeat
                """,
                "com.googlecode.iterm2": """
                repeat with w in windows
                    repeat with t in tabs of w
                        repeat with s in sessions of t
                            if tty of s is "/dev/\(name)" then
                                select t
                                select s
                                set index of w to 1
                                activate
                                return true
                            end if
                        end repeat
                    end repeat
                end repeat
                """,
            ]
            if let id = app?.bundleIdentifier, let body = containers[id],
               SessionFocuser.runAppleScript("tell application id \"\(id)\"\n\(body)\nend tell\nreturn false") {
                return true
            }
        }
        return app?.activate(options: [.activateAllWindows]) ?? false
    }

    /// An app opened from Finder has no useful PATH, so ask the running server.
    private static func tmuxPath(server: pid_t) -> URL? {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let count = proc_pidpath(server, &buffer, UInt32(buffer.count))
        var paths = count > 0 ? [String(decoding: buffer[0..<Int(count)], as: UTF8.self)] : []
        paths = paths.filter { ($0 as NSString).lastPathComponent == "tmux" }
        paths += ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/usr/bin/tmux"]
        return paths.first(where: FileManager.default.isExecutableFile).map { URL(filePath: $0) }
    }

    private static func output(_ executable: URL, _ arguments: [String]) -> String? {
        let process = Process(), pipe = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }

    // MARK: - Ghostty

    private static func focusGhostty(_ session: Session) -> Bool {
        let id = "com.mitchellh.ghostty"
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty,
              !session.cwd.isEmpty else { return false }
        return SessionFocuser.runAppleScript(ghosttyScript(cwd: session.cwd, title: session.chatName))
    }

    static func ghosttyScript(cwd: String, title: String) -> String {
        """
        tell application id "com.mitchellh.ghostty"
            set matches to every terminal whose working directory is \(quoted(cwd))
            if (count of matches) is 0 then return false
            set best to item 1 of matches
            repeat with t in matches
                if name of t contains \(quoted(title.isEmpty ? "Claude Code" : title)) then
                    set best to contents of t
                    exit repeat
                end if
            end repeat
            focus best
            activate
            return true
        end tell
        """
    }

    /// An AppleScript string that the value cannot break out of.
    static func quoted(_ value: String) -> String {
        let safe = value.unicodeScalars.filter { $0.value >= 0x20 }
        return "\"" + String(String.UnicodeScalarView(safe))
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
