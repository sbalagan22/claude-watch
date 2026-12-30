import Foundation

/// The checked-out branch, as Claude Code notes it on every line of a session's
/// transcript. The project folder itself is never opened: in Documents, Desktop
/// or Downloads macOS would ask for permission, and again after every update.
enum GitBranch {
    private static let tail: UInt64 = 128 * 1024

    /// "" outside a repository and with a detached HEAD; nil when the end of
    /// the transcript doesn't say.
    static func current(transcript path: String) -> String? {
        guard !path.isEmpty, let file = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? file.close() }
        guard let size = try? file.seekToEnd(), (try? file.seek(toOffset: size > tail ? size - tail : 0)) != nil,
              let data = try? file.readToEnd() else { return nil }
        // Quotes inside a chat are escaped, so this only matches the real field.
        let key = Data(#""gitBranch":""#.utf8)
        guard let found = data.range(of: key, options: .backwards),
              let end = data[found.upperBound...].firstIndex(of: UInt8(ascii: "\"")) else { return nil }
        let name = String(decoding: data[found.upperBound..<end], as: UTF8.self)
        return name == "HEAD" ? "" : name
    }
}
