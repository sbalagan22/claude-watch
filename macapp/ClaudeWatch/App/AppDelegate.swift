import AppKit

/// Menu bar only: `LSUIElement` in Info.plist keeps it out of the Dock.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let controller = StatusItemController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        controller.start()

        if BuildInfo.isDevelopment, let screen = UserDefaults.standard.string(forKey: "open") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.open(screen) }
        // Without hooks the app shows nothing at all, so the welcome window
        // comes back whenever they are missing.
        } else if !Preferences.shared.hasSeenOnboarding || !HookInstaller.isInstalled {
            controller.context.open(.onboarding)
        }
    }

    /// Opening the app again while it runs. With the icon hidden this is the
    /// only way back to the settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        controller.context.open(.settings)
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller.stop()
    }

    /// Development copies only: `-open settings`, or `-open panel`.
    private func open(_ screen: String) {
        if let window = AppWindow(rawValue: screen) {
            controller.context.open(window)
        } else {
            controller.openPanel(screen == "usage" ? .usage : .sessions)
        }
    }
}

@main
enum ClaudeWatchMain {
    static func main() {
        if let status = HookInstaller.runCommand(CommandLine.arguments) { exit(status) }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
