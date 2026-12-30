import SwiftUI
import WatchLink

struct RootView: View {
    @Environment(PhoneModel.self) private var model

    var body: some View {
        ZStack {
            if model.mac == nil {
                PairView().transition(.opacity)
            } else {
                HomeView().transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: model.mac == nil)
    }
}

/// One line on top of what was last known, while there is no connection.
struct ConnectionBanner: View {
    @Environment(PhoneModel.self) private var model

    var body: some View {
        if let text = model.connectionText {
            HStack(spacing: 10) {
                if model.phase == .connecting { ProgressView().controlSize(.small) } else { Glyph("ui/warning").foregroundStyle(Palette.warning) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(text.title).font(.subheadline.weight(.semibold))
                    if let detail = text.detail { Text(detail).font(.footnote).foregroundStyle(Palette.muted) }
                }
                Spacer(minLength: 0)
                if model.phase == .offline(.unreachable) { Button("Try again") { model.reconnect() }.font(.footnote.weight(.semibold)).tint(Palette.accentText) }
            }
            .card(Palette.raised, padding: 12)
            .accessibilityElement(children: .contain)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

extension PhoneModel {
    var connectionText: (title: String, detail: String?)? {
        let name = mac?.name ?? "your Mac"
        let since = lastSeen.map { " Last seen \(Format.ago(Date().timeIntervalSince($0)))." } ?? ""
        return switch phase {
        case .connected, .notPaired: nil
        case .connecting: (lastSeen == nil ? "Connecting to \(name)" : "Reconnecting to \(name)", nil)
        case .offline(.unreachable):
            ("Can’t reach \(name)", "It may be asleep, offline or on another network, or iPhone access is off.\(since)")
        case .offline(.removed):
            ("\(name) doesn’t know this iPhone any more", "Unpair it in Settings, then pair it again.")
        case .offline(.otherVersion(let version)):
            ("The two apps don’t match", version > LinkVersion.current ? "Update Claude Watch on this iPhone." : "Update Claude Watch on your Mac.")
        }
    }
}
