import Foundation

/// The tokens one reply used.
struct MessageUsage: Equatable, Sendable {
    var id: String
    var session: String
    var at: Date
    var model: String?
    var input = 0
    var output = 0
    var cacheWrite5m = 0
    var cacheWrite1h = 0
    var cacheRead = 0
    var webSearches = 0
    var isFast = false
    var isUSOnly = false

    /// Everything Claude read: new input and both sides of the cache.
    var totalInput: Int { input + cacheWrite5m + cacheWrite1h + cacheRead }

    /// Claude Code writes a reply once per content block, under one id. The
    /// copies normally agree; when they do not, the later ones have counted
    /// more, so the largest of each is the final figure.
    mutating func merge(_ other: MessageUsage) {
        at = min(at, other.at)
        model = model ?? other.model
        input = max(input, other.input)
        output = max(output, other.output)
        cacheWrite5m = max(cacheWrite5m, other.cacheWrite5m)
        cacheWrite1h = max(cacheWrite1h, other.cacheWrite1h)
        cacheRead = max(cacheRead, other.cacheRead)
        webSearches = max(webSearches, other.webSearches)
        isFast = isFast || other.isFast
        isUSOnly = isUSOnly || other.isUSOnly
    }
}

/// What one transcript line says about usage.
enum TranscriptRecord: Equatable {
    case usage(MessageUsage, cwd: String)
    case limitReached(LimitRefusal)

    private static let assistantMarker = Array("\"type\":\"assistant\"".utf8)

    /// nil for every other kind of line, and for lines that are damaged.
    static func parse(_ line: UnsafeRawBufferPointer) -> TranscriptRecord? {
        // Most lines are something else, and some are megabytes long.
        guard let base = line.baseAddress,
              memmem(base, line.count, assistantMarker, assistantMarker.count) != nil else { return nil }
        let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: line.count, deallocator: .none)
        guard let raw = try? JSONDecoder().decode(Raw.self, from: data), raw.type == "assistant",
              let session = raw.sessionId, !session.isEmpty,
              let at = raw.timestamp.flatMap(Timestamp.parse) else { return nil }

        if let quota = raw.quotaLimits {
            guard quota.status == "rejected", let window = quota.rateLimitType else { return nil }
            return .limitReached(LimitRefusal(kind: LimitKind(name: window), at: at,
                                              resetsAt: quota.resetsAt.map { Date(timeIntervalSince1970: $0) }))
        }
        // Messages Claude Code writes itself, such as errors, cost nothing.
        guard let usage = raw.message?.usage, raw.message?.model != "<synthetic>",
              let id = raw.message?.id ?? raw.uuid else { return nil }

        var result = MessageUsage(id: id, session: session, at: at, model: raw.message?.model)
        result.input = sane(usage.input_tokens)
        result.output = sane(usage.output_tokens)
        result.cacheRead = sane(usage.cache_read_input_tokens)
        if let split = usage.cache_creation {
            result.cacheWrite5m = sane(split.ephemeral_5m_input_tokens)
            result.cacheWrite1h = sane(split.ephemeral_1h_input_tokens)
        } else {
            // Before the split was recorded, the five minute cache was the only one.
            result.cacheWrite5m = sane(usage.cache_creation_input_tokens)
        }
        result.webSearches = sane(usage.server_tool_use?.web_search_requests)
        result.isFast = usage.speed == "fast"
        result.isUSOnly = usage.inference_geo == "us"
        return .usage(result, cwd: raw.cwd ?? "")
    }

    /// A damaged number must not be able to overflow a total.
    private static func sane(_ value: Int?) -> Int { min(max(value ?? 0, 0), 1_000_000_000) }

    private struct Raw: Decodable {
        var type: String?
        var uuid: String?
        var timestamp: String?
        var sessionId: String?
        var cwd: String?
        var message: Message?
        var quotaLimits: Quota?

        struct Message: Decodable { var id: String?; var model: String?; var usage: Usage? }
        struct Usage: Decodable {
            var input_tokens: Int?
            var output_tokens: Int?
            var cache_read_input_tokens: Int?
            var cache_creation_input_tokens: Int?
            var cache_creation: CacheWrites?
            var server_tool_use: ServerTools?
            var speed: String?
            var inference_geo: String?
        }
        struct CacheWrites: Decodable { var ephemeral_5m_input_tokens: Int?; var ephemeral_1h_input_tokens: Int? }
        struct ServerTools: Decodable { var web_search_requests: Int? }
        struct Quota: Decodable { var status: String?; var rateLimitType: String?; var resetsAt: Double? }
    }
}

enum Timestamp {
    static func parse(_ text: String) -> Date? {
        (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            ?? (try? Date(text, strategy: .iso8601))
    }
}
