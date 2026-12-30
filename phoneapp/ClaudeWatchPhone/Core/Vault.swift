import CryptoKit
import Foundation
import Security
import WatchLink

/// The paired Macs, in the Keychain of this iPhone only.
enum PairingVault {
    private static var query: [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "claude-watch.mac", kSecAttrAccount: "mac"] }

    static func load() -> [PairedMac] {
        guard let data = read(query) else { return [] }
        // The first version kept a single one.
        return (try? JSONDecoder().decode([PairedMac].self, from: data)) ?? (try? JSONDecoder().decode(PairedMac.self, from: data)).map { [$0] } ?? []
    }
    static func save(_ macs: [PairedMac]) -> Bool {
        guard !macs.isEmpty else { return [errSecSuccess, errSecItemNotFound].contains(SecItemDelete(query as CFDictionary)) }
        return (try? JSONEncoder().encode(macs)).map { write($0, query) } ?? false
    }

    static func read(_ query: [CFString: Any]) -> Data? {
        var result: CFTypeRef?
        guard SecItemCopyMatching(query.merging([kSecReturnData: true]) { $1 } as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    static func write(_ data: Data, _ query: [CFString: Any]) -> Bool {
        SecItemDelete(query as CFDictionary)
        // After the first unlock, so that a check in the background works with
        // the phone locked. Never in a backup or on another device.
        return SecItemAdd(query.merging([kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 } as CFDictionary, nil) == errSecSuccess
    }
}

/// The recent chats kept on the phone, so there is something to read while the
/// Mac is away. Encrypted with a key that is only in the Keychain; without the
/// key the file is noise, so clearing the key clears the chats for good. Every
/// Mac has a file and a key of its own; `id` is what that Mac calls this phone.
struct ChatCache: Codable {
    static let chatsKept = 8
    static let messagesKept = 60

    var state: LinkState?
    var chats: [String: ChatLog] = [:]
    var outbox: [Outgoing] = []
    var drafts: [String: String] = [:]

    private static func query(_ id: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "claude-watch.cache", kSecAttrAccount: id]
    }
    private static func file(_ id: String) -> URL { URL.applicationSupportDirectory.appending(path: "recent-\(id)") }

    static func load(_ id: String) -> ChatCache? {
        let query = query(id), file = file(id)
        guard let key = PairingVault.read(query), let data = try? Data(contentsOf: file), let box = try? AES.GCM.SealedBox(combined: data),
              let plain = try? AES.GCM.open(box, using: SymmetricKey(data: key)) else { return nil }
        return try? JSONDecoder().decode(ChatCache.self, from: plain)
    }

    func save(_ id: String) {
        let query = Self.query(id)
        let key: SymmetricKey
        if let data = PairingVault.read(query) {
            key = SymmetricKey(data: data)
        } else {
            key = SymmetricKey(size: .bits256)
            guard PairingVault.write(key.withUnsafeBytes { Data($0) }, query) else { return }
        }
        guard let plain = try? JSONEncoder().encode(self), let sealed = try? AES.GCM.seal(plain, using: key).combined else { return }
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? sealed.write(to: Self.file(id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var file = Self.file(id)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? file.setResourceValues(values)
    }

    static func clear(_ id: String) {
        SecItemDelete(query(id) as CFDictionary)
        try? FileManager.default.removeItem(at: file(id))
    }
}

/// A message on its way, until the chat shows it.
struct Outgoing: Codable, Identifiable, Equatable {
    enum Status: Codable, Equatable { case sending, known(MessageStatus) }
    var message: OutgoingMessage
    var status = Status.sending
    var date = Date()
    /// The last entry of the chat when it was sent. Its own comes after that.
    var after: String?
    var id: UUID { message.id }
}
