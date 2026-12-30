import BackgroundTasks
import SwiftUI
import WatchLink

@main
struct ClaudeWatchPhoneApp: App {
    static let refreshID = "com.sukhman.claudewatch.phone.refresh"
    @State private var model = PhoneModel()
    @Environment(\.scenePhase) private var scene

    var body: some Scene {
        WindowGroup {
            LockGate { RootView() }
                .environment(model)
                // From the Dynamic Island. Nothing else is taken from a link,
                // least of all a pairing code.
                .onOpenURL { url in
                    guard url.host() == "session", let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
                    let id = parts.queryItems?.first { $0.name == "id" }?.value
                    if let id, model.session(id) != nil { model.requestedSession = id }
                }
                .preferredColorScheme(.dark)
                .tint(Palette.accentText)
        }
        .onChange(of: scene) { _, now in
            switch now {
            // Also before it is active: a question from iOS may be on top.
            case .active, .inactive: model.reconnect()
            case .background:
                model.enterBackground()
                Self.scheduleRefresh()
            default: break
            }
        }
        .backgroundTask(.appRefresh(Self.refreshID)) {
            await Self.scheduleRefresh()
            await model.checkOnce()
        }
    }

    /// iOS decides when, and whether at all.
    private static func scheduleRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: refreshID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}

/// Covers the app while it is locked, and in the app switcher.
private struct LockGate<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var isLocked = PhoneSettings.shared.locksApp
    @State private var isChecking = false
    @Environment(\.scenePhase) private var scene

    var body: some View {
        content
            .overlay {
                if PhoneSettings.shared.locksApp, isLocked || scene != .active {
                    ZStack {
                        Palette.base.ignoresSafeArea()
                        VStack(spacing: 20) {
                            Glyph("still/idle", size: 56).foregroundStyle(Palette.accentText)
                            if isLocked, scene == .active { Button("Unlock", action: unlock).buttonStyle(.kit(.primary)) }
                        }
                    }
                }
            }
            .onChange(of: scene, initial: true) { _, now in
                if now == .background { isLocked = PhoneSettings.shared.locksApp }
                if now == .active, isLocked { unlock() }
            }
    }

    private func unlock() {
        guard !isChecking else { return }
        isChecking = true
        Task {
            if await Owner.check("Open Claude Watch") { isLocked = false }
            isChecking = false
        }
    }
}
