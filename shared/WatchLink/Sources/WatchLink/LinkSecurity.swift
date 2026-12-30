import CryptoKit
import Foundation
import Network
import Security

/// The keys and TLS settings of the connection.
///
/// Encryption is TLS from Apple's Network framework with a pre-shared key: a
/// device without the key can't finish the handshake, in either direction. Each
/// phone has a key of its own. It never travels: both sides work it out while
/// pairing, from a Curve25519 key agreement and the secret in the QR code.
enum LinkSecurity {
    static let pairingIdentity = Data("pair".utf8)
    static let secretBytes = 32

    static func random(_ count: Int = secretBytes) -> Data {
        SymmetricKey(size: .init(bitCount: count * 8)).withUnsafeBytes { Data($0) }
    }

    /// One key never does two jobs.
    static func derive(_ key: Data, for use: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: key), info: Data("claude-watch \(use)".utf8), outputByteCount: 32)
    }

    /// The key a phone and the Mac share from pairing on.
    static func phoneKey(own: Curve25519.KeyAgreement.PrivateKey, other: Data, secret: Data) throws -> Data {
        let shared = try own.sharedSecretFromKeyAgreement(with: .init(rawRepresentation: other))
        return shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: secret, sharedInfo: Data("claude-watch phone".utf8), outputByteCount: 32)
            .withUnsafeBytes { Data($0) }
    }

    /// Shows that a side has the key, for these two random values only.
    static func proof(_ key: Data, _ role: String, _ first: Data, _ second: Data) -> Data {
        var mac = HMAC<SHA256>(key: derive(key, for: "proof"))
        mac.update(data: Data(role.utf8)); mac.update(data: first); mac.update(data: second)
        return Data(mac.finalize())
    }

    static func isProof(_ proof: Data, _ key: Data, _ role: String, _ first: Data, _ second: Data) -> Bool {
        // CryptoKit compares in constant time.
        var mac = Data(role.utf8); mac.append(first); mac.append(second)
        return HMAC<SHA256>.isValidAuthenticationCode(proof, authenticating: mac, using: derive(key, for: "proof"))
    }

    // ECDHE_PSK with ChaCha20-Poly1305 (RFC 7905): the shared key proves who is
    // there, and fresh keys for every connection mean that a key stolen later
    // does not open an old recording.
    private static let cipher: UInt16 = 0xCCAC

    static func parameters(_ keys: [(identity: Data, key: Data)]) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        for (identity, key) in keys {
            let psk = derive(key, for: "tls").withUnsafeBytes { DispatchData(bytes: $0) }
            let name = identity.withUnsafeBytes { DispatchData(bytes: $0) }
            sec_protocol_options_add_pre_shared_key(options, psk as __DispatchData, name as __DispatchData)
        }
        sec_protocol_options_append_tls_ciphersuite(options, tls_ciphersuite_t(rawValue: cipher)!)
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_tls_resumption_enabled(options, false)
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10
        tcp.keepaliveInterval = 5
        tcp.keepaliveCount = 3
        tcp.noDelay = true
        let parameters = NWParameters(tls: tls, tcp: tcp)
        parameters.includePeerToPeer = false
        return parameters
    }
}
