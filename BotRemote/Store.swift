import Foundation
import SwiftUI
import Security

// MARK: - Models

struct BotDevice: Codable, Identifiable, Equatable, Hashable {
    var id: UUID
    var name: String
    var symbol: String = "lightbulb.fill"
    var colorIndex: Int = 0
    var invertState: Bool = false
    var confirmOff: Bool = false
    var holdSeconds: Int = 2
    var addedAt: Date = Date()
    /// This Bot's Bluetooth address as the PC at home sees it, for control away from home.
    var pcBotID: String? = nil
    /// True for Bots that store schedule times in UTC instead of local time.
    var clockUTC: Bool? = nil

    var shortID: String { String(id.uuidString.prefix(8)).lowercased() }

    static let symbols = ["lightbulb.fill", "lamp.desk.fill", "lamp.floor.fill", "light.recessed.fill",
                          "fan.fill", "air.conditioner.horizontal.fill", "tv.fill", "desktopcomputer",
                          "gamecontroller.fill", "speaker.wave.2.fill", "cup.and.saucer.fill", "washer.fill",
                          "door.left.hand.closed", "powerplug.fill", "printer.fill", "switch.2",
                          "heater.vertical.fill", "sun.max.fill", "moon.stars.fill", "bolt.fill"]
}

struct LiveStatus: Equatable {
    var advert: Advert?
    var rssi: Int?
    var lastSeen: Date?
    var info: BotInfo?
    var infoDate: Date?

    var isFresh: Bool { (lastSeen.map { Date().timeIntervalSince($0) < 120 }) ?? false }
    var battery: Int? { advert?.battery ?? info?.battery }
}

struct RoutineStep: Codable, Identifiable, Equatable, Hashable {
    enum Kind: String, Codable { case action, wait }
    var id = UUID()
    var kind: Kind
    var deviceID: UUID?
    var action: BotAction = .press
    var seconds: Double = 1

    static func act(_ d: UUID?, _ a: BotAction) -> RoutineStep { RoutineStep(kind: .action, deviceID: d, action: a) }
    static func wait(_ s: Double) -> RoutineStep { RoutineStep(kind: .wait, seconds: s) }
}

struct Routine: Codable, Identifiable, Equatable, Hashable {
    var id = UUID()
    var name: String
    var symbol: String = "sparkles"
    var colorIndex: Int = 1
    var steps: [RoutineStep] = []
    var repeatCount: Int = 1

    var shortID: String { String(id.uuidString.prefix(8)).lowercased() }

    var estimatedDuration: Double {
        let one = steps.reduce(0.0) { $0 + ($1.kind == .wait ? $1.seconds : ($1.action == .hold ? $1.seconds + 1.5 : 1.0)) }
        return one * Double(max(1, repeatCount))
    }
}

struct LogEntry: Codable, Identifiable, Equatable {
    enum Source: String, Codable { case app, link, routine, shortcut, timer, away, remote }
    var id = UUID()
    var date = Date()
    var deviceID: UUID
    var deviceName: String
    var action: BotAction
    var success: Bool
    var latencyMs: Int
    var detail: String?
    var source: Source
}

// MARK: - Keychain (passwords stay on this phone only)

enum Keychain {
    private static let service = "com.aalqayim.botremote.password"

    static func get(_ id: UUID) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: id.uuidString,
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
           let d = out as? Data, let s = String(data: d, encoding: .utf8) { return s }
        return UserDefaults.standard.string(forKey: "pwfallback." + id.uuidString)
    }

    static func set(_ value: String?, for id: UUID) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: id.uuidString]
        SecItemDelete(base as CFDictionary)
        UserDefaults.standard.removeObject(forKey: "pwfallback." + id.uuidString)
        guard let v = value, !v.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(v.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        if SecItemAdd(add as CFDictionary, nil) != errSecSuccess {
            // some sideload containers have no keychain access; keep it local instead
            UserDefaults.standard.set(v, forKey: "pwfallback." + id.uuidString)
        }
    }
}

// MARK: - Settings

enum AppSettings {
    static var d: UserDefaults { .standard }
    static var haptics: Bool { d.object(forKey: "haptics") as? Bool ?? true }
    static var retries: Int { d.object(forKey: "retries") as? Int ?? 1 }
    static var returnHome: Bool { d.object(forKey: "returnHome") as? Bool ?? true }
    static var liveStatus: Bool { d.object(forKey: "liveStatus") as? Bool ?? true }
    static var lowBattery: Int { d.object(forKey: "lowBattery") as? Int ?? 20 }
}

// MARK: - Store

@MainActor
final class Store: ObservableObject {
    static let shared = Store()

    @Published var devices: [BotDevice] = [] { didSet { save(devices, "devices.v3") } }
    @Published var routines: [Routine] = [] { didSet { save(routines, "routines.v3") } }
    @Published var selectedID: UUID? { didSet { UserDefaults.standard.set(selectedID?.uuidString, forKey: "selected.v3") } }
    @Published var assumedOn: [UUID: Bool] = [:] { didSet { save(assumedOn.mapKeys { $0.uuidString }, "assumed.v3") } }
    @Published var live: [UUID: LiveStatus] = [:]
    @Published var history: [LogEntry] = []
    @Published var schedules: [UUID: ScheduleState] = [:] { didSet { save(schedules.mapKeys { $0.uuidString }, "schedules.v5") } }

    private let historyURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("history.v3.json")
    }()

    init() {
        if ProcessInfo.processInfo.arguments.contains("-demo") { loadDemo(); return }
        devices = load("devices.v3") ?? []
        routines = load("routines.v3") ?? []
        let a: [String: Bool] = load("assumed.v3") ?? [:]
        assumedOn = Dictionary(uniqueKeysWithValues: a.compactMap { k, v in UUID(uuidString: k).map { ($0, v) } })
        selectedID = UserDefaults.standard.string(forKey: "selected.v3").flatMap(UUID.init)
        let sc: [String: ScheduleState] = load("schedules.v5") ?? [:]
        schedules = Dictionary(uniqueKeysWithValues: sc.compactMap { k, v in UUID(uuidString: k).map { ($0, v) } })
        if let d = try? Data(contentsOf: historyURL),
           let h = try? JSONDecoder().decode([LogEntry].self, from: d) { history = h }
        migrateV2()
        if selectedID == nil || !devices.contains(where: { $0.id == selectedID }) { selectedID = devices.first?.id }
        BLEManager.shared.onAdvert = { [weak self] id, ad, rssi in
            Task { @MainActor in self?.applyAdvert(id, ad, rssi) }
        }
    }

    private func migrateV2() {
        guard devices.isEmpty, let s = UserDefaults.standard.string(forKey: "savedBotID"),
              let id = UUID(uuidString: s) else { return }
        let name = UserDefaults.standard.string(forKey: "botName") ?? "My Bot"
        devices = [BotDevice(id: id, name: name)]
        assumedOn[id] = UserDefaults.standard.bool(forKey: "lastBotState")
        selectedID = id
    }

    // MARK: Devices

    var selected: BotDevice? { devices.first { $0.id == selectedID } ?? devices.first }

    func device(_ id: UUID?) -> BotDevice? { devices.first { $0.id == id } }

    func device(short: String) -> BotDevice? {
        let s = short.lowercased()
        return devices.first { $0.shortID == s || $0.id.uuidString.lowercased() == s }
    }

    func add(_ d: BotDevice) {
        if let i = devices.firstIndex(where: { $0.id == d.id }) { devices[i] = d } else { devices.append(d) }
        selectedID = d.id
    }

    func update(_ d: BotDevice) {
        guard let i = devices.firstIndex(where: { $0.id == d.id }) else { return }
        devices[i] = d
    }

    func remove(_ id: UUID) {
        devices.removeAll { $0.id == id }
        Keychain.set(nil, for: id)
        assumedOn[id] = nil
        live[id] = nil
        for i in routines.indices { routines[i].steps.removeAll { $0.deviceID == id } }
        if selectedID == id { selectedID = devices.first?.id }
    }

    /// Until this moment the last command wins over broadcasts (allows for the arm to finish moving).
    private(set) var commandAt: [UUID: Date] = [:]
    func expect(_ id: UUID, on: Bool, settle: TimeInterval) {
        commandAt[id] = Date().addingTimeInterval(settle)
        if assumedOn[id] != on { assumedOn[id] = on }
    }
    func undoExpect(_ id: UUID, to on: Bool) {
        commandAt[id] = nil
        assumedOn[id] = on
    }

    /// Best-known on/off state: live advert if fresh, otherwise last commanded.
    func isOn(_ id: UUID) -> Bool {
        let inv = device(id)?.invertState ?? false
        // The Bot goes quiet while connected, so a broadcast from before the last command is out of date.
        let since = commandAt[id] ?? .distantPast
        if let l = live[id], l.isFresh, let seen = l.lastSeen, seen > since, let on = l.advert?.isOn { return inv ? !on : on }
        if let r = PCLink.shared.state(for: device(id), since: since) { return inv ? !r : r }
        let a = assumedOn[id] ?? false
        return a
    }

    /// True when we've been scanning a while and haven't heard this Bot: you're probably away.
    func likelyAway(_ id: UUID) -> Bool {
        let ble = BLEManager.shared
        guard ble.state == .poweredOn, let started = ble.scanStartedAt, Date().timeIntervalSince(started) > 8 else {
            return ble.state == .poweredOff
        }
        guard let seen = live[id]?.lastSeen else { return true }
        return Date().timeIntervalSince(seen) > 45
    }

    func isLive(_ id: UUID) -> Bool {
        guard let l = live[id] else { return false }
        return l.isFresh && l.advert?.isOn != nil && (l.lastSeen ?? .distantPast) > (commandAt[id] ?? .distantPast)
    }

    private func applyAdvert(_ id: UUID, _ ad: Advert, _ rssi: Int) {
        guard devices.contains(where: { $0.id == id }) else { return }
        var l = live[id] ?? LiveStatus()
        // redraw only for something new, or every few seconds to stay fresh
        if l.advert == ad, let seen = l.lastSeen, Date().timeIntervalSince(seen) < 4 { return }
        l.advert = ad; l.rssi = rssi; l.lastSeen = Date()
        live[id] = l
    }

    func setInfo(_ id: UUID, _ info: BotInfo) {
        var l = live[id] ?? LiveStatus()
        l.info = info; l.infoDate = Date()
        live[id] = l
    }

    // MARK: History

    func log(_ e: LogEntry) {
        history.insert(e, at: 0)
        if history.count > 600 { history.removeLast(history.count - 600) }
        persistHistory()
    }

    func clearHistory() { history = []; persistHistory() }

    private func persistHistory() {
        let h = history
        let url = historyURL
        DispatchQueue.global(qos: .utility).async {
            if let d = try? JSONEncoder().encode(h) { try? d.write(to: url, options: .atomic) }
        }
    }

    // MARK: Routines

    func routine(short: String) -> Routine? {
        let s = short.lowercased()
        return routines.first { $0.shortID == s || $0.id.uuidString.lowercased() == s }
    }

    func upsert(_ r: Routine) {
        if let i = routines.firstIndex(where: { $0.id == r.id }) { routines[i] = r } else { routines.append(r) }
    }

    // MARK: Persistence

    private func save<T: Encodable>(_ v: T, _ key: String) {
        if ProcessInfo.processInfo.arguments.contains("-demo") { return }
        if let d = try? JSONEncoder().encode(v) { UserDefaults.standard.set(d, forKey: key) }
    }

    private func load<T: Decodable>(_ key: String) -> T? {
        guard let d = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }

    // MARK: Demo data (screenshots only: launch with -demo)

    private func loadDemo() {
        let a = UUID(uuidString: "3F2A1B4C-0000-4000-8000-000000000001")!
        let b = UUID(uuidString: "3F2A1B4C-0000-4000-8000-000000000002")!
        let c = UUID(uuidString: "3F2A1B4C-0000-4000-8000-000000000003")!
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-empty") { return }
        devices = [BotDevice(id: a, name: "Bedroom Light", symbol: "lightbulb.fill", colorIndex: 0, pcBotID: "A"),
                   BotDevice(id: b, name: "Desk PC", symbol: "desktopcomputer", colorIndex: 1, pcBotID: "B"),
                   BotDevice(id: c, name: "Coffee Maker", symbol: "cup.and.saucer.fill", colorIndex: 2)]
        selectedID = a
        assumedOn = [a: true, b: false, c: false]
        schedules = [a: ScheduleState(timers: [
            BotTimer(hour: 6, minute: 45, days: 0b0011111, job: .on),
            BotTimer(enabled: false, hour: 8, minute: 30, days: 0b0011111, job: .off),
            BotTimer(hour: 18, minute: 0, days: 0b1111111, job: .on),
            BotTimer(hour: 23, minute: 15, days: 0b1111111, job: .off),
            BotTimer(hour: 13, minute: 0, days: 0b1100000, job: .press, mode: .repeatCount, count: 3, intervalSeconds: 600),
        ], drift: 252, readAt: Date())]
        live = [a: LiveStatus(advert: Advert(switchMode: true, isOn: true, battery: 87), rssi: -58, lastSeen: Date(),
                              info: BotInfo(battery: 87, firmware: 6.6, strength: 100, timers: 0, switchMode: true, inverse: false, holdSeconds: 0), infoDate: Date()),
                b: LiveStatus(advert: Advert(switchMode: false, isOn: nil, battery: 64), rssi: -71, lastSeen: Date()),
                c: LiveStatus(advert: Advert(switchMode: false, isOn: nil, battery: 14), rssi: -80, lastSeen: Date())]
        routines = [Routine(name: "Movie night", symbol: "film.fill", colorIndex: 4,
                            steps: [.act(a, .off), .wait(1), .act(b, .press)]),
                    Routine(name: "Morning coffee", symbol: "cup.and.saucer.fill", colorIndex: 2,
                            steps: [.act(c, .press), .wait(2), .act(a, .on)]),
                    Routine(name: "Double tap", symbol: "hand.tap.fill", colorIndex: 1,
                            steps: [.act(b, .press), .wait(0.5), .act(b, .press)])]
        var h: [LogEntry] = []
        let names = [a: "Bedroom Light", b: "Desk PC", c: "Coffee Maker"]
        let actions: [BotAction] = [.on, .off, .press, .toggle, .hold, .press, .on, .off]
        let sources: [LogEntry.Source] = [.app, .link, .app, .routine, .app, .link, .shortcut, .app]
        for i in 0..<46 {
            let id = [a, b, c][i % 3]
            let ok = i % 13 != 7
            h.append(LogEntry(date: Date().addingTimeInterval(-Double(i) * 3900 - Double(i * i) * 120),
                              deviceID: id, deviceName: names[id]!, action: actions[i % actions.count],
                              success: ok, latencyMs: 180 + (i * 37) % 420,
                              detail: ok ? nil : "Bot not reachable. Is it nearby?", source: sources[i % sources.count]))
        }
        history = h
    }
}

extension Dictionary {
    func mapKeys<K: Hashable>(_ f: (Key) -> K) -> [K: Value] {
        Dictionary<K, Value>(uniqueKeysWithValues: map { (f($0.key), $0.value) })
    }
}
