import Foundation

/// How full a conversation can get before Claude Code compacts it. That, and
/// not the model's whole context window, is what 100% means in Claude Code.
///
/// Source: code.claude.com/docs/en/model-config, "Context window and
/// auto-compaction", read 2026-12-28.
struct CompactWindow: Equatable, Sendable {
    /// Set with `/autocompact`; nil in it stands for "auto".
    var byModel: [String: Int?] = [:]
    var everyModel: Int?
    /// CLAUDE_CODE_AUTO_COMPACT_WINDOW goes before both.
    var override: Int?
    var isOff = false

    /// What current 1M models use unless told otherwise.
    static let standard = 400_000
    /// Kept free for the reply and for compacting: 20,000 and 13,000, as in
    /// the context circle of the VS Code extension.
    static let reserve = 33_000

    init() {}

    init(settings data: Data) {
        guard let file = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        everyModel = file["autoCompactWindow"] as? Int
        isOff = file["autoCompactEnabled"] as? Bool == false
        for (model, value) in file["modelSettings"] as? [String: [String: Any]] ?? [:] {
            guard let window = value["autoCompactWindow"] else { continue }
            byModel[ModelPrices.baseName(model)] = .some(window as? Int)
        }
        let environment = file["env"] as? [String: Any]
        override = (environment?["CLAUDE_CODE_AUTO_COMPACT_WINDOW"] as? String).flatMap(Int.init)
    }

    /// The auto-compact window, nil for an unknown model.
    func size(_ model: String, used: Int = 0) -> Int? {
        guard let whole = ModelPrices.contextWindow(model, used: used) else { return nil }
        if isOff { return whole }
        let automatic = ModelPrices.compactsEarly(model) ? min(Self.standard, whole) : whole
        let chosen = override ?? (byModel[ModelPrices.baseName(model)] ?? everyModel) ?? automatic
        let size = min(chosen, whole)
        // Claude Code raises it for some conversations, so one that is past it
        // is measured against the whole window.
        return used > size ? whole : size
    }

    /// Where the circle is full.
    func full(_ model: String, used: Int = 0) -> Int? {
        size(model, used: used).map { max($0 - Self.reserve, 1) }
    }
}
