import Foundation

/// Which messages were already handed to a session, so that a phone asking again
/// after a dropped connection never makes Claude read something twice. Written
/// down before a message goes out, and it holds ids only, never text.
public actor MessageLedger {
    public static let kept = 1000

    private struct Entry: Codable { var id: UUID; var status: MessageStatus }
    private let file: URL?
    private var entries: [Entry] = []

    public init(file: URL?) {
        self.file = file
        if let file, let data = try? Data(contentsOf: file) {
            entries = (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
        }
    }

    /// nil when this id is new, which it no longer is afterwards. Throws when
    /// that can't be written down: then the message must not go out.
    public func claim(_ id: UUID) throws -> MessageStatus? {
        if let entry = entries.last(where: { $0.id == id }) { return entry.status }
        entries.append(Entry(id: id, status: .sent))
        if entries.count > Self.kept { entries.removeFirst(entries.count - Self.kept) }
        do { try save() } catch { entries.removeAll { $0.id == id }; throw error }
        return nil
    }

    /// nil when it never got here.
    public func status(of id: UUID) -> MessageStatus? { entries.last { $0.id == id }?.status }

    public func set(_ id: UUID, _ status: MessageStatus) {
        guard let index = entries.lastIndex(where: { $0.id == id }) else { return }
        entries[index].status = status
        try? save()
    }

    /// It certainly did not arrive, so the same message may be tried again.
    public func release(_ id: UUID) {
        entries.removeAll { $0.id == id }
        try? save()
    }

    private func save() throws {
        guard let file else { return }
        try JSONEncoder().encode(entries).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
