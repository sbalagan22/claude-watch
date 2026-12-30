import AppKit
import SwiftUI
import XCTest
@testable import ClaudeWatch

/// What VoiceOver reads and what the keyboard does, in a real window.
@MainActor
final class WindowAccessTests: XCTestCase {
    private var context: AppContext!
    private var window: NSWindow!

    override func setUp() async throws {
        // SwiftUI builds what VoiceOver reads only once something asks for it.
        NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"),
                      with: NSNumber(value: true), with: "AXEnhancedUserInterface" as NSString)
        context = AppContext(model: IconModel(), services: Services(
            data: NoSessionData(), usage: NoUsage(), permissions: FakePermissions(),
            alerts: NoAlerts(), updates: AppUpdater(), shortcuts: GlobalShortcuts()))
    }
    override func tearDown() async throws { window?.close(); Preferences.shared.animationEnabled = true }

    func testEveryControlHasALabel() async throws {
        for tab in SettingsTab.allCases {
            try await show(SettingsView(context: context, tab: tab))
            let controls = elements().filter { [.button, .checkBox, .popUpButton, .menuButton].contains($0.role) }
            XCTAssertGreaterThan(controls.count, 5, "\(tab): \(elements())")
            print("VOICEOVER \(tab): \(controls)")
            XCTAssertEqual(controls.filter { $0.label.isEmpty }.map(\.role), [], "\(tab) has a control without a name")
        }
    }

    func testCommandNumberChangesTheSection() async throws {
        try await show(SettingsView(context: context))
        XCTAssertTrue(elements().contains { $0.label == "Launch at login" })
        XCTAssertTrue(window.performKeyEquivalent(with: key("4", code: 21, .command)))
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(elements().contains { $0.label.hasPrefix("Open the panel") }, "\(elements())")
    }

    func testReturnMovesOnboardingOn() async throws {
        try await show(OnboardingView(context: context, step: .welcome))
        XCTAssertTrue(window.performKeyEquivalent(with: key("\r", code: 36, [])))
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(elements().contains { $0.label == "Step 2 of 4" }, "\(elements())")
    }

    func testEscapeAndCommandWCloseTheWindow() async throws {
        for (text, code, flags) in [("\u{1b}", UInt16(53), NSEvent.ModifierFlags()), ("w", 13, .command)] {
            try await show(SettingsView(context: context))
            window.styleMask.insert(.closable)
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            try await Task.sleep(for: .milliseconds(200))
            try XCTSkipUnless(window.isKeyWindow, "another app kept the keyboard")
            XCTAssertTrue(window.performKeyEquivalent(with: key(text, code: code, flags)))
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertFalse(window.isVisible)
        }
    }

    /// Settings, from "Remove hooks" to a deleted history, with the real
    /// installer and database in the tests' own home folder.
    func testRemovingHooksThenDeletingHistoryWithTheButtons() async throws {
        let support = Paths.supportDirectory, database = support.appending(path: UsageHistory.fileName)
        XCTAssertTrue(support.path.contains("test-home") && Paths.claudeSettings.path.contains("test-home"))
        let data = DataService()
        context = AppContext(model: IconModel(), services: Services(
            data: data, usage: data, permissions: FakePermissions(), alerts: NoAlerts(), updates: NoUpdates(), shortcuts: NoShortcuts()))
        try HookInstaller.current().install()
        data.start()
        defer {
            data.stop()
            try? HookInstaller.current().uninstall()
            try? UsageHistory(support: support).delete(defaults: XCTUnwrap(UserDefaults(suiteName: "cw-unused")))
        }
        try await until("the database") { FileManager.default.fileExists(atPath: database.path) }
        let store = try UsageStore(file: database)
        let usage = MessageUsage(id: "m", session: "s", at: Date(), model: "claude-opus-5-6", output: 1000)
        try store.save([.usage(usage, cwd: "/code/secret")], path: "/t.jsonl", offset: 1, inode: 1)
        func replies() throws -> Int { try store.totals(session: "s").replies }

        try await show(SettingsView(context: context, tab: .integrations))
        try await until("Remove hooks") { self.press("Remove hooks") }
        try await until("the offer") { self.elements().contains { $0.label == "Delete history" } }
        XCTAssertFalse(HookInstaller.isInstalled)
        XCTAssertEqual(try replies(), 1, "kept unless asked")

        for (choice, left) in [("Keep", 1), ("Delete", 0)] {
            XCTAssertTrue(press("Delete history"))
            try await until("the question") { self.window.attachedSheet != nil }
            let buttons = try XCTUnwrap(window.attachedSheet?.contentView).descendants(NSButton.self)
            try XCTUnwrap(buttons.first { $0.title == choice }).performClick(nil)
            try await until("closed") { self.window.attachedSheet == nil }
            try await Task.sleep(for: .milliseconds(400))
            XCTAssertEqual(try replies(), left, choice)
        }
        try await until("the offer goes") { !self.elements().contains { $0.label == "Delete history" } }
    }

    private func until(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<100 { if done() { return }; try await Task.sleep(for: .milliseconds(50)) }
        XCTFail("timed out: \(what) \(elements())")
    }

    private func press(_ label: String) -> Bool {
        var queue: [Any] = window.contentView?.accessibilityChildren() ?? []
        while let next = queue.popLast() as? NSObject {
            let name = NSSelectorFromString("accessibilityLabel"), press = NSSelectorFromString("accessibilityPerformPress")
            if next.responds(to: name), next.perform(name)?.takeUnretainedValue() as? String == label, next.responds(to: press) {
                next.perform(press)
                return true
            }
            let children = NSSelectorFromString("accessibilityChildren")
            if next.responds(to: children) { queue += next.perform(children)?.takeUnretainedValue() as? [Any] ?? [] }
        }
        return false
    }

    /// Reduce Motion takes the same path as the app's own switch.
    func testTheIconHoldsStillWithoutAnimation() async throws {
        Preferences.shared.animationEnabled = false
        try await show(MovingIcon(state: .working, size: 64))
        let still = try await twoFrames()
        XCTAssertEqual(still.0, still.1)
        Preferences.shared.animationEnabled = true
        try await show(MovingIcon(state: .working, size: 64))
        let moving = try await twoFrames()
        XCTAssertNotEqual(moving.0, moving.1)
    }

    private func twoFrames() async throws -> (Data?, Data?) {
        let first = frame()
        try await Task.sleep(for: .milliseconds(300))
        return (first, frame())
    }

    private func frame() -> Data? {
        let view = window.contentView!
        let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: image)
        return image.tiffRepresentation
    }

    private func show(_ view: some View) async throws {
        window?.close()
        let host = NSHostingView(rootView: view)
        host.frame.size = host.fittingSize
        window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(300))
    }

    private struct Element: CustomStringConvertible {
        let role: NSAccessibility.Role
        let label: String
        var description: String { "\(role.rawValue) “\(label)”" }
    }

    private func elements() -> [Element] {
        var found: [Element] = [], queue: [Any] = window.contentView?.accessibilityChildren() ?? []
        // SwiftUI's nodes answer these messages without adopting the protocol.
        func ask(_ item: NSObject, _ message: String) -> Any? {
            let selector = NSSelectorFromString(message)
            return item.responds(to: selector) ? item.perform(selector)?.takeUnretainedValue() : nil
        }
        while let next = queue.popLast() {
            guard let item = next as? NSObject, let role = ask(item, "accessibilityRole") as? String,
                  !["AXScrollBar", "AXValueIndicator"].contains(role) else { continue }
            let label = ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"]
                .compactMap { ask(item, $0) as? String }.first { !$0.isEmpty } ?? ""
            found.append(Element(role: .init(rawValue: role), label: label))
            queue += ask(item, "accessibilityChildren") as? [Any] ?? []
        }
        return found
    }

    private func key(_ text: String, code: UInt16, _ flags: NSEvent.ModifierFlags) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                         windowNumber: window.windowNumber, context: nil, characters: text,
                         charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
    }
}

private extension NSView {
    func descendants<T: NSView>(_ type: T.Type) -> [T] {
        subviews.flatMap { ([$0 as? T].compactMap(\.self)) + $0.descendants(type) }
    }
}
