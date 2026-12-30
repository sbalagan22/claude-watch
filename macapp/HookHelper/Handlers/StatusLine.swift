import Darwin

/// `claude-watch-hook StatusLine`: runs in front of the user's status line
/// command. It hands on what Claude Code sent, byte for byte, then records the
/// figures the app shows. See `StatusLineSetting` for how the two are joined.
///
/// The figures get their own folder: the status line runs far more often than
/// the hooks, and must not race them for the files in `sessions`.
enum StatusLine {
    static let argument = "StatusLine"

    /// Copied as they are. The rest, such as the repository and pull request,
    /// is not needed.
    private static let kept = ["session_id", "transcript_path", "version", "model", "cost", "context_window", "rate_limits"]

    static func run() -> Never {
        signal(SIGPIPE, SIG_IGN)
        let input = Files.read(descriptor: STDIN_FILENO)

        // The user's command is waiting for this, so it goes first.
        var rest = input[...]
        while !rest.isEmpty {
            let count = rest.withUnsafeBytes { write(STDOUT_FILENO, $0.baseAddress, $0.count) }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { break }
            rest = rest.dropFirst(count)
        }
        close(STDOUT_FILENO)

        alarm(2)
        record(input)
        exit(0)
    }

    private static func record(_ input: [UInt8]) {
        guard let payload = JSON.parse(input), let id = payload["session_id"]?.string, Files.isSafeName(id),
              let support = Support.directory() else { return }
        let members = kept.compactMap { key in payload[key].map { JSON.Member(key: key, value: $0) } }
        let folder = "\(support)/\(SupportFolder.statusLine)"
        let path = "\(folder)/\(id).json"

        // It also runs when nothing changed. Leaving the file alone then means
        // the app is not woken for it.
        if var previous = Files.read(path: path).flatMap(JSON.parse) {
            previous["updated_at"] = nil
            if previous == .object(members) { return }
        }
        var now = timeval()
        gettimeofday(&now, nil)
        Files.makeDirectory(folder)
        Files.write(JSON.object(members + [.init(key: "updated_at", value: .number(String(now.tv_sec)))]).text(), to: path)
    }
}
