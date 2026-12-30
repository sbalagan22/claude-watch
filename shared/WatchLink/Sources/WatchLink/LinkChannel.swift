import Foundation
import Network
import os

public enum LinkError: Error, Equatable, Sendable {
    /// Not there: asleep, offline or on another network.
    case unreachable
    /// The other side doesn't have our key.
    case notPaired
    case closed
    /// The two apps don't speak the same version.
    case otherVersion(Int)
    case codeExpired
    case badMessage
}

/// Whole messages over one encrypted connection: a length, then JSON.
/// Messages are numbered, so one that is repeated or missing ends it.
final class LinkChannel: Sendable {
    /// Room for a request of 4 MB, the largest the Mac app accepts.
    static let longest = 24 << 20
    /// Before the other side has shown who it is.
    static let longestGreeting = 4096

    private struct Numbered<Body: Codable>: Codable { var n: Int; var m: Body }

    let connection: NWConnection
    private let queue: DispatchQueue
    private let counts = OSAllocatedUnfairLock(initialState: (sent: 0, received: 0))

    init(_ connection: NWConnection) {
        self.connection = connection
        queue = DispatchQueue(label: "claude-watch.link")
    }

    deinit { connection.cancel() }

    func close() { connection.cancel() }

    /// Finishes the TLS handshake.
    func start(timeout: Double) async throws {
        let once = OSAllocatedUnfairLock<CheckedContinuation<Void, any Error>?>(initialState: nil)
        @Sendable func finish(_ result: Result<Void, any Error>) {
            once.withLock { waiting in defer { waiting = nil }; return waiting }?.resume(with: result)
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                once.withLock { $0 = continuation }
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready: finish(.success(()))
                    case .failed(let error), .waiting(let error):
                        // Waiting is for a network to come back. A handshake that
                        // was turned down won't get better.
                        if case .tls = error { finish(.failure(LinkError.notPaired)) }
                        else if case .failed = state { finish(.failure(LinkError.unreachable)) }
                        // The device is there and nothing listens.
                        else if case .posix(.ECONNREFUSED) = error { finish(.failure(LinkError.unreachable)) }
                    case .cancelled: finish(.failure(LinkError.closed))
                    default: break
                    }
                }
                connection.start(queue: queue)
                queue.asyncAfter(deadline: .now() + timeout) { finish(.failure(LinkError.unreachable)) }
            }
        } onCancel: { connection.cancel() }
    }

    func send(_ message: some Codable & Sendable) async throws {
        let number = counts.withLock { $0.sent += 1; return $0.sent }
        let body = try JSONEncoder().encode(Numbered(n: number, m: message))
        guard body.count <= Self.longest else { throw LinkError.badMessage }
        var data = withUnsafeBytes(of: UInt32(body.count).bigEndian) { Data($0) }
        data.append(body)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                continuation.resume(with: error == nil ? .success(()) : .failure(LinkError.closed))
            })
        }
    }

    func receive<Message: Codable & Sendable>(_ type: Message.Type, longest: Int = LinkChannel.longest) async throws -> Message {
        let size = try await read(4).reduce(0) { $0 << 8 | Int($1) }
        guard size > 0, size <= longest else { throw LinkError.badMessage }
        let body = try await read(size)
        guard let message = try? JSONDecoder().decode(Numbered<Message>.self, from: body) else { throw LinkError.badMessage }
        let number = message.n
        let isNext = counts.withLock { counts in
            guard number == counts.received + 1 else { return false }
            counts.received += 1
            return true
        }
        guard isNext else { throw LinkError.badMessage }
        return message.m
    }

    private func read(_ count: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                if let data, data.count == count, error == nil { continuation.resume(returning: data) }
                else { continuation.resume(throwing: LinkError.closed) }
            }
        }
    }

    /// Ends the connection if `work` takes longer than this.
    func within<T: Sendable>(_ seconds: Double, isolation: isolated (any Actor)? = #isolation, _ work: () async throws -> T) async throws -> T {
        let timer = Task { try await Task.sleep(for: .seconds(seconds)); close() }
        defer { timer.cancel() }
        return try await work()
    }
}

// MARK: - Greetings

/// The Mac speaks first, with a random value that makes an old answer useless.
struct Challenge: Codable { var version: Int; var nonce: Data }
struct Hello: Codable { var version: Int; var phoneID: String; var nonce: Data; var proof: Data }
struct Welcome: Codable { var proof: Data }

struct PairRequest: Codable { var version: Int; var name: String; var publicKey: Data }
struct PairOffer: Codable { var version: Int; var phoneID: String; var publicKey: Data }
struct PairConfirm: Codable { var proof: Data }
