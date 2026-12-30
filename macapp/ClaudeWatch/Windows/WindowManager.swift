import AppKit
import SwiftUI

/// Every window the app can open. Each case's content lives in its own file.
enum AppWindow: String, CaseIterable, Sendable {
    case settings, onboarding, update, about

    var title: String {
        switch self {
        case .settings:   "Settings"
        case .onboarding: "Welcome to Claude Watch"
        case .update:     "Software Update"
        case .about:      "About Claude Watch"
        }
    }

    @MainActor @ViewBuilder
    func content(_ context: AppContext) -> some View {
        switch self {
        case .settings:   SettingsView(context: context)
        case .onboarding: OnboardingView(context: context)
        case .update:     UpdateView(context: context)
        case .about:      AboutView()
        }
    }
}

/// Builds a window when it is first asked for and frees it when it closes.
@MainActor
final class WindowManager: NSObject, NSWindowDelegate {
    private var open: [AppWindow: NSWindow] = [:]

    func open(_ kind: AppWindow, context: AppContext) {
        let window = open[kind] ?? make(kind, context: context)
        open[kind] = window
        window.makeKeyAndOrderFront(nil)
        // A menu bar app is never frontmost by itself.
        NSApp.activate(ignoringOtherApps: true)
    }

    func close(_ kind: AppWindow) { open[kind]?.close() }
    func isOpen(_ kind: AppWindow) -> Bool { open[kind] != nil }

    private func make(_ kind: AppWindow, context: AppContext) -> NSWindow {
        let host = NSHostingController(rootView: kind.content(context)
            .background(Palette.panel)
            .preferredColorScheme(.dark))
        host.sizingOptions = [.preferredContentSize]
        // The content reaches under the title bar; without this the bar adds to the height.
        host.safeAreaRegions = []
        let window = NSWindow(contentViewController: host)
        window.title = kind.title
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = PaletteNS.panel
        window.delegate = self
        window.layoutIfNeeded()
        window.center()
        return window
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let kind = open.first(where: { $0.value === window })?.key else { return }
        open[kind] = nil
        window.delegate = nil
        // Freed after the close finishes; the views and their timers go with it.
        DispatchQueue.main.async { window.contentViewController = nil }
    }
}
