import CryptoKit
import Foundation

/// A tap on the shoulder over Bluetooth: something changed, connect and look.
/// It wakes the phone's app when iOS has put it to sleep. It is sealed with the
/// phone's own key and never says which session, let alone what was said.
public struct LinkNudge: Equatable, Sendable {
    /// nil for a change that is no news in itself, such as Claude starting.
    public var kind: LinkAlert.Kind?
    public var date: Date
    public init(kind: LinkAlert.Kind?, date: Date = Date()) { self.kind = kind; self.date = date }

    /// One that was recorded and played again later is worth nothing.
    static let lifetime: TimeInterval = 600

    public func sealed(for key: Data) -> Data? {
        var plain = Data([kind.flatMap { LinkAlert.Kind.allCases.firstIndex(of: $0) }.map { UInt8($0 + 1) } ?? 0])
        withUnsafeBytes(of: date.timeIntervalSince1970.bitPattern.bigEndian) { plain.append(contentsOf: $0) }
        return try? ChaChaPoly.seal(plain, using: LinkSecurity.derive(key, for: "nudge")).combined
    }

    public init?(_ sealed: Data, key: Data, now: Date = Date()) {
        guard let box = try? ChaChaPoly.SealedBox(combined: sealed),
              let plain = try? ChaChaPoly.open(box, using: LinkSecurity.derive(key, for: "nudge")).map({ $0 }), plain.count == 9 else { return nil }
        let date = Date(timeIntervalSince1970: Double(bitPattern: plain.dropFirst().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }))
        guard abs(now.timeIntervalSince(date)) < Self.lifetime else { return nil }
        let index = Int(plain[0]) - 1
        self.init(kind: LinkAlert.Kind.allCases.indices.contains(index) ? LinkAlert.Kind.allCases[index] : nil, date: date)
    }

    /// The Bluetooth service of this Mac.
    public static func service(macID: String) -> UUID { uuid("service \(macID)") }
    /// What this phone, and no other, listens to.
    public static func channel(phoneID: String) -> UUID { uuid("phone \(phoneID)") }

    private static func uuid(_ text: String) -> UUID {
        let b = Array(SHA256.hash(data: Data("claude-watch nudge \(text)".utf8)))
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6] & 0x0F | 0x50, b[7], b[8] & 0x3F | 0x80, b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}
