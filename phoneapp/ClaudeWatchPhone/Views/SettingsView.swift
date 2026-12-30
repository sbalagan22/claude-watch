import SwiftUI
import WatchLink

struct SettingsView: View {
    @Environment(PhoneModel.self) private var model
    @Bindable private var settings = PhoneSettings.shared
    @Environment(\.scenePhase) private var scene
    @State private var address = ""
    @State private var isUnpairing = false
    @State private var isPairing = false
    @State private var areAlertsAllowed: Bool?

    var body: some View {
        Group {
            Form { Group {
                Section {
                    ForEach(model.macs, id: \.phoneID) { mac in
                        Button { model.select(mac) } label: {
                            HStack {
                                Label(mac.name, systemImage: "laptopcomputer").foregroundStyle(Palette.text)
                                Spacer()
                                if mac.phoneID == model.mac?.phoneID { Image(systemName: "checkmark").fontWeight(.semibold) }
                            }
                        }
                        .accessibilityAddTraits(mac.phoneID == model.mac?.phoneID ? .isSelected : [])
                    }
                    Button("Pair another Mac") { isPairing = true }
                } header: { Text("Your Macs") } footer: {
                    if model.macs.count > 1 { Text("The app shows one Mac at a time and alerts you about that one.") }
                }
                Section {
                    LabeledContent("Connection", value: connection)
                    TextField("Tailscale name or address", text: $address)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                        .onSubmit { model.setExtraAddress(address) }
                    Button("Unpair \(model.mac?.name ?? "this Mac")", role: .destructive) { isUnpairing = true }
                } header: { Text(model.mac?.name ?? "Mac") } footer: {
                    Text("Away from home, the app reaches your Mac over Tailscale if both have it. The address is found while pairing; type one here if it changed.")
                }
                Section {
                    if areAlertsAllowed == false {
                        Button("Turn on notifications in Settings") { open(UIApplication.openNotificationSettingsURLString) }
                    } else if areAlertsAllowed == nil {
                        Button("Allow notifications") { Task { areAlertsAllowed = await model.alerts.ask() } }
                    }
                    Toggle("All notifications", isOn: $settings.alertsOn).fontWeight(.semibold)
                    Group {
                        alert("Needs you", .needsYou)
                        alert("Done", .done)
                        alert("Failed", .failed)
                        alert("Limit reached", .limit)
                    }
                    .disabled(!settings.alertsOn)
                    LabeledContent("After you leave the app", value: wakes)
                    Menu("Send a test alert") {
                        Button("Needs you") { model.alerts.test(.needsYou) }
                        Button("Done") { model.alerts.test(.done) }
                        Button("Failed") { model.alerts.test(.failed) }
                        Button("Limit reached") { model.alerts.test(.limit) }
                    }
                    .disabled(areAlertsAllowed != true || !settings.alertsOn)
                } header: { Text("Alerts on this iPhone") } footer: {
                    Text("Once you leave the app, your Mac wakes it over Bluetooth, so alerts keep coming while the two are near each other, in about the same room. Further away they can be late or not come. If you swipe the app away or restart the iPhone, none come until you open it again. A test alert takes 4 seconds, and on silent the iPhone buzzes if Settings › Sounds & Haptics › Haptics allows it.")
                }
                Section {
                    Toggle("Dynamic Island and lock screen", isOn: $settings.showsIsland)
                } footer: {
                    Text("Shows the session that matters most, with its time. iOS removes it after 8 hours, or if you swipe it away; opening the app brings it back.")
                }
                if let alerts = model.state?.macAlerts {
                    Section {
                        macAlert("Needs you", alerts, \.needsYou)
                        macAlert("Done", alerts, \.done)
                        macAlert("Failed", alerts, \.failed)
                        macAlert("Limit reached", alerts, \.limit)
                    } header: { Text("Banners on your Mac") }
                    .disabled(!model.isConnected)
                }
                Section {
                    Toggle("Read Claude’s replies aloud", isOn: $settings.readsAloud)
                } header: { Text("Voice") } footer: {
                    Text("Reads new replies in the chat you have open. What you say is turned into text on this iPhone only.")
                }
                Section {
                    Toggle("Ask for Face ID to open the app", isOn: Binding(get: { settings.locksApp }, set: { on in
                        Task { if await Owner.check(on ? "Lock Claude Watch" : "Stop locking Claude Watch") { settings.locksApp = on } }
                    }))
                    .disabled(!Owner.canCheck)
                } header: { Text("Privacy") } footer: {
                    Text(Owner.canCheck ? "The last chats you opened are kept on this iPhone, encrypted, until you unpair." : "Set a passcode on this iPhone to use this.")
                }
            }
            .listRowBackground(Palette.card) }
            .scrollContentBackground(.hidden).background(Palette.panel.ignoresSafeArea()).navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
        }
        .sheet(isPresented: $isPairing) { PairView(isExtra: true) }
        .onChange(of: model.mac?.phoneID, initial: true) { address = model.mac?.extraAddress ?? "" }
        .onDisappear { model.setExtraAddress(address) }
        .task(id: scene) { areAlertsAllowed = await model.alerts.isAllowed() }
        .onChange(of: settings.showsIsland) { if settings.showsIsland { model.showIsland() } else { model.island.end() } }
        .onChange(of: settings.readsAloud) { if !settings.readsAloud { model.speaker.stop() } }
        .confirmationDialog("Unpair \(model.mac?.name ?? "this Mac")?", isPresented: $isUnpairing, titleVisibility: .visible) {
            Button("Unpair", role: .destructive) { model.unpair() }
        } message: {
            Text("Its chats on this iPhone are deleted. Remove the iPhone on that Mac as well, under Settings, iPhone.")
        }
    }

    private var wakes: String {
        switch model.nudges.status {
        case .listening: "On"
        case .looking: "Looking for your Mac"
        case .bluetoothOff: "Bluetooth is off"
        case .denied: "Bluetooth not allowed"
        case .off: "Off"
        }
    }

    private var connection: String {
        switch model.phase {
        case .connected: "Connected"
        case .connecting: "Connecting"
        case .offline(.unreachable): "Can’t be reached"
        case .offline(.removed): "Pairing removed"
        case .offline(.otherVersion): "Different version"
        case .notPaired: "Not paired"
        }
    }

    private func alert(_ title: String, _ kind: LinkAlert.Kind) -> some View {
        Toggle(title, isOn: Binding(get: { settings.alerts.contains(kind) }, set: {
            if $0 { settings.alerts.insert(kind) } else { settings.alerts.remove(kind) }
        }))
    }

    private func macAlert(_ title: String, _ alerts: LinkMacAlerts, _ key: WritableKeyPath<LinkMacAlerts, Bool>) -> some View {
        Toggle(title, isOn: Binding(get: { alerts[keyPath: key] }, set: {
            var changed = alerts
            changed[keyPath: key] = $0
            model.setMacAlerts(changed)
        }))
    }

    private func open(_ address: String) {
        if let url = URL(string: address) { UIApplication.shared.open(url) }
    }
}
