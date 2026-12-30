import CoreImage.CIFilterBuiltins
import SwiftUI
import WatchLink

/// The switch, the pairing code and the paired phones.
struct PhoneSettings: View {
    let phone: PhoneService?
    @Bindable private var preferences = Preferences.shared
    @State private var problem: String?

    var body: some View {
        KitCard {
            KitToggleRow(title: "iPhone access", note: note, isFirst: true, isOn: $preferences.phoneAccess)
        }
        if preferences.phoneAccess, let phone {
            if let code = phone.code {
                PairingCard(code: code) { phone.cancelPairing() }
            } else {
                KitCard {
                    KitRow(title: "Pair an iPhone", note: "Over Bluetooth, or with a code to scan. For 2 minutes.", isFirst: true) {
                        Button("Pair") {
                            problem = nil
                            Task {
                                do { try await phone.beginPairing() } catch { problem = "The code could not be made. Check that this Mac is on a network." }
                            }
                        }
                        .buttonStyle(.app(.primary))
                    }
                }
            }
            if !phone.phones.isEmpty {
                KitCard {
                    ForEach(phone.phones) { item in
                        KitRow(title: item.name, note: phone.connected.contains(item.id) ? "Connected now"
                               : "Paired \(item.addedAt.formatted(date: .abbreviated, time: .omitted))", isFirst: item == phone.phones.first) {
                            Button("Remove") {
                                problem = nil
                                Task {
                                    do { try await phone.remove(item) } catch { problem = "The Keychain didn’t let go of \(item.name). It is still paired." }
                                }
                            }
                            .buttonStyle(.app)
                        }
                    }
                }
            }
        }
        SettingsProblem(text: problem ?? failure)
        Text("Your iPhone talks to this Mac directly, encrypted, on the same Wi-Fi or over Tailscale. It can read chats, send messages, answer permissions, and see usage. It can’t run commands of its own. Bluetooth is only used to pair and to wake the app for alerts.")
            .kitSub().fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
    }

    private var note: String {
        guard preferences.phoneAccess else { return "Off. Nothing listens on the network." }
        return switch phone?.status {
        case .on: phone?.phones.isEmpty == true ? "On. Open Claude Watch on your iPhone and tap this Mac." : "On, for paired iPhones only"
        case .starting: "Starting"
        default: "Not running"
        }
    }

    private var failure: String? {
        if preferences.phoneAccess, case .failed(let reason) = phone?.status { reason } else { nil }
    }
}

private struct PairingCard: View {
    let code: PairingCode
    let cancel: () -> Void
    private let image: NSImage?

    init(code: PairingCode, cancel: @escaping () -> Void) {
        self.code = code
        self.cancel = cancel
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(code.text.utf8)
        filter.correctionLevel = "L"
        image = filter.outputImage.map { output in
            let picture = NSImage(size: output.extent.size)
            picture.addRepresentation(NSCIImageRep(ciImage: output))
            return picture
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            if let image {
                Image(nsImage: image).interpolation(.none).resizable().frame(width: 196, height: 196)
                    .padding(10).background(.white, in: .rect(cornerRadius: 9))
                    .accessibilityLabel("Pairing code")
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Open Claude Watch on your iPhone and tap this Mac, or scan this").fixedSize(horizontal: false, vertical: true).font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.text)
                TimelineView(.periodic(from: .now, by: 1)) { time in
                    Text("Works for \(Format.duration(code.expires.timeIntervalSince(time.date)))").monospacedDigit().kitSub()
                }
                Text(code.addresses.isEmpty ? "This Mac has no network address right now." : "Don’t share a picture of it.").kitSub()
                Spacer(minLength: 0)
                Button("Cancel", action: cancel).buttonStyle(.app)
            }
            .fixedSize(horizontal: false, vertical: false)
            Spacer(minLength: 0)
        }
        .padding(16)
        .kitSurface(Palette.card, radius: 11)
    }
}
