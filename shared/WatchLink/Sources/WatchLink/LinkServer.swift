import CryptoKit
import Foundation
import Network

/// Where the Mac keeps its paired phones: the Keychain, or memory in tests.
public protocol PhoneStore: Sendable {
    func load() throws -> [PairedPhone]
    func save(_ phones: [PairedPhone]) throws
}

/// One connected phone, already checked.
public final class LinkPeer: Sendable, Identifiable {
    public let id = UUID()
    public let phone: String
    private let channel: LinkChannel
    private let events: AsyncStream<LinkEvent>.Continuation
    private let writer: Task<Void, Never>

    init(phone: String, channel: LinkChannel) {
        self.phone = phone
        self.channel = channel
        let (stream, continuation) = AsyncStream.makeStream(of: LinkEvent.self, bufferingPolicy: .bufferingOldest(500))
        events = continuation
        // One at a time, so they arrive in order.
        writer = Task {
            for await event in stream {
                do { try await channel.send(event) } catch { break }
            }
            channel.close()
        }
    }

    /// A phone that stops reading is let go rather than given half a story.
    public func send(_ event: LinkEvent) {
        if case .dropped = events.yield(event) { close() }
    }

    public func close() {
        events.finish()
        channel.close()
    }

    /// Says why, then hangs up. Not waiting for a phone that doesn't listen.
    func dismiss() {
        events.yield(.removed)
        events.finish()
        Task { [channel] in
            try? await Task.sleep(for: .seconds(1))
            channel.close()
        }
    }
}

/// The Mac's end. While it is stopped nothing listens.
public actor LinkServer {
    public enum Status: Equatable, Sendable {
        case off, starting, on
        case failed(String)
    }

    public struct Handler: Sendable {
        public var connected: @Sendable (LinkPeer) async -> Void
        public var request: @Sendable (LinkPeer, LinkRequest) async -> Void
        public var disconnected: @Sendable (LinkPeer) async -> Void
        /// The status, the phones or the pairing code changed.
        public var changed: @Sendable () async -> Void
        public init(connected: @escaping @Sendable (LinkPeer) async -> Void = { _ in },
                    request: @escaping @Sendable (LinkPeer, LinkRequest) async -> Void = { _, _ in },
                    disconnected: @escaping @Sendable (LinkPeer) async -> Void = { _ in },
                    changed: @escaping @Sendable () async -> Void = {}) {
            self.connected = connected; self.request = request; self.disconnected = disconnected; self.changed = changed
        }
    }

    public private(set) var status = Status.off
    public private(set) var phones: [PairedPhone] = []
    public private(set) var code: PairingCode?
    public var connectedPhones: Set<String> { Set(peers.values.map(\.phone)) }

    private let macID: String
    private let macName: String
    private let port: UInt16
    private let store: any PhoneStore
    private let handler: Handler
    private let advertises: Bool
    /// Tests stay on this machine.
    private let addresses: @Sendable () -> [String]
    private let now: @Sendable () -> Date

    private var listener: NWListener?
    private var pairing: NWListener?
    private var codeEnds: Task<Void, Never>?
    private var peers: [UUID: LinkPeer] = [:]
    /// Connections that haven't said who they are.
    private var strangers = 0
    private var isRunning = false
    private var tries = 0

    public init(macID: String, macName: String, port: UInt16, store: any PhoneStore, handler: Handler, advertises: Bool = true,
                addresses: @escaping @Sendable () -> [String] = { LinkAddress.reachable() },
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.macID = macID; self.macName = macName; self.port = port; self.store = store; self.handler = handler
        self.advertises = advertises; self.addresses = addresses; self.now = now
    }

    // MARK: - On and off

    public func start() async {
        guard !isRunning else { return }
        isRunning = true
        do {
            phones = try store.load()
        } catch {
            isRunning = false
            await set(.failed("The Keychain didn’t give access to the paired phones."))
            return
        }
        await listen()
    }

    public func stop() async {
        isRunning = false
        listener?.cancel()
        listener = nil
        endPairing()
        for peer in peers.values { peer.close() }
        await set(.off)
    }

    private func set(_ new: Status) async {
        status = new
        await handler.changed()
    }

    /// The accepted keys are part of the listener, so a change of phones needs a
    /// new one. With no phones there is nobody to listen for.
    private func listen() async {
        listener?.stateUpdateHandler = nil
        listener?.cancel()
        listener = nil
        guard isRunning else { return }
        guard !phones.isEmpty else { return await set(.on) }
        await set(.starting)
        let parameters = LinkSecurity.parameters(phones.map { (Data($0.id.utf8), $0.key) })
        parameters.allowLocalEndpointReuse = true
        guard let new = try? NWListener(using: parameters, on: NWEndpoint.Port(rawValue: port)!) else {
            return await set(.failed("Port \(port) could not be opened."))
        }
        // The name says nothing about whose Mac this is.
        if advertises { new.service = .init(name: macID, type: LinkClient.serviceType) }
        new.newConnectionHandler = { [weak self] connection in Task { await self?.greet(connection) } }
        new.stateUpdateHandler = { [weak self, weak new] state in
            Task { if let self, let new { await self.listener(new, is: state) } }
        }
        listener = new
        new.start(queue: .global(qos: .userInitiated))
        // Until it is open, or has failed for good.
        for _ in 0..<100 where status == .starting && isRunning { try? await Task.sleep(for: .milliseconds(50)) }
    }

    private func listener(_ which: NWListener, is state: NWListener.State) async {
        guard which === listener else { return }
        switch state {
        case .ready:
            tries = 0
            await set(.on)
        case .failed, .waiting:
            // The port may still be closing after a restart.
            tries += 1
            guard tries < 6 else {
                which.cancel()
                return await set(.failed("Port \(port) is in use, or macOS didn’t allow local network access."))
            }
            try? await Task.sleep(for: .milliseconds(300 * tries))
            if which === listener { Task { await listen() } }
        default: break
        }
    }

    // MARK: - Paired phones

    private func greet(_ connection: NWConnection) async {
        guard isRunning, strangers < 8, LinkAddress.isAllowed(connection.endpoint) else { return connection.cancel() }
        strangers += 1
        let channel = LinkChannel(connection)
        let phone = try? await check(channel)
        strangers -= 1
        guard let phone, isRunning, phones.contains(where: { $0.id == phone }) else { return channel.close() }

        let peer = LinkPeer(phone: phone, channel: channel)
        peers[peer.id] = peer
        await handler.connected(peer)
        await handler.changed()
        // A phone that was removed is not listened to, even mid-sentence.
        while let request = try? await channel.receive(LinkRequest.self), peers[peer.id] != nil {
            await handler.request(peer, request)
        }
        peers[peer.id] = nil
        peer.close()
        await handler.disconnected(peer)
        await handler.changed()
    }

    private func check(_ channel: LinkChannel) async throws -> String {
        try await channel.start(timeout: 10)
        return try await channel.within(10) {
            let nonce = LinkSecurity.random()
            try await channel.send(Challenge(version: LinkVersion.current, nonce: nonce))
            let hello = try await channel.receive(Hello.self, longest: LinkChannel.longestGreeting)
            guard let phone = phones.first(where: { $0.id == hello.phoneID }),
                  LinkSecurity.isProof(hello.proof, phone.key, "phone", nonce, hello.nonce) else { throw LinkError.notPaired }
            try await channel.send(Welcome(proof: LinkSecurity.proof(phone.key, "mac", hello.nonce, nonce)))
            return phone.id
        }
    }

    /// Takes the key away and hangs up at once.
    public func remove(_ id: String) async throws {
        let left = phones.filter { $0.id != id }
        try store.save(left)
        phones = left
        for (key, peer) in peers where peer.phone == id {
            peers[key] = nil
            peer.dismiss()
        }
        await listen()
    }

    // MARK: - Pairing

    /// A new code. Any earlier one stops working.
    public func beginPairing() async throws -> PairingCode {
        guard isRunning else { throw LinkError.closed }
        endPairing()
        let secret = LinkSecurity.random()
        let new = try NWListener(using: LinkSecurity.parameters([(LinkSecurity.pairingIdentity, secret)]))
        new.newConnectionHandler = { [weak self] connection in Task { await self?.pair(connection, secret: secret) } }
        pairing = new
        let opened = AsyncStream<Bool> { continuation in
            new.stateUpdateHandler = { state in
                switch state {
                case .ready: continuation.yield(true)
                case .failed, .cancelled, .waiting: continuation.yield(false)
                default: break
                }
            }
        }
        new.start(queue: .global(qos: .userInitiated))
        guard await opened.first(where: { _ in true }) == true, let open = new.port?.rawValue, pairing === new else {
            new.cancel()
            throw LinkError.unreachable
        }
        let made = PairingCode(secret: secret, macID: macID, macName: macName, addresses: addresses(), pairingPort: open, port: port,
                               expires: now().addingTimeInterval(PairingCode.lifetime))
        code = made
        codeEnds = Task { [weak self] in
            try? await Task.sleep(for: .seconds(PairingCode.lifetime))
            if !Task.isCancelled { await self?.expire(made) }
        }
        await handler.changed()
        return made
    }

    /// A phone that was paired some other way than with the code.
    func add(name: String, key: Data) async throws -> (phoneID: String, macID: String, macName: String, addresses: [String], port: UInt16) {
        guard isRunning else { throw LinkError.closed }
        endPairing()
        let phone = PairedPhone(id: UUID().uuidString, name: name, key: key, addedAt: now())
        try store.save(phones + [phone])
        phones.append(phone)
        await listen()
        return (phone.id, macID, macName, addresses(), port)
    }

    public func cancelPairing() async {
        endPairing()
        await handler.changed()
    }

    private func expire(_ old: PairingCode) async {
        if code == old { await cancelPairing() }
    }

    private func endPairing() {
        codeEnds?.cancel()
        codeEnds = nil
        pairing?.cancel()
        pairing = nil
        code = nil
    }

    private func pair(_ connection: NWConnection, secret: Data) async {
        guard strangers < 8, LinkAddress.isAllowed(connection.endpoint) else { return connection.cancel() }
        strangers += 1
        defer { strangers -= 1 }
        let channel = LinkChannel(connection)
        defer { channel.close() }
        do {
            try await channel.start(timeout: 10)
            try await channel.within(15) {
                let request = try await channel.receive(PairRequest.self, longest: LinkChannel.longestGreeting)
                // The first phone to get this far uses the code up.
                guard let code, code.secret == secret, now() < code.expires else { throw LinkError.codeExpired }
                endPairing()
                let own = Curve25519.KeyAgreement.PrivateKey()
                let id = UUID().uuidString
                try await channel.send(PairOffer(version: LinkVersion.current, phoneID: id, publicKey: own.publicKey.rawRepresentation))
                guard request.version == LinkVersion.current else { throw LinkError.otherVersion(request.version) }
                let key = try LinkSecurity.phoneKey(own: own, other: request.publicKey, secret: secret)
                let confirm = try await channel.receive(PairConfirm.self, longest: LinkChannel.longestGreeting)
                guard isRunning, LinkSecurity.isProof(confirm.proof, key, "phone", Data(id.utf8), secret) else { throw LinkError.notPaired }
                let all = phones + [PairedPhone(id: id, name: String(request.name.prefix(60)), key: key, addedAt: now())]
                try store.save(all)
                phones = all
                // Ready for the phone before it is told that it may connect.
                await listen()
                try await channel.send(PairConfirm(proof: LinkSecurity.proof(key, "mac", Data(id.utf8), secret)))
            }
        } catch {}
        await handler.changed()
    }
}
