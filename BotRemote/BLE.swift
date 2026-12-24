import Foundation
import CoreBluetooth

struct Discovered: Identifiable, Equatable {
    let id: UUID
    var name: String
    var rssi: Int
    var advert: Advert?
    var lastSeen: Date
}

/// Bluetooth engine: passive scanning for live status, and a per-Bot session that stays
/// connected for a few seconds so repeated commands are instant.
final class BLEManager: NSObject, ObservableObject {
    static let shared = BLEManager()

    @Published private(set) var state: CBManagerState = .unknown
    @Published private(set) var discovered: [UUID: Discovered] = [:]
    @Published private(set) var scanning = false
    @Published private(set) var connected: Set<UUID> = []
    /// Only the setup screen needs the list of nearby devices.
    var publishNearby = false
    var connectTimeout: TimeInterval = 10
    /// When the current scan began (used to guess whether a Bot is out of range).
    private(set) var scanStartedAt: Date?

    /// Called on the main queue for every Bot advertisement (live state/battery/rssi).
    var onAdvert: ((UUID, Advert, Int) -> Void)?

    /// Seconds to keep a connection open after the last command.
    var keepAlive: TimeInterval {
        let v = UserDefaults.standard.object(forKey: "keepAlive") as? Double ?? 8
        return max(0.5, v)
    }

    var demo = false

    private var central: CBCentralManager!
    private let q = DispatchQueue(label: "bot.ble")
    private var readyWaiters: [(CBManagerState) -> Void] = []
    private var sessions: [UUID: Session] = [:]
    private var lastPublish: [UUID: Date] = [:]
    private var wantScan = false

    override init() {
        super.init()
        if ProcessInfo.processInfo.arguments.contains("-demo") {
            demo = true
            state = .poweredOn
            scanning = true
            let now = Date()
            for (i, r) in [-55, -69].enumerated() {
                let id = UUID(uuidString: "9A1C0000-0000-4000-8000-00000000000\(i + 1)")!
                discovered[id] = Discovered(id: id, name: "SwitchBot Bot", rssi: r,
                                            advert: Advert(switchMode: i == 0, isOn: i == 0 ? false : nil, battery: [92, 61][i]), lastSeen: now)
            }
            return
        }
        central = CBCentralManager(delegate: self, queue: q,
                                   options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    // MARK: Scanning

    func startScan() {
        guard !demo else { return }
        q.async {
            self.wantScan = true
            guard self.central.state == .poweredOn, !self.central.isScanning else { return }
            self.central.scanForPeripherals(withServices: nil,
                                            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
            DispatchQueue.main.async { self.scanning = true; self.scanStartedAt = Date() }
        }
    }

    func stopScan() {
        guard !demo else { return }
        q.async {
            self.wantScan = false
            if self.central.isScanning { self.central.stopScan() }
            DispatchQueue.main.async { self.scanning = false; self.scanStartedAt = nil }
        }
    }

    func clearDiscovered() { DispatchQueue.main.async { self.discovered = [:] } }

    // MARK: Requests

    /// Sends a framed command and returns the Bot's notification response.
    func request(_ id: UUID, _ payload: Data, timeout: TimeInterval = 6) async throws -> Data {
        if demo {
            try await Task.sleep(nanoseconds: 350_000_000)
            if payload.count == 2 || (payload.count == 6 && payload[1] == 0x12) {
                return Data([0x01, 87, 0x40, 0x64, 0, 0, 0, 0, 0, 0x10, 0])
            }
            return Data([0x01])
        }
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
            q.async { self.enqueue(id, payload, timeout, cont) }
        }
    }

    func disconnectAll() {
        guard !demo else { return }
        q.async { for s in self.sessions.values { self.central.cancelPeripheralConnection(s.peripheral) } }
    }

    // MARK: Internals (all on q)

    private final class Job {
        let payload: Data
        let timeout: TimeInterval
        var cont: CheckedContinuation<Data, Error>?
        var timer: DispatchWorkItem?
        init(_ p: Data, _ t: TimeInterval, _ c: CheckedContinuation<Data, Error>) { payload = p; timeout = t; cont = c }
        func finish(_ r: Result<Data, Error>) {
            timer?.cancel(); timer = nil
            cont?.resume(with: r); cont = nil
        }
    }

    private final class Session {
        enum Phase { case idle, connecting, ready }
        let peripheral: CBPeripheral
        var phase: Phase = .idle
        var tx: CBCharacteristic?
        var rx: CBCharacteristic?
        var queue: [Job] = []
        var current: Job?
        var idleTimer: DispatchWorkItem?
        var connectTimer: DispatchWorkItem?
        init(_ p: CBPeripheral) { peripheral = p }
    }

    private func whenReady(_ block: @escaping (CBManagerState) -> Void) {
        if central.state == .unknown || central.state == .resetting { readyWaiters.append(block) }
        else { block(central.state) }
    }

    private func enqueue(_ id: UUID, _ payload: Data, _ timeout: TimeInterval,
                         _ cont: CheckedContinuation<Data, Error>) {
        let job = Job(payload, timeout, cont)
        whenReady { st in
            switch st {
            case .poweredOn: break
            case .unauthorized: job.finish(.failure(BotError.unauthorized)); return
            case .unsupported: job.finish(.failure(BotError.unsupported)); return
            default: job.finish(.failure(BotError.bluetoothOff)); return
            }
            let s: Session
            if let existing = self.sessions[id] { s = existing }
            else {
                guard let p = self.central.retrievePeripherals(withIdentifiers: [id]).first else {
                    job.finish(.failure(BotError.notFound)); return
                }
                s = Session(p)
                p.delegate = self
                self.sessions[id] = s
            }
            s.queue.append(job)
            self.pump(s)
        }
    }

    private func pump(_ s: Session) {
        guard s.current == nil, !s.queue.isEmpty else { return }
        switch s.phase {
        case .idle: connect(s); return
        case .connecting: return
        case .ready: break
        }
        s.idleTimer?.cancel()
        let job = s.queue.removeFirst()
        guard let tx = s.tx else { job.finish(.failure(BotError.failed("Bot not ready"))); return }
        s.current = job
        let t = DispatchWorkItem { [weak self, weak s] in
            guard let self, let s, s.current === job else { return }
            s.current = nil
            job.finish(.failure(BotError.timeout))
            self.central.cancelPeripheralConnection(s.peripheral)
        }
        job.timer = t
        q.asyncAfter(deadline: .now() + job.timeout, execute: t)
        let type: CBCharacteristicWriteType = tx.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        s.peripheral.writeValue(job.payload, for: tx, type: type)
        if s.rx == nil && type == .withoutResponse {
            // no notify channel: assume success after a short delay
            q.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.complete(s, with: Data([0x01])) }
        }
    }

    private func connect(_ s: Session) {
        s.phase = .connecting
        central.connect(s.peripheral, options: nil)
        let t = DispatchWorkItem { [weak self, weak s] in
            guard let self, let s, s.phase == .connecting else { return }
            self.central.cancelPeripheralConnection(s.peripheral)
            self.failAll(s, BotError.notFound)
        }
        s.connectTimer = t
        q.asyncAfter(deadline: .now() + connectTimeout, execute: t)
    }

    private func becameReady(_ s: Session) {
        s.connectTimer?.cancel()
        s.phase = .ready
        let id = s.peripheral.identifier
        DispatchQueue.main.async { self.connected.insert(id) }
        pump(s)
    }

    private func complete(_ s: Session, with data: Data) {
        guard let job = s.current else { return }
        s.current = nil
        job.finish(.success(data))
        if s.queue.isEmpty { scheduleIdle(s) } else { pump(s) }
    }

    private func scheduleIdle(_ s: Session) {
        s.idleTimer?.cancel()
        let t = DispatchWorkItem { [weak self, weak s] in
            guard let self, let s, s.current == nil, s.queue.isEmpty else { return }
            self.central.cancelPeripheralConnection(s.peripheral)
        }
        s.idleTimer = t
        q.asyncAfter(deadline: .now() + keepAlive, execute: t)
    }

    private func failAll(_ s: Session, _ e: Error) {
        s.connectTimer?.cancel()
        s.current?.finish(.failure(e)); s.current = nil
        let jobs = s.queue; s.queue = []
        jobs.forEach { $0.finish(.failure(e)) }
    }

    private func session(for p: CBPeripheral) -> Session? { sessions[p.identifier] }
}

extension BLEManager: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let st = central.state
        DispatchQueue.main.async { self.state = st }
        guard st != .unknown && st != .resetting else { return }
        let w = readyWaiters; readyWaiters = []
        w.forEach { $0(st) }
        if st == .poweredOn, wantScan { wantScan = false; startScan() }
        if st != .poweredOn {
            for s in sessions.values { s.phase = .idle; failAll(s, BotError.bluetoothOff) }
            DispatchQueue.main.async { self.connected = []; self.scanning = false }
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = peripheral.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
        let (isSB, advert) = BotProtocol.parseAdvertisement(advertisementData, name: name)
        guard isSB else { return }
        let id = peripheral.identifier
        let rssi = RSSI.intValue
        guard rssi < 0 else { return } // 127 = unavailable
        // throttle UI updates per device
        let now = Date()
        if let last = lastPublish[id], now.timeIntervalSince(last) < 0.8 { return }
        lastPublish[id] = now
        let label = advert != nil ? "SwitchBot Bot" : (name ?? "SwitchBot device")
        DispatchQueue.main.async {
            if self.publishNearby { self.discovered[id] = Discovered(id: id, name: label, rssi: rssi, advert: advert, lastSeen: now) }
            if let a = advert { self.onAdvert?(id, a, rssi) }
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([BotProtocol.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard let s = session(for: peripheral) else { return }
        s.phase = .idle
        failAll(s, BotError.notFound)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        let id = peripheral.identifier
        DispatchQueue.main.async { self.connected.remove(id) }
        guard let s = session(for: peripheral) else { return }
        s.phase = .idle
        s.tx = nil; s.rx = nil
        s.idleTimer?.cancel()
        if let job = s.current {
            s.current = nil
            job.finish(.failure(BotError.failed(error?.localizedDescription ?? "Disconnected")))
        }
        if !s.queue.isEmpty { pump(s) } // reconnect for queued work
    }
}

extension BLEManager: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let s = session(for: peripheral) else { return }
        guard let svc = peripheral.services?.first(where: { $0.uuid == BotProtocol.service }) else {
            failAll(s, BotError.failed("This doesn't look like a Bot"))
            central.cancelPeripheralConnection(peripheral); return
        }
        peripheral.discoverCharacteristics([BotProtocol.tx, BotProtocol.rx], for: svc)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let s = session(for: peripheral) else { return }
        s.tx = service.characteristics?.first { $0.uuid == BotProtocol.tx }
        s.rx = service.characteristics?.first { $0.uuid == BotProtocol.rx }
        guard s.tx != nil else {
            failAll(s, BotError.failed("Bot control channel missing"))
            central.cancelPeripheralConnection(peripheral); return
        }
        if let rx = s.rx { peripheral.setNotifyValue(true, for: rx) } else { becameReady(s) }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard let s = session(for: peripheral), characteristic.uuid == BotProtocol.rx else { return }
        if error != nil { s.rx = nil }
        becameReady(s)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let s = session(for: peripheral), characteristic.uuid == BotProtocol.rx,
              let v = characteristic.value else { return }
        complete(s, with: v)
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let s = session(for: peripheral) else { return }
        if let error {
            if let job = s.current { s.current = nil; job.finish(.failure(BotError.failed(error.localizedDescription))) }
            pump(s)
        } else if s.rx == nil {
            complete(s, with: Data([0x01]))
        }
    }
}
