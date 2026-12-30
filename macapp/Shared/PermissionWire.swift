import Darwin

/// The socket between the hook helper and the app.
///
/// One connection carries one request. Each message is one line of JSON and
/// names the request's random id:
///
///     helper → app  {"v":1,"id":"…","payload":{…}}
///     app → helper  {"id":"…","status":"received"}
///     app → helper  {"id":"…","decision":"allow" | "deny" | "none"}
///
/// Anything else, a closed connection or silence means no decision.
enum PermissionWire {
    static let socketName = "permission.sock"
    /// Larger requests stay in the terminal. Nothing is ever truncated.
    static let maxMessageBytes = 4 * 1024 * 1024
    /// How long the helper waits for "received": a hung app is given up on.
    static let receiveSeconds = 2.0
    /// Both end inside the hook's own timeout.
    static let appWaitSeconds = 565.0
    static let helperWaitSeconds = 575.0

    /// Calls `body` with the address of `path`, or gives nil when the path is
    /// too long for a socket.
    static func withAddress<T>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, size) }
        }
    }

    /// A stream socket that never raises SIGPIPE.
    static func makeSocket() -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return -1 }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        return fd
    }

    /// Whether the other end belongs to this user.
    static func isOwnUser(_ fd: Int32) -> Bool {
        var user = uid_t(), group = gid_t()
        return getpeereid(fd, &user, &group) == 0 && user == getuid()
    }

    static func writeLine(_ text: String, to fd: Int32) -> Bool {
        var bytes = Array((text + "\n").utf8)[...]
        while !bytes.isEmpty {
            let count = bytes.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return false }
            bytes = bytes.dropFirst(count)
        }
        return true
    }
}
