/// What one hook event means for a session. Pure, so the rules can be read in
/// one place.
enum Transition: Equatable {
    /// Leave the session file exactly as it is.
    case none
    case set(String)
    case remove

    /// `previous` is the state already on disk, nil when the session is new.
    static func of(event: HookEvent, payload: JSON, previous: String?) -> Transition {
        // A subagent finishing or failing says nothing about the main agent.
        let isSubagent = !(payload["agent_id"]?.string ?? "").isEmpty

        switch event {
        case .sessionStart:
            // Compaction restarts the session in the middle of a turn.
            if payload["source"]?.string == "compact", previous != nil { return .none }
            return .set("idle")

        case .userPromptSubmit:
            return .set("working")

        case .stop:
            if isSubagent { return .none }
            if runningTasks(payload) > 0 { return .set("waiting") }
            return .set((payload["session_crons"]?.array ?? []).isEmpty ? "done" : "scheduled")

        case .stopFailure:
            return isSubagent ? .none : .set("failed")

        case .interrupt:
            return .set("idle")

        case .permissionRequest:
            return .set("needs_you")

        case .preToolUse:
            return payload["tool_name"]?.string == "AskUserQuestion" ? .set("needs_you") : .none

        case .postToolUse:
            return payload["tool_name"]?.string == "AskUserQuestion" ? .set("working") : .none

        case .notification:
            switch payload["notification_type"]?.string {
            case "permission_prompt", "agent_needs_input":
                return .set("needs_you")
            case "idle_prompt":
                // Fires about a minute after a turn ended, so it is never news
                // about a finished session. A session still marked as working
                // had its ending missed.
                return previous == nil || previous == "working" ? .set("idle") : .none
            default:
                return .none
            }

        case .sessionEnd:
            return .remove
        }
    }

    private static let ended: Set<String> = ["completed", "failed", "killed", "stopped", "cancelled"]

    /// Background agents and commands still going when the turn ended. Claude
    /// continues by itself when one reports back. A task without a status counts.
    static func runningTasks(_ payload: JSON) -> Int {
        (payload["background_tasks"]?.array ?? []).count { !ended.contains($0["status"]?.string ?? "") }
    }
}
