/// Every Claude Code event the helper is registered for. The installer turns
/// these into hook groups and the helper routes them to a handler, so an event
/// is added in one place.
enum HookEvent: String, CaseIterable, Sendable {
    case sessionStart = "SessionStart"
    case userPromptSubmit = "UserPromptSubmit"
    case preToolUse = "PreToolUse"
    case postToolUse = "PostToolUse"
    case permissionRequest = "PermissionRequest"
    case notification = "Notification"
    case stop = "Stop"
    case stopFailure = "StopFailure"
    case sessionEnd = "SessionEnd"
    case interrupt = "Interrupt"

    /// Only the events this matches start the helper. nil means all of them.
    /// The tool events are there for Claude's questions alone. What other tools
    /// do is read from the transcript, so a normal tool call starts nothing.
    var matcher: String? {
        switch self {
        case .preToolUse, .postToolUse: "AskUserQuestion"
        case .notification: "permission_prompt|idle_prompt|agent_needs_input"
        default: nil
        }
    }

    /// Seconds Claude Code waits. nil runs the hook in the background, so it
    /// costs Claude Code nothing. A permission request can carry a decision and
    /// SessionEnd does not support background hooks, so those two are waited for.
    var timeout: Int? {
        switch self {
        case .permissionRequest: Self.permissionTimeout
        case .sessionEnd: 2
        default: nil
        }
    }

    static let permissionTimeout = 600
}
