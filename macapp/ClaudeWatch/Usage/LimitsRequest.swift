import Foundation

/// Has Claude Code fetch the account's limits, as its own usage screen does.
///
/// VS Code sessions have no status line and hooks don't carry limits, so this
/// is the only way to a current figure there. Claude Code signs in by itself and
/// saves the answer where `AccountLimits` reads it; no login data passes through
/// here. No model is called, no chat is started and no hooks run.
enum LimitsRequest {
    private static let arguments = [
        "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
        "--no-session-persistence", "--strict-mcp-config", "--tools", "",
        "--settings", #"{"disableAllHooks":true}"#,
    ]
    private static let input = """
        {"type":"control_request","request_id":"1","request":{"subtype":"initialize"}}
        {"type":"control_request","request_id":"limits","request":{"subtype":"get_usage","skip_behaviors":true}}

        """

    /// True when Claude Code answered.
    static func run() async -> Bool {
        // Tests run inside the real app.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return false }
        return await withCheckedContinuation { done in
            DispatchQueue.global(qos: .utility).async { done.resume(returning: executable().map { ask($0) } ?? false) }
        }
    }

    static func ask(_ executable: String, timeout: TimeInterval = 30) -> Bool {
        let process = Process(), toClaude = Pipe(), fromClaude = Pipe()
        process.executableURL = URL(filePath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = Paths.supportDirectory
        process.environment = environment()
        process.standardInput = toClaude
        process.standardOutput = fromClaude
        process.standardError = FileHandle.nullDevice
        // If it quits early, writing should fail rather than end this app.
        _ = fcntl(toClaude.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        guard (try? process.run()) != nil else { return false }

        let deadline = DispatchWorkItem { process.terminate() }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: deadline)
        defer { deadline.cancel() }

        try? toClaude.fileHandleForWriting.write(contentsOf: Data(input.utf8))
        var answered = false
        var line = Data()
        reading: while case let data = fromClaude.fileHandleForReading.availableData, !data.isEmpty {
            line.append(data)
            while let end = line.firstIndex(of: 0x0A) {
                if let answer = isAnswer(line[..<end]) { answered = answer; break reading }
                line = Data(line[line.index(after: end)...])
            }
        }
        // It quits by itself when nothing more can come.
        try? toClaude.fileHandleForWriting.close()
        process.waitUntilExit()
        return answered
    }

    /// nil for any other line.
    static func isAnswer(_ line: Data) -> Bool? {
        guard let response = JSON.parse([UInt8](line))?["response"], response["request_id"]?.string == "limits" else { return nil }
        return response["subtype"]?.string == "success"
    }

    /// The newest Claude Code: an old one may not know the request.
    private static func executable() -> String? {
        let files = FileManager.default, home = files.homeDirectoryForCurrentUser
        var paths = HookInstaller.runningClaudePaths() + ["/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
            + [".local/bin/claude", ".claude/local/claude"].map { home.appending(path: $0).path }
        for editor in [".vscode", ".vscode-insiders", ".cursor", ".windsurf", ".antigravity"] {
            let folder = home.appending(path: "\(editor)/extensions")
            paths += ((try? files.contentsOfDirectory(atPath: folder.path)) ?? [])
                .filter { ClaudeVersion(extensionFolder: $0) != nil }
                .map { folder.appending(path: "\($0)/resources/native-binary/claude").path }
        }
        return paths.filter(files.isExecutableFile)
            .compactMap { path in ClaudeVersion(executable: path).map { (path, $0) } }
            .max { $0.1 < $1.1 }?.0
    }

    private static func environment() -> [String: String] {
        var result = ProcessInfo.processInfo.environment
        // Apps get a short PATH; an npm install needs node.
        result["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (result["PATH"] ?? "/usr/bin:/bin")
        result["DISABLE_AUTOUPDATER"] = "1"
        let folder = Paths.claudeConfigDirectory.standardizedFileURL.path
        if folder != Paths.realConfigDirectory.standardizedFileURL.path { result["CLAUDE_CONFIG_DIR"] = folder }
        return result
    }
}
