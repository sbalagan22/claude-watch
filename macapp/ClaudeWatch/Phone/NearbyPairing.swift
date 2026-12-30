import SwiftUI
import WatchLink

/// A phone nearby that asks to be paired, on the panel.
struct NearbyRequest: Equatable {
    var phone: UUID
    var name: String
    var digits: String
    /// Confirmed here; the phone's owner still has to.
    var isAccepted = false
}

struct NearbyPairingCard: View {
    let request: NearbyRequest
    let answer: (Bool) -> Void

    var body: some View {
        VStack(spacing: 0) {
            Icon(.phone, size: 34).foregroundStyle(Palette.accentText)
            Text("Pair with \(request.name)?").font(Typography.title).multilineTextAlignment(.center).padding(.top, 14)
            Text(request.digits).font(.system(size: 34, weight: .semibold, design: .rounded)).monospacedDigit()
                .padding(.vertical, 14)
                .accessibilityLabel(request.digits.map(String.init).joined(separator: " "))
            Text(request.isAccepted ? "Now tap “They match” on your iPhone."
                 : "Pair only if your iPhone shows the same code. It can then read your chats, send messages and answer permissions.")
                .foregroundStyle(Palette.muted).multilineTextAlignment(.center).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button(request.isAccepted ? "Cancel" : "Don’t pair") { answer(false) }.buttonStyle(.app)
                if !request.isAccepted { Button("Pair") { answer(true) }.buttonStyle(.app(.primary)) }
            }
            .padding(.top, 18)
        }
        .padding(24).frame(maxWidth: .infinity)
    }
}
