import AppKit
import SwiftUI

/// Owns the status item, the animation tick and the panel, and feeds the
/// session store to everything else.
///
/// SwiftUI's `MenuBarExtra` can't do this: it takes only an image and text.
/// The gem is a `GlyphView` laid over a blank button image, which is what keeps
/// animating cheap.
@MainActor
final class StatusItemController: NSObject {
    private var statusItem: NSStatusItem?
    private let glyph = GlyphView()
    private let limitRing = LimitRingView()
    /// Exists only while the panel is open. A closed panel kept alive would
    /// keep its timers and its memory.
    private var panel: PanelWindow?
    private var panelClosedAt = Date.distantPast
    /// For tests: the open panel, and the gem.
    var panelContent: NSViewController? { panel?.contentViewController }
    var glyphView: NSView { glyph }
    var ringView: LimitRingView { limitRing }

    let context: AppContext
    private var model: IconModel { context.model }
    private var services: Services { context.services }

    private let store = SessionStore()
    private let transcripts = TranscriptMonitor()
    private var transcriptTimer: Timer?
    private let gate = AnimationGate()
    private let keepAwake = KeepAwake()

    private var watcher: DirectoryWatcher?
    private var tick: Timer?
    private var framesShown = 0
    private var donePulsed = false
    private var exits: ProcessExitWatcher?
    /// Transcripts of sessions whose turn is over.
    private var quietTranscripts: FileWatcher?
    private var snapshotTask: Task<Void, Never>?
    private var observers: [any NSObjectProtocol] = []

    /// Set once the hooks have been checked at launch.
    private var interruptHookInstalled = false

    /// Working must hold for at least `Motion.workingDebounce` before the icon
    /// may leave it, so a burst of short tool calls does not flicker.
    private var workingSince: Date?
    private var pendingSnapshot: SessionStore.Snapshot?
    /// What the session files say, before open requests are taken into account.
    private var stored = SessionStore.Snapshot()
    private var debounceTimer: Timer?
    /// Fires when the done flash ends, so working can take the glyph back.
    private var flashTimer: Timer?
    /// Runs only while a limit is reached, for the countdown beside the icon.
    private var limitTimer: Timer?
    private var limitResets = LimitResets()

    init(services makeServices: @MainActor (@escaping @MainActor () -> AppContext?) -> Services = Services.live) {
        weak var made: AppContext?
        context = AppContext(model: IconModel(), services: makeServices { made })
        made = context
        super.init()
    }

    func start() {
        context.actions = AppContext.Actions(
            openPanel: { [weak self] in self?.openPanel($0) },
            closePanel: { [weak self] in self?.panel?.close() },
            clearFinished: { [store] in Task { await store.clearFinished() } },
            markResumed: { [store] id in Task { await store.markResumed(id) } },
            hooksChanged: { [weak self] in self?.refreshHooks() },
            reload: { [store] in Task { await store.reload() } }
        )
        buildStatusItem()
        services.start()
        services.shortcuts.start { [weak self] in self?.context.perform($0) }
        observeStore()
        observeServices()
        startWatching()
        exits = ProcessExitWatcher { [store] in
            Task { await store.pruneDead() }
        }
        quietTranscripts = FileWatcher { [weak self] in self?.pollTranscripts() }
        refreshHooks()
        // Prune orphans left by crashed Claude Code processes before showing
        // anything: a stale row on launch is the most visible kind of wrong.
        Task { [store] in
            await store.reload()
            await store.pruneDead()
        }
    }

    func stop() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        snapshotTask?.cancel()
        for timer in [transcriptTimer, tick, debounceTimer, flashTimer, limitTimer] { timer?.invalidate() }
        exits?.watch([])
        quietTranscripts?.watch([])
        watcher?.stop()
        gate.stop()
        keepAwake.stop()
        services.stop()
    }

    // MARK: - Status item

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item

        guard let button = item.button else { return }
        button.target = self
        button.action = #selector(clicked)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.toolTip = BuildInfo.name
        button.imagePosition = .imageOnly
        button.imageHugsTitle = true
        button.font = Typography.statusBar
        button.addSubview(glyph)
        button.addSubview(limitRing)
        makeRoom(in: button)
        button.postsFrameChangedNotifications = true
        observe(NSView.frameDidChangeNotification, button) { $0.positionGlyph() }
        positionGlyph()

        // Covers an auto-hidden menu bar and full-screen apps.
        if let window = button.window {
            observe(NSWindow.didChangeOcclusionStateNotification, window) { controller in
                let visible = controller.statusItem?.button?.window?.occlusionState.contains(.visible) ?? true
                controller.gate.setMenuBarHidden(!visible)
            }
        }
        gate.onChange = { [weak self] in
            self?.syncTick()
            self?.redraw()
        }

        redraw()
        observePreferences()
    }

    private func observe(_ name: Notification.Name, _ object: AnyObject,
                         _ action: @escaping @MainActor (StatusItemController) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self { action(self) }
            }
        })
    }

    /// A blank image holds the space the ring and the gem are drawn in.
    private func makeRoom(in button: NSButton) {
        let hasRing = Preferences.shared.showLimitRing
        guard button.image == nil || hasRing == limitRing.isHidden else { return }
        limitRing.isHidden = !hasRing
        button.image = NSImage(size: hasRing
            ? NSSize(width: LimitRingView.size + Metrics.space6 + Metrics.statusIconSize, height: LimitRingView.size)
            : NSSize(width: Metrics.statusIconSize, height: Metrics.statusIconSize))
        positionGlyph()
    }

    /// Lays the ring and the gem exactly over the button's blank image.
    private func positionGlyph() {
        guard let button = statusItem?.button, let cell = button.cell as? NSButtonCell else { return }
        let room = cell.imageRect(forBounds: button.bounds)
        func place(_ view: NSView, _ size: CGFloat, x: CGFloat) {
            view.frame = NSRect(x: x, y: room.midY - size / 2, width: size, height: size)
        }
        place(glyph, Metrics.statusIconSize, x: room.maxX - Metrics.statusIconSize)
        place(limitRing, LimitRingView.size, x: room.minX)
    }

    // MARK: - Panel

    @objc private func clicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showMenu()
        } else {
            togglePanel()
        }
    }

    /// A status item with a menu opens it on every click, so it only has one
    /// for as long as this click lasts.
    private func showMenu() {
        panel?.close()
        statusItem?.menu = StatusMenu.make(context)
        statusItem?.button?.performClick(nil)
        statusItem?.menu = nil
    }

    func togglePanel() {
        if let panel {
            panel.close()
            return
        }
        // Clicking the icon may already have closed the panel by taking focus.
        guard Date().timeIntervalSince(panelClosedAt) > 0.15 else { return }
        openPanel(.sessions)
    }

    func openPanel(_ route: PanelRoute) {
        context.route = route
        guard panel == nil, let button = statusItem?.button else { return }
        // Opening the panel is what "looking at it" means: done clears here.
        // Needs-you does not. It clears only when the request is answered.
        Task { [store] in
            await store.pruneDead()
            await store.markFinishedSeen()
        }
        let panel = PanelWindow(context: context, anchor: button) { [weak self] in
            self?.panel = nil
            self?.panelClosedAt = Date()
            self?.context.route = .sessions
        }
        self.panel = panel
        panel.open()
    }

    // MARK: - Store observation

    private func observeStore() {
        snapshotTask = Task { [store, weak self] in
            for await snapshot in await store.snapshots() {
                self?.stored = snapshot
                self?.acceptStored()
                self?.services.data.sessionsChanged(snapshot.sessions)
                self?.services.permissions.sessionsChanged(snapshot.sessions)
                self?.exits?.watch(Set(snapshot.sessions.map(\.ownerPID)))
                await self?.syncTranscriptTimer(snapshot.sessions)
            }
        }
    }

    private func acceptStored() {
        accept(stored.needingYou(Set(services.permissions.pending.map(\.sessionID))))
    }

    /// Limits, today's cost and requests arrive on their own schedule.
    private func observeServices() {
        withObservationTracking {
            _ = services.data.limits
            _ = services.data.costToday
            _ = services.permissions.pending
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.apply(self.model.snapshot)
                if self.stored.isLoaded { self.acceptStored() }
                self.observeServices()
            }
        }
    }

    /// Runs the transcript check only while some session needs it.
    private func syncTranscriptTimer(_ sessions: [Session]) async {
        quietTranscripts?.watch(Set(sessions.filter { TranscriptMonitor.quiet.contains($0.state) }
            .map(\.transcriptPath).filter { !$0.isEmpty }))
        let isNeeded = await transcripts.track(sessions, interruptHookInstalled: interruptHookInstalled)
        guard isNeeded != (transcriptTimer != nil) else { return }
        transcriptTimer?.invalidate()
        transcriptTimer = nil
        guard isNeeded else { return }

        let timer = Timer(timeInterval: Metrics.transcriptPollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollTranscripts() }
        }
        RunLoop.main.add(timer, forMode: .common)
        transcriptTimer = timer
    }

    private func pollTranscripts() {
        Task { [store, transcripts] in
            for (id, outcome) in await transcripts.poll() {
                switch outcome {
                case .interrupted: await store.markInterrupted(id)
                case .resumed:     await store.markResumed(id)
                case .continued:   await store.markContinued(id)
                }
            }
        }
    }

    /// Brings installed hooks up to date. Claude Code may have been updated
    /// since the last launch, so its version is checked every time.
    private func refreshHooks() {
        Task {
            interruptHookInstalled = await Task.detached { HookInstaller.refresh() }.value
            await syncTranscriptTimer(model.snapshot.sessions)
        }
    }

    /// Applies a snapshot, holding the working state open for the debounce
    /// window so bursty tool calls do not flicker the icon.
    private func accept(_ snapshot: SessionStore.Snapshot) {
        let now = Date()
        let wasWorking = model.iconState == .working
        let isWorking = snapshot.iconState(at: now, limitReached: context.reachedLimit != nil) == .working

        if isWorking {
            if !wasWorking { workingSince = Date() }
            debounceTimer?.invalidate()
            debounceTimer = nil
            pendingSnapshot = nil
            apply(snapshot)
            return
        }

        // Leaving working: only allowed once the hold has elapsed.
        if wasWorking, let since = workingSince {
            let held = Date().timeIntervalSince(since)
            if held < Motion.workingDebounce {
                pendingSnapshot = snapshot
                debounceTimer?.invalidate()
                let timer = Timer(timeInterval: Motion.workingDebounce - held, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self, let pending = self.pendingSnapshot else { return }
                        self.pendingSnapshot = nil
                        self.workingSince = nil
                        self.apply(pending)
                    }
                }
                RunLoop.main.add(timer, forMode: .common)
                debounceTimer = timer
                return
            }
        }
        workingSince = nil
        apply(snapshot)
    }

    private func apply(_ snapshot: SessionStore.Snapshot) {
        let now = Date()
        let limit = context.reachedLimit
        var alerts = Alert.changes(from: model.snapshot, to: snapshot, oldLimit: model.limit, newLimit: limit)
        alerts += limitResets.update(services.data.limits, at: now)
        let near = context.nearLimit
        // Nothing just happened to a session that was already there at launch.
        let isFirst = !model.snapshot.isLoaded
        model.apply(snapshot, limit: limit, near: near, at: now)
        if !isFirst, let near, Preferences.shared.shouldWarn(about: near) { alerts.append(Alert(kind: .limitNear, limit: near)) }
        keepAwake.update(snapshot.sessions)
        syncTick()
        redraw()
        scheduleFlashEnd(snapshot, now: now)
        syncLimitTimer()
        if !isFirst, !alerts.isEmpty {
            context.sounds.play(alerts)
            services.alerts.present(alerts)
        }
    }

    /// Counts down to the reset, and notices when it has passed.
    private func syncLimitTimer() {
        guard (model.limit?.resetsAt != nil) != (limitTimer != nil) else { return }
        limitTimer?.invalidate()
        limitTimer = nil
        guard model.limit?.resetsAt != nil else { return }
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.apply(self.model.snapshot)
            }
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        limitTimer = timer
    }

    /// While a done flash is outranking a working session, arrange to
    /// re-evaluate the moment it expires. Nothing else would prompt a redraw:
    /// no hook fires when a hold runs out.
    private func scheduleFlashEnd(_ snapshot: SessionStore.Snapshot, now: Date) {
        flashTimer?.invalidate()
        flashTimer = nil
        guard let remaining = snapshot.doneFlashRemaining(at: now),
              snapshot.workingCount > 0 else { return }
        let timer = Timer(timeInterval: remaining + 0.1, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.apply(self.model.snapshot)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        flashTimer = timer
    }

    private func startWatching() {
        let w = DirectoryWatcher(url: Paths.sessionsDirectory) { [store] in
            Task { await store.reload() }
        }
        watcher = w
        w.start()
    }

    // MARK: - The shared tick

    /// Runs only while there is something to animate, at the state's own frame
    /// rate, so idle CPU is genuinely zero.
    private func syncTick() {
        gate.isNeeded = model.iconState.animates
        if model.iconState != .doneUnseen { donePulsed = false }
        // Done pulses for a moment and then rests; only working and needs you go on.
        let isAnimating = gate.isAllowed && model.iconState.animates && !donePulsed
        let interval = model.iconState.frames.duration
        let isNearLimit = model.iconState == .working && model.nearLimit != nil
        if isAnimating, tick?.timeInterval == interval, model.frame.state == model.iconState,
           model.frame.isNearLimit == isNearLimit { return }

        tick?.invalidate()
        tick = nil
        framesShown = 0
        model.frame = TrayFrame(state: model.iconState, isAnimating: isAnimating, isNearLimit: isNearLimit)
        guard isAnimating else { return }

        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.nextFrame() }
        }
        timer.tolerance = interval / 10
        RunLoop.main.add(timer, forMode: .common)
        tick = timer
    }

    private func nextFrame() {
        let (count, duration) = model.frame.state.frames
        framesShown += 1
        if model.frame.state == .doneUnseen, framesShown >= count * 2 {
            donePulsed = true
            syncTick()
            redraw()
            return
        }
        model.frame.index = (model.frame.index + 1) % count
        // Refreshing the other displays costs about 15 times a plain frame, so
        // they get at most four frames a second.
        let refreshCopies = AnimationGate.hasSeveralMenuBars && framesShown % (duration < 0.25 ? 2 : 1) == 0
        glyph.show(model.frame, refreshCopies: refreshCopies)
    }

    /// `GlyphView` skips a frame that has not changed, and the title is only
    /// set when it differs: either would make AppKit redraw the whole item.
    private func redraw() {
        guard let statusItem, let button = statusItem.button else { return }
        let prefs = Preferences.shared
        glyph.show(model.frame)
        makeRoom(in: button)
        let fiveHour = services.data.limits?.fiveHour
        limitRing.show(fiveHour?.usedPercent)

        let isVisible = !(prefs.hideWhenEmpty && model.iconState == .noSessions)
        if statusItem.isVisible != isVisible { statusItem.isVisible = isVisible }

        let text = prefs.showStatusText
            ? StatusText.text(model) : ""
        if text != button.title {
            button.title = text
            button.imagePosition = text.isEmpty ? .imageOnly : .imageLeading
            positionGlyph()
        }
        button.setAccessibilityLabel("\(BuildInfo.name), \(StatusText.spoken(model.iconState))"
            + (model.nearLimit.map { ", \(Format.percent($0.usedPercent)) of the \($0.window.title.lowercased()) limit used" } ?? "")
            + (prefs.showLimitRing ? ", 5 hour limit \(fiveHour.map { "\(Format.percent($0.usedPercent)) used" } ?? "unknown")" : ""))
    }

    /// Re-runs whenever a preference the icon depends on changes.
    ///
    /// `withObservationTracking` fires once per change, so it re-arms itself
    /// after each notification. This is what makes flipping a setting take
    /// effect in the bar immediately rather than on the next session event.
    private func observePreferences() {
        withObservationTracking {
            let p = Preferences.shared
            _ = p.animationEnabled
            _ = (p.showStatusText, p.showLimitRing, p.hideWhenEmpty, p.keepAwake, p.keepAwakeMinutes)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.gate.settingsChanged()
                self.keepAwake.sync()
                self.syncTick()
                self.redraw()
                self.observePreferences()
            }
        }
    }
}

/// What the menu bar shows. Lives on the main actor; the store hands it
/// immutable snapshots.
@MainActor
@Observable
final class IconModel {
    private(set) var snapshot = SessionStore.Snapshot()
    /// Stored rather than recomputed, so every reader in one frame agrees.
    private(set) var iconState: IconState = .noSessions
    private(set) var limit: RateLimit?
    private(set) var nearLimit: RateLimit?
    @ObservationIgnored var frame = TrayFrame(state: .noSessions)

    func apply(_ s: SessionStore.Snapshot, limit: RateLimit? = nil, near: RateLimit? = nil, at now: Date = Date()) {
        if snapshot != s { snapshot = s }
        if self.limit != limit { self.limit = limit }
        if nearLimit != near { nearLimit = near }
        let state = s.isUnreadable ? .failed : s.iconState(at: now, limitReached: limit != nil)
        if iconState != state { iconState = state }
    }
}
