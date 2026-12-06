import Foundation
import CoreBluetooth

enum FTMS {
    static let service = CBUUID(string: "1826")
    static let feature = CBUUID(string: "2ACC")
    static let indoorBike = CBUUID(string: "2AD2")
    static let resistance = CBUUID(string: "2AD6")
    static let power = CBUUID(string: "2AD8")
    static let control = CBUUID(string: "2AD9")
    static let status = CBUUID(string: "2ADA")
    static let info = CBUUID(string: "180A")
    static let model = CBUUID(string: "2A24")
    static let firmware = CBUUID(string: "2A26")

    static func signed(_ bytes: [UInt8], at offset: Int) -> Int {
        Int(Int16(bitPattern: unsigned(bytes, at: offset)))
    }

    static func unsigned(_ bytes: [UInt8], at offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    static func range(_ data: Data?) -> TrainerRange? {
        guard let data, data.count == 6 else { return nil }
        let bytes = Array(data)
        return TrainerRange(minimum: signed(bytes, at: 0), maximum: signed(bytes, at: 2),
                            increment: Int(unsigned(bytes, at: 4)))
    }

    static func resistanceRange(_ data: Data?) -> TrainerRange? {
        if let range = range(data) { return range }
        guard let data, data.count == 3 else { return nil }
        let bytes = Array(data)
        return TrainerRange(minimum: Int(bytes[0]) * 10, maximum: Int(bytes[1]) * 10, increment: Int(bytes[2]) * 10)
    }

    static func load(_ command: Command, legacyResistance: Bool = false) -> [UInt8]? {
        switch command {
        case .stop: return [0x08, 0x01]
        case .power(let watts): return encode(0x05, watts)
        case .resistance(let level):
            if legacyResistance { return UInt8(exactly: level).map { [0x04, $0] } }
            return encode(0x04, level)
        }
    }

    private static func encode(_ opcode: UInt8, _ value: Int) -> [UInt8]? {
        guard let signed = Int16(exactly: value) else { return nil }
        let wire = UInt16(bitPattern: signed)
        return [opcode, UInt8(truncatingIfNeeded: wire), UInt8(wire >> 8)]
    }

    static func telemetry(_ data: Data) -> (watts: Int?, cadence: Double?)? {
        let bytes = Array(data)
        guard bytes.count >= 2 else { return nil }
        let flags = unsigned(bytes, at: 0)
        func has(_ bit: Int) -> Bool { flags & (1 << bit) != 0 }
        let lengths = [2, 2, 2, 2, 3, 1, 2, 2, 5, 1, 1, 2, 2]
        let count = 2 + lengths.enumerated().reduce(0) { total, field in
            total + ((field.offset == 0 ? !has(0) : has(field.offset)) ? field.element : 0)
        }
        guard bytes.count == count || (has(5) && bytes.count == count + 1) else { return nil }
        var index = !has(0) ? 4 : 2
        if has(1) { index += 2 }
        var cadence: Double?
        if has(2) {
            cadence = Double(unsigned(bytes, at: index)) / 2
            index += 2
        }
        if has(3) { index += 2 }
        if has(4) { index += 3 }
        if has(5) { index += bytes.count == count ? 1 : 2 }
        return (has(6) ? signed(bytes, at: index) : nil, cadence)
    }
}

@MainActor
public final class BluetoothTrainer: Trainer {
    public let source: RideSource = .physical
    public private(set) var generation: UInt64 = 0
    public var onEvent: ((UInt64, TrainerEvent) -> Void)?
    private let queue = DispatchQueue(label: "IntervalRoom.bluetooth")
    private lazy var driver = Driver(queue: queue) { [weak self] generation, event in
        DispatchQueue.main.async {
            guard let self, self.generation == generation else { return }
            self.onEvent?(generation, event)
        }
    }

    public init() {}

    public func scan() {
        generation &+= 1
        let driver = self.driver
        let generation = self.generation
        onEvent?(generation, .status(.searching))
        queue.async { driver.scan(generation: generation) }
    }

    public func connect(to id: UUID) {
        let driver = self.driver
        let generation = self.generation
        queue.async { driver.connect(id, generation: generation) }
    }

    public func send(_ command: Command, id: UInt64) {
        let driver = self.driver
        let generation = self.generation
        queue.async { driver.send(command, id: id, generation: generation) }
    }

    public func invalidate() {
        generation &+= 1
        let driver = self.driver
        queue.async { driver.close() }
        onEvent?(generation, .status(.idle))
    }

    public func tick(_ now: TimeInterval) {}
}

private final class Driver: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate, @unchecked Sendable {
    private struct Write {
        let sequence: UInt64
        let opcode: UInt8
        var acknowledged = false
        var result: UInt8?
        let complete: (UInt8) -> Void
    }

    private let queue: DispatchQueue
    private let event: (UInt64, TrainerEvent) -> Void
    private var generation: UInt64 = 0
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var nearby: [UUID: CBPeripheral] = [:]
    private var pending: Write?
    private var sequence: UInt64 = 0
    private var control: CBCharacteristic?
    private var outstandingDiscovery: Set<CBUUID> = []
    private var feature: UInt16 = 0
    private var power: TrainerRange?
    private var resistance: TrainerRange?
    private var legacyResistance = false
    private var model: String?
    private var firmware: String?
    private var controlGranted = false
    private var requestedControl = false
    private var started = false
    private var changing: Command?
    private var applied: Command?
    private var unloading = false

    init(queue: DispatchQueue, event: @escaping (UInt64, TrainerEvent) -> Void) {
        self.queue = queue
        self.event = event
    }

    func scan(generation: UInt64) {
        close()
        self.generation = generation
        central = CBCentralManager(delegate: self, queue: queue)
    }

    func close() {
        central?.stopScan()
        if let peripheral {
            peripheral.delegate = nil
            central?.cancelPeripheralConnection(peripheral)
        }
        peripheral = nil
        central?.delegate = nil
        central = nil
        nearby = [:]
        resetControl()
    }

    private func resetControl() {
        pending = nil
        control = nil
        outstandingDiscovery = []
        feature = 0
        power = nil
        resistance = nil
        legacyResistance = false
        model = nil
        firmware = nil
        controlGranted = false
        requestedControl = false
        started = false
        changing = nil
        applied = nil
        unloading = false
    }

    func connect(_ id: UUID, generation: UInt64) {
        guard self.generation == generation, let central, central.state == .poweredOn,
              peripheral == nil, let selected = nearby[id] else { return }
        central.stopScan()
        peripheral = selected
        resetControl()
        emit(.status(.connecting))
        central.connect(selected)
        queue.asyncAfter(deadline: .now() + 15) { [weak self, weak selected] in
            guard let self, self.generation == generation, let selected, selected === self.peripheral,
                  !self.controlGranted, !self.requestedControl else { return }
            self.failConnection("Trainer setup timed out. Search again.")
        }
    }

    func send(_ command: Command, id: UInt64, generation: UInt64) {
        guard self.generation == generation, controlGranted, pending == nil,
              let bytes = FTMS.load(command, legacyResistance: legacyResistance) else {
            event(generation, .response(id: id, success: false, detail: "Trainer control unavailable"))
            return
        }
        changing = command
        func completion(_ result: UInt8) {
            changing = nil
            unloading = false
            if result == 1 {
                applied = command == .stop ? nil : command
                if command == .stop { started = false }
            }
            emit(.response(id: id, success: result == 1, detail: Self.resultDescription(result)))
            if result == 5 { failConnection("Trainer revoked control. Close other trainer apps and reconnect.") }
        }
        if command == .stop {
            unloading = true
            write(bytes) { result in
                if result == 2, self.resistance?.resolve(0) == 0,
                   let neutral = FTMS.load(.resistance(0), legacyResistance: self.legacyResistance) {
                    self.write(neutral, complete: completion)
                } else {
                    completion(result)
                }
            }
        } else if started {
            write(bytes, complete: completion)
        } else {
            write([0x07]) { result in
                guard result == 1 else { completion(result); return }
                self.started = true
                self.write(bytes, complete: completion)
            }
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === self.central else { return }
        switch central.state {
        case .poweredOn:
            emit(.status(.searching))
            central.scanForPeripherals(withServices: [FTMS.service])
        case .poweredOff:
            removePeripheral()
            emit(.status(.unavailable("Bluetooth is off. Turn it on, then search again.")))
        case .unauthorized:
            removePeripheral()
            emit(.status(.unavailable("Bluetooth access denied. Allow Interval Room in Privacy & Security.")))
        case .unsupported:
            removePeripheral()
            emit(.status(.unavailable("Bluetooth LE is unavailable on this Mac.")))
        case .resetting:
            removePeripheral()
            emit(.status(.unavailable("Bluetooth is resetting. Search again when ready.")))
        case .unknown:
            break
        @unknown default:
            emit(.status(.unavailable("Bluetooth is unavailable.")))
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover device: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard central === self.central else { return }
        nearby[device.identifier] = device
        emit(.devices(nearby.values.map { TrainerDevice(id: $0.identifier, name: $0.name ?? "FTMS trainer") }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }))
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard central === self.central, peripheral === self.peripheral else { return }
        peripheral.delegate = self
        peripheral.discoverServices([FTMS.service, FTMS.info])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard central === self.central, peripheral === self.peripheral else { return }
        failConnection("Connection failed. Search again.")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard central === self.central, peripheral === self.peripheral else { return }
        failConnection("Trainer disconnected. Search again to reconnect.")
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === self.peripheral else { return }
        guard error == nil, let services = peripheral.services,
              let machine = services.first(where: { $0.uuid == FTMS.service }) else {
            failConnection("The trainer does not expose Bluetooth FTMS.")
            return
        }
        peripheral.discoverCharacteristics([FTMS.feature, FTMS.indoorBike, FTMS.power, FTMS.resistance,
                                            FTMS.control, FTMS.status], for: machine)
        if let info = services.first(where: { $0.uuid == FTMS.info }) {
            peripheral.discoverCharacteristics([FTMS.model, FTMS.firmware], for: info)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === self.peripheral else { return }
        if service.uuid == FTMS.info {
            for characteristic in service.characteristics ?? [] where characteristic.properties.contains(.read) {
                peripheral.readValue(for: characteristic)
            }
            return
        }
        guard error == nil, let fields = service.characteristics else {
            failConnection("Could not read trainer services.")
            return
        }
        emit(.status(.dataOnly("Connected. Checking trainer capabilities.")))
        for field in fields {
            switch field.uuid {
            case FTMS.feature, FTMS.power, FTMS.resistance:
                outstandingDiscovery.insert(field.uuid)
                peripheral.readValue(for: field)
            case FTMS.control:
                if field.properties.contains(.indicate) && field.properties.contains(.write) {
                    control = field
                    outstandingDiscovery.insert(field.uuid)
                    peripheral.setNotifyValue(true, for: field)
                }
            case FTMS.indoorBike, FTMS.status:
                outstandingDiscovery.insert(field.uuid)
                peripheral.setNotifyValue(true, for: field)
            default: break
            }
        }
        finishDiscovery()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral else { return }
        outstandingDiscovery.remove(characteristic.uuid)
        if characteristic.uuid == FTMS.indoorBike && (error != nil || !characteristic.isNotifying) {
            failConnection("The trainer did not enable live cycling data.")
            return
        }
        finishDiscovery()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor field: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral else { return }
        let data = error == nil ? field.value : nil
        switch field.uuid {
        case FTMS.feature:
            if let data, data.count >= 8 { feature = FTMS.unsigned(Array(data), at: 4) }
        case FTMS.power:
            power = FTMS.range(data)
        case FTMS.resistance:
            resistance = FTMS.resistanceRange(data)
            legacyResistance = data?.count == 3
        case FTMS.model:
            model = data.flatMap { String(data: $0, encoding: .utf8) }
            updateReady()
        case FTMS.firmware:
            firmware = data.flatMap { String(data: $0, encoding: .utf8) }
            updateReady()
        case FTMS.indoorBike:
            if let data, let telemetry = FTMS.telemetry(data) {
                emit(.telemetry(watts: telemetry.watts, cadence: telemetry.cadence))
            }
        case FTMS.control:
            if let data { indication(Array(data)) }
        case FTMS.status:
            if let data { inspectStatus(Array(data)) }
        default: break
        }
        if outstandingDiscovery.remove(field.uuid) != nil { finishDiscovery() }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral, characteristic.uuid == FTMS.control, let current = pending else { return }
        if error != nil {
            failConnection("Bluetooth could not deliver the control command. Reconnect before resuming.")
        } else {
            pending?.acknowledged = true
            finishWrite(current.sequence)
        }
    }

    private func finishDiscovery() {
        guard outstandingDiscovery.isEmpty, !requestedControl, let peripheral else { return }
        requestedControl = true
        let bike = peripheral.services?.first(where: { $0.uuid == FTMS.service })?
            .characteristics?.first(where: { $0.uuid == FTMS.indoorBike })
        guard control?.isNotifying == true, bike?.isNotifying == true,
              feature & (1 << 3) != 0, let power, power.resolve(0, floor: 0) != nil else {
            emit(.status(.dataOnly("Connected for data. A usable FTMS power range is unavailable.")))
            return
        }
        write([0x00]) { result in
            guard result == 1 else {
                self.emit(.status(.dataOnly("Control denied. Close other trainer apps, then search again.")))
                return
            }
            self.controlGranted = true
            self.emit(.status(.controlGranted))
            self.updateReady()
        }
    }

    private func updateReady() {
        guard controlGranted else { return }
        let manual = feature & (1 << 2) != 0 ? resistance : nil
        emit(.status(.ready(TrainerCapabilities(power: power, resistance: manual,
                                                model: model ?? peripheral?.name, firmware: firmware))))
    }

    private func write(_ bytes: [UInt8], complete: @escaping (UInt8) -> Void) {
        guard let peripheral, let control, pending == nil, let opcode = bytes.first else { complete(4); return }
        sequence &+= 1
        let expected = sequence
        pending = Write(sequence: expected, opcode: opcode, complete: complete)
        peripheral.writeValue(Data(bytes), for: control, type: .withResponse)
        queue.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.pending?.sequence == expected else { return }
            self.failConnection("Trainer command timed out. Search again to reacquire control.")
        }
    }

    private func indication(_ bytes: [UInt8]) {
        guard bytes.count >= 3, bytes[0] == 0x80, let current = pending, current.opcode == bytes[1] else { return }
        pending?.result = bytes[2]
        finishWrite(current.sequence)
    }

    private func finishWrite(_ sequence: UInt64) {
        guard let current = pending, current.sequence == sequence, current.acknowledged, let result = current.result else { return }
        pending = nil
        current.complete(result)
    }

    private func inspectStatus(_ bytes: [UInt8]) {
        guard controlGranted, let opcode = bytes.first else { return }
        if opcode == 0xFF || opcode == 0x01 || opcode == 0x03 || (opcode == 0x02 && started && !unloading) {
            failConnection("Trainer control was interrupted. Search again.")
        } else if !unloading, let applied, bytes.count >= 3 {
            let change: Command
            switch opcode {
            case 0x07: change = .resistance(FTMS.signed(bytes, at: 1))
            case 0x08: change = .power(FTMS.signed(bytes, at: 1))
            default: return
            }
            if change != applied && change != changing {
                failConnection("The trainer changed load outside this ride. Search again.")
            }
        }
    }

    private func removePeripheral() {
        if let peripheral {
            peripheral.delegate = nil
            central?.cancelPeripheralConnection(peripheral)
        }
        peripheral = nil
        resetControl()
    }

    private func failConnection(_ detail: String) {
        removePeripheral()
        emit(.status(.idle))
        emit(.lost(detail))
    }

    private func emit(_ value: TrainerEvent) { event(generation, value) }

    private static func resultDescription(_ code: UInt8) -> String {
        switch code {
        case 1: return "Accepted"
        case 2: return "Unsupported procedure"
        case 3: return "Invalid parameter"
        case 5: return "Control not permitted"
        default: return "Trainer operation failed"
        }
    }
}
