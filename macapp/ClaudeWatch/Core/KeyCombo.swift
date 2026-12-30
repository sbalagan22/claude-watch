import AppKit

enum ShortcutAction: String, CaseIterable, Sendable {
    case openPanel, jumpToNext, allow, deny, search

    /// The first two work everywhere, the rest only while the panel is open.
    var isGlobal: Bool { self == .openPanel || self == .jumpToNext }

    var title: String {
        switch self {
        case .openPanel:  "Open the panel"
        case .jumpToNext: "Jump to the next one that needs you"
        case .allow:      "Allow"
        case .deny:       "Deny"
        case .search:     "Search"
        }
    }

    var defaultCombo: KeyCombo {
        switch self {
        case .openPanel:  KeyCombo(keyCode: 8, modifiers: [.command, .option], key: "C")
        case .jumpToNext: KeyCombo(keyCode: 38, modifiers: [.command, .option], key: "J")
        case .allow:      KeyCombo(keyCode: 36, modifiers: .command, key: "↩")
        case .deny:       KeyCombo(keyCode: 51, modifiers: .command, key: "⌫")
        case .search:     KeyCombo(keyCode: 3, modifiers: .command, key: "F")
        }
    }
}

/// A key and its modifiers. `key` is what to show, `keyCode` is what to match,
/// so a shortcut stays on the same physical key in every layout.
struct KeyCombo: Equatable, Sendable {
    var keyCode: UInt16
    var modifiers: NSEvent.ModifierFlags
    var key: String

    static let allModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    init(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection(Self.allModifiers)
        self.key = key
    }

    func matches(_ event: NSEvent) -> Bool {
        event.keyCode == keyCode && event.modifierFlags.intersection(Self.allModifiers) == modifiers
    }

    var display: String {
        [(NSEvent.ModifierFlags.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
            .filter { modifiers.contains($0.0) }.map(\.1).joined() + key
    }

    // MARK: - Storage: "8 1572864 C"

    var stored: String { "\(keyCode) \(modifiers.rawValue) \(key)" }

    init?(stored: String) {
        let parts = stored.split(separator: " ", maxSplits: 2).map(String.init)
        guard parts.count == 3, let code = UInt16(parts[0]), let flags = UInt(parts[1]) else { return nil }
        self.init(keyCode: code, modifiers: .init(rawValue: flags), key: parts[2])
    }
}
