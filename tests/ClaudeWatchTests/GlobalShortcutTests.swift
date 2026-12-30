import Carbon.HIToolbox
import XCTest
@testable import ClaudeWatch

@MainActor
final class GlobalShortcutTests: XCTestCase {
    /// Hands the app the event macOS sends for a pressed hot key.
    private func press(_ action: ShortcutAction) {
        var event: EventRef?
        CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event)
        var id = EventHotKeyID(signature: 0x4357_4B59, id: UInt32(ShortcutAction.allCases.firstIndex(of: action)!))
        SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                          MemoryLayout<EventHotKeyID>.size, &id)
        SendEventToEventTarget(event, GetApplicationEventTarget())
        ReleaseEvent(event)
    }

    func testAHotKeyRunsItsActionUntilStopped() {
        let shortcuts = GlobalShortcuts()
        var performed: [ShortcutAction] = []
        shortcuts.start { performed.append($0) }
        press(.openPanel)
        press(.jumpToNext)
        XCTAssertEqual(performed, [.openPanel, .jumpToNext])
        shortcuts.stop()
        press(.openPanel)
        XCTAssertEqual(performed.count, 2)
    }

    func testRecordingNeedsAModifierAndKeepsTheKey() throws {
        func event(_ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                           context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                                           isARepeat: false, keyCode: 36))
        }
        XCTAssertNil(KeyCombo(event: try event([])))
        XCTAssertNil(KeyCombo(event: try event(.shift)))
        let combo = try XCTUnwrap(KeyCombo(event: try event([.command, .shift])))
        XCTAssertEqual(combo.symbols, ["⇧", "⌘", "↩"])
        XCTAssertEqual(combo.spoken, "Shift Command Return")
        XCTAssertEqual(combo.menuKey, "\r")
        XCTAssertEqual(KeyCombo(stored: combo.stored), combo)
    }
}
