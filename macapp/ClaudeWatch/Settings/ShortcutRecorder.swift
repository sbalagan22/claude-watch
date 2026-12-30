import AppKit
import SwiftUI

/// Shows a shortcut as key caps. Click it, or press Space on it, then type the
/// new one. Esc keeps the old one.
struct ShortcutRecorder: View {
    let action: ShortcutAction
    let shortcuts: GlobalShortcuts?
    /// Explains why a typed shortcut was not taken; nil clears it.
    let onProblem: (String?) -> Void

    @State private var monitor: Any?

    private var combo: KeyCombo { Preferences.shared.shortcut(action) }

    var body: some View {
        Button { monitor == nil ? record() : finish() } label: {
            Group {
                if monitor == nil { KeyCaps(keys: combo.symbols) } else { Text("Type a shortcut") }
            }
            .frame(minWidth: 96)
        }
        .buttonStyle(.app)
        .overlay { if monitor != nil { RoundedRectangle(cornerRadius: 7).strokeBorder(Palette.accent, lineWidth: 2) } }
        .accessibilityLabel("\(action.title), \(monitor == nil ? combo.spoken : "type a shortcut")")
        .accessibilityHint("Records a new shortcut")
        .onDisappear(perform: finish)
    }

    private func record() {
        onProblem(nil)
        shortcuts?.isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { event in
            if event.type == .leftMouseDown { finish(); return event }
            if event.keyCode == 53 { finish(); return nil }
            take(event)
            return nil
        }
    }

    private func take(_ event: NSEvent) {
        guard let new = KeyCombo(event: event) else {
            onProblem("Hold ⌘, ⌥ or ⌃ as well.")
            return
        }
        if let other = ShortcutAction.allCases.first(where: { $0 != action && Preferences.shared.shortcut($0).matches(event) }) {
            onProblem("\(new.display) is already used for “\(other.title)”.")
            return
        }
        onProblem(nil)
        Preferences.shared.setShortcut(new == action.defaultCombo ? nil : new, for: action)
        finish()
    }

    private func finish() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        shortcuts?.isRecording = false
    }
}
