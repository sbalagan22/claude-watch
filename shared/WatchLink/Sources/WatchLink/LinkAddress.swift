import Darwin
import Foundation
import Network

/// Who may knock. The Mac only talks to its own network and to Tailscale, so a
/// Mac with a public address is still closed to the internet.
public enum LinkAddress {
    public struct Local: Equatable, Sendable {
        public var bytes: [UInt8]
        public var mask: [UInt8]
        public var text: String
    }

    /// 100.64.0.0/10 is what Tailscale gives every device.
    public static func isTailscale(_ address: [UInt8]) -> Bool {
        address.count == 4 ? address[0] == 100 && address[1] & 0xC0 == 64
            : address.starts(with: [0xFD, 0x7A, 0x11, 0x5C, 0xA1, 0xE0])
    }

    static func isPrivate(_ address: [UInt8]) -> Bool {
        if address.count == 4 {
            return switch (address[0], address[1]) {
            case (10, _), (127, _), (192, 168), (169, 254): true
            case (172, 16...31): true
            default: isTailscale(address)
            }
        }
        // Loopback, link-local and unique local.
        return address == Array(repeating: 0, count: 15) + [1]
            || (address[0] == 0xFE && address[1] & 0xC0 == 0x80) || address[0] & 0xFE == 0xFC
    }

    /// Homes often have public IPv6 addresses, so for those the test is whether
    /// both are on the same network.
    static func isAllowed(_ address: [UInt8], locals: [Local]) -> Bool {
        if isPrivate(address) { return true }
        return locals.contains { local in
            guard address.count == 16, local.bytes.count == 16, local.mask.contains(where: { $0 != 0 }) else { return false }
            return zip(zip(local.bytes, address), local.mask).allSatisfy { $0.0 & $1 == $0.1 & $1 }
        }
    }

    static func isAllowed(_ endpoint: NWEndpoint) -> Bool {
        guard case .hostPort(let host, _) = endpoint else { return false }
        let bytes: [UInt8]
        switch host {
        case .ipv4(let address): bytes = [UInt8](address.rawValue)
        case .ipv6(let address): bytes = address.asIPv4.map { [UInt8]($0.rawValue) } ?? [UInt8](address.rawValue)
        default: return false
        }
        return isAllowed(bytes, locals: locals())
    }

    /// This device's addresses.
    public static func locals() -> [Local] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        return sequence(first: first, next: { $0?.pointee.ifa_next }).compactMap { entry in
            guard let entry = entry?.pointee, entry.ifa_flags & UInt32(IFF_UP) != 0, entry.ifa_flags & UInt32(IFF_LOOPBACK) == 0,
                  let address = entry.ifa_addr, let mask = entry.ifa_netmask, let bytes = raw(address) else { return nil }
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
            // A netmask can leave out its family, so it is read as the address's.
            return Local(bytes: bytes, mask: raw(mask, family: Int32(address.pointee.sa_family)) ?? [], text: String(cString: text))
        }
    }

    /// What goes in the QR code: IPv4 on this network, then Tailscale.
    public static func reachable() -> [String] {
        let four = locals().filter { $0.bytes.count == 4 && isPrivate($0.bytes) && $0.bytes[0] != 169 }
        return (four.filter { !isTailscale($0.bytes) } + four.filter { isTailscale($0.bytes) }).map(\.text)
    }

    private static func raw(_ address: UnsafePointer<sockaddr>, family: Int32? = nil) -> [UInt8]? {
        switch family ?? Int32(address.pointee.sa_family) {
        case AF_INET:
            return address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { withUnsafeBytes(of: $0.pointee.sin_addr) { Array($0) } }
        case AF_INET6:
            return address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { withUnsafeBytes(of: $0.pointee.sin6_addr) { Array($0) } }
        default: return nil
        }
    }
}
