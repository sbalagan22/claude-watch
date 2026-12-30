#if os(macOS)
import AppKit
#endif
import SwiftUI
import WatchLink

/// The palette, from `design/claude-watch-assets/tokens.css`. Dark only.
/// Nothing outside this file defines a colour. The iPhone app uses it too.
enum Palette {
    // Surfaces
    static let base   = Color(hex: 0x0F0F0E)
    static let panel  = Color(hex: 0x151514)
    static let card   = Color(hex: 0x1C1C1A)
    static let raised = Color(hex: 0x20201D)
    static let code   = Color(hex: 0x0E0E0D)
    static let menu   = Color(hex: 0x242421)
    static let footer = Color(hex: 0x1A1A18)
    static let track  = Color(hex: 0x33332F)
    static let fill   = Color(hex: 0xD5D3CA)
    static let ringTrack = Color(hex: 0x3A3A36)
    static let skeleton  = Color(hex: 0x2A2A27)
    static let line   = text.opacity(0.09)

    // Text
    static let text  = Color(hex: 0xFAF9F5)
    static let muted = Color(hex: 0xA8A69D)
    static let off   = Color(hex: 0x8A8880)

    // State
    /// Fills only. Orange text is `accentText`, which is readable on dark.
    static let accent     = Color(hex: 0xD97757)
    static let accentText = Color(hex: 0xE88B69)
    static let onAccent   = Color(hex: 0x141413)
    static let failed     = Color(hex: 0xE0675A)
    static let failedFill = Color(hex: 0xE88478)
    /// Close to a limit.
    static let warning    = Color(hex: 0xF2B84B)
    static let ok         = Color(hex: 0x9DBB8A)

    // Controls
    static let field       = text.opacity(0.06)
    static let button      = text.opacity(0.09)
    static let buttonHover = text.opacity(0.15)
    static let accentHover = Color(hex: 0xE58665)
    /// Around a session that needs you.
    static let needsYouRing = accentText.opacity(0.3)
    static let switchOff    = Color(hex: 0x4A4A45)

    /// Usage heatmap, low to high.
    static let heat = [0x232320, 0x54382D, 0x8A523D, 0xBF6A4D, 0xF39A78].map { Color(hex: $0) }

    static func text(for state: SessionState) -> Color {
        switch state {
        case .needsYou, .done: accentText
        case .failed:          failed
        case .working:         text
        case .waiting, .scheduled, .idle: muted
        }
    }
}

#if os(macOS)
/// The same colours for AppKit.
enum PaletteNS {
    static let panel = NSColor(Palette.panel)
    /// Darker on a light menu bar, to stay readable.
    /// The limit ring in the menu bar. nil is the bar's own black or white.
    static func limit(_ level: LimitRingView.Level, isDark: Bool) -> NSColor? {
        switch level {
        case .normal:   nil
        case .half:     NSColor(Color(hex: isDark ? 0xF7D34A : 0xB88A00))
        case .high:     NSColor(Color(hex: isDark ? 0xFF9038 : 0xCC5A00))
        case .critical: NSColor(Color(hex: isDark ? 0xFF5548 : 0xCC2418))
        }
    }

    static func warning(isDark: Bool) -> CGColor { NSColor(isDark ? Palette.warning : Color(hex: 0xB06A00)).cgColor }
}
#endif

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red:   Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >>  8) & 0xFF) / 255,
                  blue:  Double( hex        & 0xFF) / 255)
    }
}
