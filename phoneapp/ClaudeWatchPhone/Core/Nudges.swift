import CoreBluetooth
import Observation
import WatchLink

/// Listens for the Mac's tap on the shoulder. iOS keeps this up while the app
/// sleeps, and starts the app again for it, unless the app was swiped away.
@MainActor
@Observable
final class Nudges: NSObject, @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    enum Status { case off, denied, bluetoothOff, looking, listening }
    private(set) var status = Status.off

    @ObservationIgnored var received: (LinkAlert.Kind?) -> Void = { _ in }
    @ObservationIgnored private var manager: CBCentralManager?
    @ObservationIgnored private var peripheral: CBPeripheral?
    @ObservationIgnored private var mac: PairedMac?
    @ObservationIgnored private var newest = Date.distantPast

    private var service: CBUUID? { mac.map { CBUUID(nsuuid: LinkNudge.service(macID: $0.id)) } }
    private var channel: CBUUID? { mac.map { CBUUID(nsuuid: LinkNudge.channel(phoneID: $0.phoneID)) } }

    func start(_ mac: PairedMac) {
        guard mac.phoneID != self.mac?.phoneID else { return }
        stop()
        self.mac = mac
        manager = CBCentralManager(delegate: self, queue: nil, options: [CBCentralManagerOptionRestoreIdentifierKey: "claude-watch.mac"])
    }

    func stop() {
        if let manager, manager.state == .poweredOn {
            manager.stopScan()
            if let peripheral { manager.cancelPeripheralConnection(peripheral) }
        }
        manager?.delegate = nil
        (manager, peripheral, mac, status) = (nil, nil, nil, .off)
    }

    /// Both ways at once: a Mac changes its Bluetooth address now and then, so
    /// waiting for the old one alone could last forever.
    private func look() {
        guard let manager, manager.state == .poweredOn, let service else { return }
        status = .looking
        if let peripheral {
            if peripheral.state == .connected { return peripheral.discoverServices([service]) }
            manager.connect(peripheral)
        }
        manager.scanForPeripherals(withServices: [service])
    }

    func centralManager(_ manager: CBCentralManager, willRestoreState state: [String: Any]) {
        peripheral = (state[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral])?.first
        peripheral?.delegate = self
    }

    func centralManagerDidUpdateState(_ manager: CBCentralManager) {
        switch manager.state {
        case .poweredOn: look()
        case .unauthorized: status = .denied
        default: status = .bluetoothOff
        }
    }

    func centralManager(_ manager: CBCentralManager, didDiscover found: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        if let peripheral, peripheral.identifier != found.identifier { manager.cancelPeripheralConnection(peripheral) }
        manager.stopScan()
        peripheral = found
        found.delegate = self
        manager.connect(found)
    }

    func centralManager(_ manager: CBCentralManager, didConnect connected: CBPeripheral) {
        guard connected.identifier == peripheral?.identifier, let service else { return }
        manager.stopScan()
        connected.discoverServices([service])
    }

    func centralManager(_ manager: CBCentralManager, didFailToConnect failed: CBPeripheral, error: Error?) { lost(failed) }
    func centralManager(_ manager: CBCentralManager, didDisconnectPeripheral gone: CBPeripheral, error: Error?) { lost(gone) }

    private func lost(_ gone: CBPeripheral) {
        if gone.identifier == peripheral?.identifier || peripheral == nil { look() }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let channel, let found = peripheral.services?.first(where: { $0.uuid == service }) else {
            // The Mac is there and Claude Watch isn't. Wait until it says so.
            self.peripheral = nil
            manager?.cancelPeripheralConnection(peripheral)
            return
        }
        peripheral.discoverCharacteristics([channel], for: found)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        if let found = service.characteristics?.first(where: { $0.uuid == channel }) { peripheral.setNotifyValue(true, for: found) }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        status = characteristic.isNotifying ? .listening : .looking
    }

    /// Claude Watch on the Mac was quit, opened, or has other phones.
    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidated: [CBService]) { look() }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let mac, let data = characteristic.value, let nudge = LinkNudge(data, key: mac.key), nudge.date > newest else { return }
        newest = nudge.date
        received(nudge.kind)
    }
}
