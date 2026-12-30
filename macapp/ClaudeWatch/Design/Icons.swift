import AppKit
import SwiftUI

/// The provided 16px interface icons, in the current text colour.
enum UIIcon: String, CaseIterable {
    case appearance, back, branch, check, integrations, notifications, phone, search, settings, shortcuts, terminal, todo, usage, warning
    case inProgress = "in-progress"
}

/// The provided state icons, drawn still. In the panel only the text moves.
extension IconState {
    var assetName: String {
        switch self {
        case .noSessions:   "no-sessions"
        // The gem at rest; the words say what it waits for.
        case .idle, .waiting: "idle"
        case .working:      "working"
        case .needsYou:     "needs-you"
        case .doneUnseen:   "done"
        case .failed:       "failed"
        case .limitReached: "limit-reached"
        }
    }

    var color: Color {
        switch self {
        case .noSessions:            Palette.off
        case .idle, .working, .waiting: Palette.text
        case .needsYou, .doneUnseen: Palette.accentText
        case .failed, .limitReached: Palette.failed
        }
    }
}

struct Icon: View {
    private let image: NSImage
    private let size: CGFloat

    init(_ icon: UIIcon, size: CGFloat = Metrics.iconSize) {
        image = AssetImage.template("ui/\(icon.rawValue)")
        self.size = size
    }

    /// The icon alone; set the colour with `IconState.color`.
    init(_ state: IconState, size: CGFloat = Metrics.rowIconSize) {
        image = AssetImage.template("still/\(state.assetName)")
        self.size = size
    }

    var body: some View {
        Image(nsImage: image)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

@MainActor
private enum AssetImage {
    private static var cache: [String: NSImage] = [:]

    static func template(_ name: String) -> NSImage {
        if let hit = cache[name] { return hit }
        let image = Bundle.main.url(forResource: name, withExtension: "svg").flatMap(NSImage.init(contentsOf:))
            ?? NSImage(size: NSSize(width: 1, height: 1))
        image.isTemplate = true
        cache[name] = image
        return image
    }
}
