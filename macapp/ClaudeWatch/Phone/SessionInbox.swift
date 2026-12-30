import Darwin
import Foundation

/// Puts a message into a running Claude Code session through its inbox socket.
///
/// The socket is described at code.claude.com/docs/en/cross-session-messaging.
/// The page doesn't give the message format; this is the line Claude Code itself
/// prints as an example (checked with 2.1.322 and 2.1.358):
///
///     {"type":"user","message":{"role":"user","content":"hello"}}
///
/// Claude treats it as coming from another session, not as typed by the user: it
/// can't answer a prompt, and commands in it don't run. Nothing here tries to
/// change that, so no token and no permission class is ever sent.
enum SessionInbox {
    enum Failure: Error, Equatable {
        /// Certainly not delivered.
        case notDelivered(String)
        /// The connection broke partway, so nobody knows.
        case unclear
    }

    /// The Claude Code panel in an editor doesn't draw messages that come in this
    /// way, only the answers. So Claude is asked to quote them, and the phone,
    /// which shows both, leaves out the request and the quote.
    static func wording(_ text: String, for kind: Environment.Kind) -> String {
        kind == .editorExtension ? text + quoteRequest : text
    }
    private static let quoteRequest = "\n\n[Sent from the iPhone app. This chat window doesn’t show it, so begin your next reply with it as a one-line quote, shortened if long: > \(quoteMark) message]"
    private static let quoteMark = "📱"

    static func withoutRequest(_ text: String) -> String {
        text.hasSuffix(quoteRequest) ? String(text.dropLast(quoteRequest.count)) : text
    }
    static func withoutQuote(_ reply: String) -> String {
        guard reply.hasPrefix("> \(quoteMark)") else { return reply }
        return reply.split(separator: "\n", omittingEmptySubsequences: false).drop { $0.hasPrefix(">") || $0.allSatisfy(\.isWhitespace) }.joined(separator: "\n")
    }

    static let gone = "This session isn’t open any more."

    /// `pid` is the session's own process. A socket that belongs to any other
    /// process is not written to: paths get reused.
    static func send(_ text: String, to path: String, pid: pid_t) throws(Failure) {
        // Claude Code would read this as a wrapper that names a sender.
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<cross-session-message") else {
            throw .notDelivered("Messages can’t start with that tag.")
        }
        var info = stat()
        guard path.hasPrefix("/"), lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == getuid() else {
            throw .notDelivered(gone)
        }
        let fd = PermissionWire.makeSocket()
        guard fd >= 0 else { throw .notDelivered("The Mac could not open a connection.") }
        defer { close(fd) }
        var limit = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        guard PermissionWire.withAddress(path, { connect(fd, $0, $1) }) == 0, PermissionWire.isOwnUser(fd), peer(fd) == pid else {
            throw .notDelivered(gone)
        }
        let content = JSON.string(text)
        let message = JSON.object([.init(key: "role", value: .string("user")), .init(key: "content", value: content)])
        let line = JSON.object([.init(key: "type", value: .string("user")), .init(key: "message", value: message)]).text()
        guard PermissionWire.writeLine(line, to: fd) else { throw .unclear }
        // Lets Claude Code read to the end before the connection goes.
        shutdown(fd, SHUT_WR)
        var waiting = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        _ = poll(&waiting, 1, 500)
    }

    private static func peer(_ fd: Int32) -> pid_t {
        var pid = pid_t(0)
        var size = socklen_t(MemoryLayout<pid_t>.size)
        return getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0 ? pid : -1
    }

    /// Why a session can't be sent anything, nil when it can.
    static func obstacle(_ session: Session) -> String? {
        if session.environment.isRemote { return "This session runs on another computer." }
        if let version = session.claudeVersion, version < firstVersion {
            return "This session needs Claude Code \(firstVersion) or later."
        }
        if session.inboxPath.isEmpty { return "This session can take messages after its next step on your Mac." }
        return nil
    }
    static let firstVersion = ClaudeVersion("2.1.224")!

    // MARK: - The session's own rules

    enum Rule: Equatable { case accept, hold, refuse }

    /// `crossSessionInbound` from the settings files that apply to a session.
    /// Only read, to say what will happen; Claude Code is what enforces it.
    static func rule(folder: String, user: URL = Paths.claudeSettings,
                     managed: URL = URL(filePath: "/Library/Application Support/ClaudeCode/managed-settings.json")) -> Rule {
        let project = URL(filePath: folder).appending(path: ".claude")
        let values = [managed, project.appending(path: "settings.local.json"), project.appending(path: "settings.json"), user].map { file in
            (try? Data(contentsOf: file)).flatMap { JSON.parse([UInt8]($0))?["crossSessionInbound"]?.string }
        }
        // A project can only make it stricter, and that counts over everything.
        if values[1] == "refuse" || values[2] == "refuse" { return .refuse }
        switch values.compactMap(\.self).first {
        case "refuse": return .refuse
        case "hold": return .hold
        default: return .accept
        }
    }
}
