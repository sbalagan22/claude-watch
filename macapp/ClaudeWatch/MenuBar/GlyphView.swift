import AppKit

/// The gem inside the status item's button.
///
/// Changing `button.image` makes AppKit lay out and redraw the whole status
/// item, and then a copy of it for every other display. At 8 frames a second
/// that measured over 4% CPU. Here a new frame only swaps the layer's image,
/// which measures about 0.3%, so animating costs barely more than sitting still.
///
/// macOS shows the other displays a copy of the item, and makes that copy only
/// when the item redraws. So with more than one menu bar `refreshCopies` asks
/// for a full redraw on some of the frames; see `StatusItemController`.
///
/// `draw(_:)` still paints the current frame properly. AppKit calls it when it
/// copies the item for another display, using that display's appearance.
final class GlyphView: NSView {
    private var frameShown = TrayFrame(state: .noSessions)

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Metrics.statusIconSize, height: Metrics.statusIconSize))
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Clicks belong to the button.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ frame: TrayFrame, refreshCopies: Bool = false) {
        guard frame != frameShown else { return }
        let onlyIndexChanged = frame.state == frameShown.state && frame.isAnimating == frameShown.isAnimating
            && frame.isNearLimit == frameShown.isNearLimit
        frameShown = frame
        guard onlyIndexChanged, !refreshCopies, let layer else {
            // A real change: redraw, which also refreshes the other displays.
            needsDisplay = true
            superview?.needsDisplay = true
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = image(for: effectiveAppearance)
        CATransaction.commit()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext,
              let image = image(for: NSAppearance.currentDrawing()) else { return }
        context.draw(image, in: bounds)
    }

    override func viewDidChangeEffectiveAppearance() {
        needsDisplay = true
    }

    private func image(for appearance: NSAppearance) -> CGImage? {
        TrayIcon.image(frameShown, appearance: appearance, scale: window?.backingScaleFactor ?? 2)
    }
}
