import Network
import Observation
import UIKit
import WatchLink

/// Everything the screens show, and the one connection to the Mac behind it.
@MainActor
@Observable
final class PhoneModel {
    enum Phase: Equatable {
        case notPaired
        /// The first try, or the one after a drop.
        case connecting
        case connected
        case offline(Reason)
    }
    enum Reason: Equatable {
        case unreachable
        /// The Mac doesn't know this phone's key any more.
        case removed
        case otherVersion(Int)
    }

    private(set) var phase = Phase.notPaired
    /// Every paired Mac. One is shown at a time.
    private(set) var macs: [PairedMac] = []
    private(set) var mac: PairedMac?
    private(set) var state: LinkState?
    private(set) var lastSeen: Date?
    private(set) var chats: [String: ChatLog] = [:]
    private(set) var outbox: [Outgoing] = []
    private(set) var reviews: [String: LinkReview] = [:]
    /// What became of an answer, until its request is gone.
    private(set) var outcomes: [String: AnswerOutcome] = [:]
    private(set) var usage: [LinkRange: LinkUsage] = [:]
    /// Ranges the Mac has answered for, with or without figures.
    private(set) var askedUsage: Set<LinkRange> = []
    private(set) var isLoadingOlder = false
    private(set) var openChatID: String?
    var drafts: [String: String] = [:] { didSet { saveSoon() } }
    /// Where a tapped banner leads.
    var requestedSession: String?

    let alerts = LocalAlerts()
    let nudges = Nudges()
    let island = Island()
    let speaker = Speaker()

    @ObservationIgnored private var client: LinkClient?
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var checking: Task<Void, Never>?
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var recentChats: [String] = []
    @ObservationIgnored private var network: NWPathMonitor?
    @ObservationIgnored private var retryNow: AsyncStream<Void>.Continuation?
    @ObservationIgnored private var claimed: Set<String> = []

    var isConnected: Bool { phase == .connected }
    var sessions: [LinkSession] { state?.sessions ?? [] }
    func session(_ id: String) -> LinkSession? { sessions.first { $0.id == id } }

    init() {
        alerts.open = { [weak self] in self?.requestedSession = $0 }
        alerts.visibleSession = { [weak self] in UIApplication.shared.applicationState == .active ? self?.openChatID : nil }
        alerts.start()
        nudges.received = { [weak self] in self?.nudged($0) }
        macs = PairingVault.load()
        // Of the first version, which kept one Mac.
        ChatCache.clear("key")
        try? FileManager.default.removeItem(at: .applicationSupportDirectory.appending(path: "recent"))
        guard let last = macs.first(where: { $0.phoneID == UserDefaults.standard.string(forKey: "mac") }) ?? macs.first else { return }
        show(last)
    }

    // MARK: - Macs

    func pair(with code: PairingCode) async throws {
        let new = try await PairedMac.pair(with: code, phoneName: UIDevice.current.name)
        try adopt(new)
    }

    /// Goes on with a Mac that has just been paired. The others stay.
    func adopt(_ new: PairedMac) throws {
        let earlier = macs.filter { $0.id == new.id }
        let all = macs.filter { $0.id != new.id } + [new]
        guard PairingVault.save(all) else { throw LinkError.closed }
        leave()
        earlier.forEach { ChatCache.clear($0.phoneID) }
        macs = all
        show(new)
        connect()
    }

    /// Shows another paired Mac.
    func select(_ other: PairedMac) {
        guard other.phoneID != mac?.phoneID, macs.contains(where: { $0.phoneID == other.phoneID }) else { return }
        leave()
        show(other)
        connect()
    }

    /// Also takes its chats off the phone.
    func unpair() {
        guard let old = mac else { return }
        let left = macs.filter { $0.phoneID != old.phoneID }
        guard PairingVault.save(left) else { return }
        saving?.cancel()
        mac = nil
        leave()
        ChatCache.clear(old.phoneID)
        macs = left
        if let next = left.first {
            show(next)
            connect()
        } else {
            nudges.stop()
            phase = .notPaired
        }
    }

    func setExtraAddress(_ address: String) {
        guard var changed = mac else { return }
        let address = address.trimmingCharacters(in: .whitespaces)
        changed.extraAddress = address.isEmpty ? nil : address
        let all = macs.map { $0.phoneID == changed.phoneID ? changed : $0 }
        guard changed != mac, PairingVault.save(all) else { return }
        (mac, macs) = (changed, all)
        if !isConnected { reconnect() }
    }

    /// Keeps what is known of this Mac and clears the screen.
    private func leave() {
        saveNow()
        disconnect()
        forget()
    }

    private func show(_ new: PairedMac) {
        UserDefaults.standard.set(new.phoneID, forKey: "mac")
        mac = new
        phase = .connecting
        // At once: iOS may have started the app for a nudge.
        nudges.start(new)
        guard let cache = ChatCache.load(new.phoneID) else { return }
        (state, chats, outbox, drafts) = (cache.state, cache.chats, cache.outbox, cache.drafts)
        recentChats = Array(chats.keys)
    }

    func showIsland() {
        guard let state, let mac else { return }
        island.update(state, macName: mac.name, mayBegin: UIApplication.shared.applicationState != .background)
    }

    /// Commands are Claude Code's own and only run when typed on the Mac; sent
    /// from here Claude would get them as words.
    static func isCommand(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).wholeMatch(of: /\/[a-zA-Z][\w:.-]*(\s.*)?/.dotMatchesNewlines()) != nil
    }

    private func forget() {
        island.end()
        (state, chats, outbox, reviews, outcomes, usage, askedUsage, openChatID, lastSeen) = (nil, [:], [], [:], [:], [:], [], nil, nil)
        drafts = [:]
        saving?.cancel()
        recentChats = []
        speaker.stop()
        alerts.clearAll()
    }

    private func clearChats() {
        forget()
        if let mac { ChatCache.clear(mac.phoneID) }
    }

    // MARK: - Connection

    func connect() {
        guard let mac, running == nil else { return }
        nudges.start(mac)
        let (retries, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        retryNow = continuation
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { path in if path.status == .satisfied { continuation.yield() } }
        monitor.start(queue: .global(qos: .utility))
        network = monitor
        running = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled {
                guard let self, let mac = self.mac else { return }
                let wasConnected = await self.talk(to: mac)
                guard !Task.isCancelled, self.mac != nil else { return }
                failures = wasConnected ? 0 : failures + 1
                let pause = Double(min(15, 1 << min(failures, 4)))
                await withTaskGroup(of: Void.self) { group in
                    group.addTask { try? await Task.sleep(for: .seconds(pause)) }
                    group.addTask { for await _ in retries { return } }
                    await group.next()
                    group.cancelAll()
                }
            }
        }
    }

    func reconnect() {
        if running == nil { connect() } else { retryNow?.yield() }
    }

    func disconnect() {
        running?.cancel()
        running = nil
        network?.cancel()
        network = nil
        client?.close()
        client = nil
        isLoadingOlder = false
        if mac != nil { phase = .connecting }
    }

    /// One connection from start to end. Whether there was one.
    private func talk(to mac: PairedMac) async -> Bool {
        if phase == .connected { phase = .connecting }
        do {
            let client = try await LinkClient.connect(to: mac)
            guard !Task.isCancelled else { client.close(); return false }
            self.client = client
            phase = .connected
            resume()
            Task { if await alerts.isAllowed() == nil { _ = await alerts.ask() } }
            while true { try await handle(client.receive()) }
        } catch {
            guard !Task.isCancelled else { return false }
            client?.close()
            client = nil
            isLoadingOlder = false
            let wasConnected = phase == .connected
            switch error as? LinkError {
            case .notPaired:
                phase = .offline(.removed)
                clearChats()
            case .otherVersion(let version): phase = .offline(.otherVersion(version))
            // A drop shows as connecting until the next try fails too.
            default: phase = wasConnected ? .connecting : .offline(.unreachable)
            }
            return wasConnected
        }
    }

    private func resume() {
        if let openChatID { send(.openChat(sessionID: openChatID)) }
        // Whatever was on its way when the connection dropped: ask, don't resend.
        for item in outbox where item.status == .sending || item.status == .known(.sent) { send(.check(messageID: item.id)) }
        for ask in state?.asks ?? [] where outcomes[ask.id] != nil { outcomes[ask.id] = nil }
    }

    private func send(_ request: LinkRequest) {
        guard let client else { return }
        Task { do { try await client.send(request) } catch { client.close() } }
    }

    // MARK: - What the Mac says

    private func handle(_ event: LinkEvent) {
        switch event {
        case .state(let new):
            let news = LinkAlert.changes(from: state, to: new)
            state = new
            lastSeen = Date()
            showIsland()
            news.forEach(alerts.deliver)
            alerts.clearNeedsYou(except: Set(new.sessions.filter { $0.state == .needsYou }.map(\.id)))
            let waiting = Set(new.asks.map(\.id) + new.questions.map(\.id))
            reviews = reviews.filter { waiting.contains($0.key) }
            outcomes = outcomes.filter { waiting.contains($0.key) }
        case .chatOpened(let page):
            guard page.sessionID == openChatID else { return }
            isLoadingOlder = false
            chats[page.sessionID, default: ChatLog()].open(page)
            settle(page.sessionID)
        case .chatAdded(let page):
            chats[page.sessionID, default: ChatLog()].append(page)
            settle(page.sessionID)
            if PhoneSettings.shared.readsAloud, page.sessionID == openChatID {
                for item in page.items { if case .claude(let text) = item.content { speaker.say(text) } }
            }
        case .olderMessages(let page):
            isLoadingOlder = false
            chats[page.sessionID, default: ChatLog()].prepend(page)
        case .delivery(let id, let status):
            guard let index = outbox.firstIndex(where: { $0.id == id }) else { return }
            outbox[index].status = .known(status)
            settle(outbox[index].message.sessionID)
        case .review(let review):
            reviews[review.askID] = review
        case .answered(let id, let outcome):
            outcomes[id] = outcome
        case .removed:
            unpair()
            return
        case .usage(let range, let figures):
            usage[range] = figures
            askedUsage.insert(range)
        }
        saveSoon()
    }

    // MARK: - Chats

    func openChat(_ id: String) {
        openChatID = id
        recentChats.removeAll { $0 == id }
        recentChats.append(id)
        send(.openChat(sessionID: id))
    }

    func closeChat(_ id: String) {
        guard openChatID == id else { return }
        openChatID = nil
        isLoadingOlder = false
        speaker.stop()
        send(.closeChat)
    }

    func loadOlder(_ id: String) {
        guard isConnected, !isLoadingOlder, let before = chats[id]?.earlier else { return }
        isLoadingOlder = true
        send(.olderMessages(sessionID: id, before: before))
    }

    // MARK: - Messages

    /// Why nothing can be sent to this chat right now.
    func obstacle(_ id: String) -> String? {
        guard isConnected else { return "Your Mac isn’t connected. Your text stays here." }
        guard let session = session(id) else { return "This session has ended." }
        return session.cannotSend
    }

    func sendDraft(to id: String) {
        let text = (drafts[id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, obstacle(id) == nil, !Self.isCommand(text) else { return }
        let message = OutgoingMessage(sessionID: id, text: text)
        outbox.append(Outgoing(message: message, after: chats[id]?.items.last?.id))
        drafts[id] = nil
        // On disk before it goes out, so that it can be looked up after a crash.
        saveNow()
        send(.send(message))
    }

    /// Only for one that certainly did not arrive.
    func retry(_ item: Outgoing) {
        guard case .known(let status) = item.status, !status.mayHaveArrived, obstacle(item.message.sessionID) == nil,
              let index = outbox.firstIndex(where: { $0.id == item.id }) else { return }
        outbox[index].status = .sending
        outbox[index].after = chats[item.message.sessionID]?.items.last?.id
        saveNow()
        send(.send(item.message))
    }

    func edit(_ item: Outgoing) {
        let draft = drafts[item.message.sessionID] ?? ""
        drafts[item.message.sessionID] = draft.isEmpty ? item.message.text : item.message.text + "\n" + draft
        discard(item)
    }

    func discard(_ item: Outgoing) {
        outbox.removeAll { $0.id == item.id }
        saveSoon()
    }

    /// A sent message is dropped here once the chat itself has it.
    private func settle(_ id: String) {
        guard let items = chats[id]?.items else { return }
        for item in outbox where item.message.sessionID == id {
            guard case .known(let status) = item.status, status.mayHaveArrived else { continue }
            let start = item.after.flatMap { after in items.firstIndex { $0.id == after } }.map { $0 + 1 } ?? 0
            let match = items[start...].first { entry in
                guard case .user(let text, .inbox) = entry.content, !claimed.contains(entry.id) else { return false }
                return text == item.message.text && (start > 0 || entry.date > item.date.addingTimeInterval(-120))
            }
            guard let match else { continue }
            claimed.insert(match.id)
            outbox.removeAll { $0.id == item.id }
        }
    }

    // MARK: - Answers

    func loadReview(_ id: String) { if reviews[id] == nil { send(.review(askID: id)) } }

    func deny(_ ask: LinkAsk) { answer(ask, .init(askID: ask.id, allow: false)) }

    /// A risky request needs its owner, and by the Mac's own rule two answers
    /// at least a second apart.
    func allow(_ ask: LinkAsk) async {
        guard isConnected, reviews[ask.id] != nil else { return }
        guard ask.isRisky else { return answer(ask, .init(askID: ask.id, allow: true)) }
        guard await Owner.check("Allow this risky request on your Mac") else { return }
        let answer = PermissionAnswer(askID: ask.id, allow: true, wasVerified: true)
        self.answer(ask, answer)
        for _ in 0..<60 where outcomes[ask.id] == nil { try? await Task.sleep(for: .milliseconds(50)) }
        guard outcomes[ask.id] == .confirm else { return }
        try? await Task.sleep(for: .milliseconds(1200))
        guard state?.asks.contains(ask) == true else { return }
        self.answer(ask, answer)
    }

    private func answer(_ ask: LinkAsk, _ answer: PermissionAnswer) {
        outcomes[ask.id] = nil
        send(.answer(answer))
    }

    func answer(_ question: LinkQuestion, _ answers: [String: String]) {
        outcomes[question.id] = nil
        send(.answerQuestion(.init(questionID: question.id, answers: answers)))
    }

    // MARK: - The rest

    func loadUsage(_ range: LinkRange) { send(.usage(range)) }

    func setMacAlerts(_ alerts: LinkMacAlerts) {
        state?.macAlerts = alerts
        send(.setMacAlerts(alerts))
    }

    // MARK: - Background

    /// iOS lets an app run on for a short while after it is left.
    func enterBackground() {
        saveNow()
        speaker.stop()
        var task = UIBackgroundTaskIdentifier.invalid
        let finish = { @MainActor [weak self] in
            guard task != .invalid else { return }
            if UIApplication.shared.applicationState == .background { self?.disconnect() }
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        task = UIApplication.shared.beginBackgroundTask { MainActor.assumeIsolated { finish() } }
        Task {
            try? await Task.sleep(for: .seconds(25))
            finish()
        }
    }

    /// The Mac tapped on the shoulder over Bluetooth.
    private func nudged(_ kind: LinkAlert.Kind?) {
        // The connection brings the same news, with names.
        guard !isConnected else { return }
        var task = UIBackgroundTaskIdentifier.invalid
        let finish = { @MainActor in
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        task = UIApplication.shared.beginBackgroundTask { MainActor.assumeIsolated { finish() } }
        let earlier = checking
        checking = Task {
            await earlier?.value
            if await !checkOnce(), !isConnected, let kind { alerts.deliver(.unnamed(kind)) }
            finish()
        }
    }

    /// Woken by iOS: look once, tell what is new, and go. False when the Mac
    /// couldn't be asked.
    @discardableResult
    func checkOnce() async -> Bool {
        guard let mac, running == nil, let client = try? await LinkClient.connect(to: mac) else { return false }
        defer { client.close() }
        let timer = Task { try await Task.sleep(for: .seconds(10)); client.close() }
        defer { timer.cancel() }
        guard case .state(let new)? = try? await client.receive() else { return false }
        handle(.state(new))
        saveNow()
        await island.finish()
        return true
    }

    private func saveSoon() {
        saving?.cancel()
        saving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { self?.saveNow() }
        }
    }

    private func saveNow() {
        guard let mac else { return }
        let kept = recentChats.suffix(ChatCache.chatsKept)
        chats = chats.filter { kept.contains($0.key) || $0.key == openChatID }
        ChatCache(state: state, chats: chats.mapValues { $0.recent(ChatCache.messagesKept) }, outbox: outbox, drafts: drafts).save(mac.phoneID)
    }
}
