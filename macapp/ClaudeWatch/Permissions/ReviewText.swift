import AppKit
import SwiftUI

extension Metrics {
    static let reviewTextHeight: CGFloat = 280
}

/// AppKit text, which stays quick with very long input and wraps by character so
/// nothing is ever off to the side. Text is forced left to right.
struct ReviewText: NSViewRepresentable {
    let lines: [ReviewContent.Line]

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        if let text = scroll.documentView as? NSTextView {
            text.isEditable = false
            text.textContainerInset = NSSize(width: Metrics.space4, height: Metrics.space8)
            text.backgroundColor = NSColor(Palette.code)
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? NSTextView, context.coordinator.lines != lines else { return }
        context.coordinator.lines = lines
        text.textStorage?.setAttributedString(Self.attributed(lines))
        text.scroll(.zero)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        let width = proposal.width ?? Metrics.panelWidth
        var height = Metrics.reviewTextHeight
        if lines.reduce(0, { $0 + $1.text.utf16.count + 1 }) < 4000 {
            let inner = width - 4 * Metrics.space8
            let used = Self.attributed(lines).boundingRect(with: NSSize(width: inner, height: .greatestFiniteMagnitude),
                                                           options: [.usesLineFragmentOrigin]).height
            height = min(height, ceil(used) + 2 * Metrics.space8 + Metrics.space4)
        }
        return CGSize(width: width, height: height)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var lines: [ReviewContent.Line] = [] }

    static func attributed(_ lines: [ReviewContent.Line]) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byCharWrapping
        paragraph.baseWritingDirection = .leftToRight
        let out = NSMutableAttributedString()
        for (i, line) in lines.enumerated() {
            var attributes: [NSAttributedString.Key: Any] = [
                .font: PermissionLine.font,
                .paragraphStyle: paragraph,
                .foregroundColor: NSColor(line.kind == .note ? Palette.muted : Palette.text),
                .writingDirection: [NSWritingDirection.leftToRight.rawValue | NSWritingDirectionFormatType.override.rawValue],
            ]
            if line.kind == .added { attributes[.backgroundColor] = NSColor(Palette.ok).withAlphaComponent(0.18) }
            if line.kind == .removed { attributes[.backgroundColor] = NSColor(Palette.failed).withAlphaComponent(0.18) }
            let start = out.length
            out.append(NSAttributedString(string: line.text + (i < lines.count - 1 ? "\n" : ""), attributes: attributes))
            // Written-out hidden characters stand out.
            var search = NSRange(location: start, length: out.length - start)
            while true {
                let hit = (out.string as NSString).range(of: "⟨U\\+[0-9A-F]+⟩", options: .regularExpression, range: search)
                guard hit.location != NSNotFound else { break }
                out.addAttributes([.foregroundColor: NSColor(Palette.failed), .backgroundColor: NSColor(Palette.failed).withAlphaComponent(0.18)], range: hit)
                search = NSRange(location: NSMaxRange(hit), length: out.length - NSMaxRange(hit))
            }
        }
        return out
    }
}
