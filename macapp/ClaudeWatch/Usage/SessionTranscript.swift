import Foundation

/// What one transcript says about its session, built up line by line.
struct SessionActivity: Equatable, Sendable {
    struct Todo: Equatable, Sendable {
        enum Status: Sendable { case todo, inProgress, done }
        var id: String
        var title: String
        var status: Status
    }

    struct Subagent: Equatable, Sendable {
        /// The id of the tool call that started it.
        var id: String
        var name: String
        var depth = 0
        var startedAt: Date
        var endedAt: Date?
    }

    struct FileChange: Equatable, Sendable {
        var path: String
        var added = 0
        var removed = 0
        var at: Date
    }

    struct Event: Equatable, Sendable {
        var text: String
        var at: Date
    }

    var startedAt: Date?
    /// What the user last asked for, and how often they asked something.
    var prompt: String?
    var promptCount = 0
    var branch: String?
    var model: String?
    /// The permission mode of the last prompt, and when that was.
    var mode: String?
    var modeAt: Date?
    /// The last prompt with its reply. The window size is not in the transcript.
    var contextTokens: Int?
    /// Every file an edit changed, the latest first.
    var files: [FileChange] = []
    var filesChanged: Int { files.count }
    var linesAdded: Int { files.reduce(0) { $0 + $1.added } }
    var linesRemoved: Int { files.reduce(0) { $0 + $1.removed } }
    var tasks: [Todo] = []
    /// In the order they started, each followed by the ones it started.
    var subagents: [Subagent] = []
    /// Newest first, ending with the start of the session.
    var events: [Event] = []
}

/// Follows a session's transcript. One call at a time: `DataService` sees to it.
actor SessionTranscriptReader {
    private let path: String
    private var main: TranscriptFold
    private var agents: [String: (fold: TranscriptFold, toolID: String)] = [:]

    init(path: String) {
        self.path = path
        main = TranscriptFold(path: path)
    }

    /// Reads what is new and gives the current picture.
    func refresh() async throws -> SessionActivity {
        try await main.readNew()
        for file in UsageRecorder.subagentTranscripts(of: path) {
            let key = file.path
            if agents[key] == nil {
                // Beside each agent-<id>.jsonl is a note of the call that started it.
                guard let bytes = try? Data(contentsOf: file.deletingPathExtension().appendingPathExtension("meta.json")),
                      let id = JSON.parse([UInt8](bytes))?["toolUseId"]?.string else { continue }
                agents[key] = (TranscriptFold(path: key), id)
            }
            try await agents[key]?.fold.readNew()
        }

        var result = main.activity
        result.subagents = nested(main.subagents, depth: 0)
        var files = main.files
        for agent in agents.values {
            files.merge(agent.fold.files) {
                .init(path: $0.path, added: $0.added + $1.added, removed: $0.removed + $1.removed, at: max($0.at, $1.at))
            }
        }
        result.files = files.values.sorted { ($0.at, $0.path) > ($1.at, $1.path) }
        return result
    }

    private func nested(_ list: [SessionActivity.Subagent], depth: Int) -> [SessionActivity.Subagent] {
        guard depth < 8 else { return [] }
        return list.flatMap { agent -> [SessionActivity.Subagent] in
            var agent = agent
            agent.depth = depth
            let own = agents.values.first { $0.toolID == agent.id }?.fold.subagents ?? []
            return [agent] + nested(own, depth: depth + 1)
        }
    }
}

/// The running picture of one transcript file. Only used by its reader.
private final class TranscriptFold: @unchecked Sendable {
    // @unchecked Sendable: owned by SessionTranscriptReader and never handed out.
    private struct Step {
        var toolID: String
        var running: String
        var finished: String
        var at: Date
        var readCount = 0
        /// What it is about, for "You allowed …". nil takes it from `finished`.
        var subject: String?
    }

    private let path: String
    private var position: (offset: UInt64, inode: UInt64)?

    private var start: Date?
    private var branch: String?
    private var model: String?
    private var mode: (name: String, at: Date)?
    private var prompt: String?
    private var promptCount = 0
    private var contextTokens: Int?
    private var tasks: [SessionActivity.Todo] = []
    private(set) var subagents: [SessionActivity.Subagent] = []
    private(set) var files: [String: SessionActivity.FileChange] = [:]

    /// The latest steps; older ones are let go.
    private var steps: [Step] = []
    private var running: Set<String> = []
    private var edits: [String: String] = [:]
    private var newTasks: [String: String] = [:]
    private static let shownSteps = 8

    init(path: String) { self.path = path }

    func readNew() async throws {
        guard let reader = LineReader(path: path, resume: position) else { return }
        if position != nil, reader.offset == 0 { reset() }
        while reader.readChunk(add) {
            position = (reader.offset, reader.inode)
            try Task.checkCancellation()
            await Task.yield()
        }
    }

    /// The file was replaced by another one.
    private func reset() {
        start = nil; branch = nil; model = nil; mode = nil; prompt = nil; promptCount = 0; contextTokens = nil
        tasks = []; subagents = []; files = [:]
        steps = []; running = []; edits = [:]; newTasks = [:]
    }

    var activity: SessionActivity {
        var events = steps.suffix(Self.shownSteps - 1).reversed().map {
            SessionActivity.Event(text: running.contains($0.toolID) ? $0.running : $0.finished, at: $0.at)
        }
        if let start { events.append(.init(text: "Session started", at: start)) }
        return SessionActivity(startedAt: start, prompt: prompt, promptCount: promptCount, branch: branch, model: model, mode: mode?.name, modeAt: mode?.at, contextTokens: contextTokens,
                               files: files.values.sorted { ($0.at, $0.path) > ($1.at, $1.path) },
                               tasks: tasks, subagents: subagents, events: events)
    }

    // MARK: - Lines

    private static let markers = ["\"type\":\"assistant\"", "\"type\":\"user\"", "\"type\":\"queue-operation\"",
                                  "\"subtype\":\"compact_boundary\"", "\"type\":\"queued_command\""].map { Array($0.utf8) }

    private func add(_ line: UnsafeRawBufferPointer) {
        guard let base = line.baseAddress,
              Self.markers.contains(where: { memmem(base, line.count, $0, $0.count) != nil }) else { return }
        let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: line.count, deallocator: .none)
        guard let record = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let at = (record["timestamp"] as? String).flatMap(Timestamp.parse) else { return }

        switch record["type"] as? String {
        case "assistant": addReply(record, at: at)
        case "user":
            if let name = record["permissionMode"] as? String { mode = (name, at) }
            addResults(record, at: at)
        // Sent while Claude was working.
        case "attachment":
            guard let queued = record["attachment"] as? [String: Any], queued["commandMode"] as? String == "prompt" else { break }
            addPrompt(record, queued["prompt"])
        case "queue-operation": addNotification(record["content"] as? String ?? "", at: at)
        case "system" where record["subtype"] as? String == "compact_boundary":
            contextTokens = nil
            addStep("Compacted the conversation", at: at)
        default: break
        }
    }

    private func note(_ record: [String: Any], at: Date) {
        if start == nil { start = at }
        // Outside a repository Claude Code records "HEAD" or nothing.
        if let name = record["gitBranch"] as? String { branch = name.isEmpty || name == "HEAD" ? nil : name }
    }

    private func addReply(_ record: [String: Any], at: Date) {
        note(record, at: at)
        guard let message = record["message"] as? [String: Any] else { return }
        if record["isSidechain"] as? Bool != true, let name = message["model"] as? String, name != "<synthetic>" {
            model = name
            if let usage = message["usage"] as? [String: Any] {
                func count(_ key: String) -> Double { (usage[key] as? NSNumber)?.doubleValue ?? 0 }
                let prompt = count("input_tokens") + count("cache_creation_input_tokens") + count("cache_read_input_tokens")
                let sum = prompt + count("output_tokens")
                if prompt > 0, sum < 1e9 { contextTokens = Int(sum) }
            }
        }
        for part in message["content"] as? [[String: Any]] ?? [] where part["type"] as? String == "tool_use" {
            guard let id = part["id"] as? String, let tool = part["name"] as? String else { continue }
            addToolUse(id: id, tool: tool, input: part["input"] as? [String: Any] ?? [:], at: at)
        }
    }

    private func addToolUse(id: String, tool: String, input: [String: Any], at: Date) {
        // A reply can be written more than once.
        guard !running.contains(id), !steps.contains(where: { $0.toolID == id }) else { return }
        func text(_ key: String) -> String? {
            (input[key] as? String).map(Self.oneLine).flatMap { $0.isEmpty ? nil : $0 }
        }
        running.insert(id)

        switch tool {
        case "Bash":
            // Claude says in words what most commands are for.
            if let what = text("description") {
                addStep(what, id: id, at: at, subject: "“\(what)”")
            } else {
                let what = text("command") ?? "a command"
                addStep("Running \(what)", finished: "Ran \(what)", id: id, at: at)
            }
        case "Edit", "MultiEdit", "Write", "NotebookEdit":
            guard let file = (input["file_path"] ?? input["notebook_path"]) as? String else { break }
            edits[id] = file
            let name = Self.shortPath(file)
            addStep("Editing \(name)", finished: "\(tool == "Write" ? "Wrote" : "Edited") \(name)", id: id, at: at)
        case "Read":
            if let last = steps.last, last.readCount > 0 {
                steps[steps.count - 1].readCount += 1
                steps[steps.count - 1].at = at
                steps[steps.count - 1].toolID = id
                steps[steps.count - 1].running = "Reading files"
                steps[steps.count - 1].finished = "Read \(last.readCount + 1) files"
            } else {
                let name = (input["file_path"] as? String).map(Self.shortPath) ?? "a file"
                addStep("Reading \(name)", finished: "Read \(name)", id: id, at: at, readCount: 1)
            }
        case "Agent", "Task":
            let name = text("name") ?? text("description") ?? text("subagent_type") ?? "Subagent"
            if !subagents.contains(where: { $0.id == id }) {
                subagents.append(.init(id: id, name: name, startedAt: at))
            }
            addStep("Started \(name)", id: id, at: at)
        case "TodoWrite":
            tasks = (input["todos"] as? [[String: Any]] ?? []).enumerated().compactMap { index, item in
                (item["content"] as? String).map {
                    .init(id: String(index), title: Self.oneLine($0), status: Self.status(item["status"] as? String))
                }
            }
        case "TaskCreate":
            // Its number is in the result.
            newTasks[id] = text("subject") ?? text("description")
        case "TaskUpdate":
            guard let task = input["taskId"] as? String, let index = tasks.firstIndex(where: { $0.id == task }) else { break }
            if let title = text("subject") { tasks[index].title = title }
            if let status = input["status"] as? String {
                if status == "deleted" { tasks.remove(at: index) } else { tasks[index].status = Self.status(status) }
            }
        case "AskUserQuestion":
            addStep("Asked you a question", id: id, at: at)
        case "TaskList", "TaskGet", "ToolSearch":
            break
        default:
            // mcp__server__tool
            let name = tool.components(separatedBy: "__").last ?? tool
            addStep("Using \(name)", finished: "Used \(name)", id: id, at: at)
        }
    }

    private func addResults(_ record: [String: Any], at: Date) {
        note(record, at: at)
        let content = (record["message"] as? [String: Any])?["content"]
        addPrompt(record, content)
        if let text = content as? String { addNotification(text, at: at); return }
        let result = record["toolUseResult"] as? [String: Any]
        if let diff = result?["bashEditDiff"] as? [String: Any] { countShellEdits(diff, at: at) }

        for part in content as? [[String: Any]] ?? [] {
            if part["type"] as? String == "text", let text = part["text"] as? String {
                if text.hasPrefix("[Request interrupted by user") {
                    running.removeAll()
                    addStep("You interrupted Claude", at: at)
                } else {
                    addNotification(text, at: at)
                }
            }
            guard part["type"] as? String == "tool_result", let id = part["tool_use_id"] as? String else { continue }
            let failed = part["is_error"] as? Bool ?? false
            running.remove(id)

            if let file = edits.removeValue(forKey: id), !failed { countLines(result, in: file, at: at) }
            if let title = newTasks.removeValue(forKey: id), !failed,
               let task = (result?["task"] as? [String: Any])?["id"] as? String {
                tasks.append(.init(id: task, title: title, status: .todo))
            }
            // A background agent has only been launched at this point.
            if result?["status"] as? String != "async_launched" { endSubagent(id, at: at) }

            if let index = steps.lastIndex(where: { $0.toolID == id }) {
                let decision = record["permissionDecision"] as? [String: Any]
                let what = steps[index].subject
                    ?? steps[index].finished.split(separator: " ", maxSplits: 1).last.map(String.init) ?? ""
                if record["toolDenialKind"] as? String == "user-rejected" {
                    steps[index].finished = "You denied \(what)"
                    steps[index].at = at
                } else if (decision?["source"] as? String)?.hasPrefix("user") == true,
                          decision?["decision"] as? String == "accept" {
                    steps[index].finished = "You allowed \(what)"
                }
            }
        }
    }

    /// From the patch Claude Code records with each edit. A new file has none,
    /// only its content.
    private func countLines(_ result: [String: Any]?, in file: String, at: Date) {
        var lines = files[file] ?? .init(path: file, at: at)
        defer { files[file] = lines }
        lines.at = at
        let patch = result?["structuredPatch"] as? [[String: Any]] ?? []
        Self.count(patch, in: &lines)
        if patch.isEmpty, result?["type"] as? String == "create", let content = result?["content"] as? String {
            lines.added += content.split(separator: "\n", omittingEmptySubsequences: false).count - (content.hasSuffix("\n") ? 1 : 0)
        }
    }

    /// What a command changed, as Claude Code noted it. Of a few files it has
    /// the lines, of the others only the names.
    private func countShellEdits(_ diff: [String: Any], at: Date) {
        for name in diff["changedFiles"] as? [String] ?? [] { files[name, default: .init(path: name, at: at)].at = at }
        for file in diff["files"] as? [[String: Any]] ?? [] {
            guard let name = file["filePath"] as? String else { continue }
            var lines = files[name] ?? .init(path: name, at: at)
            Self.count(file["hunks"] as? [[String: Any]] ?? [], in: &lines)
            lines.at = at
            files[name] = lines
        }
    }

    private static func count(_ hunks: [[String: Any]], in change: inout SessionActivity.FileChange) {
        for line in hunks.flatMap({ $0["lines"] as? [String] ?? [] }) {
            if line.hasPrefix("+") { change.added += 1 } else if line.hasPrefix("-") { change.removed += 1 }
        }
    }

    /// What the user typed. Results, notes and commands' own output are not that.
    private func addPrompt(_ record: [String: Any], _ content: Any?) {
        guard record["isMeta"] as? Bool != true, record["isSidechain"] as? Bool != true,
              record["isCompactSummary"] as? Bool != true, record["toolUseResult"] == nil else { return }
        let parts = (content as? [[String: Any]] ?? []).compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
        let texts = (content as? String).map { [$0] } ?? parts
        // The editor adds notes of its own in tags.
        guard let text = texts.last(where: { !$0.hasPrefix("<") && !$0.hasPrefix("[Request interrupted") && !$0.hasPrefix("This session is being continued") })
            .map(Self.oneLine), !text.isEmpty else { return }
        prompt = text
        promptCount += 1
    }

    /// How a background agent reports that it is finished.
    private func addNotification(_ text: String, at: Date) {
        guard text.contains("<task-notification>"), text.contains("<status>"),
              let open = text.range(of: "<tool-use-id>"),
              let close = text.range(of: "</tool-use-id>", range: open.upperBound..<text.endIndex) else { return }
        endSubagent(String(text[open.upperBound..<close.lowerBound]), at: at)
    }

    private func endSubagent(_ id: String, at: Date) {
        guard let index = subagents.firstIndex(where: { $0.id == id }), subagents[index].endedAt == nil else { return }
        subagents[index].endedAt = at
    }

    private func addStep(_ running: String, finished: String? = nil, id: String = "", at: Date, readCount: Int = 0,
                         subject: String? = nil) {
        steps.append(Step(toolID: id, running: running, finished: finished ?? running, at: at, readCount: readCount, subject: subject))
        if steps.count > 200 { steps.removeFirst(100) }
    }

    // MARK: - Wording

    private static func status(_ name: String?) -> SessionActivity.Todo.Status {
        switch name {
        case "completed": .done
        case "in_progress": .inProgress
        default: .todo
        }
    }

    private static func oneLine(_ text: String) -> String {
        String(text.prefix(400).split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(200))
    }

    /// The last two parts: `src/parser/index.ts` reads as `parser/index.ts`.
    private static func shortPath(_ path: String) -> String {
        path.split(separator: "/").suffix(2).joined(separator: "/")
    }
}
