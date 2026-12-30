import AppKit

/// The right-click menu.
@MainActor
enum StatusMenu {
    static func make(_ context: AppContext) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.appearance = NSAppearance(named: .darkAqua)
        let waiting = context.sessions.filter { $0.state == .needsYou }.sorted { $0.updatedAt < $1.updatedAt }
        for (index, session) in waiting.prefix(5).enumerated() {
            menu.addItem(ActionItem("\(session.displayName) needs you", index == 0 ? .jumpToNext : nil) {
                if let ask = context.asks(for: session.id).first {
                    context.actions.openPanel(.review(askID: ask.id))
                } else {
                    context.jump(to: session)
                }
            })
        }
        if !waiting.isEmpty { menu.addItem(.separator()) }

        menu.addItem(ActionItem("Open panel", .openPanel) { context.actions.openPanel(.sessions) })
        menu.addItem(ActionItem("Usage") { context.actions.openPanel(.usage) })
        if context.sessions.contains(where: { $0.state == .done || $0.state == .failed }) {
            menu.addItem(ActionItem("Clear finished") { context.actions.clearFinished() })
        }
        let preferences = Preferences.shared
        menu.addItem(ActionItem(preferences.isPaused ? "Resume notifications" : "Pause notifications for 1 hour") {
            preferences.pausedUntil = preferences.isPaused ? nil : Date().addingTimeInterval(3600)
        })
        menu.addItem(.separator())
        menu.addItem(ActionItem("Settings…", key: ",") { context.open(.settings) })
        if context.services.updates.isAvailable {
            menu.addItem(ActionItem("Check for updates…") {
                context.services.updates.checkForUpdates()
                context.open(.update)
            })
        }
        menu.addItem(ActionItem("About Claude Watch") { context.open(.about) })
        menu.addItem(.separator())
        menu.addItem(ActionItem("Quit", key: "q") { context.quit() })
        return menu
    }
}

/// A menu item that runs a closure. It is its own target, and the menu keeps it.
@MainActor
final class ActionItem: NSMenuItem {
    private let run: @MainActor () -> Void

    init(_ title: String, _ shortcut: ShortcutAction? = nil, key: String = "", run: @escaping @MainActor () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
        if let combo = shortcut.map(Preferences.shared.shortcut) {
            keyEquivalent = combo.menuKey
            keyEquivalentModifierMask = combo.modifiers
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { run() }
}
