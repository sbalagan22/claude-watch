import AppKit
import ApplicationServices

/// Permission to pick a tab in Terminal or iTerm. macOS asks per app and only
/// while that app is open.
enum AutomationAccess {
    enum Status: Sendable {
        case notAsked, allowed, denied, noTerminalOpen
        var note: String? {
            self == .noTerminalOpen ? "Open Terminal or iTerm first, then try again. macOS can only ask while it’s running." : nil
        }
    }

    private static let targets = ["com.googlecode.iterm2", "com.apple.Terminal"]

    static func status() async -> Status { await check(asking: false) }

    static func request() async -> Status {
        if await check(asking: false) == .denied {
            await MainActor.run {
                _ = NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
            }
            return .denied
        }
        return await check(asking: true)
    }

    /// Off the main thread: asking blocks until the user answers.
    private static func check(asking: Bool) async -> Status {
        await Task.detached {
            let running = targets.filter { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }
            guard !running.isEmpty else { return asking ? .noTerminalOpen : .notAsked }
            let results = running.map { id -> OSStatus in
                let target = NSAppleEventDescriptor(bundleIdentifier: id)
                return AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, asking)
            }
            if results.contains(noErr) { return .allowed }
            return results.contains(OSStatus(errAEEventNotPermitted)) ? .denied : .notAsked
        }.value
    }
}
