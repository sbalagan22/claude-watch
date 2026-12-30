import CryptoKit
import Foundation
import Security
import WatchLink

/// The paired phones with their keys, as one item in the login Keychain.
struct PhoneKeychain: PhoneStore {
    struct Failure: Error { var status: OSStatus }

    /// macOS asks for the login password when an app reads an item that was made
    /// by one with another signature. Every signature therefore has an item of
    /// its own, so it never asks: after an update that isn't signed by the same
    /// developer, the iPhone is simply paired again.
    private static let account: String = {
        var me: SecCode?, still: SecStaticCode?, rule: SecRequirement?, text: CFString?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me, SecCodeCopyStaticCode(me, [], &still) == errSecSuccess, let still,
              SecCodeCopyDesignatedRequirement(still, [], &rule) == errSecSuccess, let rule,
              SecRequirementCopyString(rule, [], &text) == errSecSuccess, let text else { return "phones-unsigned" }
        return "phones-" + SHA256.hash(data: Data((text as String).utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }()

    /// A development copy has its own.
    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.sukhman.claudewatch\(BuildInfo.suffix).phones", kSecAttrAccount: Self.account]
    }

    func load() throws -> [PairedPhone] {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData: true]) { $1 } as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let data = result as? Data else { throw Failure(status: status) }
        return try JSONDecoder().decode([PairedPhone].self, from: data)
    }

    func save(_ phones: [PairedPhone]) throws {
        if phones.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
            return
        }
        let data = try JSONEncoder().encode(phones)
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            let new = query.merging([kSecValueData: data, kSecAttrLabel: "Claude Watch paired iPhones",
                                     kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { $1 }
            status = SecItemAdd(new as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }
}
