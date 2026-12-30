import Foundation

/// Fixed rules, no judgement. They catch common dangerous shapes and characters
/// that make text read differently from what runs. They cannot catch every
/// dangerous command, and a clean result does not mean a command is safe.
enum RiskRules {
    static func warnings(tool: String, input: JSON, cwd: String) -> [RiskWarning] {
        var found: [RiskWarning] = []
        var texts: [String] = []
        collectStrings(input, into: &texts)
        found += characterWarnings(texts, isCommand: tool == "Bash")

        if tool == "Bash" {
            let command = input["command"]?.string ?? ""
            if command.utf8.count <= checkedLength {
                found += commandWarnings(command, cwd: cwd)
            } else {
                found.append(.init(title: "Too long to check",
                                   detail: "The rules were not run on it. Read the whole command."))
            }
            if input["dangerouslyDisableSandbox"] == .bool(true) {
                found.append(.init(title: "Runs outside the sandbox",
                                   detail: "This command asks to run without sandbox protection."))
            }
        }

        let writes = ["Edit", "Write", "MultiEdit", "NotebookEdit"].contains(tool)
        if writes, let path = input["file_path"]?.string ?? input["notebook_path"]?.string {
            found += pathWarnings(path, cwd: cwd)
            if texts.contains(where: { matches($0, #"(?i)\b(drop\s+(table|column|database|schema)|truncate\s+table)\b"#) }) {
                found.append(.init(title: "Drops data", detail: "The change contains a statement that deletes stored data."))
            }
        }
        return found
    }

    // MARK: - Commands

    /// Some rules take quadratic time on crafted input, so longer commands are
    /// not matched at all and count as risky.
    private static let checkedLength = 5_000

    private static let rules: [(pattern: String, title: String, detail: String)] = [
        (#"\brm\s+(?:\S+\s+)*?(?:-[a-zA-Z]*[rRf]|--recursive|--force)"#, "Deletes files", "Deleted files do not go to the Trash."),
        (#"\bfind\b.*\s(-delete|-exec\s+rm)\b"#, "Deletes files", "Every match is deleted."),
        (#"\b(shred|truncate|srm)\b|\bmv\s.*\s/dev/null\b"#, "Destroys file contents", "This cannot be undone."),
        (#"(^|[;&|(]\s*)(sudo|doas|su)\b"#, "Runs as administrator", "It can change anything on this Mac."),
        (#"\b(curl|wget|fetch)\b.*\|\s*(\S*/)?(sh|bash|zsh|python3?|ruby|perl|node)\b"#, "Runs code from the internet", "A download goes straight into an interpreter."),
        (#"(\b(sh|bash|zsh)\b.*<\(\s*(curl|wget))|(\$\(\s*(curl|wget)\b)"#, "Runs code from the internet", "Downloaded text is run or expanded."),
        (#"\|\s*(\S*/)?(sh|bash|zsh)\b|\beval\b|\bbase64\s+(-d|-D|--decode)\b"#, "Runs hidden or generated code", "What runs is not the text you see here."),
        (#"\bgit\b.*\bpush\b.*(\s--force|\s-f\b|\s--delete|\s--mirror|\s\+\S)"#, "Overwrites or deletes remote history", "Others may lose commits."),
        (#"\bgit\b.*\b(reset\s+--hard|clean\s+-[a-zA-Z]*f|checkout\s+(--\s+)?\.|restore\s|branch\s+-D|stash\s+(drop|clear)|filter-branch)"#, "Discards local work", "Uncommitted or unmerged changes can be lost."),
        (#"\b(dd|mkfs\S*|fdisk)\b|\bdiskutil\s+\S*(erase|partition|zero)|>\s*/dev/(r?disk|sd)"#, "Writes to a disk", "A whole volume can be erased."),
        (#"\b(chmod|chown)\b.*(\s-R\b|\b777\b)"#, "Changes permissions broadly", "Many files can be opened up or locked."),
        (#"(?i)\b(drop\s+(table|column|database|schema)|truncate\s+table|delete\s+from)\b|\bdropdb\b|\bmigrate\s+reset\b|--force-reset\b"#, "Deletes database data", "Deleted rows are not recoverable without a backup."),
        (#"\b(terraform|tofu)\b.*\b(destroy|apply)\b|\bkubectl\b.*\bdelete\b|\b(docker|podman)\b.*\bprune\b|\b(aws|gcloud|az)\b.*\b(delete|rm|terminate)\S*"#, "Changes or removes infrastructure", "Running services or data can be removed."),
        (#"\b(npm|pnpm|yarn|cargo|gem|twine)\b.*\b(publish|unpublish|push|upload)\b|\bgh\s+(release|repo\s+delete)\b"#, "Publishes or deletes something public", "This is visible to others."),
        (#"\b(kill|killall|pkill)\b|\b(shutdown|reboot|halt)\b"#, "Stops processes or the Mac", "Unsaved work can be lost."),
        (#"\b(launchctl|crontab|osascript)\b|\bdefaults\s+(write|delete)\b|\bsecurity\s+\S*(password|keychain)"#, "Changes system settings or reads secrets", "It reaches outside this project."),
        (#"\b(ssh|scp|rsync|nc|ncat)\b|\bcurl\b.*(\s-(d|F|T)\b|\s--data\S*|\s--upload-file|\s--form)"#, "Sends data to another machine", "Check what is being sent and where."),
        (#"(~|\$HOME|/Users/[^/\s]+)/\.(ssh|aws|gnupg|claude|zshrc|zprofile|bashrc|netrc)|\.env\b"#, "Touches secrets or startup files", "These hold credentials or run automatically."),
    ]

    private static func commandWarnings(_ command: String, cwd: String) -> [RiskWarning] {
        // Join continued lines and drop quotes and backslashes, so `r\m` and
        // `"rm"` read as `rm`.
        let joined = command.replacingOccurrences(of: "\\\n", with: "")
        let plain = joined.replacingOccurrences(of: #"[\\'"]"#, with: "", options: .regularExpression)
        var found: [RiskWarning] = []
        for rule in rules where matches(plain, rule.pattern) || (joined != plain && matches(joined, rule.pattern)) {
            if !found.contains(where: { $0.title == rule.title }) {
                found.append(.init(title: rule.title, detail: rule.detail))
            }
        }
        if matches(plain, #"\b(rm|mv|cp|tee|ln)\b|>"#),
           matches(plain, #"(^|[\s=>])(\.\./|~|\$HOME|/(?!dev/null|tmp/))"#) {
            found.append(.init(title: "Reaches outside this project",
                               detail: "It names a path that may not be inside \((cwd as NSString).lastPathComponent)."))
        }
        return found
    }

    /// Follows links in the part of the path that exists. `URL` does so too, but
    /// spells `/private/tmp` differently for a file that isn't there yet.
    private static func realPath(_ path: String, links: Int = 8) -> String {
        if let real = realpath(path, nil) {
            defer { free(real) }
            return String(cString: real)
        }
        let parent = (path as NSString).deletingLastPathComponent
        guard parent != path, !parent.isEmpty else { return path }
        // A link to something that isn't there yet would be written through.
        if let target = try? FileManager.default.destinationOfSymbolicLink(atPath: path) {
            guard links > 0 else { return target }
            let full = target.hasPrefix("/") ? target : "\(realPath(parent, links: links - 1))/\(target)"
            return realPath((full as NSString).standardizingPath, links: links - 1)
        }
        return "\(realPath(parent, links: links))/\((path as NSString).lastPathComponent)"
    }

    private static func pathWarnings(_ path: String, cwd: String) -> [RiskWarning] {
        var found: [RiskWarning] = []
        let full = ((path as NSString).isAbsolutePath ? path : cwd + "/" + path) as NSString
        let resolved = realPath(full.standardizingPath)
        let root = realPath(cwd)
        if cwd.isEmpty || !resolved.hasPrefix(root + "/") {
            found.append(.init(title: "Writes outside this project", detail: "\(visible(resolved)) is not inside the session's folder."))
        }
        if matches(resolved, #"(/\.(ssh|aws|gnupg|claude|git)/)|/\.(env[^/]*|zshrc|zprofile|bashrc|netrc|npmrc)$|/Library/LaunchAgents/"#) {
            found.append(.init(title: "Changes a sensitive file", detail: "It holds credentials or settings, or runs automatically."))
        }
        return found
    }

    // MARK: - Characters

    /// Characters that are invisible, reorder text or imitate a space.
    static func isHidden(_ s: Unicode.Scalar) -> Bool {
        if s == "\n" || s == "\t" || s == " " { return false }
        if s.properties.isDefaultIgnorableCodePoint || s.value == 0x2800 { return true }
        switch s.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .spaceSeparator,
             .unassigned, .privateUse: return true
        default: return false
        }
    }

    /// The text with every hidden character written out as ⟨U+202E⟩.
    static func visible(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for s in text.unicodeScalars {
            guard isHidden(s) else { out.append(s); continue }
            out.append(contentsOf: marker(s).unicodeScalars)
        }
        return String(out)
    }

    static func marker(_ s: Unicode.Scalar) -> String {
        let hex = String(s.value, radix: 16, uppercase: true)
        return "⟨U+" + String(repeating: "0", count: max(0, 4 - hex.count)) + hex + "⟩"
    }

    private static func characterWarnings(_ texts: [String], isCommand: Bool) -> [RiskWarning] {
        var hidden: [String] = []
        var lookAlike = false, rightToLeft = false
        for s in texts.joined(separator: "\n").unicodeScalars {
            // Files with Windows line endings are ordinary; in a command, \r is not.
            if isHidden(s), isCommand || s != "\r" {
                if hidden.count < 4, !hidden.contains(marker(s)) { hidden.append(marker(s)) }
            }
            guard isCommand else { continue }
            switch s.value {
            case 0x0370...0x052F, 0xFF01...0xFF5E, 0x1D400...0x1D7FF, 0x2010...0x2015, 0x2212: lookAlike = true
            case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF: rightToLeft = true
            default: break
            }
        }
        var found: [RiskWarning] = []
        if !hidden.isEmpty {
            found.append(.init(title: "Contains hidden characters",
                               detail: "Shown as \(hidden.joined(separator: " ")). The text may not do what it appears to."))
        }
        if lookAlike {
            found.append(.init(title: "Contains look-alike characters",
                               detail: "Some letters or dashes only resemble the usual ones."))
        }
        if rightToLeft {
            found.append(.init(title: "Contains right-to-left text", detail: "It can change how a line appears to read."))
        }
        if isCommand, texts.contains(where: hasLongGap) {
            found.append(.init(title: "Contains a long gap", detail: "Part of the command is pushed far to the right."))
        }
        return found
    }

    // MARK: - Helpers

    /// Twenty or more spaces or tabs with something after them.
    private static func hasLongGap(_ text: String) -> Bool {
        var run = 0
        for byte in text.utf8 {
            if byte == 0x20 || byte == 0x09 { run += 1; continue }
            if run >= 20, byte != 0x0A { return true }
            run = 0
        }
        return false
    }

    private static func collectStrings(_ value: JSON, into out: inout [String]) {
        switch value {
        case .string(let s): out.append(s)
        case .array(let a): a.forEach { collectStrings($0, into: &out) }
        case .object(let m): m.forEach { out.append($0.key); collectStrings($0.value, into: &out) }
        default: break
        }
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }
}
