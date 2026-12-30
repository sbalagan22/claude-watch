import AppKit
import SwiftUI

/// The official logo, for onboarding and About. The menu bar uses the state
/// icons, never this. Two sizes ship so small marks stay sharp.
struct BrandMark: View {
    let size: CGFloat

    var body: some View {
        Image(nsImage: Self.image(for: size))
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    private static let small: NSImage = load("AppMarkSmall")
    private static let large: NSImage = load("AppMark")

    private static func image(for size: CGFloat) -> NSImage {
        size <= 32 ? small : large
    }

    private static func load(_ name: String) -> NSImage {
        guard let url = Bundle.main.url(forResource: name, withExtension: "png"),
              let image = NSImage(contentsOf: url) else {
            // Test hosts have no bundle resources; an empty image keeps layout
            // honest without crashing.
            return NSImage(size: NSSize(width: 1, height: 1))
        }
        return image
    }
}
