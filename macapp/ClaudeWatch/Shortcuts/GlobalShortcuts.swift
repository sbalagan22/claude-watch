import AppKit
import Carbon.HIToolbox
import Observation

/// The shortcuts that work in every app. Carbon's hot keys need no
/// Accessibility permission, unlike a global event monitor.
@MainActor
@Observable
final class GlobalShortcuts: ShortcutRegistering {
    /// Another app has these, so macOS would not hand them over.
    private(set) var refused: Set<ShortcutAction> = []
    /// Set while a new shortcut is typed, so pressing the old one records it
    /// instead of running it.
    var isRecording = false { didSet { if isRecording != oldValue { register() } } }

    @ObservationIgnored private var keys: [EventHotKeyRef] = []
    @ObservationIgnored private var handler: EventHandlerRef?
    @ObservationIgnored private var perform: (@MainActor (ShortcutAction) -> Void)?

    func start(perform: @escaping @MainActor (ShortcutAction) -> Void) {
        self.perform = perform
        installHandler()
        watch()
    }

    func stop() {
        perform = nil
        unregister()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    private func watch() {
        guard perform != nil else { return }
        withObservationTracking {
            for action in ShortcutAction.allCases { _ = Preferences.shared.shortcut(action) }
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.watch() }
        }
        register()
    }

    private func register() {
        unregister()
        guard perform != nil, !isRecording else { return }
        var failed: Set<ShortcutAction> = []
        for (index, action) in ShortcutAction.allCases.enumerated() where action.isGlobal {
            let combo = Preferences.shared.shortcut(action)
            var key: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x4357_4B59 /* CWKY */, id: UInt32(index))
            let status = RegisterEventHotKey(UInt32(combo.keyCode), combo.carbonModifiers, id,
                                             GetApplicationEventTarget(), 0, &key)
            if status == noErr, let key { keys.append(key) } else { failed.insert(action) }
        }
        if refused != failed { refused = failed }
    }

    private func unregister() {
        keys.forEach { UnregisterEventHotKey($0) }
        keys.removeAll()
    }

    private func installHandler() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, owner in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard let owner, ShortcutAction.allCases.indices.contains(Int(id.id)) else { return OSStatus(eventNotHandledErr) }
            let action = ShortcutAction.allCases[Int(id.id)]
            let address = UInt(bitPattern: owner)
            // Carbon delivers application events on the main thread.
            MainActor.assumeIsolated {
                guard let pointer = UnsafeRawPointer(bitPattern: address) else { return }
                Unmanaged<GlobalShortcuts>.fromOpaque(pointer).takeUnretainedValue().perform?(action)
            }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
}

extension KeyCombo {
    private static let names: [Int: (key: String, menu: Int)] = [
        kVK_Space: ("Space", 0x20), kVK_Return: ("↩", 0x0D), kVK_Tab: ("⇥", 0x09), kVK_Delete: ("⌫", 0x08),
        kVK_LeftArrow: ("←", NSLeftArrowFunctionKey), kVK_RightArrow: ("→", NSRightArrowFunctionKey),
        kVK_UpArrow: ("↑", NSUpArrowFunctionKey), kVK_DownArrow: ("↓", NSDownArrowFunctionKey),
        kVK_F1: ("F1", NSF1FunctionKey), kVK_F2: ("F2", NSF2FunctionKey), kVK_F3: ("F3", NSF3FunctionKey),
        kVK_F4: ("F4", NSF4FunctionKey), kVK_F5: ("F5", NSF5FunctionKey), kVK_F6: ("F6", NSF6FunctionKey),
        kVK_F7: ("F7", NSF7FunctionKey), kVK_F8: ("F8", NSF8FunctionKey), kVK_F9: ("F9", NSF9FunctionKey),
        kVK_F10: ("F10", NSF10FunctionKey), kVK_F11: ("F11", NSF11FunctionKey), kVK_F12: ("F12", NSF12FunctionKey),
    ]

    /// nil unless ⌘, ⌥ or ⌃ is held: a bare letter would swallow typing.
    init?(event: NSEvent) {
        guard !event.modifierFlags.isDisjoint(with: [.command, .option, .control]) else { return nil }
        let key = Self.names[Int(event.keyCode)]?.key ?? event.characters(byApplyingModifiers: [])?.uppercased() ?? ""
        guard !key.isEmpty else { return nil }
        self.init(keyCode: event.keyCode, modifiers: event.modifierFlags, key: key)
    }

    /// For `NSMenuItem.keyEquivalent`.
    var menuKey: String {
        Self.names[Int(keyCode)].flatMap { UnicodeScalar($0.menu) }.map(String.init) ?? key.lowercased()
    }

    private var held: [(symbol: String, spoken: String, carbon: Int)] {
        [(NSEvent.ModifierFlags.control, "⌃", "Control", controlKey), (.option, "⌥", "Option", optionKey),
         (.shift, "⇧", "Shift", shiftKey), (.command, "⌘", "Command", cmdKey)]
            .filter { modifiers.contains($0.0) }.map { (symbol: $0.1, spoken: $0.2, carbon: $0.3) }
    }
    var symbols: [String] { held.map(\.symbol) + [key] }
    var spoken: String {
        let names = ["↩": "Return", "⌫": "Delete", "⇥": "Tab", "←": "Left", "→": "Right", "↑": "Up", "↓": "Down"]
        return (held.map(\.spoken) + [names[key] ?? key]).joined(separator: " ")
    }
    var carbonModifiers: UInt32 { UInt32(held.reduce(0) { $0 | $1.carbon }) }
}
