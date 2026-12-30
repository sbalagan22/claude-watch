/// What a session is doing. Ordered by display priority: `needsYou` first,
/// because that is the only state where the user is blocking progress.
public enum SessionState: String, Codable, Sendable, CaseIterable {
    case needsYou = "needs_you"
    case failed
    case working
    /// The turn ended, but background work is still running and Claude carries
    /// on when it reports back.
    case waiting
    /// Nothing is running. Claude wakes up by itself at a set time.
    case scheduled
    case done
    case idle

    /// Sort weight. Lower sorts first.
    public var priority: Int { Self.allCases.firstIndex(of: self)! }

    public var label: String {
        switch self {
        case .needsYou:  "Needs you"
        case .failed:    "Failed"
        case .working:   "Working"
        case .waiting:   "Waiting"
        case .scheduled: "Scheduled"
        case .done:      "Done"
        case .idle:      "Idle"
        }
    }

    /// The list's headings. A wake-up that is set is a kind of waiting.
    public var group: String { self == .scheduled ? Self.waiting.label : label }
}
