import CoreBluetooth
import Observation
import UIKit
import WatchLink

/// Finds Macs that are ready to pair, and pairs with one by comparing digits.
@MainActor
@Observable
final class NearbyMacs: NSObject, @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    struct Found: Identifiable, Equatable { var id: UUID; var name: String }
    enum Step: Equatable {
        case looking, asking
        case comparing(digits: String, macName: String)
        /// Confirmed here; the Mac's owner still has to.
        case waiting(digits: String, macName: String)
    }
    private(set) var found: [Found] = []
    private(set) var step = Step.looking
    private(set) var problem: String?
    private(set) var obstacle: String?

    @ObservationIgnored var paired: (PairedMac) -> Void = { _ in }
    @ObservationIgnored private var manager: CBCentralManager?
    @ObservationIgnored private var peripherals: [UUID: CBPeripheral] = [:]
    @ObservationIgnored private var chosen: CBPeripheral?
    @ObservationIgnored private var channel: CBCharacteristic?
    @ObservationIgnored private var phone: NearbyPhone?
    @ObservationIgnored private var pieces = NearbyPieces()
    @ObservationIgnored private var limit: Task<Void, Never>?

    private let service = CBUUID(nsuuid: NearbyMessage.service)
    private let line = CBUUID(nsuuid: NearbyMessage.channel)

    func start() {
        if manager == nil { manager = CBCentralManager(delegate: self, queue: nil) }
    }

    func stop() {
        reset()
        if manager?.state == .poweredOn { manager?.stopScan() }
        manager?.delegate = nil
        manager = nil
        (found, peripherals) = ([], [:])
    }

    func pair(with mac: Found) {
        guard step == .looking, let peripheral = peripherals[mac.id] else { return }
        problem = nil
        step = .asking
        chosen = peripheral
        peripheral.delegate = self
        manager?.connect(peripheral)
        limit = Task { [weak self] in
            try? await Task.sleep(for: .seconds(12))
            guard !Task.isCancelled, let self, self.step == .asking else { return }
            self.end("Your Mac didn’t answer. Move closer and try again.")
        }
    }

    func confirm() {
        guard case .comparing(let digits, let name) = step, let message = try? phone?.confirm() else { return }
        step = .waiting(digits: digits, macName: name)
        send(message)
    }

    func cancel() {
        send(.refused)
        // Let it go out first.
        let old = chosen
        chosen = nil
        Task { [manager] in
            try? await Task.sleep(for: .milliseconds(400))
            if let old { manager?.cancelPeripheralConnection(old) }
        }
        reset()
    }

    private func end(_ why: String?) {
        problem = why
        reset()
    }

    private func reset() {
        limit?.cancel()
        if let chosen { manager?.cancelPeripheralConnection(chosen) }
        (chosen, channel, phone, pieces, step) = (nil, nil, nil, NearbyPieces(), .looking)
    }

    private func send(_ message: NearbyMessage) {
        guard let chosen, let channel else { return }
        for piece in NearbyPieces.split(message, size: min(chosen.maximumWriteValueLength(for: .withoutResponse), 180)) {
            chosen.writeValue(piece, for: channel, type: .withResponse)
        }
    }

    private func receive(_ message: NearbyMessage) throws {
        switch message {
        case .offer:
            guard let answer = try phone?.answer(message) else { return }
            limit?.cancel()
            step = .comparing(digits: answer.digits, macName: answer.macName)
            send(answer.reply)
        case .grant(let sealed):
            // Only after the digits were confirmed here.
            guard case .waiting = step, let mac = try phone?.open(sealed) else { return }
            reset()
            paired(mac)
        case .refused: end("Your Mac didn’t pair. To try again, click Pair in Claude Watch’s Settings on your Mac, under iPhone.")
        default: throw LinkError.badMessage
        }
    }

    // MARK: - Bluetooth

    func centralManagerDidUpdateState(_ manager: CBCentralManager) {
        obstacle = switch manager.state {
        case .unauthorized: "Allow Bluetooth for Claude Watch in Settings to find your Mac."
        case .poweredOff: "Turn on Bluetooth to find your Mac."
        case .unsupported: "Bluetooth isn’t available here. Scan the code instead."
        default: nil
        }
        if manager.state == .poweredOn {
            manager.scanForPeripherals(withServices: [service])
        } else if step != .looking {
            end(nil)
        }
    }

    func centralManager(_ manager: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        peripherals[peripheral.identifier] = peripheral
        let mac = Found(id: peripheral.identifier, name: peripheral.name ?? "Mac nearby")
        if let index = found.firstIndex(where: { $0.id == mac.id }) { found[index] = mac } else { found.append(mac) }
    }

    func centralManager(_ manager: CBCentralManager, didConnect peripheral: CBPeripheral) { peripheral.discoverServices([service]) }
    func centralManager(_ manager: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) { lost(peripheral) }
    func centralManager(_ manager: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) { lost(peripheral) }

    private func lost(_ peripheral: CBPeripheral) {
        guard peripheral === chosen else { return }
        chosen = nil
        // It may have stopped offering, or have a new address.
        found.removeAll { $0.id == peripheral.identifier }
        end("The connection to your Mac was lost. Try again.")
        if manager?.state == .poweredOn { manager?.scanForPeripherals(withServices: [service]) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let service = peripheral.services?.first(where: { $0.uuid == service }) else { return lost(peripheral) }
        peripheral.discoverCharacteristics([line], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let line = service.characteristics?.first(where: { $0.uuid == line }) else { return lost(peripheral) }
        channel = line
        peripheral.setNotifyValue(true, for: line)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === chosen, characteristic.isNotifying, phone == nil else { return }
        let new = NearbyPhone(name: UIDevice.current.name)
        phone = new
        send(new.hello)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === chosen, let data = characteristic.value else { return }
        do {
            if let message = try pieces.add(data) { try receive(message) }
        } catch LinkError.otherVersion {
            end("The app on your Mac and this one don’t match. Update both.")
        } catch {
            end("Pairing didn’t work. Try again.")
        }
    }
}
