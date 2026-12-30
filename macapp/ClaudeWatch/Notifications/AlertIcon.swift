import AppKit
import SwiftUI
import UserNotifications

/// The state icon on the right of a banner. macOS always puts the app's own
/// icon on the left.
@MainActor
enum AlertIcon {
    static func attachment(for kind: Alert.Kind) -> UNNotificationAttachment? {
        let icon: IconState = switch kind {
        case .needsYou:     .needsYou
        case .done:         .doneUnseen
        case .failed:       .failed
        case .limitReached, .limitNear: .limitReached
        case .limitReset:   .idle
        case .waiting:      .waiting
        }
        let renderer = ImageRenderer(content: Icon(icon, size: 64).foregroundStyle(icon.color)
            .padding(18).background(Palette.base, in: .rect(cornerRadius: 24)))
        renderer.scale = 2
        guard let image = renderer.cgImage,
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return nil }
        // The system moves the file away, so each banner needs its own.
        let file = FileManager.default.temporaryDirectory.appending(path: "alert-\(UUID().uuidString).png")
        guard (try? data.write(to: file)) != nil else { return nil }
        return try? UNNotificationAttachment(identifier: "state", url: file)
    }
}
