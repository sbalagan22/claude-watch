import CryptoKit
import Foundation
import Network

/// What the QR code holds. Good for one phone and two minutes.
public struct PairingCode: Equatable, Sendable {
    public static let lifetime: TimeInterval = 120

    public var secret: Data
    public var macID: String
    public var macName: String
    public var addresses: [String]
    /// Where this one pairing is served.
    public var pairingPort: UInt16
    /// Where the Mac is found afterwards.
    public var port: UInt16
    public var expires: Date

    private struct Wire: Codable {
        var v: Int, s: Data, i: String, n: String, a: [String], q: UInt16, p: UInt16, e: Int
    }

    public var text: String {
        let wire = Wire(v: LinkVersion.current, s: secret, i: macID, n: macName, a: addresses, q: pairingPort, p: port,
                        e: Int(expires.timeIntervalSince1970))
        let data = (try? JSONEncoder().encode(wire)) ?? Data()
        return "claudewatch://pair/" + data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    /// nil for any other QR code. Throws for one from another version.
    public init?(text: String) throws {
        let prefix = "claudewatch://pair/"
        guard text.hasPrefix(prefix) else { return nil }
        var body = text.dropFirst(prefix.count).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        body += String(repeating: "=", count: (4 - body.count % 4) % 4)
        guard let data = Data(base64Encoded: body) else { return nil }
        struct Version: Decodable { var v: Int }
        guard let version = try? JSONDecoder().decode(Version.self, from: data).v else { return nil }
        guard version == LinkVersion.current else { throw LinkError.otherVersion(version) }
        guard let wire = try? JSONDecoder().decode(Wire.self, from: data), wire.s.count == LinkSecurity.secretBytes else { return nil }
        self.init(secret: wire.s, macID: wire.i, macName: wire.n, addresses: wire.a, pairingPort: wire.q, port: wire.p,
                  expires: Date(timeIntervalSince1970: TimeInterval(wire.e)))
    }

    init(secret: Data, macID: String, macName: String, addresses: [String], pairingPort: UInt16, port: UInt16, expires: Date) {
        self.secret = secret; self.macID = macID; self.macName = macName; self.addresses = addresses
        self.pairingPort = pairingPort; self.port = port; self.expires = expires
    }
}

/// What the Mac remembers about a phone. The key belongs in the Keychain.
public struct PairedPhone: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var key: Data
    public var addedAt: Date
}

/// What the phone remembers about the Mac. The key belongs in the Keychain.
public struct PairedMac: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var phoneID: String
    public var key: Data
    public var addresses: [String]
    public var port: UInt16
    /// Typed in by hand: a Tailscale name or address.
    public var extraAddress: String?

    /// Pairs with the Mac that shows this code.
    public static func pair(with code: PairingCode, phoneName: String, now: Date = Date()) async throws -> PairedMac {
        guard now < code.expires else { throw LinkError.codeExpired }
        let endpoints = code.addresses.map { NWEndpoint.hostPort(host: .init($0), port: .init(rawValue: code.pairingPort)!) }
        let channel = try await LinkClient.firstReady(endpoints) { LinkSecurity.parameters([(LinkSecurity.pairingIdentity, code.secret)]) }
        defer { channel.close() }
        return try await channel.within(15) {
            let own = Curve25519.KeyAgreement.PrivateKey()
            try await channel.send(PairRequest(version: LinkVersion.current, name: String(phoneName.prefix(60)),
                                               publicKey: own.publicKey.rawRepresentation))
            let offer = try await channel.receive(PairOffer.self, longest: LinkChannel.longestGreeting)
            guard offer.version == LinkVersion.current else { throw LinkError.otherVersion(offer.version) }
            let key = try LinkSecurity.phoneKey(own: own, other: offer.publicKey, secret: code.secret)
            let id = Data(offer.phoneID.utf8)
            try await channel.send(PairConfirm(proof: LinkSecurity.proof(key, "phone", id, code.secret)))
            let done = try await channel.receive(PairConfirm.self, longest: LinkChannel.longestGreeting)
            guard LinkSecurity.isProof(done.proof, key, "mac", id, code.secret) else { throw LinkError.notPaired }
            return PairedMac(id: code.macID, name: code.macName, phoneID: offer.phoneID, key: key,
                             addresses: code.addresses, port: code.port)
        }
    }
}
