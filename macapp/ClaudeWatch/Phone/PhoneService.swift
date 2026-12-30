import AppKit
import Observation
import WatchLink

/// "iPhone access". While the setting is off nothing here runs and nothing
/// listens. A phone can do what `LinkRequest` lists and no more.
@MainActor
@Observable
final class PhoneService: BackgroundTask {
    /// Not 47823 for every copy: a development copy runs beside the real app.
    static let port: UInt16 = BuildInfo.isDevelopment ? 47824 : 47823

    private(set) var status = LinkServer.Status.off
    private(set) var phones: [PairedPhone] = []
    private(set) var connected: Set<String> = []
    private(set) var code: PairingCode?
    /// A phone nearby whose digits wait to be compared.
    private(set) var nearby: NearbyRequest?
    let questions = QuestionCenter()

    /// What one phone is looking at.
    private final class Visit {
        let peer: LinkPeer
        /// Requests whose full content this phone was given.
        var reviewed: Set<String> = []
        var chat: Task<Void, Never>?
        var reader: ChatReader?
        var openID: String?
        init(_ peer: LinkPeer) { self.peer = peer }
    }

    @ObservationIgnored private var visits: [UUID: Visit] = [:]
    @ObservationIgnored private var server: LinkServer?
    @ObservationIgnored private var figures: Task<Void, Never>?
    @ObservationIgnored private var lastState: LinkState?
    @ObservationIgnored private var isPushing = false
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private let context: @MainActor () -> AppContext?
    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private let store: any PhoneStore
    @ObservationIgnored private let sender: MessageSender
    @ObservationIgnored private let nudger: (any PhoneWaking)?
    @ObservationIgnored private var nudgedState: LinkState?
    @ObservationIgnored private var isNudging = false
    @ObservationIgnored private var meeting: (phone: UUID, mac: NearbyMac)?
    @ObservationIgnored private var meetingEnds: Task<Void, Never>?
    /// After a refusal it takes a click to be asked again.
    @ObservationIgnored private var wasRefused = false
    @ObservationIgnored private let makeServer: @MainActor (any PhoneStore, LinkServer.Handler) -> LinkServer

    init(context: @escaping @MainActor () -> AppContext?, preferences: Preferences = .shared, store: any PhoneStore = PhoneKeychain(),
         sender: MessageSender? = nil, nudger: (any PhoneWaking)? = nil,
         makeServer: @escaping @MainActor (any PhoneStore, LinkServer.Handler) -> LinkServer = { store, handler in
             LinkServer(macID: Preferences.shared.macID, macName: Host.current().localizedName ?? "Mac", port: PhoneService.port,
                        store: store, handler: handler)
         }) {
        self.context = context
        self.preferences = preferences
        self.store = store
        self.sender = sender ?? MessageSender(ledger: MessageLedger(file: Paths.supportDirectory.appending(path: "phone-messages.json")))
        self.makeServer = makeServer
        self.nudger = nudger
        nudger?.heard = { [weak self] in self?.nearbyPhone($0, says: $1) }
        nudger?.changed = { [weak self] in self?.listenersChanged() }
        // Only while a phone is there to answer. It isn't known whether every
        // version of Claude Code shows a question while a hook is still
        // thinking about it, so with no phone connected none is held.
        questions.isEnabled = { [weak self] in self.map { $0.preferences.phoneAccess && !$0.visits.isEmpty } ?? false }
    }

    // MARK: - On and off

    func start() {
        isStarted = true
        followSwitch()
        apply()
    }

    func stop() {
        isStarted = false
        apply()
    }

    private func followSwitch() {
        withObservationTracking { _ = preferences.phoneAccess } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.isStarted else { return }
                self.followSwitch()
                self.apply()
            }
        }
    }

    private func apply() {
        let isOn = isStarted && preferences.phoneAccess
        if isOn, server == nil {
            let new = makeServer(store, handler())
            server = new
            Task { await new.start() }
        } else if !isOn, let old = server {
            server = nil
            questions.withdrawAll()
            Task { await old.stop() }
            endMeeting()
            wasRefused = false
            nudger?.stop()
            status = .off
            code = nil
        }
    }

    private func handler() -> LinkServer.Handler {
        LinkServer.Handler(
            connected: { [weak self] in await self?.arrived($0) },
            request: { [weak self] in await self?.handle($1, from: $0) },
            disconnected: { [weak self] in await self?.left($0) },
            changed: { [weak self] in await self?.refresh() })
    }

    private func refresh() async {
        guard let server else { return }
        let (status, phones, connected, code) = await (server.status, server.phones, server.connectedPhones, server.code)
        guard self.server === server else { return }
        (self.status, self.phones, self.connected, self.code) = (status, phones, connected, code)
        updateBluetooth()
    }

    // MARK: - Pairing

    func beginPairing() async throws {
        guard let server else { throw LinkError.closed }
        wasRefused = false
        code = try await server.beginPairing()
    }
    func cancelPairing() { Task { await server?.cancelPairing() } }
    func remove(_ phone: PairedPhone) async throws { try await server?.remove(phone.id) }

    // MARK: - Pairing with a phone nearby

    /// Open to phones nearby while there is none yet, or while the owner is at
    /// the pairing card. Not always: a stranger could keep opening the panel.
    private func updateBluetooth() {
        let isOpen = status == .on && (code != nil || phones.isEmpty && !wasRefused)
        nudger?.update(macID: preferences.macID, phones: phones, offersPairing: isOpen || meeting != nil)
    }

    private func nearbyPhone(_ id: UUID, says message: NearbyMessage?) {
        guard let message else {
            if meeting?.phone == id { endMeeting() }
            return
        }
        if case .hello = message {
            guard meeting == nil, status == .on, let new = try? NearbyMac(message, macName: Host.current().localizedName ?? "Mac") else {
                if meeting?.phone != id { nudger?.reply(.refused, to: id) }
                return
            }
            meeting = (id, new)
            meetingEnds = Task { [weak self] in
                try? await Task.sleep(for: .seconds(90))
                if !Task.isCancelled { self?.endMeeting(refusing: true) }
            }
            nudger?.reply(new.offer, to: id)
            return
        }
        guard meeting?.phone == id else { return }
        do {
            if message == .refused { return endMeeting() }
            try meeting?.mac.receive(message)
        } catch {
            return endMeeting(refusing: true)
        }
        if nearby == nil, let mac = meeting?.mac, let digits = mac.digits {
            nearby = NearbyRequest(phone: id, name: mac.phoneName, digits: digits)
            context()?.actions.openPanel(.sessions)
        }
        finishIfAgreed()
    }

    /// What the owner said on the panel.
    func answerNearby(_ matches: Bool) {
        guard nearby != nil else { return }
        guard matches else {
            wasRefused = true
            cancelPairing()
            return endMeeting(refusing: true)
        }
        nearby?.isAccepted = true
        finishIfAgreed()
    }

    private func finishIfAgreed() {
        guard nearby?.isAccepted == true, let meeting, meeting.mac.isConfirmed, let server else { return }
        nearby = nil
        meetingEnds?.cancel()
        Task {
            guard let grant = try? await server.admit(meeting.mac) else { return endMeeting(refusing: true) }
            nudger?.reply(grant, to: meeting.phone)
            await refresh()
            // The phone hangs up when it has it.
            try? await Task.sleep(for: .seconds(5))
            if self.meeting?.phone == meeting.phone { endMeeting() }
        }
    }

    private func endMeeting(refusing: Bool = false) {
        guard let meeting else { return }
        if refusing { nudger?.reply(.refused, to: meeting.phone) }
        meetingEnds?.cancel()
        self.meeting = nil
        nearby = nil
        // Not before the refusal is out.
        Task {
            try? await Task.sleep(for: .seconds(1))
            updateBluetooth()
        }
    }

    // MARK: - Phones coming and going

    private func arrived(_ peer: LinkPeer) {
        visits[peer.id] = Visit(peer)
        lastState = nil
        push()
        if visits.count == 1 {
            observe()
            // The same upkeep as while the panel is open.
            figures = Task { [weak self] in await (self?.context()?.services.data as? DataService)?.followList() }
        }
    }

    private func left(_ peer: LinkPeer) {
        visits.removeValue(forKey: peer.id)?.chat?.cancel()
        if visits.isEmpty {
            questions.withdrawAll()
            figures?.cancel()
            figures = nil
            lastState = nil
        }
    }

    // MARK: - State

    private func currentState() -> LinkState? {
        context().map { PhoneState.make($0, questions: questions.pending, preferences: preferences) }
    }

    /// Follows everything `PhoneState` reads, for as long as a phone is there.
    private func observe() {
        guard !visits.isEmpty else { return }
        withObservationTracking { _ = currentState() } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, !self.isPushing else { return }
                self.isPushing = true
                // At once, and then what else came in the same burst.
                self.push()
                try? await Task.sleep(for: .milliseconds(120))
                self.isPushing = false
                self.push()
                self.observe()
            }
        }
    }

    private func push() {
        if let sessions = context()?.sessions { questions.sessionsChanged(sessions) }
        guard let state = currentState(), state != lastState else { return }
        lastState = state
        for visit in visits.values { visit.peer.send(.state(state)) }
    }

    // MARK: - Waking phones

    /// The little that decides whether a sleeping phone should look.
    private struct Moment: Equatable {
        var states: [String: SessionState] = [:]
        var waiting: Set<String> = []
        var isLimited = false
    }

    private func moment() -> Moment {
        guard let context = context() else { return Moment() }
        return Moment(states: Dictionary(context.model.snapshot.sessions.map { ($0.id, $0.state) }, uniquingKeysWith: { $1 }),
                      waiting: Set(context.services.permissions.pending.map(\.id) + questions.pending.map(\.id)),
                      isLimited: context.reachedLimit != nil)
    }

    private func listenersChanged() {
        guard nudger?.hasListeners == true else { return nudgedState = nil }
        guard nudgedState == nil else { return }
        nudgedState = currentState()
        followMoments(from: moment())
    }

    /// Every change is passed on, also Claude starting: a phone that slept
    /// through it couldn't tell the next "done" from the last.
    private func followMoments(from last: Moment) {
        guard nudger?.hasListeners == true, !isNudging else { return }
        withObservationTracking { _ = moment() } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, !self.isNudging else { return }
                self.isNudging = true
                try? await Task.sleep(for: .milliseconds(200))
                self.isNudging = false
                let new = self.moment()
                if new != last, let old = self.nudgedState, let state = self.currentState() {
                    self.nudgedState = state
                    let kinds = LinkAlert.changes(from: old, to: state).map(\.kind)
                    self.nudger?.send(LinkAlert.Kind.allCases.first(where: kinds.contains))
                }
                self.followMoments(from: new)
            }
        }
    }

    // MARK: - Requests

    private func handle(_ request: LinkRequest, from peer: LinkPeer) async {
        guard let visit = visits[peer.id], let context = context() else { return }
        switch request {
        case .openChat(let id):
            openChat(id, visit)
        case .closeChat:
            visit.chat?.cancel()
            (visit.chat, visit.reader, visit.openID) = (nil, nil, nil)
        case .olderMessages(let id, let before):
            guard visit.openID == id, let reader = visit.reader else { return }
            peer.send(.olderMessages(await reader.page(before: before)))
        case .send(let message):
            let session = context.session(message.sessionID)
            // Waiting for the receipt must not hold up the phone's next request.
            Task { [sender] in
                await sender.send(message, to: session) { peer.send(.delivery(id: message.id, $0)) }
            }
        case .check(let id):
            peer.send(.delivery(id: id, await sender.status(of: id)))
        case .review(let id):
            guard let ask = context.services.permissions.pending.first(where: { $0.id == id }) else {
                return peer.send(.answered(askID: id, .gone))
            }
            let content = (context.services.permissions as? PermissionCenter)?.content(for: ask) ?? ReviewContent(ask)
            visit.reviewed.insert(id)
            peer.send(.review(PhoneState.review(ask, content: content)))
        case .answer(let answer):
            peer.send(.answered(askID: answer.askID, self.answer(answer, visit, context)))
        case .answerQuestion(let answer):
            let isSent = questions.answer(answer)
            peer.send(.answered(askID: answer.questionID, isSent ? .sent : .gone))
        case .usage(let range):
            let own: UsageRange = switch range {
            case .day: .day
            case .week: .week
            case .month: .month
            }
            peer.send(.usage(range, context.services.usage.report(own).map {
                PhoneState.usage($0, range: range, showsCost: preferences.showCost)
            }))
        case .setMacAlerts(let alerts):
            preferences.notifyNeedsYou = alerts.needsYou
            preferences.notifyDone = alerts.done
            preferences.notifyFailed = alerts.failed
            preferences.notifyLimit = alerts.limit
        }
    }

    /// Goes through the same `answer` as the panel, with the rules of its review
    /// screen: a risky request takes two answers, a second apart. On top of that
    /// the phone must have been given the whole request, and for a risky one its
    /// owner must have been checked.
    private func answer(_ answer: PermissionAnswer, _ visit: Visit, _ context: AppContext) -> AnswerOutcome {
        guard let ask = context.services.permissions.pending.first(where: { $0.id == answer.askID }) else { return .gone }
        if answer.allow {
            guard visit.reviewed.contains(ask.id) else { return .needsReview }
            if ask.isRisky, !answer.wasVerified { return .needsVerification }
        }
        return switch context.answer(ask, allow: answer.allow, from: .review) {
        case .sent: .sent
        case .needsConfirmation, .ignored: .confirm
        case .needsReview: .needsReview
        case .gone: .gone
        }
    }

    // MARK: - Chats

    private func openChat(_ id: String, _ visit: Visit) {
        visit.chat?.cancel()
        let peer = visit.peer
        guard let path = context()?.session(id)?.transcriptPath, !path.isEmpty else {
            (visit.chat, visit.reader, visit.openID) = (nil, nil, id)
            return peer.send(.chatOpened(ChatPage(sessionID: id, items: [], results: [], earlier: nil)))
        }
        let reader = ChatReader(sessionID: id, path: path)
        visit.reader = reader
        visit.openID = id
        visit.chat = Task {
            peer.send(.chatOpened(await reader.latest()))
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500), tolerance: .milliseconds(100))
                guard !Task.isCancelled, let new = await reader.added() else { continue }
                peer.send(new.didRestart ? .chatOpened(new.page) : .chatAdded(new.page))
            }
        }
    }
}
