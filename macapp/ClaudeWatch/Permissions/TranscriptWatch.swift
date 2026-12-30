import Foundation

/// Notices that a request was answered in the terminal.
///
/// No hook reports that, nor whether an answer given here was used. The transcript holds the tool call, and its result once
/// the call was rejected or has finished running. For a command that is still
/// running, `CommandWatch` is quicker.
struct TranscriptWatch {
    private let paths: [String]
    private let tool: String
    private let input: JSON
    private var offsets: [String: UInt64] = [:]
    private var open: Set<String> = []
    private var scanned = false
    /// Every matching call that was waiting, also once it has a result.
    private var matching: Set<String> = []
    /// Calls that Claude Code says a hook decided, and how: allowed or not. It
    /// writes this down when it takes a hook's answer, so it is the proof that
    /// an answer given here was the one that counted.
    private(set) var decided: [String: Bool] = [:]

    init(ask: PermissionAsk) {
        var paths = [ask.transcriptPath]
        if !ask.agentID.isEmpty, ask.transcriptPath.hasSuffix(".jsonl") {
            paths.append("\(ask.transcriptPath.dropLast(6))/subagents/agent-\(ask.agentID).jsonl")
        }
        self.paths = paths.filter { !$0.isEmpty }
        tool = ask.tool
        input = Self.sorted(ask.input)
        // Far enough back to hold the call, however long its input.
        let back = UInt64(ask.input.text().utf8.count * 2 + 512 * 1024)
        for path in self.paths {
            let size = Self.size(path)
            offsets[path] = size > back ? size - back : 0
        }
    }

    /// Not nil once every matching call that was waiting has a result. Calls
    /// that look the same can't be told apart, so all of them have to be over.
    mutating func isOver() -> Bool {
        let tool = tool, input = input
        for path in paths {
            var calls: Set<String> = [], results: Set<String> = []
            var decisions: [String: Bool] = [:]
            read(path) { record in
                if let note = record["attachment"], note["type"]?.string == "hook_permission_decision",
                   let id = note["toolUseID"]?.string, let decision = note["decision"]?.string {
                    decisions[id] = decision == "allow"
                }
                for part in record["message"]?["content"]?.array ?? [] {
                    switch part["type"]?.string {
                    case "tool_use" where part["name"]?.string == tool:
                        if let id = part["id"]?.string, let used = part["input"], Self.sorted(used) == input {
                            calls.insert(id)
                        }
                    case "tool_result":
                        if let id = part["tool_use_id"]?.string { results.insert(id) }
                    default: break
                    }
                }
            }
            // On the first look, calls that already have results are history.
            let new = scanned ? calls : calls.subtracting(results)
            matching.formUnion(new)
            open.formUnion(new)
            open.subtract(results)
            decided.merge(decisions) { $1 }
        }
        scanned = true
        decided = decided.filter { matching.contains($0.key) }
        return !matching.isEmpty && open.isEmpty
    }

    private mutating func read(_ path: String, _ body: (JSON) -> Void) {
        let start = offsets[path] ?? 0
        guard Self.size(path) > start, let file = FileHandle(forReadingAtPath: path) else { return }
        defer { try? file.close() }
        guard (try? file.seek(toOffset: start)) != nil, let data = try? file.readToEnd(),
              let end = data.lastIndex(of: 0x0A) else { return }
        offsets[path] = start + UInt64(end - data.startIndex + 1)
        for line in data[...end].split(separator: 0x0A) {
            if let record = JSON.parse([UInt8](line)) { body(record) }
        }
    }

    private static func size(_ path: String) -> UInt64 {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? UInt64 ?? 0
    }

    private static func sorted(_ value: JSON) -> JSON {
        switch value {
        case .object(let m):
            .object(m.sorted { $0.key < $1.key }.map { .init(key: $0.key, value: sorted($0.value)) })
        case .array(let a): .array(a.map(sorted))
        default: value
        }
    }
}
