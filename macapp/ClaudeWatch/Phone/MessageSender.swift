import Foundation
import WatchLink

/// Sends the phone's messages, each at most once, and watches the transcript to
/// see whether Claude got them. The socket itself never says.
actor MessageSender {
    /// How long a session may take before a message counts as held.
    static let patience: Duration = .seconds(8)
    private static let givesUp: Duration = .seconds(15 * 60)

    private let ledger: MessageLedger
    private let deliver: @Sendable (String, Session) throws -> Void
    private let rule: @Sendable (String) -> SessionInbox.Rule
    private let patience: Duration
    /// Lines already taken as the receipt of one message, so that sending the
    /// same words twice needs two of them.
    private var receipts: Set<String> = []

    init(ledger: MessageLedger, patience: Duration = MessageSender.patience,
         rule: @escaping @Sendable (String) -> SessionInbox.Rule = { SessionInbox.rule(folder: $0) },
         deliver: @escaping @Sendable (String, Session) throws -> Void = {
             try SessionInbox.send($0, to: $1.inboxPath, pid: $1.ownerPID)
         }) {
        self.ledger = ledger
        self.patience = patience
        self.rule = rule
        self.deliver = deliver
    }

    func status(of id: UUID) async -> MessageStatus {
        await ledger.status(of: id) ?? .failed("It didn’t reach your Mac.")
    }

    /// `report` is called with each new status, the last one possibly much later.
    func send(_ message: OutgoingMessage, to session: Session?, report: @escaping @Sendable (MessageStatus) -> Void) async {
        guard !message.text.isEmpty, message.text.utf8.count <= OutgoingMessage.longest else {
            return report(.refused("The message is empty or too long."))
        }
        do {
            // Asked again after a dropped connection: say how it stands.
            if let known = try await ledger.claim(message.id) { return report(known) }
        } catch {
            return report(.failed("Your Mac could not write to its disk, so nothing was sent."))
        }
        func end(_ status: MessageStatus) async {
            if status.mayHaveArrived { await ledger.set(message.id, status) } else { await ledger.release(message.id) }
            report(status)
        }
        guard let session else { return await end(.failed(SessionInbox.gone)) }
        if let obstacle = SessionInbox.obstacle(session) { return await end(.failed(obstacle)) }
        let rule = rule(session.cwd)
        if rule == .refuse { return await end(.refused("This session is set to refuse messages. Change it with /config on your Mac.")) }

        let start = Self.size(session.transcriptPath), text = SessionInbox.wording(message.text, for: session.environment.kind)
        do {
            try deliver(text, session)
        } catch SessionInbox.Failure.notDelivered(let reason) {
            return await end(.failed(reason))
        } catch {
            return await end(.held("The connection to the session broke, so it may or may not have the message. Check the chat before sending it again."))
        }
        await end(.sent)
        if await waitForReceipt(text, session, from: start, for: patience) { return await end(.received) }
        let isBypassing = PermissionMode(session.permissionMode) == .bypass
        await end(.held(rule == .hold || isBypassing
            ? "This session holds messages until you approve them on your Mac."
            : "The session hasn’t taken the message. It may be holding it for you to approve on your Mac, or have refused it."))
        if await waitForReceipt(text, session, from: start, for: Self.givesUp) { await end(.received) }
    }

    private func waitForReceipt(_ text: String, _ session: Session, from start: UInt64, for time: Duration) async -> Bool {
        let end = ContinuousClock.now + time
        var place: (offset: UInt64, inode: UInt64)?
        repeat {
            if let reader = LineReader(path: session.transcriptPath, resume: place) {
                if place == nil, start <= reader.size, let from = LineReader(path: session.transcriptPath, resume: (start, reader.inode)) {
                    if scan(from, for: text, in: session.id) { return true }
                    place = (from.offset, from.inode)
                } else {
                    if scan(reader, for: text, in: session.id) { return true }
                    place = (reader.offset, reader.inode)
                }
            }
            try? await Task.sleep(for: .milliseconds(time > .seconds(30) ? 2000 : 300))
        } while ContinuousClock.now < end && !Task.isCancelled
        return false
    }

    private func scan(_ reader: LineReader, for text: String, in session: String) -> Bool {
        var found = false
        var index = 0
        while reader.readChunk({ line in
            index += 1
            guard !found, let receipt = Self.receipt(in: line), receipt.text == text,
                  receipts.insert("\(session) \(receipt.id)").inserted else { return }
            found = true
        }), !found {}
        return found
    }

    /// Claude Code notes a message as soon as it accepts it, also while Claude is
    /// busy. That note, not the reply, is the receipt.
    static func receipt(in line: UnsafeRawBufferPointer) -> (id: String, text: String)? {
        guard let base = line.baseAddress, memmem(base, line.count, "\"enqueue\"", 9) != nil else { return nil }
        let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: line.count, deallocator: .none)
        guard let record = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              record["type"] as? String == "queue-operation", record["operation"] as? String == "enqueue",
              let text = record["content"] as? String else { return nil }
        return (record["timestamp"] as? String ?? "", text)
    }

    private static func size(_ path: String) -> UInt64 {
        ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? UInt64) ?? 0
    }
}
