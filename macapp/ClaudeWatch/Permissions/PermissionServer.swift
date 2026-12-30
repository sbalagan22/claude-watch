import Darwin
import Foundation

/// Listens on a socket only this user can reach, one connection per request.
final class PermissionServer: @unchecked Sendable {
    // @unchecked Sendable: `listener`, `source` and `connections` are touched
    // only on `queue`.
    private let path: String
    private let center: PermissionCenter
    private let accepts: @MainActor (PermissionAsk) -> Bool
    /// Takes Claude's questions. nil leaves them in the terminal.
    private let questions: QuestionCenter?
    private let queue = DispatchQueue(label: "com.sukhman.claudewatch.permissions")
    private var listener: (any DispatchSourceRead)?
    private var connections: [Int32: Connection] = [:]

    private final class Connection: @unchecked Sendable {
        let fd: Int32
        var source: (any DispatchSourceRead)?
        var buffer: [UInt8] = []
        var askID: String?
        var isOpen = true
        init(fd: Int32) { self.fd = fd }
    }

    static var defaultPath: String {
        Paths.supportDirectory.appending(path: PermissionWire.socketName).path
    }

    /// `accepts` can turn a request away, which sends it back to the terminal.
    init(path: String = PermissionServer.defaultPath, center: PermissionCenter, questions: QuestionCenter? = nil,
         accepts: @escaping @MainActor (PermissionAsk) -> Bool = { _ in true }) {
        self.path = path
        self.center = center
        self.accepts = accepts
        self.questions = questions
    }

    /// False when the socket could not be made or another copy is serving it.
    @discardableResult
    func start() -> Bool {
        queue.sync {
            let folder = (path as NSString).deletingLastPathComponent
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            chmod(folder, 0o700)

            let probe = PermissionWire.makeSocket()
            defer { close(probe) }
            if PermissionWire.withAddress(path, { connect(probe, $0, $1) }) == 0 { return false }
            unlink(path)

            let fd = PermissionWire.makeSocket()
            guard fd >= 0, PermissionWire.withAddress(path, { bind(fd, $0, $1) }) == 0,
                  chmod(path, 0o600) == 0, listen(fd, 16) == 0 else {
                if fd >= 0 { close(fd) }
                return false
            }
            _ = fcntl(fd, F_SETFL, O_NONBLOCK)
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            source.setEventHandler { [weak self] in self?.acceptAll(fd) }
            source.setCancelHandler { close(fd) }
            source.resume()
            listener = source
            return true
        }
    }

    func stop() {
        queue.sync {
            guard listener != nil else { return }
            listener?.cancel()
            listener = nil
            unlink(path)
            connections.values.forEach { drop($0) }
        }
    }

    // MARK: - On `queue`

    private func acceptAll(_ listening: Int32) {
        while true {
            let fd = accept(listening, nil, nil)
            guard fd >= 0 else { return }
            var on: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            guard PermissionWire.isOwnUser(fd), connections.count < 64 else { close(fd); continue }
            _ = fcntl(fd, F_SETFL, O_NONBLOCK)
            _ = fcntl(fd, F_SETFD, FD_CLOEXEC)

            let connection = Connection(fd: fd)
            connections[fd] = connection
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            source.setEventHandler { [weak self] in self?.receive(connection) }
            source.setCancelHandler { close(fd) }
            connection.source = source
            source.resume()
            // A client that never finishes its request is dropped.
            queue.asyncAfter(deadline: .now() + 5) { [weak self] in
                if connection.askID == nil { self?.drop(connection) }
            }
        }
    }

    private func receive(_ c: Connection) {
        guard c.isOpen else { return }
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = read(c.fd, &chunk, chunk.count)
            if count < 0, errno == EAGAIN { return }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return drop(c) }
            // One request per connection; anything after it is ignored.
            if c.askID != nil { continue }
            let searched = c.buffer.count
            c.buffer += chunk[0..<count]
            guard c.buffer.count <= PermissionWire.maxMessageBytes else { return drop(c) }
            if let end = c.buffer[searched...].firstIndex(of: 0x0A) {
                let line = Array(c.buffer[..<end])
                c.buffer = []
                handle(line, from: c)
            }
        }
    }

    private func handle(_ line: [UInt8], from c: Connection) {
        guard let message = JSON.parse(line), message["v"]?.int == 1, let id = message["id"]?.string,
              let payload = message["payload"] else { return drop(c) }
        if payload["tool_name"]?.string == QuestionCenter.tool { return handleQuestion(id, payload, from: c) }
        guard let ask = PermissionAsk(id: id, payload: payload, at: Date()) else { return drop(c) }
        c.askID = id
        // "received" is sent from the main actor, so a hung app never sends it.
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard self.send(#""decision":"none""#, id: id, to: c, unless: self.accepts(ask)),
                  self.send(#""status":"received""#, id: id, to: c) else { return }
            self.center.add(ask) { [weak self] decision in
                guard let self else { return false }
                let sent = self.send("\"decision\":\"\(decision)\"", id: id, to: c)
                self.queue.async { self.drop(c, notify: false) }
                return sent
            }
        }
    }

    /// The answers go back to the helper, which puts them with Claude's own
    /// question. An answer can only ever be a choice, never a permission.
    private func handleQuestion(_ id: String, _ payload: JSON, from c: Connection) {
        guard let questions, let question = QuestionCenter.question(id: id, payload: payload) else { return drop(c) }
        c.askID = id
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard self.send(#""decision":"none""#, id: id, to: c, unless: questions.isEnabled()),
                  self.send(#""status":"received""#, id: id, to: c) else { return }
            questions.add(question) { [weak self] answers in
                guard let self else { return false }
                let field = answers.map { answers in
                    "\"answers\":" + JSON.object(answers.sorted { $0.key < $1.key }.map { .init(key: $0.key, value: .string($0.value)) }).text()
                }
                let sent = self.send(field ?? #""decision":"none""#, id: id, to: c)
                self.queue.async { self.drop(c, notify: false) }
                return sent
            }
        }
    }

    /// Sends a reply, or nothing when `unless` is true. Returns whether to go on.
    private func send(_ field: String, id: String, to c: Connection, unless: Bool) -> Bool {
        if unless { return true }
        _ = send(field, id: id, to: c)
        queue.async { self.drop(c, notify: false) }
        return false
    }

    private func send(_ field: String, id: String, to c: Connection) -> Bool {
        let quoted = JSON.string(id).text()
        return queue.sync {
            c.isOpen && !Self.hasHungUp(c.fd) && PermissionWire.writeLine("{\"id\":\(quoted),\(field)}", to: c.fd)
        }
    }

    private static func hasHungUp(_ fd: Int32) -> Bool {
        var byte: UInt8 = 0
        return recv(fd, &byte, 1, MSG_PEEK | MSG_DONTWAIT) == 0
    }

    private func drop(_ c: Connection, notify: Bool = true) {
        guard c.isOpen else { return }
        c.isOpen = false
        connections[c.fd] = nil
        c.source?.cancel()
        c.source = nil
        if notify, let id = c.askID {
            Task { @MainActor [center, questions] in
                center.withdraw(id)
                questions?.withdraw(id)
            }
        }
    }
}
