import AppKit

/// One frame of the menu bar icon.
struct TrayFrame: Hashable {
    var state: IconState
    var index = 0
    /// False with Reduce Motion or animation off: the state's still picture.
    var isAnimating = false
    /// Working with a limit at 90% or more: the gem is amber.
    var isNearLimit = false
}

extension IconState {
    /// Frames and seconds per frame. One frame means it never moves. Failed
    /// and limit reached are still because nothing is happening any more.
    var frames: (count: Int, duration: TimeInterval) {
        switch self {
        case .working, .doneUnseen: (10, 0.125)
        case .needsYou:             (2, 0.5)
        case .noSessions, .idle, .waiting, .failed, .limitReached: (1, 0)
        }
    }

    var animates: Bool { frames.count > 1 }

    /// These take the menu bar's own colour, black or white.
    var isMonochrome: Bool {
        switch self {
        case .noSessions, .idle, .waiting, .working: true
        case .needsYou, .doneUnseen, .failed, .limitReached: false
        }
    }
}

/// Loads the provided PNGs, once each.
@MainActor
enum TrayIcon {
    private struct Key: Hashable {
        var file: String
        var isDark: Bool
        var isNearLimit: Bool
    }

    private static var cache: [Key: CGImage] = [:]

    static func image(_ frame: TrayFrame, appearance: NSAppearance, scale: CGFloat) -> CGImage? {
        let isDark = [.darkAqua, .vibrantDark].contains(
            appearance.bestMatch(from: [.aqua, .darkAqua, .vibrantLight, .vibrantDark]))
        let file = path(frame, isDark: isDark) + (scale > 1 ? "@2x" : "")
        let key = Key(file: file, isDark: isDark, isNearLimit: frame.isNearLimit)
        if let hit = cache[key] { return hit }

        guard let url = Bundle.main.url(forResource: file, withExtension: "png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let loaded = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let image = frame.state.isMonochrome ? tinted(loaded, frame.isNearLimit ? PaletteNS.warning(isDark: isDark) : CGColor(gray: isDark ? 1 : 0, alpha: 1)) : loaded
        cache[key] = image
        return image
    }

    static func path(_ frame: TrayFrame, isDark: Bool) -> String {
        let folder = frame.state.isMonochrome ? "template" : isDark ? "dark-bar" : "light-bar"
        let name = frame.state.assetName
        guard frame.state.animates else { return "tray/\(folder)/\(name)" }
        let index = frame.index < 10 ? "0\(frame.index)" : "\(frame.index)"
        return "tray/\(folder)/\(name)-\(frame.isAnimating ? index : "still")"
    }

    /// Template images are black with transparency.
    private static func tinted(_ image: CGImage, _ color: CGColor) -> CGImage? {
        let area = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: area)
        context.setBlendMode(.sourceIn)
        context.setFillColor(color)
        context.fill(area)
        return context.makeImage()
    }
}
