import Foundation

struct RiskWarning: Equatable, Sendable {
    let title: String
    let detail: String
}

/// One permission request waiting for an answer.
struct PermissionAsk: Identifiable, Equatable, Sendable {
    /// Chosen by the helper, random, and echoed in the reply.
    let id: String
    let sessionID: String
    /// Set when a subagent is asking.
    let agentID: String
    let tool: String
    let input: JSON
    let cwd: String
    let transcriptPath: String
    let receivedAt: Date
    /// Computed once: the rules scan the whole input.
    let warnings: [RiskWarning]

    var isRisky: Bool { !warnings.isEmpty }
    var command: String? { tool == "Bash" ? input["command"]?.string : nil }
    var filePath: String? { input["file_path"]?.string ?? input["notebook_path"]?.string }
}

/// An answer given here. If the terminal answered first, Claude Code ignores
/// ours without telling the helper. So it is only "sent" until the transcript
/// says a hook's answer was used (`TranscriptWatch.decided`).
struct SentAnswer: Identifiable, Equatable, Sendable {
    let ask: PermissionAsk
    let allow: Bool
    let sentAt: Date
    var confirmedAt: Date?

    var id: String { ask.id }
    var text: String {
        if confirmedAt == nil { return allow ? "Allow sent" : "Deny sent" }
        return allow ? "You allowed" : "You denied"
    }
}

extension PermissionAsk {
    /// From the hook's payload. In an extension, so the memberwise init stays.
    init?(id: String, payload: JSON, at date: Date) {
        guard !id.isEmpty, let sessionID = payload["session_id"]?.string, !sessionID.isEmpty,
              let tool = payload["tool_name"]?.string, !tool.isEmpty,
              let input = payload["tool_input"], input.members != nil else { return nil }
        let cwd = payload["cwd"]?.string ?? ""
        self.init(id: id, sessionID: sessionID, agentID: payload["agent_id"]?.string ?? "", tool: tool,
                  input: input, cwd: cwd, transcriptPath: payload["transcript_path"]?.string ?? "",
                  receivedAt: date, warnings: RiskRules.warnings(tool: tool, input: input, cwd: cwd))
    }
}
