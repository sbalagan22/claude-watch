import Foundation
import Network

/// The phone's end of one connection.
public final class LinkClient: Sendable {
    public static let serviceType = "_claudewatch._tcp"

    private let channel: LinkChannel
    private init(_ channel: LinkChannel) { self.channel = channel }

    /// Looks for the Mac on this network and at its known addresses, and checks
    /// that it is the one we paired with while it checks us.
    public static func connect(to mac: PairedMac, usesBonjour: Bool = true) async throws -> LinkClient {
        var endpoints: [NWEndpoint] = usesBonjour ? [.service(name: mac.id, type: serviceType, domain: "local.", interface: nil)] : []
        guard let port = NWEndpoint.Port(rawValue: mac.port) else { throw LinkError.unreachable }
        endpoints += (mac.addresses + [mac.extraAddress].compactMap(\.self)).filter { !$0.isEmpty }
            .map { .hostPort(host: .init($0), port: port) }
        let channel = try await firstReady(endpoints) { LinkSecurity.parameters([(Data(mac.phoneID.utf8), mac.key)]) }
        do {
            try await channel.within(10) {
                let challenge = try await channel.receive(Challenge.self, longest: LinkChannel.longestGreeting)
                guard challenge.version == LinkVersion.current else { throw LinkError.otherVersion(challenge.version) }
                let nonce = LinkSecurity.random()
                try await channel.send(Hello(version: LinkVersion.current, phoneID: mac.phoneID, nonce: nonce,
                                             proof: LinkSecurity.proof(mac.key, "phone", challenge.nonce, nonce)))
                let welcome = try await channel.receive(Welcome.self, longest: LinkChannel.longestGreeting)
                guard LinkSecurity.isProof(welcome.proof, mac.key, "mac", nonce, challenge.nonce) else { throw LinkError.notPaired }
            }
        } catch {
            channel.close()
            throw error
        }
        return LinkClient(channel)
    }

    /// Tries them all, each a little after the one before, and keeps the first
    /// that answers with the right key.
    static func firstReady(_ endpoints: [NWEndpoint], parameters: @escaping @Sendable () -> NWParameters) async throws -> LinkChannel {
        try await withThrowingTaskGroup(of: LinkChannel.self) { group in
            for (index, endpoint) in endpoints.enumerated() {
                group.addTask {
                    try await Task.sleep(for: .milliseconds(40 * index))
                    let channel = LinkChannel(NWConnection(to: endpoint, using: parameters()))
                    do { try await channel.start(timeout: 8) } catch { channel.close(); throw error }
                    return channel
                }
            }
            var failure = LinkError.unreachable
            while let result = await group.nextResult() {
                switch result {
                case .success(let channel):
                    group.cancelAll()
                    return channel
                case .failure(let error):
                    // A Mac that turned us down says more than one that isn't there.
                    if error as? LinkError == .notPaired { failure = .notPaired }
                }
            }
            throw failure
        }
    }

    public func send(_ request: LinkRequest) async throws { try await channel.send(request) }
    public func receive() async throws -> LinkEvent { try await channel.receive(LinkEvent.self) }
    public func close() { channel.close() }
}
