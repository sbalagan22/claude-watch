import AppKit
import SwiftUI

/// The panel under the menu bar icon. A borderless window rather than a popover,
/// because the design has no arrow.
///
/// It is exactly as tall as its content, stays put at the top as rows come and
/// go, and closes on Esc, on a click elsewhere, or when another window takes
/// over. The owner drops it when it closes, which frees its views and timers.
final class PanelWindow: NSPanel, NSWindowDelegate {
    private let onClose: () -> Void
    private let context: AppContext
    private weak var anchor: NSView?
    private var clickMonitor: Any?

    init(context: AppContext, anchor: NSView, onClose: @escaping () -> Void) {
        self.onClose = onClose
        self.anchor = anchor
        self.context = context
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        appearance = NSAppearance(named: .darkAqua)
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        animationBehavior = .none
        delegate = self

        let host = NSHostingController(rootView: PanelView(context: context).clipShape(.rect(cornerRadius: Metrics.panelCorner)))
        host.sizingOptions = [.preferredContentSize]
        contentViewController = host
    }

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { if !context.goBack() { close() } }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        context.handleKey(event) || super.performKeyEquivalent(with: event)
    }

    func open() {
        contentViewController?.view.layoutSubtreeIfNeeded()
        place()
        let moves = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if moves { alphaValue = 0 }
        makeKeyAndOrderFront(nil)
        if moves {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Motion.open
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                animator().alphaValue = 1
            }
        }
        // Only sees clicks in other apps; the icon's own click toggles.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
    }

    override func close() {
        guard contentViewController != nil else { return }
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        delegate = nil
        super.close()
        contentViewController = nil
        onClose()
    }

    func windowDidResignKey(_ notification: Notification) { close() }
    func windowDidResize(_ notification: Notification) { place() }

    /// Centred under the icon, kept on its screen.
    private func place() {
        guard let anchor, let window = anchor.window, let screen = window.screen ?? NSScreen.main else { return }
        var icon = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        // A full menu bar parks the icon off every screen; use the top right.
        if window.screen == nil {
            icon = NSRect(x: screen.visibleFrame.maxX, y: screen.visibleFrame.maxY, width: 0, height: 0)
        }
        let area = screen.visibleFrame.insetBy(dx: Metrics.screenMargin, dy: Metrics.screenMargin)
        let x = min(max(icon.midX - frame.width / 2, area.minX), max(area.minX, area.maxX - frame.width))
        let top = icon.minY - Metrics.panelGap
        let origin = NSPoint(x: x.rounded(), y: (top - frame.height).rounded())
        if origin != frame.origin { setFrameOrigin(origin) }
    }
}
