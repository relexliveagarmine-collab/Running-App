import Foundation
import CoreBluetooth

final class BluetoothService: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    enum Kind: String, Hashable {
        case hr, csc, power

        var label: String {
            switch self {
            case .hr: return "Heart rate"
            case .csc: return "Cadence"
            case .power: return "Power"
            }
        }

        var symbol: String {
            switch self {
            case .hr: return "heart.fill"
            case .csc: return "arrow.triangle.2.circlepath"
            case .power: return "bolt.fill"
            }
        }
    }

    enum LinkState { case idle, connecting, connected }

    struct Device: Identifiable, Equatable {
        let id: UUID
        var name: String
        var kinds: Set<Kind>
        var link: LinkState
        var lastSeen: Date?          // nil = not seen during the current scan
        var alreadyConnected: Bool   // connected to the iPhone (or another app) before Runex asked
        var connected: Bool { link == .connected }
    }

    static let hrService = CBUUID(string: "180D")
    static let cscService = CBUUID(string: "1816")
    static let powerService = CBUUID(string: "1818")
    static let hrChar = CBUUID(string: "2A37")
    static let cscChar = CBUUID(string: "2A5B")
    static let powerChar = CBUUID(string: "2A63")

    @Published private(set) var state: CBManagerState = .unknown
    @Published private(set) var devices: [Device] = []
    @Published private(set) var scanning = false
    @Published private(set) var message: String?
    @Published private(set) var hr: Int?
    @Published private(set) var cadence: Int?
    @Published private(set) var power: Int?
    @Published private(set) var hrDeviceName: String?

    private var central: CBCentralManager!
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var lastHR = Date.distantPast
    private var lastCadence = Date.distantPast
    private var lastPower = Date.distantPast
    private var lastCrankChange = Date()
    private var crank: (revs: UInt16, time: UInt16)?
    private var pruneTimer: Timer?
    private let savedKey = "runex.sensors"

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: nil)
    }

    // MARK: Fresh readings (nil when a sensor stopped sending)

    func freshHR() -> Int? { Date().timeIntervalSince(lastHR) < 6 ? hr : nil }
    func freshCadence() -> Int? { Date().timeIntervalSince(lastCadence) < 6 ? cadence : nil }
    func freshPower() -> Int? { Date().timeIntervalSince(lastPower) < 6 ? power : nil }

    // MARK: Saved sensors

    private func savedIDs() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: savedKey) ?? [])
    }

    func isSaved(_ id: UUID) -> Bool { savedIDs().contains(id.uuidString) }

    private func setSaved(_ id: UUID, _ on: Bool) {
        var s = savedIDs()
        if on { s.insert(id.uuidString) } else { s.remove(id.uuidString) }
        UserDefaults.standard.set(Array(s), forKey: savedKey)
    }

    // MARK: Scanning

    func startScan() {
        message = nil
        guard central.state == .poweredOn else { return }
        scanning = true

        // Forget who was "nearby" last time. Only devices seen in this scan count.
        for i in devices.indices {
            devices[i].alreadyConnected = false
            if devices[i].link != .connected { devices[i].lastSeen = nil }
        }

        // Sensors that are already connected to the iPhone do not advertise, so a normal scan never
        // finds them. Ask iOS for them directly.
        let pairs: [(CBUUID, Kind)] = [(Self.hrService, .hr), (Self.cscService, .csc), (Self.powerService, .power)]
        for (uuid, kind) in pairs {
            for p in central.retrieveConnectedPeripherals(withServices: [uuid]) {
                peripherals[p.identifier] = p
                p.delegate = self
                upsert(p, kinds: [kind], seen: true, already: true)
            }
        }

        central.scanForPeripherals(withServices: [Self.hrService, Self.cscService, Self.powerService],
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        pruneTimer?.invalidate()
        pruneTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.prune() }
    }

    func stopScan() {
        central.stopScan()
        scanning = false
        pruneTimer?.invalidate()
        pruneTimer = nil
    }

    private func prune() {
        let cutoff = Date().addingTimeInterval(-15)
        for i in devices.indices where devices[i].link == .idle {
            if let seen = devices[i].lastSeen, seen < cutoff { devices[i].lastSeen = nil }
        }
    }

    // MARK: Connecting

    func connect(_ id: UUID) {
        guard let p = peripherals[id] else { return }
        message = nil
        p.delegate = self
        central.cancelPeripheralConnection(p)      // clears any stuck earlier attempt
        setLink(id, .connecting)
        setSaved(id, true)
        central.connect(p, options: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in self?.connectTimeout(id) }
    }

    private func connectTimeout(_ id: UUID) {
        guard let d = devices.first(where: { $0.id == id }), d.link == .connecting, let p = peripherals[id] else { return }
        central.cancelPeripheralConnection(p)
        setLink(id, .idle)
        message = "Could not connect to \(d.name). Make sure the strap is on and worn, and not connected to another app or phone. Close other fitness apps and try again."
    }

    /// Disconnects and stops reconnecting automatically.
    func forget(_ id: UUID) {
        setSaved(id, false)
        if let p = peripherals[id] { central.cancelPeripheralConnection(p) }
        if let d = devices.first(where: { $0.id == id }), d.kinds.contains(.hr) {
            hr = nil
            hrDeviceName = nil
            lastHR = Date.distantPast
        }
        devices.removeAll { $0.id == id }
    }

    private func reconnectSaved() {
        let ids = savedIDs().compactMap { UUID(uuidString: $0) }
        guard !ids.isEmpty else { return }
        for p in central.retrievePeripherals(withIdentifiers: ids) {
            peripherals[p.identifier] = p
            p.delegate = self
            upsert(p, kinds: [], seen: false, already: false)
            setLink(p.identifier, .connecting)
            central.connect(p, options: nil)      // completes whenever the strap turns on
        }
    }

    private func setLink(_ id: UUID, _ link: LinkState) {
        if let i = devices.firstIndex(where: { $0.id == id }) { devices[i].link = link }
    }

    private func upsert(_ p: CBPeripheral, kinds: Set<Kind>, seen: Bool, already: Bool = false, name: String? = nil) {
        let title = p.name ?? name ?? "Sensor"
        if let i = devices.firstIndex(where: { $0.id == p.identifier }) {
            devices[i].name = title
            devices[i].kinds.formUnion(kinds)
            if seen { devices[i].lastSeen = Date() }
            if already { devices[i].alreadyConnected = true }
        } else {
            devices.append(Device(id: p.identifier, name: title, kinds: kinds, link: .idle,
                                  lastSeen: seen ? Date() : nil, alreadyConnected: already))
        }
    }

    // MARK: CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        state = central.state
        if central.state == .poweredOn { reconnectSaved() }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        peripherals[peripheral.identifier] = peripheral
        var kinds = Set<Kind>()
        if let uuids = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] {
            if uuids.contains(Self.hrService) { kinds.insert(.hr) }
            if uuids.contains(Self.cscService) { kinds.insert(.csc) }
            if uuids.contains(Self.powerService) { kinds.insert(.power) }
        }
        let local = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        upsert(peripheral, kinds: kinds, seen: true, name: local)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.delegate = self
        upsert(peripheral, kinds: [], seen: true)
        setLink(peripheral.identifier, .connected)
        message = nil
        peripheral.discoverServices([Self.hrService, Self.cscService, Self.powerService])
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        if isSaved(peripheral.identifier) {
            setLink(peripheral.identifier, .connecting)
            central.connect(peripheral, options: nil)   // reconnects as soon as the sensor is back
        } else {
            setLink(peripheral.identifier, .idle)
        }
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        setLink(peripheral.identifier, .idle)
        message = "Connection failed. Make sure no other app is using the strap."
    }

    // MARK: CBPeripheralDelegate

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        for s in peripheral.services ?? [] {
            peripheral.discoverCharacteristics(nil, for: s)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        var kinds = Set<Kind>()
        for c in service.characteristics ?? [] {
            if c.uuid == Self.hrChar { kinds.insert(.hr); peripheral.setNotifyValue(true, for: c) }
            if c.uuid == Self.cscChar { kinds.insert(.csc); peripheral.setNotifyValue(true, for: c) }
            if c.uuid == Self.powerChar { kinds.insert(.power); peripheral.setNotifyValue(true, for: c) }
        }
        upsert(peripheral, kinds: kinds, seen: false)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value else { return }
        let b = [UInt8](data)
        if characteristic.uuid == Self.hrChar {
            parseHR(b, name: peripheral.name)
        } else if characteristic.uuid == Self.cscChar {
            parseCSC(b)
        } else if characteristic.uuid == Self.powerChar {
            parsePower(b)
        }
    }

    // MARK: Parsing (Bluetooth SIG formats)

    private func parseHR(_ b: [UInt8], name: String?) {
        guard b.count >= 2 else { return }
        let value: Int
        if b[0] & 0x01 == 0 {
            value = Int(b[1])
        } else {
            guard b.count >= 3 else { return }
            value = Int(b[1]) | (Int(b[2]) << 8)
        }
        guard value > 0 else { return }
        hr = value
        lastHR = Date()
        hrDeviceName = name
    }

    private func parseCSC(_ b: [UInt8]) {
        guard b.count >= 1 else { return }
        let flags = b[0]
        var o = 1
        if flags & 0x01 != 0 { o += 6 }               // skip wheel data
        if flags & 0x02 != 0, b.count >= o + 4 {
            let revs = UInt16(b[o]) | (UInt16(b[o + 1]) << 8)
            let time = UInt16(b[o + 2]) | (UInt16(b[o + 3]) << 8)
            let now = Date()
            if let prev = crank {
                let dr = Int(revs &- prev.revs)
                let dt = Int(time &- prev.time)       // units of 1/1024 s
                if dt > 0 {
                    cadence = min(250, Int(Double(dr) * 1024.0 * 60.0 / Double(dt)))
                    lastCadence = now
                    lastCrankChange = now
                } else if now.timeIntervalSince(lastCrankChange) > 3 {
                    cadence = 0
                    lastCadence = now
                }
            }
            crank = (revs, time)
        }
    }

    private func parsePower(_ b: [UInt8]) {
        guard b.count >= 4 else { return }
        let raw = UInt16(b[2]) | (UInt16(b[3]) << 8)
        power = max(0, Int(Int16(bitPattern: raw)))
        lastPower = Date()
    }
}
