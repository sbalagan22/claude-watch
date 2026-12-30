import AppKit
import SwiftUI

/// The type scale. Nothing outside this file names a font.
enum Typography {
    static let body = Font.system(size: 13)
    static let rowTitle = Font.system(size: 13.5, weight: .semibold)
    static let rowTitleCompact = Font.system(size: 13, weight: .medium)
    static let rowTimeCompact = Font.system(size: 13, weight: .semibold)
    static let secondary = Font.system(size: 12)
    /// How long a session has been at it.
    static let elapsed = Font.system(size: 15, weight: .bold)
    /// The same in the list, as tall as two lines.
    static let rowTime = Font.system(size: 23, weight: .bold)
    /// When it is over, or something is written under it.
    static let rowTimeSmall = Font.system(size: 15, weight: .semibold)
    static let small = Font.system(size: 11.5)
    static let smallStrong = Font.system(size: 11.5, weight: .semibold)
    static let badge = Font.system(size: 10.5, weight: .medium)
    static let button = Font.system(size: 12.5, weight: .medium)
    static let buttonStrong = Font.system(size: 12.5, weight: .semibold)
    static let code = Font.system(size: 12, design: .monospaced)
    /// `code`, for measuring whether a command fits.
    static var codeNS: NSFont { .monospacedSystemFont(ofSize: 12, weight: .regular) }
    static let section = Font.system(size: 12, weight: .semibold)
    static let title = Font.system(size: 17, weight: .semibold)
    static let amount = Font.system(size: 16, weight: .bold)
    static let largeAmount = Font.system(size: 34, weight: .semibold)
    /// The text beside the menu bar icon.
    static var statusBar: NSFont { .systemFont(ofSize: 13, weight: .medium) }
}
