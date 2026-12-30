import CryptoKit
import Foundation

/// Pairing with a Mac nearby by comparing six digits, over Bluetooth.
///
/// Both sides make a Curve25519 key and show digits that depend on both keys.
/// Someone in between would have other keys and so other digits. The phone binds
/// itself to its key (`hello`) before it sees the Mac's, so nobody can try keys
/// until the digits happen to fit: there is one guess in a million, once.
/// Bluetooth's own numeric comparison works the same way.
public enum NearbyMessage: Codable, Equatable, Sendable {
    case hello(version: Int, name: String, commitment: Data)
    case offer(version: Int, macName: String, publicKey: Data, nonce: Data)
    case reveal(publicKey: Data, nonce: Data)
    /// The owner said on the phone that the digits match.
    case confirm(proof: Data)
    /// The owner said so on the Mac too. Where to connect, sealed.
    case grant(Data)
    case refused

    public static let service = UUID(uuidString: "6B1E2F0A-93C4-4D57-A1B8-0C5D7E9F2A31")!
    public static let channel = UUID(uuidString: "6B1E2F0B-93C4-4D57-A1B8-0C5D7E9F2A31")!
}

private struct Exchange {
    var name: String, phoneKey: Data, phoneNonce: Data
    var macName = "", macKey = Data(), macNonce = Data()

    private static func hash(_ use: String, _ parts: [Data]) -> Data {
        var hash = SHA256()
        for part in [Data("claude-watch nearby \(use)".utf8)] + parts {
            withUnsafeBytes(of: UInt32(part.count).bigEndian) { hash.update(bufferPointer: $0) }
            hash.update(data: part)
        }
        return Data(hash.finalize())
    }
    private var phone: [Data] { [Data(name.utf8), phoneKey, phoneNonce] }
    private var all: [Data] { phone + [Data(macName.utf8), macKey, macNonce] }

    var commitment: Data { Self.hash("commitment", phone) }
    var salt: Data { Self.hash("salt", all) }
    var digits: String {
        let number = Self.hash("digits", all).prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) } % 1_000_000
        let text = String(format: "%06d", Int(number))
        return "\(text.prefix(3)) \(text.suffix(3))"
    }
}

private struct Grant: Codable {
    var phoneID: String, macID: String, macName: String, addresses: [String], port: UInt16
}

/// The phone's half.
public struct NearbyPhone: Sendable {
    private let own = Curve25519.KeyAgreement.PrivateKey()
    private let nonce = LinkSecurity.random()
    private let name: String
    private var key: Data?
    private var salt = Data()

    public init(name: String) { self.name = String(name.prefix(60)) }

    private var exchange: Exchange { Exchange(name: name, phoneKey: own.publicKey.rawRepresentation, phoneNonce: nonce) }
    public var hello: NearbyMessage { .hello(version: LinkVersion.current, name: name, commitment: exchange.commitment) }

    /// The digits to show, and what to send next. Only the first offer counts.
    public mutating func answer(_ offer: NearbyMessage) throws -> (digits: String, macName: String, reply: NearbyMessage) {
        guard key == nil, case .offer(let version, let macName, let publicKey, let macNonce) = offer else { throw LinkError.badMessage }
        guard version == LinkVersion.current else { throw LinkError.otherVersion(version) }
        var full = exchange
        (full.macName, full.macKey, full.macNonce) = (macName, publicKey, macNonce)
        salt = full.salt
        key = try LinkSecurity.phoneKey(own: own, other: publicKey, secret: salt)
        return (full.digits, macName, .reveal(publicKey: full.phoneKey, nonce: nonce))
    }

    public func confirm() throws -> NearbyMessage {
        guard let key else { throw LinkError.badMessage }
        return .confirm(proof: LinkSecurity.proof(key, "nearby", salt, Data()))
    }

    public func open(_ grant: Data) throws -> PairedMac {
        guard let key else { throw LinkError.badMessage }
        let plain = try ChaChaPoly.open(.init(combined: grant), using: LinkSecurity.derive(key, for: "grant"))
        let grant = try JSONDecoder().decode(Grant.self, from: plain)
        return PairedMac(id: grant.macID, name: grant.macName, phoneID: grant.phoneID, key: key, addresses: grant.addresses, port: grant.port)
    }
}

/// The Mac's half.
public struct NearbyMac: Sendable {
    public let phoneName: String
    public private(set) var digits: String?
    /// The phone's owner said that the digits match.
    public private(set) var isConfirmed = false
    private let own = Curve25519.KeyAgreement.PrivateKey()
    private let nonce = LinkSecurity.random()
    private let macName: String
    private let commitment: Data
    private(set) var key: Data?
    private var salt = Data()

    public init(_ hello: NearbyMessage, macName: String) throws {
        guard case .hello(let version, let name, let commitment) = hello else { throw LinkError.badMessage }
        guard version == LinkVersion.current else { throw LinkError.otherVersion(version) }
        (phoneName, self.commitment, self.macName) = (String(name.prefix(60)), commitment, macName)
    }

    public var offer: NearbyMessage {
        .offer(version: LinkVersion.current, macName: macName, publicKey: own.publicKey.rawRepresentation, nonce: nonce)
    }

    public mutating func receive(_ message: NearbyMessage) throws {
        switch message {
        case .reveal(let publicKey, let phoneNonce) where key == nil:
            let full = Exchange(name: phoneName, phoneKey: publicKey, phoneNonce: phoneNonce, macName: macName,
                                macKey: own.publicKey.rawRepresentation, macNonce: nonce)
            guard full.commitment == commitment else { throw LinkError.notPaired }
            salt = full.salt
            key = try LinkSecurity.phoneKey(own: own, other: publicKey, secret: salt)
            digits = full.digits
        case .confirm(let proof):
            guard let key, LinkSecurity.isProof(proof, key, "nearby", salt, Data()) else { throw LinkError.notPaired }
            isConfirmed = true
        default: throw LinkError.badMessage
        }
    }
}

extension LinkServer {
    /// Takes in a phone whose digits were confirmed on both sides.
    public func admit(_ nearby: NearbyMac) async throws -> NearbyMessage {
        guard nearby.isConfirmed, let key = nearby.key else { throw LinkError.notPaired }
        let info = try await add(name: nearby.phoneName, key: key)
        let plain = try JSONEncoder().encode(Grant(phoneID: info.phoneID, macID: info.macID, macName: info.macName,
                                                   addresses: info.addresses, port: info.port))
        return .grant(try ChaChaPoly.seal(plain, using: LinkSecurity.derive(key, for: "grant")).combined)
    }
}

/// Bluetooth carries small pieces. The first byte says whether it is the last.
public struct NearbyPieces: Sendable {
    private var data = Data()
    public init() {}

    public static func split(_ message: NearbyMessage, size: Int) -> [Data] {
        guard let all = try? JSONEncoder().encode(message) else { return [] }
        let step = max(size - 1, 1)
        return stride(from: 0, to: all.count, by: step).map { start in
            Data([start + step >= all.count ? 1 : 0]) + all[start..<min(start + step, all.count)]
        }
    }

    /// The message, once it is whole.
    public mutating func add(_ piece: Data) throws -> NearbyMessage? {
        guard let first = piece.first, data.count + piece.count < 8192 else { throw LinkError.badMessage }
        data += piece.dropFirst()
        guard first == 1 else { return nil }
        defer { data = Data() }
        return try JSONDecoder().decode(NearbyMessage.self, from: data)
    }
}
