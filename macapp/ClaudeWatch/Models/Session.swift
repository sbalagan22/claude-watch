import Foundation
import WatchLink

/// Shared with the iPhone app.
typealias SessionState = WatchLink.SessionState

/// Where a session is running. Recognised environments get a friendly label;
/// anything else shows its raw TERM_PROGRAM rather than "Unknown", so a user on
/// a terminal we have never heard of still sees its name.
struct Environment: Equatable, Sendable {
    /// What the badge shows an icon for.
    enum Kind: Sendable { case editorExtension, editorTerminal, terminal, desktop, remote }

    let label: String
    let isEditor: Bool
    let isRemote: Bool
    var kind = Kind.terminal
    /// The app to bring forward, where the label says more than its name.
    var app: String

    init(label: String, isEditor: Bool, isRemote: Bool, kind: Kind? = nil, app: String? = nil) {
        self.label = label
        self.isEditor = isEditor
        self.isRemote = isRemote
        self.kind = kind ?? (isRemote ? .remote : isEditor ? .editorTerminal : .terminal)
        self.app = app ?? label
    }

    /// By how Claude Code was started first, then TERM_PROGRAM. The app around
    /// it can't tell the VS Code extension from a terminal inside VS Code.
    static func detect(termProgram: String,
                       ancestorName: String,
                       remote: String,
                       entrypoint: String = "",
                       claudePath: String = "",
                       bundleID: String = "") -> Environment {
        let isRemote = remote.lowercased() == "true"
        let key = termProgram.lowercased()

        // An older helper did not record the entrypoint. The extension runs its
        // own copy of Claude Code, and without a terminal.
        let isExtension = entrypoint == "claude-vscode"
            || (entrypoint.isEmpty && key.isEmpty && claudePath.contains("/extensions/anthropic.claude-code"))
        if isExtension {
            let app = editor(bundleID: bundleID, path: claudePath) ?? "VS Code"
            return Environment(label: "\(app) extension", isEditor: true, isRemote: isRemote, kind: .editorExtension, app: app)
        }
        if entrypoint.hasPrefix("claude-desktop") {
            return Environment(label: "Claude app", isEditor: false, isRemote: isRemote, kind: .desktop)
        }

        if ["vscode", "cursor", "windsurf"].contains(key) {
            // VS Code's forks also call themselves "vscode".
            let own = ["cursor": "Cursor", "windsurf": "Windsurf"][key]
            let app = own ?? editor(bundleID: bundleID, path: "") ?? "VS Code"
            return Environment(label: "Terminal in \(app)", isEditor: true, isRemote: isRemote, app: app)
        }
        // Deliberately not a closed list: the default arm keeps the raw value.
        let known = [
            "apple_terminal": "Terminal", "iterm.app": "iTerm", "ghostty": "Ghostty", "warpterminal": "Warp",
            "hyper": "Hyper", "alacritty": "Alacritty", "wezterm": "WezTerm", "kitty": "kitty", "tabby": "Tabby",
            "rio": "Rio", "zed": "Zed",
        ]
        if let label = known[key] { return Environment(label: label, isEditor: false, isRemote: isRemote) }
        if isRemote { return Environment(label: "Remote", isEditor: false, isRemote: true) }
        // Unrecognised terminal: show what it actually calls itself.
        if !termProgram.isEmpty { return Environment(label: termProgram, isEditor: false, isRemote: false) }
        // Last resort: the ancestor process name, which is at least real.
        if !ancestorName.isEmpty, ancestorName != "claude" {
            return Environment(label: ancestorName, isEditor: false, isRemote: false)
        }
        return Environment(label: "Terminal", isEditor: false, isRemote: false)
    }

    /// Which editor, from its bundle ID or the folder its extensions are in.
    private static func editor(bundleID: String, path: String) -> String? {
        let id = bundleID.lowercased()
        if id == "com.todesktop.230313mzl4w4u92" || path.contains("/.cursor/") { return "Cursor" }
        for (key, name) in [("windsurf", "Windsurf"), ("antigravity", "Antigravity"), ("vscodium", "VSCodium"),
                            ("insiders", "VS Code Insiders")] where id.contains(key) || path.contains("/.\(key)") {
            return name
        }
        return id.contains("vscode") || path.contains("/.vscode/") ? "VS Code" : nil
    }
}

/// What Claude may do without asking. Only shown, never acted on.
enum PermissionMode: Equatable, Sendable {
    case manual, acceptEdits, plan, auto, dontAsk, bypass
    /// One this version doesn't know, under Claude Code's name for it.
    case other(String)

    init?(_ name: String) {
        switch name {
        case "": return nil
        case "default", "manual":  self = .manual
        case "acceptEdits":        self = .acceptEdits
        case "plan":               self = .plan
        case "auto":               self = .auto
        case "dontAsk":            self = .dontAsk
        case "bypassPermissions":  self = .bypass
        default:                   self = .other(name)
        }
    }

    var title: String {
        switch self {
        case .manual:          "Manual"
        case .acceptEdits:     "Accept edits"
        case .plan:            "Plan"
        case .auto:            "Auto"
        case .dontAsk:         "Don’t ask"
        case .bypass:          "Bypass"
        case .other(let name): name
        }
    }
}

/// Handles the hook recorded so a click can land on the exact tab or window,
/// not just the right app. Every field is optional in practice; the focuser
/// uses whichever the session's terminal provides.
struct FocusHints: Equatable, Sendable {
    var tty: String = ""            // "ttys003" — Terminal.app tabs are found by tty
    var termSessionID: String = ""  // TERM_SESSION_ID
    var itermSessionID: String = "" // "w0t1p0:UUID" — iTerm2 sessions by unique id
    var kittyWindowID: String = ""  // KITTY_WINDOW_ID
    var weztermPane: String = ""    // WEZTERM_PANE
    var hostBundleID: String = ""   // __CFBundleIdentifier of the spawning GUI app
    var hostPID: Int32 = 0          // VSCODE_PID: the IDE's main process

    var itermUniqueID: String {
        itermSessionID.split(separator: ":").last.map(String.init) ?? ""
    }
}

/// One Claude Code session, as the app understands it.
struct Session: Identifiable, Equatable, Sendable {
    let id: String            // session_id
    var state: SessionState
    var chatName: String
    var projectName: String
    var cwd: String
    /// "" outside a git repository.
    var branch: String = ""
    /// Claude Code's JSONL transcript for this session. Read only for the
    /// changes no hook reports; see `TranscriptMonitor`.
    var transcriptPath: String = ""
    var ownerPID: pid_t
    var environment: Environment
    var focus: FocusHints = FocusHints()
    /// Read from the path of the running executable; nil when it cannot be told.
    var claudeVersion: ClaudeVersion? = nil
    var errorType: String
    var errorDetails: String = ""
    var lastMessage: String
    var updatedAt: Date
    /// When this session first became known to the app. Used to disambiguate
    /// two sessions in the same directory when names collide.
    var firstSeen: Date
    /// Set when the state last became `.done`, so the panel can sweep it.
    var doneAt: Date?
    /// When the current turn started — the moment the session went to work.
    /// Persists through `needsYou` (a permission prompt is part of the turn)
    /// and clears when the turn ends. The row's live timer counts from here,
    /// so it reads "how long this session has been working", not "how long
    /// it has existed".
    var workingSince: Date? = nil
    /// How long the last completed turn took, shown once it has finished.
    var lastTurnDuration: TimeInterval? = nil
    /// How many background agents or commands it is waiting on.
    var backgroundTasks = 0
    /// Claude Code's own name for the mode at the last event; "" when that had none.
    var permissionMode = ""
    /// Claude Code's inbox socket for this session; "" when none was reported.
    var inboxPath = ""

    /// Which mode it is in now: from the last event or the last prompt, whichever is newer.
    func mode(_ metrics: SessionMetrics?) -> PermissionMode? {
        guard let prompt = metrics?.mode, let at = metrics?.modeAt else { return PermissionMode(permissionMode) }
        return PermissionMode(permissionMode.isEmpty || at > updatedAt ? prompt : permissionMode)
    }

    /// The state in words.
    var stateText: String {
        guard state == .waiting else { return state.label }
        return backgroundTasks > 1 ? "Waiting on \(backgroundTasks) tasks" : "Waiting on background task"
    }

    /// Stopped by a rate limit rather than by an error of its own. Only shown
    /// as a limit while one is known to be reached.
    var isPausedByLimit: Bool { state == .failed && errorType == "rate_limit" }

    /// A short, stable suffix of the session id, for disambiguation.
    var shortID: String { String(id.suffix(4)) }

    /// The name to show. Never blank: the writer already falls back to the cwd
    /// folder name, and this is the final guard.
    var displayName: String {
        if !chatName.isEmpty { return chatName }
        if !projectName.isEmpty { return projectName }
        return "Session \(shortID)"
    }
}

extension SessionState {
    /// The icon the panel shows for one session.
    var icon: IconState {
        switch self {
        case .needsYou: .needsYou
        case .failed:   .failed
        case .working:  .working
        case .waiting, .scheduled: .waiting
        case .done:     .doneUnseen
        case .idle:     .idle
        }
    }
}
