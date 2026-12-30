import Foundation

/// Puts the helper in front of the user's own status line, and takes it out.
///
/// The original command stays inside ours, unchanged and run by the same shell:
///
///     { 'helper' StatusLine 2>/dev/null || cat; } | {
///     original
///     }
///
/// So its output, colours and exit status are its own, it still gets the exact
/// JSON Claude Code sent, and it keeps working if the helper is deleted. There
/// is no copy of the original elsewhere that could be lost or go stale.
///
/// A development copy of the app wraps the same way, so there can be more than
/// one layer. Each copy only ever touches its own.
enum StatusLineSetting {
    static func wrapping(_ settings: JSON, helper: String) -> JSON {
        let quoted = "'" + helper.replacingOccurrences(of: "'", with: "'\\''") + "'"
        guard let existing = settings["statusLine"], existing != .null else {
            var settings = settings
            settings["statusLine"] = .object([
                .init(key: "type", value: .string("command")),
                .init(key: "command", value: .string(Command(helpers: [quoted], original: nil).text)),
            ])
            return settings
        }
        // A kind of status line we do not know is not ours to change.
        guard existing["type"]?.string == "command", let text = existing["command"]?.string else { return settings }

        var command = Command(text)
        if let index = command.helpers.firstIndex(where: { isSameCopy($0, quoted) }) {
            command.helpers[index] = quoted
        } else {
            command.helpers.insert(quoted, at: 0)
        }
        return replacing(command, in: settings)
    }

    static func unwrapping(_ settings: JSON, helper: String) -> JSON {
        guard let text = settings["statusLine"]?["command"]?.string else { return settings }
        let quoted = "'" + helper.replacingOccurrences(of: "'", with: "'\\''") + "'"
        var command = Command(text)
        // Changed since by the user or another tool: there is nothing of ours.
        guard command.helpers.contains(where: { isSameCopy($0, quoted) }) else { return settings }
        command.helpers.removeAll { isSameCopy($0, quoted) }
        return replacing(command, in: settings)
    }

    private static func replacing(_ command: Command, in settings: JSON) -> JSON {
        var settings = settings
        if command.helpers.isEmpty, command.original == nil {
            settings["statusLine"] = nil
        } else {
            var line = settings["statusLine"] ?? .object([])
            line["command"] = .string(command.text)
            settings["statusLine"] = line
        }
        return settings
    }

    /// The data folder tells copies of the app apart, as it does for the hooks.
    private static func isSameCopy(_ a: String, _ b: String) -> Bool {
        a.split(separator: "/").suffix(2) == b.split(separator: "/").suffix(2)
    }

    /// A command taken apart: the helpers in front, outermost first, and what
    /// the user had, if anything. Only the exact shapes written here count, so
    /// a script of the user's that mentions the helper is theirs.
    private struct Command {
        var helpers: [String] = []
        var original: String?

        private static let start = "{ "
        private static let middle = " StatusLine 2>/dev/null || cat; } | {\n"
        private static let end = "\n}"
        /// Used when there is no status line to keep. It prints nothing.
        private static let alone = " StatusLine >/dev/null 2>&1 || true"

        init(helpers: [String], original: String?) {
            self.helpers = helpers
            self.original = original
        }

        init(_ text: String) {
            var rest = text
            while rest.hasPrefix(Self.start), rest.hasSuffix(Self.end), let split = rest.range(of: Self.middle) {
                let helper = String(rest[rest.index(rest.startIndex, offsetBy: Self.start.count)..<split.lowerBound])
                let close = rest.index(rest.endIndex, offsetBy: -Self.end.count)
                guard Self.isHelper(helper), split.upperBound <= close else { break }
                helpers.append(helper)
                rest = String(rest[split.upperBound..<close])
            }
            if rest.hasSuffix(Self.alone), Self.isHelper(String(rest.dropLast(Self.alone.count))) {
                helpers.append(String(rest.dropLast(Self.alone.count)))
            } else {
                original = rest
            }
        }

        var text: String {
            var layers = helpers
            var text = original ?? layers.popLast().map { $0 + Self.alone } ?? ""
            for helper in layers.reversed() { text = Self.start + helper + Self.middle + text + Self.end }
            return text
        }

        private static func isHelper(_ quoted: String) -> Bool {
            quoted.hasPrefix("'") && quoted.hasSuffix("/claude-watch-hook'") && !quoted.contains("\n")
        }
    }
}
