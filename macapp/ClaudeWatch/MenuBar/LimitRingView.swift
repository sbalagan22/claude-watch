import AppKit

/// The 5 hour limit to the left of the gem: a ring with the percentage in it.
///
/// Its own view, so it is only redrawn when the figure changes and never with
/// the gem's animation.
final class LimitRingView: NSView {
    static let size: CGFloat = 20

    /// From these percentages on.
    enum Level: Equatable {
        case normal, half, high, critical

        init(percent: Double) {
            self = percent >= 90 ? .critical : percent >= 75 ? .high : percent >= 50 ? .half : .normal
        }
    }

    /// nil when it isn't known.
    private(set) var percent: Double?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.size, height: Self.size))
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Clicks belong to the button.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ percent: Double?) {
        // Whole numbers are all it shows.
        let new = percent.map { min(max($0, 0), 100).rounded(.down) }
        guard new != self.percent else { return }
        self.percent = new
        needsDisplay = true
        // The other displays show a copy of the whole item.
        superview?.needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua, .vibrantLight, .vibrantDark])
            .map { [.darkAqua, .vibrantDark].contains($0) } ?? false
        let plain = isDark ? NSColor.white : .black
        let lineWidth: CGFloat = 2.2
        let centre = NSPoint(x: bounds.midX, y: bounds.midY)
        let radius = (min(bounds.width, bounds.height) - lineWidth) / 2

        let track = NSBezierPath()
        track.appendArc(withCenter: centre, radius: radius, startAngle: 0, endAngle: 360)
        track.lineWidth = lineWidth
        plain.withAlphaComponent(0.25).setStroke()
        track.stroke()

        if let percent, percent > 0 {
            let arc = NSBezierPath()
            arc.appendArc(withCenter: centre, radius: radius, startAngle: 90, endAngle: 90 - 3.6 * percent, clockwise: true)
            arc.lineWidth = lineWidth
            arc.lineCapStyle = percent < 100 ? .round : .butt
            (PaletteNS.limit(Level(percent: percent), isDark: isDark) ?? plain).setStroke()
            arc.stroke()
        }

        let text = percent.map { String(Int($0)) } ?? "–"
        let label = NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: text.count > 2 ? 7 : 9, weight: .bold),
            .foregroundColor: plain,
        ])
        // Centred on the digits themselves, not on the line they stand on.
        let box = label.boundingRect(with: bounds.size, options: [.usesDeviceMetrics])
        label.draw(with: NSRect(x: centre.x - box.midX, y: centre.y - box.midY, width: 0, height: 0), options: [])
    }
}
