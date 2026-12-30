import Foundation

/// The blocks of a reply. What is inside a line, such as bold and links, is left
/// to `AttributedString`.
public enum Markdown {
    public enum Block: Equatable, Sendable {
        case paragraph(String)
        case heading(Int, String)
        case item(indent: Int, marker: String, String)
        case quote(String)
        /// Exactly as written.
        case code(language: String, String)
        case table(header: [String], rows: [[String]])
        case rule
    }

    public static func blocks(_ text: String) -> [Block] {
        var blocks: [Block] = [], paragraph: [String] = []
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var i = 0
        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }
        while i < lines.count {
            let line = lines[i], trimmed = line.trimmingCharacters(in: .whitespaces)
            let indent = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            if let fence = fence(trimmed) {
                flush()
                var body: [String] = []
                i += 1
                // A reply that is still coming in may not have its end yet.
                while i < lines.count {
                    let end = lines[i].trimmingCharacters(in: .whitespaces)
                    if end.count >= fence.count, end.allSatisfy({ $0 == fence.first }) { break }
                    body.append(dropIndent(lines[i], upTo: indent))
                    i += 1
                }
                let language = trimmed.dropFirst(fence.count).split(separator: " ").first.map(String.init) ?? ""
                blocks.append(.code(language: language, body.joined(separator: "\n")))
            } else if trimmed.isEmpty {
                flush()
            } else if trimmed.count >= 3, ["-", "*", "_"].contains(where: { mark in trimmed.allSatisfy { String($0) == mark } }) {
                flush()
                blocks.append(.rule)
            } else if case let level = trimmed.prefix(while: { $0 == "#" }).count, (1...6).contains(level), trimmed.dropFirst(level).first == " " {
                flush()
                blocks.append(.heading(level, trimmed.dropFirst(level).trimmingCharacters(in: .whitespaces)))
            } else if i + 1 < lines.count, trimmed.contains("|"), isTableRule(lines[i + 1]) {
                flush()
                let header = cells(trimmed)
                var rows: [[String]] = []
                i += 2
                while i < lines.count, lines[i].contains("|"), !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                    let row = cells(lines[i])
                    rows.append((0..<header.count).map { $0 < row.count ? row[$0] : "" })
                    i += 1
                }
                blocks.append(.table(header: header, rows: rows))
                continue
            } else if let (marker, rest) = item(trimmed) {
                flush()
                blocks.append(.item(indent: indent / 2, marker: marker, rest))
            } else if trimmed.hasPrefix(">") {
                flush()
                let quoted = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
                if case .quote(let before) = blocks.last { blocks[blocks.count - 1] = .quote(before + "\n" + quoted) } else { blocks.append(.quote(quoted)) }
            } else if paragraph.isEmpty, indent >= 2, case .item(let level, let marker, let before) = blocks.last {
                // A list item that goes on in the next line.
                blocks[blocks.count - 1] = .item(indent: level, marker: marker, before + "\n" + trimmed)
            } else {
                paragraph.append(trimmed)
            }
            i += 1
        }
        flush()
        return blocks
    }

    /// For reading aloud: no marks, and code only by name.
    public static func spoken(_ text: String) -> String {
        func plain(_ text: String) -> String {
            (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                .map { String($0.characters) } ?? text
        }
        return blocks(text).compactMap { block in
            switch block {
            case .paragraph(let text), .heading(_, let text), .item(_, _, let text), .quote(let text): plain(text)
            case .code: "Some code."
            case .table: "A table."
            case .rule: nil
            }
        }.joined(separator: "\n")
    }

    private static func fence(_ line: String) -> String? {
        for mark in ["`", "~"] as [Character] {
            let run = line.prefix { $0 == mark }
            if run.count >= 3, !line.dropFirst(run.count).contains("`") { return String(run) }
        }
        return nil
    }

    private static func item(_ line: String) -> (String, String)? {
        for mark in ["- ", "* ", "+ "] where line.hasPrefix(mark) {
            let rest = String(line.dropFirst(2))
            for (box, sign) in [("[ ] ", "☐"), ("[x] ", "☑"), ("[X] ", "☑")] where rest.hasPrefix(box) { return (sign, String(rest.dropFirst(4))) }
            return ("•", rest)
        }
        let digits = line.prefix { $0.isASCII && $0.isNumber }
        let after = line.dropFirst(digits.count)
        guard (1...4).contains(digits.count), after.hasPrefix(". ") || after.hasPrefix(") ") else { return nil }
        return ("\(digits).", String(after.dropFirst(2)))
    }

    private static func isTableRule(_ line: String) -> Bool {
        line.contains("-") && line.contains("|") && line.allSatisfy { "|-: \t".contains($0) }
    }

    private static func cells(_ line: String) -> [String] {
        var line = line.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("|") { line.removeFirst() }
        if line.hasSuffix("|"), !line.hasSuffix("\\|") { line.removeLast() }
        return line.replacingOccurrences(of: "\\|", with: "\u{1}").components(separatedBy: "|")
            .map { $0.replacingOccurrences(of: "\u{1}", with: "|").trimmingCharacters(in: .whitespaces) }
    }

    private static func dropIndent(_ line: String, upTo count: Int) -> String {
        String(line.dropFirst(min(count, line.prefix { $0 == " " }.count)))
    }
}
