import Darwin

/// The name Claude Code gives a chat, read from its transcript.
///
/// Transcripts reach tens of megabytes, so the offset already searched is kept
/// in the session file and only new lines are searched next time.
struct ChatName {
    enum Source: String { case custom, title, prompt, folder }

    var text: String
    var source: Source
    /// Everything before this byte has been searched. Always a line start.
    var scanned: Int

    static func resolve(transcript path: String, folder: String, previous: JSON?) -> ChatName {
        var name = ChatName(text: folder, source: .folder, scanned: 0)
        if let previous, previous["transcript_path"]?.string == path,
           let source = Source(rawValue: previous["name_source"]?.string ?? "") {
            name = ChatName(text: previous["chat_name"]?.string ?? folder, source: source,
                            scanned: previous["transcript_scanned"]?.int ?? 0)
        }

        let fd = open(path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return name }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_size > 0 else { return name }
        let size = Int(info.st_size)
        guard let map = mmap(nil, size, PROT_READ, MAP_PRIVATE, fd, 0), map != MAP_FAILED else { return name }
        defer { munmap(map, size) }
        let file = UnsafeRawBufferPointer(start: map, count: size)

        // A shorter file is a different file.
        if name.scanned < 0 || name.scanned > size { name.scanned = 0 }

        // A title you set yourself wins over the generated one.
        if let title = lastValue(ofType: "custom-title", key: "customTitle", in: file, from: name.scanned) {
            name.text = title
            name.source = .custom
        } else if name.source != .custom,
                  let title = lastValue(ofType: "ai-title", key: "aiTitle", in: file, from: name.scanned) {
            name.text = title
            name.source = .title
        } else if name.source == .folder, let prompt = firstPrompt(in: file) {
            name.text = prompt
            name.source = .prompt
        }
        name.scanned = file.lastIndex(of: 0x0A).map { $0 + 1 } ?? 0
        return name
    }

    /// Searches forward for the last complete record of this type.
    private static func lastValue(ofType type: String, key: String,
                                  in file: UnsafeRawBufferPointer, from start: Int) -> String? {
        let needle = Array("\"type\":\"\(type)\"".utf8)
        var found: String?
        var position = start
        while position < file.count,
              let hit = memmem(file.baseAddress! + position, file.count - position, needle, needle.count) {
            let at = UnsafeRawPointer(hit) - file.baseAddress!
            let lineStart = file[..<at].lastIndex(of: 0x0A).map { $0 + 1 } ?? 0
            guard let lineEnd = file[at...].firstIndex(of: 0x0A) else { break }
            if let text = JSON.parse(Array(file[lineStart..<lineEnd]))?[key]?.string.map(tidy), !text.isEmpty {
                found = text
            }
            position = lineEnd + 1
        }
        return found
    }

    /// Until there is a title, the first thing the user typed.
    private static func firstPrompt(in file: UnsafeRawBufferPointer) -> String? {
        var start = 0
        for _ in 0..<400 {
            guard start < file.count, let end = file[start...].firstIndex(of: 0x0A) else { return nil }
            defer { start = end + 1 }
            let line = file[start..<end]
            let needle = Array("\"type\":\"user\"".utf8)
            guard memmem(line.base.baseAddress! + start, line.count, needle, needle.count) != nil,
                  let record = JSON.parse(Array(line)), record["type"]?.string == "user",
                  let content = record["message"]?["content"] else { continue }
            let text = content.string ?? (content.array ?? [])
                .filter { $0["type"]?.string == "text" }
                .compactMap { $0["text"]?.string }.joined(separator: " ")
            let name = tidy(text)
            // Slash commands and injected context are wrapped in tags.
            if !name.isEmpty, !name.hasPrefix("<") { return name }
        }
        return nil
    }

    /// One line, at most 80 characters.
    private static func tidy(_ text: String) -> String {
        String(text.prefix(400).split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(80))
    }
}
