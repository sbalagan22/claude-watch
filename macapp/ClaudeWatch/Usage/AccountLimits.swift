import Foundation

/// The limits Claude Code last fetched for its own `/usage` screen and kept on
/// disk. Sessions in VS Code have no status line, so for them this is the only
/// local source. Nothing else in that file is decoded, and nothing is fetched.
enum AccountLimits {
    static let source = "account"

    static func readings(in file: URL) -> [LimitReading] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return readings(data)
    }

    static func readings(_ data: Data) -> [LimitReading] {
        guard let cached = (try? JSONDecoder().decode(State.self, from: data))?.cachedUsageUtilization,
              let fetched = cached.fetchedAtMs else { return [] }
        let at = Date(timeIntervalSince1970: fetched / 1000)
        return [(LimitKind.fiveHour, cached.utilization?.five_hour), (.weekly, cached.utilization?.seven_day)]
            .compactMap { kind, window in
                guard let used = window?.utilization ?? window?.utilization_precise,
                      let resets = window?.resets_at.flatMap(Timestamp.parse) else { return nil }
                return LimitReading(kind: kind, usedPercent: min(max(used, 0), 100), resetsAt: resets, seenAt: at, session: source)
            }
    }

    private struct State: Decodable { var cachedUsageUtilization: Cached? }
    private struct Cached: Decodable { var fetchedAtMs: Double?; var utilization: Windows? }
    private struct Windows: Decodable { var five_hour: Window?; var seven_day: Window? }
    private struct Window: Decodable { var utilization: Double?; var utilization_precise: Double?; var resets_at: String? }
}
