import Foundation
import WatchLink

/// Turns transcript lines into what the phone shows.
enum ChatParser {
    /// Longer inputs and outputs are cut, and say so.
    static let longestDetail = 20_000

    static func parse(_ line: UnsafeRawBufferPointer) -> (items: [ChatItem], results: [ToolResult]) {
        guard let base = line.baseAddress else { return ([], []) }
        return parse(Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: line.count, deallocator: .none))
    }

    static func parse(_ line: Data) -> (items: [ChatItem], results: [ToolResult]) {
        guard let record = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              record["isSidechain"] as? Bool != true, record["isCompactSummary"] as? Bool != true,
              let at = (record["timestamp"] as? String).flatMap(Timestamp.parse),
              let id = record["uuid"] as? String else { return ([], []) }
        let message = record["message"] as? [String: Any]
        switch record["type"] as? String {
        case "assistant":
            return (claude(message?["content"], id: id, at: at), [])
        case "user":
            let isInbox = (record["origin"] as? [String: Any])?["kind"] as? String == "peer"
            guard record["isMeta"] as? Bool != true || isInbox else { return ([], []) }
            return (user(message?["content"], id: id, at: at, isInbox: isInbox), results(message?["content"]))
        case "attachment":
            guard let queued = record["attachment"] as? [String: Any], queued["type"] as? String == "queued_command",
                  queued["commandMode"] as? String == "prompt" else { return ([], []) }
            let isInbox = (queued["origin"] as? [String: Any])?["kind"] as? String == "peer"
            guard queued["isMeta"] as? Bool != true || isInbox else { return ([], []) }
            return (user(queued["prompt"], id: id, at: at, isInbox: isInbox), [])
        case "system" where record["subtype"] as? String == "compact_boundary":
            return ([ChatItem(id: id, date: at, content: .note("Conversation compacted"))], [])
        default:
            return ([], [])
        }
    }

    private static func parts(_ content: Any?) -> [[String: Any]] {
        (content as? String).map { [["type": "text", "text": $0]] } ?? content as? [[String: Any]] ?? []
    }

    private static func claude(_ content: Any?, id: String, at: Date) -> [ChatItem] {
        parts(content).enumerated().compactMap { index, part in
            switch part["type"] as? String {
            case "text":
                guard let text = (part["text"] as? String).map(SessionInbox.withoutQuote),
                      !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
                return ChatItem(id: "\(id).\(index)", date: at, content: .claude(text))
            case "tool_use":
                guard let call = part["id"] as? String, let name = part["name"] as? String else { return nil }
                return ChatItem(id: call, date: at, content: .tool(tool(name, part["input"] as? [String: Any] ?? [:])))
            default: return nil
            }
        }
    }

    private static func user(_ content: Any?, id: String, at: Date, isInbox: Bool) -> [ChatItem] {
        parts(content).enumerated().compactMap { index, part in
            let id = "\(id).\(index)"
            if part["type"] as? String == "image" { return ChatItem(id: id, date: at, content: .user("[Image]", .you)) }
            guard part["type"] as? String == "text", let text = part["text"] as? String else { return nil }
            if isInbox { return ChatItem(id: id, date: at, content: .user(inboxText(text), .inbox)) }
            if text.hasPrefix("[Request interrupted by user") { return ChatItem(id: id, date: at, content: .note("You interrupted Claude")) }
            if text.hasPrefix("<task-notification>") { return ChatItem(id: id, date: at, content: .note("A background task reported back")) }
            if let command = tag("command-name", in: text), text.hasPrefix("<command-") {
                let typed = [command, tag("command-args", in: text) ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
                return ChatItem(id: id, date: at, content: .user(typed, .you))
            }
            if text.hasPrefix("<bash-input>"), let command = tag("bash-input", in: text) {
                return ChatItem(id: id, date: at, content: .user("! \(command)", .you))
            }
            // Notes that the editor and Claude Code add in tags.
            let added = ["<ide_", "<system-reminder>", "<local-command", "<bash-stdout>", "<bash-stderr>", "<command-", "Caveat: The messages below"]
            guard !added.contains(where: text.hasPrefix), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return ChatItem(id: id, date: at, content: .user(text, .you))
        }
    }

    private static func tag(_ name: String, in text: String) -> String? {
        guard let open = text.range(of: "<\(name)>"),
              let close = text.range(of: "</\(name)>", range: open.upperBound..<text.endIndex) else { return nil }
        return text[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What was sent, without the words Claude Code puts around it for Claude.
    static func inboxText(_ text: String) -> String {
        var text = Substring(text)
        let lead = "Another Claude session sent a message:\n"
        if text.hasPrefix(lead) { text = text.dropFirst(lead.count) }
        if let end = text.range(of: "\n\nThis came from another Claude session", options: .backwards) { text = text[..<end.lowerBound] }
        if text.hasPrefix("<cross-session-message"), let open = text.range(of: ">\n"),
           let close = text.range(of: "\n</cross-session-message>", options: .backwards), open.upperBound <= close.lowerBound {
            text = text[open.upperBound..<close.lowerBound]
        }
        return SessionInbox.withoutRequest(String(text))
    }

    private static func results(_ content: Any?) -> [ToolResult] {
        (content as? [[String: Any]] ?? []).compactMap { part in
            guard part["type"] as? String == "tool_result", let id = part["tool_use_id"] as? String else { return nil }
            let text = parts(part["content"]).map { $0["text"] as? String ?? "[\(($0["type"] as? String ?? "Attachment").capitalized)]" }
                .joined(separator: "\n")
            return ToolResult(id: id, text: cut(text), isError: part["is_error"] as? Bool ?? false)
        }
    }

    // MARK: - Tools

    private static func tool(_ name: String, _ input: [String: Any]) -> ChatItem.Tool {
        func text(_ key: String) -> String? { (input[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        let file = text("file_path") ?? text("notebook_path")
        let short = file.map { $0.split(separator: "/").suffix(2).joined(separator: "/") }
        let shown = name.components(separatedBy: "__").last ?? name
        var title = short ?? text("description") ?? text("pattern") ?? text("query") ?? text("url") ?? text("command") ?? ""
        let detail: String
        switch name {
        case "Bash":
            title = text("description") ?? text("command") ?? ""
            detail = text("command") ?? ""
        case "Edit":
            detail = "\(file ?? "")\n" + diff(text("old_string") ?? "", text("new_string") ?? "")
        case "MultiEdit":
            detail = "\(file ?? "")\n" + (input["edits"] as? [[String: Any]] ?? [])
                .map { diff($0["old_string"] as? String ?? "", $0["new_string"] as? String ?? "") }.joined(separator: "\n\n")
        case "Write":
            detail = "\(file ?? "")\n" + diff("", text("content") ?? "")
        case "AskUserQuestion":
            let questions = input["questions"] as? [[String: Any]] ?? []
            title = questions.first?["question"] as? String ?? "A question for you"
            detail = questions.map { question in
                let options = (question["options"] as? [[String: Any]] ?? []).map { "• \($0["label"] as? String ?? "")" }
                return ([question["question"] as? String ?? ""] + options).joined(separator: "\n")
            }.joined(separator: "\n\n")
        case "ExitPlanMode":
            title = "A plan for you to approve"
            detail = text("plan") ?? ""
        default:
            let data = try? JSONSerialization.data(withJSONObject: input, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            detail = input.isEmpty ? "" : data.map { String(decoding: $0, as: UTF8.self) } ?? ""
        }
        let line = title.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return .init(name: shown, title: String(line.prefix(160)), input: cut(detail))
    }

    private static func diff(_ old: String, _ new: String) -> String {
        func lines(_ text: String, _ mark: String) -> [String] {
            text.isEmpty ? [] : text.split(separator: "\n", omittingEmptySubsequences: false).map { "\(mark) \($0)" }
        }
        return (lines(old, "-") + lines(new, "+")).joined(separator: "\n")
    }

    static func cut(_ text: String) -> String {
        guard text.utf8.count > longestDetail else { return text }
        return String(text.prefix(longestDetail)) + "\n… Cut short here. The rest is on your Mac."
    }
}

/// Reads one transcript for one phone: the newest part first, earlier parts on
/// request, and then whatever is added. Never the whole file at once.
actor ChatReader {
    private static let block = 512 << 10
    /// One pasted image can be a line of many megabytes.
    private static let largestBlock = 32 << 20

    private let sessionID: String
    private let path: String
    private let pageSize: Int
    private var live: (offset: UInt64, inode: UInt64)?

    init(sessionID: String, path: String, pageSize: Int = 40) {
        self.sessionID = sessionID
        self.path = path
        self.pageSize = pageSize
    }

    /// The newest page. `added` continues from its end.
    func latest() -> ChatPage {
        guard let file = LineReader(path: path) else {
            // A new session has no transcript until its first message.
            live = nil
            return ChatPage(sessionID: sessionID, items: [], results: [], earlier: nil)
        }
        let end = lastLineEnd(file.size)
        live = (end, file.inode)
        return page(before: end)
    }

    /// nil when nothing was added. `didRestart` means the file is a new one.
    func added() -> (page: ChatPage, didRestart: Bool)? {
        guard let reader = LineReader(path: path, resume: live) else { return nil }
        if let live, reader.offset != live.offset { return (latest(), true) }
        var items: [ChatItem] = [], results: [ToolResult] = []
        while reader.readChunk({
            let new = ChatParser.parse($0)
            items += new.items
            results += new.results
        }) {}
        live = (reader.offset, reader.inode)
        guard !items.isEmpty || !results.isEmpty else { return nil }
        return (ChatPage(sessionID: sessionID, items: items, results: results, earlier: nil), false)
    }

    /// Whole lines that end at `end`, enough of them for a page.
    func page(before end: UInt64) -> ChatPage {
        var items: [ChatItem] = [], results: [ToolResult] = []
        var end = end, size = Self.block, total = 0
        while end > 0, items.count < pageSize, total < Self.largestBlock {
            let start = end > UInt64(size) ? end - UInt64(size) : 0
            guard let data = read(start, Int(end - start)) else { return ChatPage(sessionID: sessionID, items: items, results: results, earlier: nil) }
            // Up to the first newline is the end of a line that starts earlier.
            var first = 0
            if start > 0 {
                guard let newline = data.dropLast().firstIndex(of: 0x0A) else {
                    if size < Self.largestBlock { size *= 4; continue }
                    // Too long to be shown.
                    end = start
                    continue
                }
                first = newline + 1
            }
            var newItems: [ChatItem] = [], newResults: [ToolResult] = []
            for line in data[first...].split(separator: 0x0A) {
                let new = ChatParser.parse(Data(line))
                newItems += new.items
                newResults += new.results
            }
            items = newItems + items
            results = newResults + results
            total += data.count
            end = start + UInt64(first)
            size = Self.block
        }
        return ChatPage(sessionID: sessionID, items: items, results: results, earlier: end > 0 ? end : nil)
    }

    private func read(_ offset: UInt64, _ count: Int) -> Data? {
        guard let file = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? file.close() }
        guard (try? file.seek(toOffset: offset)) != nil, let data = try? file.read(upToCount: count), data.count == count else { return nil }
        return data
    }

    /// Claude Code may be in the middle of writing the last line.
    private func lastLineEnd(_ size: UInt64) -> UInt64 {
        var end = size, length = 64 << 10
        while end > 0, length <= Self.largestBlock {
            let start = end > UInt64(length) ? end - UInt64(length) : 0
            guard let data = read(start, Int(end - start)) else { return 0 }
            if let newline = data.lastIndex(of: 0x0A) { return start + UInt64(newline) + 1 }
            if start == 0 { return 0 }
            length *= 4
            end = size
        }
        return end
    }
}
