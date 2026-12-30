import Foundation

/// Notices the turn changes that a hook may not report.
///
/// **Interrupt.** Claude Code 2.1.335 added an `Interrupt` hook; before that,
/// stopping a turn (Esc, or rejecting a tool call) fired nothing. Every version
/// appends a user record to the transcript:
///
///     {"type":"user","message":{"role":"user","content":[{"type":"text",
///      "text":"[Request interrupted by user]"}]}, "timestamp":"…"}
///
/// (or "…interrupted by user for tool use").
///
/// **Resume after needs-you.** Answering a permission dialog fires nothing
/// either, but the tool then runs and its `tool_result` lands in the transcript
/// as a `user` record. So while a session is at needs-you, any user record
/// newer than the moment it went there means the user acted.
///
/// **Going on by itself.** When a background task, another session or a wake-up
/// starts Claude again, the prompt was not typed, and its record says where it
/// came from in `origin`. So a session whose turn is over is watched for such a
/// record, or for a new reply. That needs no timer: see `FileWatcher`.
///
/// Sessions that report their own interrupts are watched only while they need
/// you. The size of each watched transcript is checked once a second and the
/// tail is read only when it grew. With nothing to watch, no timer runs.
actor TranscriptMonitor {
    enum Outcome: Equatable, Sendable { case interrupted, resumed, continued }

    /// States with no turn under way.
    static let quiet: Set<SessionState> = [.waiting, .scheduled, .done, .idle]

    private struct Watched {
        var path: String
        var state: SessionState
        var since: Date
        var lastSize: UInt64
    }

    private var watched: [String: Watched] = [:]
    private let fileManager = FileManager.default

    /// Whether this session's transcript has to be checked.
    nonisolated static func needsWatching(_ s: Session, interruptHookInstalled: Bool) -> Bool {
        guard s.workingSince != nil, !s.transcriptPath.isEmpty, !quiet.contains(s.state) else { return false }
        if s.state == .needsYou { return true }
        let reportsInterrupts = interruptHookInstalled
            && s.claudeVersion.map { $0 >= .interruptHook } ?? false
        return !reportsInterrupts
    }

    /// Keep watching exactly the sessions that need it. Returns whether any of
    /// them needs the timer.
    func track(_ sessions: [Session], interruptHookInstalled: Bool) -> Bool {
        var next: [String: Watched] = [:]
        var needsTimer = false
        for s in sessions {
            let isActive = Self.needsWatching(s, interruptHookInstalled: interruptHookInstalled)
            guard isActive || (Self.quiet.contains(s.state) && !s.transcriptPath.isEmpty) else { continue }
            needsTimer = needsTimer || isActive
            // Needs-you is measured from when it began; working from the turn start.
            let since = s.state != .working ? s.updatedAt : (s.workingSince ?? s.updatedAt)
            if let existing = watched[s.id], existing.since == since, existing.state == s.state {
                next[s.id] = existing
            } else {
                // A new phase: start from the current size so older records
                // are not re-read as this phase's.
                next[s.id] = Watched(path: s.transcriptPath, state: s.state, since: since,
                                     lastSize: size(of: s.transcriptPath) ?? 0)
            }
        }
        watched = next
        return needsTimer
    }

    /// Sessions whose transcripts show a change of phase since the last poll.
    func poll() -> [(String, Outcome)] {
        var results: [(String, Outcome)] = []
        for (id, w) in watched {
            guard let size = size(of: w.path), size > w.lastSize else { continue }
            watched[id]?.lastSize = size
            guard let tail = readTail(w.path, bytes: Metrics.transcriptTailBytes) else { continue }
            if let outcome = Self.outcome(inTail: tail, state: w.state, since: w.since) {
                results.append((id, outcome))
                watched[id] = nil
            }
        }
        return results
    }

    // MARK: - Parsing

    /// What the tail says about a session in `state` since `since`.
    nonisolated static func outcome(inTail tail: String, state: SessionState, since: Date) -> Outcome? {
        if quiet.contains(state) { return wentOn(tail, since: since) ? .continued : nil }
        // Hook timestamps are whole seconds, floored; allow for that.
        let threshold = since.addingTimeInterval(-1)
        var newestUserText: (text: String, at: Date)?
        var sawNewUserRecord = false

        for raw in tail.split(separator: "\n", omittingEmptySubsequences: true).reversed() {
            guard raw.contains("\"type\":\"user\"") else { continue }
            guard let data = raw.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  obj["type"] as? String == "user",
                  let message = obj["message"] as? [String: Any],
                  let stamp = obj["timestamp"] as? String,
                  let at = parseISO8601(stamp) else { continue }
            guard at >= threshold else { break }   // older than this phase; stop
            sawNewUserRecord = true
            if let text = promptText(message), newestUserText == nil {
                newestUserText = (text, at)
            }
        }

        if let newest = newestUserText, newest.text.hasPrefix("[Request interrupted by user") {
            return .interrupted
        }
        if state == .needsYou, sawNewUserRecord {
            return .resumed
        }
        return nil
    }

    /// Whether Claude started again after `since` without being asked.
    private nonisolated static func wentOn(_ tail: String, since: Date) -> Bool {
        for raw in tail.split(separator: "\n").reversed() {
            guard raw.contains("\"type\":\"user\"") || raw.contains("\"type\":\"assistant\""),
                  let obj = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
                  let at = (obj["timestamp"] as? String).flatMap(parseISO8601) else { continue }
            guard at > since else { return false }
            guard obj["isSidechain"] as? Bool != true else { continue }
            switch obj["type"] as? String {
            case "assistant":
                if (obj["message"] as? [String: Any])?["model"] as? String != "<synthetic>" { return true }
            case "user":
                // A typed prompt has its own hook.
                if let kind = (obj["origin"] as? [String: Any])?["kind"] as? String, kind != "human" { return true }
            default: break
            }
        }
        return false
    }

    /// The text of a user record that is a prompt (not tool results).
    private nonisolated static func promptText(_ message: [String: Any]) -> String? {
        if let s = message["content"] as? String { return s.isEmpty ? nil : s }
        if let parts = message["content"] as? [[String: Any]] {
            let text = parts.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
                .joined(separator: " ")
            return text.isEmpty ? nil : text
        }
        return nil
    }

    // MARK: - Files

    private func size(of path: String) -> UInt64? {
        (try? fileManager.attributesOfItem(atPath: path))?[.size] as? UInt64
    }

    private func readTail(_ path: String, bytes: Int) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd() else { return nil }
        let start = end > UInt64(bytes) ? end - UInt64(bytes) : 0
        try? handle.seek(toOffset: start)
        guard let data = try? handle.readToEnd() else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}

/// Formatters are not Sendable, so they are made per call. This runs once per
/// transcript growth while mid-turn, not per frame.
private func parseISO8601(_ stamp: String) -> Date? {
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return fractional.date(from: stamp) ?? ISO8601DateFormatter().date(from: stamp)
}
