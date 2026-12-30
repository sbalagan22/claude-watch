import Foundation

/// List prices, used to estimate what a message cost.
///
/// Source: platform.claude.com/docs/en/about-claude/pricing, read 2026-12-28.
/// Change `version` with any price, so stored costs are worked out again.
enum ModelPrices {
    static let version = "2026-12-28"

    /// US dollars per million tokens.
    struct Rates: Equatable, Sendable {
        var input: Double
        var output: Double
        var cacheRead: Double
        // The same for every model: 1.25x input for 5 minutes, 2x for an hour.
        var cacheWrite5m: Double { input * 1.25 }
        var cacheWrite1h: Double { input * 2 }
    }

    private struct Entry {
        var standard: Rates
        var fast: Rates?
        /// Prices for a prompt over 100,000 tokens, where they differ.
        var longPrompt: Rates?
        var usOnlyMultiplier: Double?

        init(_ input: Double, _ output: Double, cacheRead: Double, fast: (Double, Double)? = nil,
             longPrompt: Rates? = nil, usOnly: Double? = 1.1) {
            standard = Rates(input: input, output: output, cacheRead: cacheRead)
            self.fast = fast.map { Rates(input: $0.0, output: $0.1, cacheRead: cacheRead * $0.0 / input) }
            self.longPrompt = longPrompt
            usOnlyMultiplier = usOnly
        }
    }

    private static let entries: [String: Entry] = [
        "claude-fable-5-2":  Entry(8, 40, cacheRead: 0.20, fast: (16, 80)),
        "claude-mythos-5-2": Entry(8, 40, cacheRead: 0.20, fast: (16, 80)),
        "claude-fable-5-1":  Entry(10, 50, cacheRead: 0.25),
        "claude-mythos-5-1": Entry(10, 50, cacheRead: 0.25),
        "claude-fable-5":    Entry(10, 50, cacheRead: 1),
        "claude-mythos-5":   Entry(10, 50, cacheRead: 1),
        "claude-opus-5-6":   Entry(4, 20, cacheRead: 0.20, fast: (8, 40)),
        "claude-opus-5-5":   Entry(4, 20, cacheRead: 0.20, fast: (8, 40)),
        "claude-opus-5":     Entry(5, 25, cacheRead: 0.50, fast: (10, 50)),
        "claude-opus-4-8":   Entry(5, 25, cacheRead: 0.50),
        "claude-opus-4-7":   Entry(5, 25, cacheRead: 0.50),
        "claude-opus-4-6":   Entry(5, 25, cacheRead: 0.50),
        "claude-opus-4-5":   Entry(5, 25, cacheRead: 0.50, usOnly: nil),
        "claude-opus-4-1":   Entry(15, 75, cacheRead: 1.50, usOnly: nil),
        "claude-opus-4":     Entry(15, 75, cacheRead: 1.50, usOnly: nil),
        "claude-sonnet-5-6": Entry(2, 10, cacheRead: 0.10),
        "claude-sonnet-5-5": Entry(2, 10, cacheRead: 0.10),
        "claude-sonnet-5":   Entry(2, 10, cacheRead: 0.20),
        "claude-sonnet-4-6": Entry(3, 15, cacheRead: 0.30),
        "claude-sonnet-4-5": Entry(3, 15, cacheRead: 0.30, usOnly: nil),
        "claude-sonnet-4":   Entry(3, 15, cacheRead: 0.30, usOnly: nil),
        "claude-haiku-5-5":  Entry(0.10, 0.50, cacheRead: 0.01,
                                   longPrompt: Rates(input: 0.50, output: 2.50, cacheRead: 0.05)),
        "claude-haiku-4-5":  Entry(1, 5, cacheRead: 0.10, usOnly: nil),
    ]

    private static let perWebSearch = 10.0 / 1000

    /// nil when the price is not known. It is never filled in from a similar model.
    static func cost(of usage: MessageUsage) -> Double? {
        guard let model = usage.model, let entry = entries[baseName(model)] else { return nil }

        var rates = entry.standard
        if usage.isFast {
            guard let fast = entry.fast else { return nil }
            rates = fast
        } else if let long = entry.longPrompt, usage.totalInput > 100_000 {
            rates = long
        }
        var dollars = (Double(usage.input) * rates.input
            + Double(usage.output) * rates.output
            + Double(usage.cacheRead) * rates.cacheRead
            + Double(usage.cacheWrite5m) * rates.cacheWrite5m
            + Double(usage.cacheWrite1h) * rates.cacheWrite1h) / 1_000_000
        if usage.isUSOnly {
            guard let multiplier = entry.usOnlyMultiplier else { return nil }
            dollars *= multiplier
        }
        return dollars + Double(usage.webSearches) * perWebSearch
    }

    private static let smallWindows: Set<String> = [
        "claude-opus-4-5", "claude-opus-4-1", "claude-opus-4", "claude-sonnet-4-5", "claude-sonnet-4", "claude-haiku-4-5",
        "claude-opus-4-6", "claude-sonnet-4-6",
    ]

    /// Models that always have 1M are compacted near 400k; see `CompactWindow`.
    static func compactsEarly(_ model: String) -> Bool { !smallWindows.contains(baseName(model)) }

    /// How many tokens fit in a model's context, nil when that is not known.
    /// Source: platform.claude.com/docs/en/models/overview, read 2026-12-28.
    /// `used` settles it for the older models, which some plans get with 1M.
    static func contextWindow(_ model: String, used: Int = 0) -> Int? {
        let name = baseName(model)
        guard entries[name] != nil else { return nil }
        return smallWindows.contains(name) && !model.hasSuffix("[1m]") && used <= 200_000 ? 200_000 : 1_000_000
    }

    /// Drops a release date and the long-context marker:
    /// `claude-haiku-4-5-20251001` and `claude-opus-5-6[1m]`.
    static func baseName(_ model: String) -> String {
        var name = model
        if name.hasSuffix("[1m]") { name.removeLast(4) }
        if let dash = name.lastIndex(of: "-") {
            let tail = name[name.index(after: dash)...]
            if tail.count == 8, tail.allSatisfy(\.isASCIIDigit) { name = String(name[..<dash]) }
        }
        return name
    }

    /// `claude-opus-5-6` reads as "Opus 5.6". Anything else is shown as it is.
    static func displayName(_ model: String) -> String {
        let parts = baseName(model).split(separator: "-")
        guard parts.count >= 3, parts[0] == "claude", parts[1].allSatisfy(\.isLetter),
              parts[2...].allSatisfy({ $0.allSatisfy(\.isASCIIDigit) }) else { return model }
        return parts[1].capitalized + " " + parts[2...].joined(separator: ".")
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
