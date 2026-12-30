import Foundation

/// What Claude Code last told the status line about one session. The helper
/// writes it; see macapp/HookHelper/Handlers/StatusLine.swift.
///
/// Every figure is optional. Claude Code leaves out what it does not know yet.
struct StatuslineReport: Equatable, Sendable {
    var session: String
    var at: Date
    var transcriptPath: String?
    var modelID: String?
    var modelName: String?
    /// Claude Code's own estimate at list prices.
    var costUSD: Double?
    var linesAdded: Int?
    var linesRemoved: Int?
    var contextTokens: Int?
    var contextSize: Int?
    var contextPercent: Double?
    var limits: [LimitReading] = []

    init?(_ bytes: [UInt8]) {
        guard let root = JSON.parse(bytes), let session = root["session_id"]?.string, !session.isEmpty,
              let at = root["updated_at"]?.double else { return nil }
        self.session = session
        self.at = Date(timeIntervalSince1970: at)
        transcriptPath = root["transcript_path"]?.string
        modelID = root["model"]?["id"]?.string
        modelName = root["model"]?["display_name"]?.string
        costUSD = root["cost"]?["total_cost_usd"]?.double
        linesAdded = root["cost"]?["total_lines_added"]?.int
        linesRemoved = root["cost"]?["total_lines_removed"]?.int

        let context = root["context_window"]
        contextSize = context?["context_window_size"]?.int.flatMap { $0 > 0 ? $0 : nil }
        // Null before the first reply and right after a compaction.
        contextPercent = context?["used_percentage"]?.double.map { min(max($0, 0), 100) }
        if contextPercent != nil { contextTokens = context?["total_input_tokens"]?.int }

        limits = (root["rate_limits"]?.members ?? []).compactMap { member in
            // spend_limit is a budget in dollars, not a plan limit.
            guard ["five_hour", "seven_day"].contains(member.key),
                  let used = member.value["used_percentage"]?.double,
                  let resets = member.value["resets_at"]?.double else { return nil }
            return LimitReading(kind: LimitKind(name: member.key), usedPercent: min(max(used, 0), 100),
                                resetsAt: Date(timeIntervalSince1970: resets), seenAt: self.at, session: session)
        }
    }
}

extension JSON {
    var double: Double? {
        guard case .number(let text) = self, let value = Double(text), value.isFinite else { return nil }
        return value
    }
}
