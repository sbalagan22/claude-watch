import Foundation

/// The whole request as lines of text, with hidden characters written out.
/// Nothing is cut off or summarised.
struct ReviewContent: Equatable {
    enum Kind: Equatable { case plain, added, removed, note }
    struct Line: Equatable {
        var kind: Kind
        var text: String
    }

    var lines: [Line] = []

    init(_ ask: PermissionAsk) {
        var shown: Set<String> = []
        if let command = ask.command {
            add(command, .plain, first: "$ ")
            shown = ["command"]
        } else if let path = ask.filePath, ["Edit", "Write", "MultiEdit", "NotebookEdit"].contains(ask.tool) {
            // Shortened only when it is plainly inside the session's folder.
            let isInside = path.hasPrefix(ask.cwd + "/") && !path.contains("/../")
            add(isInside ? String(path.dropFirst(ask.cwd.count + 1)) : path, .note)
            shown = addChanges(ask, path: path)
        } else {
            add(ask.input.text(indent: "  "), .plain)
            return
        }
        // Every setting not shown above, so nothing rides along unseen.
        for member in ask.input.members ?? [] where !shown.contains(member.key) {
            add("\(member.key): \(member.value.string ?? member.value.text())", .note)
        }
    }

    var added: Int { lines.count { $0.kind == .added } }
    var removed: Int { lines.count { $0.kind == .removed } }

    /// The input keys that are now on screen.
    private mutating func addChanges(_ ask: PermissionAsk, path: String) -> Set<String> {
        let input = ask.input
        let old = Self.fileText(path)
        if ask.tool == "Write", let content = input["content"]?.string {
            add(old == nil ? "New file" : "Replaces the whole file", .note)
            addDiff(old ?? "", content, firstLine: 1)
            return ["file_path", "content"]
        }
        if ask.tool == "Edit", let before = input["old_string"]?.string, let after = input["new_string"]?.string {
            let start = old.flatMap { text in
                before.isEmpty ? nil : text.range(of: before).map { Self.split(String(text[..<$0.lowerBound])).count }
            }
            addDiff(before, after, firstLine: start ?? 1)
            return ["file_path", "old_string", "new_string"]
        }
        if ask.tool == "MultiEdit", let edits = input["edits"]?.array,
           edits.allSatisfy({ $0.members?.allSatisfy { ["old_string", "new_string"].contains($0.key) } == true }) {
            for edit in edits {
                add("Change", .note)
                addDiff(edit["old_string"]?.string ?? "", edit["new_string"]?.string ?? "", firstLine: 1)
            }
            return ["file_path", "edits"]
        }
        if ask.tool == "NotebookEdit", let source = input["new_source"]?.string {
            addDiff("", source, firstLine: 1)
            return ["notebook_path", "new_source"]
        }
        return ["file_path"]
    }

    private mutating func addDiff(_ before: String, _ after: String, firstLine: Int) {
        let old = Self.split(before), new = Self.split(after)
        // A huge rewrite is shown as all removed, then all added: the same
        // information without the quadratic comparison.
        let large = old.count + new.count > 6000
        var removed: Set<Int> = [], inserted: Set<Int> = []
        if large {
            removed = Set(old.indices)
            inserted = Set(new.indices)
        } else {
            for change in new.difference(from: old) {
                switch change {
                case .remove(let i, _, _): removed.insert(i)
                case .insert(let i, _, _): inserted.insert(i)
                }
            }
        }
        var i = 0, j = 0
        while i < old.count || j < new.count {
            if i < old.count, removed.contains(i) {
                append(.removed, "\(firstLine + i) - " + old[i]); i += 1
            } else if j < new.count, inserted.contains(j) {
                append(.added, "\(firstLine + j) + " + new[j]); j += 1
            } else if i < old.count, j < new.count {
                append(.plain, "\(firstLine + j)   " + new[j]); i += 1; j += 1
            } else {
                break
            }
        }
    }

    private mutating func add(_ text: String, _ kind: Kind, first: String = "") {
        for (i, line) in Self.split(text).enumerated() {
            append(kind, (i == 0 ? first : "") + line)
        }
    }

    private mutating func append(_ kind: Kind, _ text: String) {
        lines.append(.init(kind: kind, text: RiskRules.visible(text)))
    }

    /// By scalar, so that "\r\n" keeps its "\r" to be shown.
    private static func split(_ text: String) -> [String] {
        text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map { String($0) }
    }

    /// Only an ordinary file of modest size; anything else is not opened.
    private static func fileText(_ path: String) -> String? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        guard attributes?[.type] as? FileAttributeType == .typeRegular,
              (attributes?[.size] as? UInt64 ?? .max) < 2 * 1024 * 1024 else { return nil }
        return try? String(contentsOfFile: path, encoding: .utf8)
    }
}
