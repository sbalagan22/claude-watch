import Foundation

/// How values are written everywhere. A missing one is always "—".
enum Format {
    static let missing = "—"

    /// 1:35, 24:10, 1:02:10
    static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let (h, m, s) = (total / 3600, total / 60 % 60, total % 60)
        func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
        return h > 0 ? "\(h):\(two(m)):\(two(s))" : "\(m):\(two(s))"
    }

    /// 1h 59m, 59m, 2d 4h. Rounded up, so it never reads 0m before the time.
    static func remaining(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded(.up)))
        if minutes >= 24 * 60 { return "\(minutes / 1440)d \(minutes / 60 % 24)h" }
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }

    /// now, 5m ago, 3h ago, 2d ago
    static func ago(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        if minutes < 1 { return "now" }
        return minutes < 60 ? "\(minutes)m ago" : minutes < 1440 ? "\(minutes / 60)h ago" : "\(minutes / 1440)d ago"
    }

    static func cost(_ dollars: Double?) -> String {
        guard let dollars else { return missing }
        return dollars.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")))
    }

    static func percent(_ value: Double?) -> String {
        value.map { "\(Int($0.rounded(.down)))%" } ?? missing
    }

    /// 11:40 PM today, "Thu 11:40 PM" on another day.
    static func time(_ date: Date, now: Date = Date()) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        return Calendar.current.isDate(date, inSameDayAs: now)
            ? time : "\(date.formatted(.dateTime.weekday(.abbreviated))) \(time)"
    }

    /// What the documented `error` values of StopFailure mean.
    static func failure(_ type: String) -> String {
        switch type {
        case "rate_limit":            "Claude hit a rate limit"
        case "authentication_failed": "Claude Code is not signed in"
        case "oauth_org_not_allowed": "Your organization does not allow this sign-in"
        case "account_on_hold":       "The Claude account is on hold"
        case "cloud_credential_error": "The cloud sign-in did not work"
        case "billing_error":         "There is a billing problem"
        case "invalid_request":       "The Claude API refused the request"
        case "model_not_found":       "The model was not found"
        case "server_error":          "The Claude API returned a server error"
        case "max_output_tokens":     "The reply got too long"
        default:                      "Claude Code stopped with an error"
        }
    }
}

enum TokenCount {
    /// 950, 64k, 3.1M, 1.2B
    static func short(_ count: Int?) -> String {
        guard let count else { return Format.missing }
        let value = Double(count)
        // From the point where the smaller unit would round up to 1000.
        if value >= 999_950_000 { return decimal(value / 1e9) + "B" }
        if value >= 999_500 { return decimal(value / 1e6) + "M" }
        if value >= 1000 { return "\(Int((value / 1000).rounded()))k" }
        return "\(count)"
    }

    private static func decimal(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "en_US")))
    }
}
