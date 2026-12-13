import Foundation
import CoreBluetooth

/// Talks to a SwitchBot Bot directly over Bluetooth LE (no hub, no cloud).
/// Protocol: write 0x57 0x01 <arg> to characteristic cba20002 on service cba20d00.
/// arg: 0x00 = press, 0x01 = on, 0x02 = off.
enum BotCommand: UInt8 {
    case press = 0x00, on = 0x01, off = 0x02
    var bytes: Data { Data([0x57, 0x01, rawValue]) }
}

enum BotError: LocalizedError {
    case bluetoothOff, unauthorized, noBotSaved, notFound, timeout, writeFailed(String)
    var errorDescription: String? {
        switch self {
        case .bluetoothOff: return "Bluetooth is off."
        case .unauthorized: return "Bluetooth permission is not granted for Bot Remote."
        case .noBotSaved: return "No Bot set up yet. Open Bot Remote and pick your Bot."
        case .notFound: return "Couldn't reach the Bot. Make sure it's nearby."
        case .timeout: return "The Bot didn't respond in time."
        case .writeFailed(let m): return "Sending the command failed: \(m)"
        }
    }
}

struct FoundBot: Identifiable, Equatable {
    let id: UUID
    let name: String
    var rssi: Int
}

final class BotController: NSObject, ObservableObject {
    static let shared = BotController()

    static let serviceUUID = CBUUID(string: "cba20d00-224d-11e6-9fb8-0002a5d5c51b")
    static let writeUUID = CBUUID(string: "cba20002-224d-11e6-9fb8-0002a5d5c51b")
    // Advertised service-data keys used by SwitchBot devices
    static let adKeys = [CBUUID(string: "FD3D"), CBUUID(string: "0D00")]

    private let savedKey = "savedBotID"
    private let stateKey = "lastBotState"

    @Published var found: [FoundBot] = []
    @Published var scanning = false
    @Published var savedID: UUID?
    @Published var lastState: Bool = false
    @Published var btState: CBManagerState = .unknown

    private var central: CBCentralManager!
    private let queue = DispatchQueue(label: "bot.ble")
    private var stateWaiters: [(CBManagerState) -> Void] = []

    // One in-flight command at a time
    private var active: CBPeripheral?
    private var pending: Data?
    private var completion: ((Result<Void, Error>) -> Void)?
    private var timeoutWork: DispatchWorkItem?

    override init() {
        super.init()
        if let s = UserDefaults.standard.string(forKey: savedKey) { savedID = UUID(uuidString: s) }
        lastState = UserDefaults.standard.bool(forKey: stateKey)
        central = CBCentralManager(delegate: self, queue: queue,
                                   options: [CBCentralManagerOptionShowPowerAlertKey: true])
    }

    func save(_ id: UUID) {
        UserDefaults.standard.set(id.uuidString, forKey: savedKey)
        DispatchQueue.main.async { self.savedID = id }
    }

    func forget() {
        UserDefaults.standard.removeObject(forKey: savedKey)
        DispatchQueue.main.async { self.savedID = nil }
    }

    // MARK: Scanning (foreground setup)

    func startScan() {
        whenReady { [weak self] state in
            guard let self, state == .poweredOn else { return }
            DispatchQueue.main.async { self.found = []; self.scanning = true }
            self.central.scanForPeripherals(withServices: nil,
                                            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
            self.queue.asyncAfter(deadline: .now() + 12) { self.stopScan() }
        }
    }

    func stopScan() {
        queue.async {
            if self.central.isScanning { self.central.stopScan() }
            DispatchQueue.main.async { self.scanning = false }
        }
    }

    // MARK: Commands

    func send(_ cmd: BotCommand) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            queue.async { self.begin(cmd, cont) }
        }
        if cmd != .press {
            let on = (cmd == .on)
            UserDefaults.standard.set(on, forKey: stateKey)
            await MainActor.run { self.lastState = on }
        }
    }

    func toggle() async throws -> Bool {
        let next = !UserDefaults.standard.bool(forKey: stateKey)
        try await send(next ? .on : .off)
        return next
    }

    private func begin(_ cmd: BotCommand, _ cont: CheckedContinuation<Void, Error>) {
        guard completion == nil else {
            cont.resume(throwing: BotError.writeFailed("another command is still running"))
            return
        }
        completion = { cont.resume(with: $0) }
        pending = cmd.bytes

        let work = DispatchWorkItem { [weak self] in self?.finish(.failure(BotError.timeout)) }
        timeoutWork = work
        queue.asyncAfter(deadline: .now() + 12, execute: work)

        whenReady { [weak self] state in
            guard let self else { return }
            switch state {
            case .poweredOn: break
            case .unauthorized: self.finish(.failure(BotError.unauthorized)); return
            default: self.finish(.failure(BotError.bluetoothOff)); return
            }
            guard let idStr = UserDefaults.standard.string(forKey: self.savedKey),
                  let id = UUID(uuidString: idStr) else {
                self.finish(.failure(BotError.noBotSaved)); return
            }
            guard let p = self.central.retrievePeripherals(withIdentifiers: [id]).first else {
                self.finish(.failure(BotError.notFound)); return
            }
            self.active = p
            p.delegate = self
            self.central.connect(p, options: nil)
        }
    }

    private func finish(_ result: Result<Void, Error>) {
        timeoutWork?.cancel(); timeoutWork = nil
        if let p = active { central.cancelPeripheralConnection(p) }
        active = nil
        pending = nil
        let c = completion
        completion = nil
        c?(result)
    }

    private func whenReady(_ block: @escaping (CBManagerState) -> Void) {
        queue.async {
            if self.central.state == .unknown || self.central.state == .resetting {
                self.stateWaiters.append(block)
            } else {
                block(self.central.state)
            }
        }
    }
}

extension BotController: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let st = central.state
        DispatchQueue.main.async { self.btState = st }
        guard st != .unknown && st != .resetting else { return }
        let waiters = stateWaiters
        stateWaiters = []
        waiters.forEach { $0(central.state) }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = peripheral.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
        let sd = advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data] ?? [:]
        let svc = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        var isSwitchBot = (name?.lowercased().contains("wohand") ?? false)
            || svc.contains(BotController.serviceUUID)
        var looksLikeBot = false
        for key in BotController.adKeys {
            if let d = sd[key] {
                isSwitchBot = true
                // First byte & 0x7F is the device type; 'H' (0x48) = Bot
                if let b = d.first, (b & 0x7F) == 0x48 { looksLikeBot = true }
            }
        }
        guard isSwitchBot else { return }
        let label = looksLikeBot ? "SwitchBot Bot" : (name ?? "SwitchBot device")
        let bot = FoundBot(id: peripheral.identifier, name: label, rssi: RSSI.intValue)
        DispatchQueue.main.async {
            if let i = self.found.firstIndex(where: { $0.id == bot.id }) {
                self.found[i].rssi = bot.rssi
            } else {
                self.found.append(bot)
                self.found.sort { $0.rssi > $1.rssi }
            }
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([BotController.serviceUUID])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        finish(.failure(BotError.notFound))
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        if completion != nil, peripheral == active {
            finish(.failure(BotError.writeFailed(error?.localizedDescription ?? "disconnected")))
        }
    }
}

extension BotController: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let s = peripheral.services?.first(where: { $0.uuid == BotController.serviceUUID }) else {
            finish(.failure(BotError.writeFailed(error?.localizedDescription ?? "service not found"))); return
        }
        peripheral.discoverCharacteristics([BotController.writeUUID], for: s)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let c = service.characteristics?.first(where: { $0.uuid == BotController.writeUUID }),
              let data = pending else {
            finish(.failure(BotError.writeFailed(error?.localizedDescription ?? "characteristic not found"))); return
        }
        let type: CBCharacteristicWriteType = c.properties.contains(.write) ? .withResponse : .withoutResponse
        peripheral.writeValue(data, for: c, type: type)
        if type == .withoutResponse {
            queue.asyncAfter(deadline: .now() + 0.6) { self.finish(.success(())) }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error { finish(.failure(BotError.writeFailed(error.localizedDescription))) }
        else { finish(.success(())) }
    }
}
