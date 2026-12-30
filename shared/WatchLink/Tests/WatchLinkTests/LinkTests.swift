import CryptoKit
import Foundation
import Network
import Testing
@testable import WatchLink

final class MemoryStore: PhoneStore, @unchecked Sendable {
    // @unchecked Sendable: guarded by `lock`.
    private let lock = NSLock()
    private var phones: [PairedPhone] = []
    func load() throws -> [PairedPhone] { lock.withLock { phones } }
    func save(_ new: [PairedPhone]) throws { lock.withLock { phones = new } }
}

actor Log {
    var requests: [LinkRequest] = []
    var peers: [LinkPeer] = []
    var gone = 0
    func add(_ request: LinkRequest) { requests.append(request) }
    func add(_ peer: LinkPeer) { peers.append(peer) }
    func leave() { gone += 1 }
}

final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var offset: TimeInterval = 0
    var now: Date { lock.withLock { Date().addingTimeInterval(offset) } }
    func skip(_ seconds: TimeInterval) { lock.withLock { offset += seconds } }
}

struct Rig {
    let server: LinkServer
    let log = Log()
    let store = MemoryStore()
    let clock = Clock()

    init() {
        let log = log, clock = clock
        server = LinkServer(macID: "mac-1", macName: "Test Mac", port: UInt16.random(in: 40000...60000), store: store,
                            handler: .init(connected: { await log.add($0) }, request: { peer, request in
                                await log.add(request)
                                if case .openChat(let id) = request { peer.send(.chatOpened(ChatPage(sessionID: id, items: [], results: [], earlier: nil))) }
                            }, disconnected: { _ in await log.leave() }),
                            advertises: false, addresses: { ["127.0.0.1"] }, now: { clock.now })
    }

    func pair(_ name: String = "Phone") async throws -> PairedMac {
        try await PairedMac.pair(with: server.beginPairing(), phoneName: name)
    }
    func connect(_ mac: PairedMac) async throws -> LinkClient { try await .connect(to: mac, usesBonjour: false) }
}

func eventually(_ what: Comment, _ check: () async -> Bool) async throws {
    for _ in 0..<100 {
        if await check() { return }
        try await Task.sleep(for: .milliseconds(50))
    }
    Issue.record(what)
}

@Suite(.serialized) struct LinkTests {
    @Test func pairsConnectsAndTalks() async throws {
        let rig = Rig()
        await rig.server.start()
        let mac = try await rig.pair("My phone")
        #expect(mac.name == "Test Mac")
        #expect(await rig.server.phones.map(\.name) == ["My phone"])
        #expect(try rig.store.load().first?.key == mac.key)
        #expect(await rig.server.code == nil)

        let client = try await rig.connect(mac)
        try await client.send(.openChat(sessionID: "s"))
        #expect(try await client.receive() == .chatOpened(ChatPage(sessionID: "s", items: [], results: [], earlier: nil)))
        #expect(await rig.log.requests == [.openChat(sessionID: "s")])
        await rig.server.stop()
    }

    @Test func eachPhoneHasItsOwnKey() async throws {
        let rig = Rig()
        await rig.server.start()
        let one = try await rig.pair("One"), two = try await rig.pair("Two")
        #expect(one.key != two.key)
        let a = try await rig.connect(one), b = try await rig.connect(two)
        try await eventually("both are connected") { await rig.server.connectedPhones == [one.phoneID, two.phoneID] }
        // One phone's key does not open another's name.
        var mixed = one
        mixed.phoneID = two.phoneID
        await #expect(throws: LinkError.self) { try await rig.connect(mixed) }
        a.close(); b.close()
        await rig.server.stop()
    }

    @Test func aCodeWorksOnceAndNotForLong() async throws {
        let rig = Rig()
        await rig.server.start()
        let used = try await rig.server.beginPairing()
        _ = try await PairedMac.pair(with: used, phoneName: "One")
        await #expect(throws: LinkError.self) { try await PairedMac.pair(with: used, phoneName: "Two") }

        let old = try await rig.server.beginPairing()
        rig.clock.skip(PairingCode.lifetime + 1)
        // Also when the phone's clock is behind.
        await #expect(throws: LinkError.self) { try await PairedMac.pair(with: old, phoneName: "Late") }
        await #expect(throws: LinkError.codeExpired) { try await PairedMac.pair(with: old, phoneName: "Late", now: rig.clock.now) }

        let replaced = try await rig.server.beginPairing()
        _ = try await rig.server.beginPairing()
        await #expect(throws: LinkError.self) { try await PairedMac.pair(with: replaced, phoneName: "Old code") }
        #expect(await rig.server.phones.count == 1)
        await rig.server.stop()
    }

    @Test func aWrongSecretGetsNothing() async throws {
        let rig = Rig()
        await rig.server.start()
        var code = try await rig.server.beginPairing()
        code.secret = LinkSecurity.random()
        await #expect(throws: LinkError.self) { try await PairedMac.pair(with: code, phoneName: "Guess") }
        #expect(await rig.server.phones.isEmpty)
        // A wrong guess does not use up the code for the right phone.
        #expect(await rig.server.code != nil)
        await rig.server.stop()
    }

    @Test func aWrongKeyIsRejectedOnBothSides() async throws {
        let rig = Rig()
        await rig.server.start()
        var mac = try await rig.pair()
        mac.key = LinkSecurity.random()
        await #expect(throws: LinkError.self) { try await rig.connect(mac) }
        #expect(await rig.log.peers.isEmpty)
        await rig.server.stop()
    }

    @Test func removingAPhoneHangsUpAtOnceAndLeavesTheOthers() async throws {
        let rig = Rig()
        await rig.server.start()
        let one = try await rig.pair("One"), two = try await rig.pair("Two")
        let removed = try await rig.connect(one), kept = try await rig.connect(two)
        try await eventually("both are connected") { await rig.server.connectedPhones.count == 2 }
        try await rig.server.remove(one.phoneID)
        #expect(try await removed.receive() == .removed)
        await #expect(throws: LinkError.closed) { _ = try await removed.receive() }
        await #expect(throws: LinkError.self) { try await rig.connect(one) }
        #expect(try rig.store.load().map(\.name) == ["Two"])
        try await kept.send(.openChat(sessionID: "still here"))
        _ = try await kept.receive()
        await rig.server.stop()
    }

    @Test func nothingListensWhileOff() async throws {
        let rig = Rig()
        await rig.server.start()
        let mac = try await rig.pair()
        let client = try await rig.connect(mac)
        await rig.server.stop()
        await #expect(throws: LinkError.closed) { _ = try await client.receive() }
        await #expect(throws: LinkError.self) { try await rig.connect(mac) }
        await #expect(throws: LinkError.self) { _ = try await rig.server.beginPairing() }
        // And it comes back with the same phones.
        await rig.server.start()
        try await eventually("it listens again") { await rig.server.status == .on }
        _ = try await rig.connect(mac)
        await rig.server.stop()
    }

    @Test func aDroppedConnectionIsNoticedAndCanComeBack() async throws {
        let rig = Rig()
        await rig.server.start()
        let mac = try await rig.pair()
        try await rig.connect(mac).close()
        try await eventually("the Mac noticed") { await rig.log.gone == 1 }
        let again = try await rig.connect(mac)
        try await again.send(.closeChat)
        try await eventually("it talks again") { await rig.log.requests == [.closeChat] }
        await rig.server.stop()
    }

    /// An old greeting is worth nothing: its proof is for another random value.
    @Test func anOldGreetingIsRejected() async throws {
        let key = LinkSecurity.random(), nonce = LinkSecurity.random(), old = LinkSecurity.random()
        let proof = LinkSecurity.proof(key, "phone", old, nonce)
        #expect(LinkSecurity.isProof(proof, key, "phone", old, nonce))
        #expect(!LinkSecurity.isProof(proof, key, "phone", LinkSecurity.random(), nonce))
        // Nor can the Mac's half be played back as the phone's.
        #expect(!LinkSecurity.isProof(LinkSecurity.proof(key, "mac", old, nonce), key, "phone", old, nonce))
    }

    @Test func onlyNearbyAddressesMayConnect() {
        let v6 = LinkAddress.Local(bytes: [0x20, 0x01, 0x0D, 0xB8] + Array(repeating: 1, count: 12),
                                   mask: Array(repeating: 0xFF, count: 8) + Array(repeating: 0, count: 8), text: "")
        for good in [[192, 168, 1, 5], [10, 0, 0, 1], [172, 20, 0, 1], [100, 101, 2, 3], [127, 0, 0, 1]] as [[UInt8]] {
            #expect(LinkAddress.isAllowed(good, locals: []))
        }
        for bad in [[8, 8, 8, 8], [172, 32, 0, 1], [100, 128, 0, 1], [0x20, 0x01, 0x0D, 0xB9] + Array(repeating: 1, count: 12)] as [[UInt8]] {
            #expect(!LinkAddress.isAllowed(bad, locals: [v6]))
        }
        #expect(LinkAddress.isAllowed(v6.bytes.dropLast() + [9], locals: [v6]))
    }

    @Test func codesSurviveTheQRCode() throws {
        let code = PairingCode(secret: LinkSecurity.random(), macID: "m", macName: "Sük’s Mac", addresses: ["10.0.0.2", "100.64.0.9"],
                               pairingPort: 5, port: 6, expires: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(try PairingCode(text: code.text) == code)
        #expect(try PairingCode(text: "https://example.com") == nil)
        #expect(try PairingCode(text: "claudewatch://pair/nonsense") == nil)
    }
}

@Suite struct LedgerTests {
    @Test func aRepeatedMessageIsNotSentAgain() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let ledger = MessageLedger(file: file), id = UUID()
        #expect(try await ledger.claim(id) == nil)
        #expect(try await ledger.claim(id) == .sent)
        await ledger.set(id, .received)
        // Also after the Mac app was opened again.
        #expect(try await MessageLedger(file: file).claim(id) == .received)
        await ledger.release(id)
        #expect(try await ledger.claim(id) == nil)
    }

    @Test func nothingGoesOutWhenItCannotBeWrittenDown() async {
        let ledger = MessageLedger(file: URL(filePath: "/nowhere/at/all"))
        await #expect(throws: (any Error).self) { _ = try await ledger.claim(UUID()) }
    }
}

@Suite struct ChatLogTests {
    private func page(_ ids: [String], earlier: UInt64? = nil) -> ChatPage {
        ChatPage(sessionID: "s", items: ids.map { ChatItem(id: $0, date: .distantPast, content: .claude($0)) }, results: [], earlier: earlier)
    }

    @Test func piecesJoinWithoutRepeatsOrGaps() {
        var log = ChatLog()
        log.open(page(["c", "d"], earlier: 50))
        log.prepend(page(["a", "b", "c"], earlier: nil))
        log.append(page(["d", "e"]))
        #expect(log.items.map(\.id) == ["a", "b", "c", "d", "e"])
        #expect(log.earlier == nil)
        // Reconnected with some overlap: what was loaded stays.
        log.open(page(["e", "f"], earlier: 90))
        #expect(log.items.map(\.id) == ["a", "b", "c", "d", "e", "f"])
        // Away too long: start over rather than hide a gap.
        log.open(page(["x"], earlier: 200))
        #expect(log.items.map(\.id) == ["x"])
        #expect(log.earlier == 200)
    }
}

@Suite struct MarkdownTests {
    @Test func blocks() {
        let text = "# Title\nHello\nthere\n\n- one\n  - [x] two\n1. three\n\n```swift\nlet a = \"|\"\n\n# not a title\n```\n> quoted\n\n| A | B |\n|---|:-:|\n| 1 | a\\|b |\n\n---"
        #expect(Markdown.blocks(text) == [
            .heading(1, "Title"), .paragraph("Hello\nthere"), .item(indent: 0, marker: "•", "one"), .item(indent: 1, marker: "☑", "two"),
            .item(indent: 0, marker: "1.", "three"), .code(language: "swift", "let a = \"|\"\n\n# not a title"), .quote("quoted"),
            .table(header: ["A", "B"], rows: [["1", "a|b"]]), .rule,
        ])
        // Still being written.
        #expect(Markdown.blocks("```\nhalf") == [.code(language: "", "half")])
        #expect(Markdown.spoken("**Done** with `x`\n```\ncode\n```") == "Done with x\nSome code.")
    }
}

@Suite struct AlertTests {
    private func state(_ state: SessionState, asks: [LinkAsk] = [], reached: LinkLimits.Window? = nil) -> LinkState {
        LinkState(sessions: [LinkSession(id: "s", name: "Chat", project: "p", state: state, stateText: "", source: .terminal, sourceName: "Terminal", updatedAt: .distantPast)],
                  asks: asks, questions: [], limits: LinkLimits(fiveHour: nil, weekly: nil, reached: reached), tokensToday: nil, costToday: nil,
                  macAlerts: .init(needsYou: true, done: true, failed: true, limit: true))
    }

    @Test func onlyNewsIsReported() {
        func kinds(_ old: LinkState?, _ new: LinkState) -> [LinkAlert.Kind] { LinkAlert.changes(from: old, to: new).map(\.kind) }
        let ask = LinkAsk(id: "1", sessionID: "s", title: "", summary: "$ secret", receivedAt: .distantPast, isRisky: false)
        #expect(kinds(nil, state(.needsYou)) == [])
        #expect(kinds(state(.working), state(.done)) == [.done])
        #expect(kinds(state(.done), state(.done)) == [])
        #expect(kinds(state(.working), state(.needsYou, asks: [ask])) == [.needsYou])
        #expect(kinds(state(.needsYou, asks: [ask]), state(.needsYou, asks: [ask])) == [])
        #expect(kinds(state(.needsYou), state(.needsYou, asks: [ask])) == [.needsYou])
        #expect(kinds(state(.working), state(.working, reached: .weekly)) == [.limit])
        let alert = LinkAlert.changes(from: state(.working), to: state(.needsYou, asks: [ask]))[0]
        #expect(!(alert.title + alert.subtitle + alert.body).contains("secret"))
        #expect(alert.title == "Claude Watch · Needs you" && alert.subtitle == "Chat" && alert.body == "Waiting for your permission")
    }
}

@Suite struct NudgeTests {
    @Test func onlyThePhoneItIsForCanReadIt() {
        let key = LinkSecurity.random(), now = Date()
        for kind in LinkAlert.Kind.allCases + [nil] {
            #expect(LinkNudge(LinkNudge(kind: kind, date: now).sealed(for: key)!, key: key)?.kind == kind)
        }
        let sealed = LinkNudge(kind: .done, date: now).sealed(for: key)!
        #expect(LinkNudge(sealed, key: LinkSecurity.random()) == nil)
        #expect(LinkNudge(Data([1, 2, 3]), key: key) == nil)
        #expect(LinkNudge(sealed, key: key, now: now.addingTimeInterval(3600)) == nil)
        #expect(LinkNudge.channel(phoneID: "a") != LinkNudge.channel(phoneID: "b"))
    }
}

@Suite struct NearbyTests {
    private func meet(_ phone: inout NearbyPhone) throws -> (NearbyMac, String) {
        var mac = try NearbyMac(phone.hello, macName: "Mac")
        let (digits, name, reply) = try phone.answer(mac.offer)
        #expect(name == "Mac")
        try mac.receive(reply)
        return (mac, digits)
    }

    @Test func bothShowTheSameDigitsAndNothingIsGivenBeforeTheyAreConfirmed() async throws {
        var phone = NearbyPhone(name: "Phone")
        var (mac, digits) = try meet(&phone)
        #expect(mac.digits == digits && digits.count == 7)
        #expect(throws: LinkError.self) { try mac.receive(.confirm(proof: Data(count: 32))) }
        let server = LinkServer(macID: "m", macName: "Mac", port: .random(in: 40000...60000), store: Phones(), handler: .init(), advertises: false,
                                addresses: { ["127.0.0.1"] })
        await server.start()
        await #expect(throws: LinkError.self) { _ = try await server.admit(mac) }
        try mac.receive(phone.confirm())
        guard case .grant(let sealed) = try await server.admit(mac) else { return #expect(Bool(false)) }
        #expect(throws: (any Error).self) { try NearbyPhone(name: "Other").open(sealed) }
        // The pairing works.
        let client = try await LinkClient.connect(to: phone.open(sealed), usesBonjour: false)
        client.close()
        await server.stop()
    }

    @Test func someoneInBetweenGetsOtherDigitsOrIsCaught() throws {
        var phone = NearbyPhone(name: "Phone"), attacker = NearbyPhone(name: "Phone")
        let real = try NearbyMac(phone.hello, macName: "Mac")
        let fake = try NearbyMac(phone.hello, macName: "Mac")
        let (_, _, reveal) = try attacker.answer(real.offer)
        // Another key than the one promised.
        var caught = real
        #expect(throws: LinkError.self) { try caught.receive(reveal) }
        // Two exchanges, one with each side.
        var second = NearbyPhone(name: "Phone")
        var (toMac, _) = try meet(&second)
        let seen = try phone.answer(fake.offer).digits
        #expect(toMac.digits != seen)
        #expect(throws: LinkError.self) { try toMac.receive(phone.confirm()) }
        #expect(throws: LinkError.self) { try phone.answer(real.offer) }
    }

    @Test func piecesMakeTheMessageAgain() throws {
        let hello = NearbyPhone(name: "Phone").hello
        var pieces = NearbyPieces(), whole: NearbyMessage?
        for piece in NearbyPieces.split(hello, size: 20) { #expect(piece.count <= 20); whole = try pieces.add(piece) }
        #expect(whole == hello)
    }
}

private final class Phones: PhoneStore, @unchecked Sendable {
    // @unchecked Sendable: only the server's actor uses it.
    private var phones: [PairedPhone] = []
    func load() throws -> [PairedPhone] { phones }
    func save(_ new: [PairedPhone]) throws { phones = new }
}
