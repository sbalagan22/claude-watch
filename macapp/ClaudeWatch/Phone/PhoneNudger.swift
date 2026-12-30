import CoreBluetooth
import WatchLink

@MainActor
protocol PhoneWaking: AnyObject {
    /// A phone started or stopped listening.
    var changed: () -> Void { get set }
    var hasListeners: Bool { get }
    /// A phone nearby that wants to pair says something, or went away.
    var heard: (UUID, NearbyMessage?) -> Void { get set }
    func reply(_ message: NearbyMessage, to phone: UUID)
    func update(macID: String, phones: [PairedPhone], offersPairing: Bool)
    func stop()
    func send(_ kind: LinkAlert.Kind?)
}

/// Wakes paired iPhones nearby over Bluetooth, because iOS puts their app to
/// sleep soon after it is left, and lets a new one pair. Runs only with "iPhone access" on. The
/// details then travel over the usual connection.
@MainActor
final class PhoneNudger: NSObject, PhoneWaking, @preconcurrency CBPeripheralManagerDelegate {
    var changed: () -> Void = {}
    var heard: (UUID, NearbyMessage?) -> Void = { _, _ in }
    private var manager: CBPeripheralManager?
    private var offersPairing = false
    private var pairing: (service: CBMutableService, line: CBMutableCharacteristic)?
    private var strangers: [UUID: (central: CBCentral, pieces: NearbyPieces)] = [:]
    private var replies: [(phone: UUID, piece: Data)] = []
    private var nudges: CBMutableService?
    private var macID = ""
    private var phones: [PairedPhone] = []
    private var channels: [String: CBMutableCharacteristic] = [:]
    private var listening: Set<String> = []
    /// What Bluetooth had no room for yet, the newest per phone.
    private var waiting: [String: LinkAlert.Kind?] = [:]

    var hasListeners: Bool { !listening.isEmpty }

    func update(macID: String, phones: [PairedPhone], offersPairing: Bool) {
        let isNew = macID != self.macID || phones.map(\.id) != self.phones.map(\.id), offerChanged = offersPairing != self.offersPairing
        guard isNew || offerChanged else { return }
        (self.macID, self.phones, self.offersPairing) = (macID, phones, offersPairing)
        guard !phones.isEmpty || offersPairing else { return stop() }
        guard let manager else { return manager = CBPeripheralManager(delegate: self, queue: nil) }
        guard manager.state == .poweredOn else { return }
        if isNew { publishNudges(manager) }
        if offerChanged { publishPairing(manager) }
        advertise(manager)
    }

    func stop() {
        manager?.stopAdvertising()
        manager?.removeAllServices()
        manager?.delegate = nil
        manager = nil
        (macID, phones, channels, listening, waiting) = ("", [], [:], [], [:])
        (offersPairing, pairing, strangers, replies, nudges) = (false, nil, [:], [], nil)
        changed()
    }

    func send(_ kind: LinkAlert.Kind?) {
        for id in listening { send(kind, to: id) }
    }

    private func send(_ kind: LinkAlert.Kind?, to id: String) {
        guard let manager, let channel = channels[id], let phone = phones.first(where: { $0.id == id }),
              let data = LinkNudge(kind: kind).sealed(for: phone.key) else { return }
        if manager.updateValue(data, for: channel, onSubscribedCentrals: nil) { waiting[id] = nil }
        // News is not replaced by a change that is none.
        else if kind != nil || waiting[id] == nil { waiting[id] = .some(kind) }
    }

    /// There is room for one service. Phones that are paired find the other one
    /// again once pairing is over; the ones already connected don't look for it.
    private func advertise(_ manager: CBPeripheralManager) {
        manager.stopAdvertising()
        guard let service = pairing?.service ?? nudges else { return }
        manager.startAdvertising([CBAdvertisementDataServiceUUIDsKey: [service.uuid]])
    }

    private func publishPairing(_ manager: CBPeripheralManager) {
        if let pairing { manager.remove(pairing.service) }
        (pairing, strangers, replies) = (nil, [:], [])
        guard offersPairing else { return }
        let line = CBMutableCharacteristic(type: CBUUID(nsuuid: NearbyMessage.channel), properties: [.write, .notify], value: nil, permissions: .writeable)
        let service = CBMutableService(type: CBUUID(nsuuid: NearbyMessage.service), primary: true)
        service.characteristics = [line]
        pairing = (service, line)
        manager.add(service)
    }

    func reply(_ message: NearbyMessage, to phone: UUID) {
        guard let central = strangers[phone]?.central else { return }
        replies += NearbyPieces.split(message, size: min(central.maximumUpdateValueLength, 180)).map { (phone, $0) }
        sendReplies()
    }

    private func sendReplies() {
        guard let manager, let line = pairing?.line else { return }
        while let next = replies.first {
            if let central = strangers[next.phone]?.central, !manager.updateValue(next.piece, for: line, onSubscribedCentrals: [central]) { return }
            replies.removeFirst()
        }
    }

    func peripheralManager(_ manager: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
        guard let first = requests.first else { return }
        manager.respond(to: first, withResult: .success)
        for request in requests where request.characteristic.uuid == pairing?.line.uuid {
            let id = request.central.identifier
            guard strangers[id] != nil || strangers.count < 4, let piece = request.value else { continue }
            var pieces = strangers[id]?.pieces ?? NearbyPieces()
            let message = try? pieces.add(piece)
            strangers[id] = (request.central, pieces)
            if let message { heard(id, message) }
        }
    }

    private func publishNudges(_ manager: CBPeripheralManager) {
        if let nudges { manager.remove(nudges) }
        (listening, waiting, channels, nudges) = ([], [:], [:], nil)
        guard !phones.isEmpty else { return changed() }
        channels = Dictionary(uniqueKeysWithValues: phones.map {
            ($0.id, CBMutableCharacteristic(type: CBUUID(nsuuid: LinkNudge.channel(phoneID: $0.id)), properties: .notify, value: nil, permissions: []))
        })
        let service = CBMutableService(type: CBUUID(nsuuid: LinkNudge.service(macID: macID)), primary: true)
        service.characteristics = Array(channels.values)
        nudges = service
        manager.add(service)
        changed()
    }

    func peripheralManagerDidUpdateState(_ manager: CBPeripheralManager) {
        if manager.state == .poweredOn {
            manager.removeAllServices()
            (nudges, pairing) = (nil, nil)
            publishNudges(manager)
            publishPairing(manager)
            return advertise(manager)
        }
        listening = []
        changed()
    }

    func peripheralManager(_ manager: CBPeripheralManager, central: CBCentral, didSubscribeTo characteristic: CBCharacteristic) {
        guard let id = channels.first(where: { $0.value.uuid == characteristic.uuid })?.key else { return }
        listening.insert(id)
        changed()
    }

    func peripheralManager(_ manager: CBPeripheralManager, central: CBCentral, didUnsubscribeFrom characteristic: CBCharacteristic) {
        if characteristic.uuid == pairing?.line.uuid {
            strangers[central.identifier] = nil
            return heard(central.identifier, nil)
        }
        guard let (id, channel) = channels.first(where: { $0.value.uuid == characteristic.uuid }),
              channel.subscribedCentrals?.isEmpty != false else { return }
        listening.remove(id)
        changed()
    }

    func peripheralManagerIsReady(toUpdateSubscribers manager: CBPeripheralManager) {
        sendReplies()
        for (id, kind) in waiting { send(kind, to: id) }
    }
}
