import Foundation

enum UsageRange: String, CaseIterable, Sendable {
    case day, week, month
}

/// Everything the usage screen shows for one range.
struct UsageReport: Equatable, Sendable {
    struct Bar: Identifiable, Equatable, Sendable {
        var id: Date { start }
        var start: Date
        /// nil when every model in it is unpriced.
        var costUSD: Double?
        var tokens = 0
    }

    struct Share: Identifiable, Equatable, Sendable {
        /// Not the name: two projects can be in folders called the same.
        var id: String
        var name: String
        var tokens = 0
        /// nil when every model in it is unpriced.
        var costUSD: Double?
    }

    var range: UsageRange
    var costUSD: Double?
    /// Models without a known price. The totals leave them out, so say so.
    var unpricedModels: [String] = []
    var tokens: Int
    /// Oldest first; the last is the current period.
    var bars: [Bar]
    /// One per day, oldest first, for the last 20 weeks.
    var days: [Bar]
    var projects: [Share]
    var models: [Share]

    /// How many more tokens were used than in the period before, as a part of it.
    /// nil when there is nothing to compare with.
    var change: Double? {
        guard bars.count > 1, case let before = bars[bars.count - 2].tokens, before > 0 else { return nil }
        return Double(tokens) / Double(before) - 1
    }
}

/// The optional one-time import of old transcripts.
enum UsageImportState: Equatable, Sendable {
    case notStarted
    /// 0...1
    case running(Double)
    case finished
    case failed(String)
}
