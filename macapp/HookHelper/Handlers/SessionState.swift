import Darwin

/// Keeps `sessions/<id>.json`: what the session is doing, and where it runs.
/// The rules are in `Transition`.
enum SessionState {
    static func handle(_ call: HookCall) {
        let directory = "\(call.support)/\(SupportFolder.sessions)"
        let path = "\(directory)/\(call.sessionID).json"
        let previous = Files.read(path: path).flatMap(JSON.parse)

        switch Transition.of(event: call.event, payload: call.payload, previous: previous?["state"]?.string) {
        case .none:
            return
        case .remove:
            unlink(path)
        case .set(let state):
            Files.makeDirectory(directory)
            Files.write(file(call, state: state, previous: previous).text(), to: path)
        }
    }

    private static func file(_ call: HookCall, state: String, previous: JSON?) -> JSON {
        let cwd = call.field("cwd")
        let folder = cwd.split(separator: "/").last.map(String.init) ?? cwd
        let transcript = call.field("transcript_path")
        let name = ChatName.resolve(transcript: transcript, folder: folder, previous: previous)
        let owner = Owner.find()

        var now = timeval()
        gettimeofday(&now, nil)
        let milliseconds = Int(now.tv_sec) * 1000 + Int(now.tv_usec) / 1000

        let strings: [(String, String)] = [
            ("session_id", call.sessionID), ("state", state), ("event", call.event.rawValue),
            ("chat_name", name.text), ("name_source", name.source.rawValue),
            ("project_name", folder), ("cwd", cwd), ("transcript_path", transcript),
            ("ancestor_name", owner.name), ("claude_path", owner.path), ("owner_tty", owner.tty),
            ("permission_mode", call.field("permission_mode")),
            ("notification_type", call.field("notification_type")),
            ("error_type", call.field("error")), ("error_details", call.field("error_details")),
            ("last_message", String(call.field("last_assistant_message").prefix(2000))),
            // Recorded raw. The app decides what to show and how to use them.
            ("term_program", environment("TERM_PROGRAM")),
            ("term_program_version", environment("TERM_PROGRAM_VERSION")),
            ("entrypoint", environment("CLAUDE_CODE_ENTRYPOINT")),
            ("claude_code_remote", environment("CLAUDE_CODE_REMOTE")),
            ("term_session_id", environment("TERM_SESSION_ID")),
            ("iterm_session_id", environment("ITERM_SESSION_ID")),
            ("kitty_window_id", environment("KITTY_WINDOW_ID")),
            ("wezterm_pane", environment("WEZTERM_PANE")),
            ("tmux", environment("TMUX")),
            ("tmux_pane", environment("TMUX_PANE")),
            ("warp_focus_url", environment("WARP_FOCUS_URL")),
            ("host_bundle_id", environment("__CFBundleIdentifier")),
            // Where the session takes messages. Its token is left alone.
            ("messaging_socket", environment("CLAUDE_CODE_MESSAGING_SOCKET")),
        ]
        let numbers: [(String, String)] = [
            ("schema", "2"),
            ("transcript_scanned", String(name.scanned)),
            ("background_tasks", String(Transition.runningTasks(call.payload))),
            ("owner_pid", String(owner.pid)),
            ("host_pid", String(Int32(environment("VSCODE_PID")) ?? 0)),
            ("updated_at", "\(milliseconds / 1000).\(String(milliseconds % 1000 + 1000).dropFirst())"),
        ]
        return .object(numbers.map { .init(key: $0, value: .number($1)) }
                       + strings.map { .init(key: $0, value: .string($1)) })
    }
}
