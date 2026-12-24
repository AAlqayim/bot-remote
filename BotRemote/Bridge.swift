import Foundation
import CryptoKit
import SwiftUI
import Security

// Home Bridge: a spare iPhone/iPad at home runs Bot Remote in bridge mode and relays commands
// to the Bots over Bluetooth. Messages travel through the free ntfy.sh relay, end-to-end
// encrypted with AES-GCM using a key that only your paired devices know.

struct BridgePairing: Codable, Equatable {
    var topic: String   // random hex, unguessable
    var key: Data       // 32-byte AES key
    var name: String

    static func generate(name: String) -> BridgePairing {
        BridgePairing(topic: randomBytes(12).map { String(format: "%02x", $0) }.joined(),
                      key: Data(randomBytes(32)), name: name)
    }

    var code: String {
        let topicBytes = stride(from: 0, to: topic.count, by: 2).compactMap { i -> UInt8? in
            let s = topic.index(topic.startIndex, offsetBy: i)
            return UInt8(topic[s..<topic.index(s, offsetBy: 2)], radix: 16)
        }
        return "BR1." + (Data(topicBytes) + key).base64URL + "." + Data(name.utf8).base64URL
    }

    static func parse(_ raw: String) -> BridgePairing? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = s.split(separator: ".").map(String.init)
        guard parts.count >= 2, parts[0] == "BR1", let blob = Data(base64URL: parts[1]), blob.count == 44 else { return nil }
        let topic = blob.prefix(12).map { String(format: "%02x", $0) }.joined()
        let name = parts.count > 2 ? (Data(base64URL: parts[2]).flatMap { String(data: $0, encoding: .utf8) } ?? "Home Bridge") : "Home Bridge"
        return BridgePairing(topic: topic, key: Data(blob.suffix(32)), name: name)
    }

    private static func randomBytes(_ n: Int) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: n)
        _ = SecRandomCopyBytes(kSecRandomDefault, n, &b)
        return b
    }
}

struct BridgeDevice: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var symbol: String
    var colorIndex: Int
    var isOn: Bool
    var battery: Int?
    var live: Bool
}

struct BridgeMessage: Codable {
    var t: String                 // cmd | result | status | ping
    var id: String
    var ts: Double
    var device: String? = nil
    var action: String? = nil
    var hold: Int? = nil
    var ok: Bool? = nil
    var error: String? = nil
    var devices: [BridgeDevice]? = nil
    var name: String? = nil
}

// MARK: - Relay (ntfy.sh, no account needed)

enum Relay {
    static let base = "https://ntfy.sh"

    static func publish(_ topic: String, _ body: String) async throws {
        var r = URLRequest(url: URL(string: "\(base)/\(topic)")!)
        r.httpMethod = "POST"
        r.httpBody = Data(body.utf8)
        r.timeoutInterval = 12
        r.setValue("no", forHTTPHeaderField: "Firebase")
        let (_, resp) = try await URLSession.shared.data(for: r)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw BotError.failed("Relay refused the message") }
    }

    struct Event: Decodable { let event: String; let message: String?; let time: Double? }

    static func poll(_ topic: String, since: String) async throws -> [Event] {
        var r = URLRequest(url: URL(string: "\(base)/\(topic)/json?poll=1&since=\(since)")!)
        r.timeoutInterval = 12
        let (data, _) = try await URLSession.shared.data(for: r)
        return String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap {
            try? JSONDecoder().decode(Event.self, from: Data($0.utf8))
        }
    }
}

/// Live subscription used by the bridge to receive commands instantly.
final class RelaySocket: NSObject, URLSessionWebSocketDelegate {
    private let topic: String
    private let onMessage: (String) -> Void
    private let onState: (Bool) -> Void
    private var task: URLSessionWebSocketTask?
    private var session: URLSession?
    private var pingTimer: Timer?
    private var stopped = false
    private var backoff: Double = 1

    init(topic: String, onMessage: @escaping (String) -> Void, onState: @escaping (Bool) -> Void) {
        self.topic = topic; self.onMessage = onMessage; self.onState = onState
    }

    func start() {
        stopped = false
        connect()
    }

    func stop() {
        stopped = true
        pingTimer?.invalidate()
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        onState(false)
    }

    private func connect() {
        guard !stopped, let url = URL(string: "wss://ntfy.sh/\(topic)/ws") else { return }
        session = URLSession(configuration: .default, delegate: self, delegateQueue: .main)
        task = session?.webSocketTask(with: url)
        task?.resume()
        receive()
        pingTimer?.invalidate()
        pingTimer = Timer.scheduledTimer(withTimeInterval: 25, repeats: true) { [weak self] _ in
            self?.task?.sendPing { _ in }
        }
    }

    private func receive() {
        task?.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let msg):
                var text: String?
                switch msg {
                case .string(let s): text = s
                case .data(let d): text = String(data: d, encoding: .utf8)
                @unknown default: break
                }
                if let t = text, let e = try? JSONDecoder().decode(Relay.Event.self, from: Data(t.utf8)) {
                    if e.event == "open" { self.backoff = 1; self.onState(true) }
                    if e.event == "message", let m = e.message { self.onMessage(m) }
                }
                self.receive()
            case .failure:
                self.onState(false)
                self.retry()
            }
        }
    }

    private func retry() {
        guard !stopped else { return }
        let delay = backoff
        backoff = min(30, backoff * 2)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.connect() }
    }
}

// MARK: - Bridge service

@MainActor
final class Bridge: ObservableObject {
    static let shared = Bridge()

    enum Role: String { case off, host, client }

    struct HostLogItem: Identifiable, Equatable {
        let id = UUID()
        let date: Date
        let text: String
        let ok: Bool
    }

    @Published private(set) var role: Role = .off
    @Published private(set) var pairing: BridgePairing?
    @Published private(set) var hostOnline = false
    @Published private(set) var remoteDevices: [BridgeDevice] = []
    @Published private(set) var remoteUpdated: Date?
    @Published private(set) var remoteName: String?
    @Published private(set) var hostLog: [HostLogItem] = []
    @Published var forceRemote: Bool = UserDefaults.standard.bool(forKey: "forceRemote") {
        didSet { UserDefaults.standard.set(forceRemote, forKey: "forceRemote") }
    }

    private var socket: RelaySocket?
    private var statusTimer: Timer?
    private var seen: [String] = []
    private let demo = ProcessInfo.processInfo.arguments.contains("-demo")

    private var cmdTopic: String { "br\(pairing?.topic ?? "")c" }
    private var stTopic: String { "br\(pairing?.topic ?? "")s" }

    init() {
        if demo { loadDemo(); return }
        if let d = Secret.get("bridge.pairing"), let p = try? JSONDecoder().decode(BridgePairing.self, from: d) {
            pairing = p
            role = Role(rawValue: UserDefaults.standard.string(forKey: "bridge.role") ?? "off") ?? .off
        }
    }

    var isClient: Bool { role == .client && pairing != nil }
    var isHost: Bool { role == .host && pairing != nil }

    var remoteFresh: Bool { remoteUpdated.map { Date().timeIntervalSince($0) < 180 } ?? false }

    // MARK: Setup

    func becomeHost(name: String) {
        stop()
        pairing = BridgePairing.generate(name: name.isEmpty ? "Home Bridge" : name)
        role = .host
        persist()
        start()
    }

    @discardableResult
    func join(code: String) -> Bool {
        guard let p = BridgePairing.parse(code) else { return false }
        stop()
        pairing = p
        role = .client
        remoteName = p.name
        persist()
        start()
        return true
    }

    func turnOff() {
        stop()
        role = .off
        pairing = nil
        remoteDevices = []
        remoteUpdated = nil
        Secret.set(nil, "bridge.pairing")
        UserDefaults.standard.set("off", forKey: "bridge.role")
    }

    private func persist() {
        if let p = pairing, let d = try? JSONEncoder().encode(p) { Secret.set(d, "bridge.pairing") }
        UserDefaults.standard.set(role.rawValue, forKey: "bridge.role")
    }

    /// Call on launch and whenever the app becomes active.
    func start() {
        guard !demo else { return }
        switch role {
        case .host where pairing != nil:
            if socket == nil {
                socket = RelaySocket(topic: cmdTopic, onMessage: { [weak self] m in
                    Task { @MainActor in self?.handleCommand(m) }
                }, onState: { [weak self] on in
                    Task { @MainActor in
                        self?.hostOnline = on
                        if on { self?.publishStatus() }
                    }
                })
                socket?.start()
            }
            statusTimer?.invalidate()
            statusTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.publishStatus() }
            }
        case .client where pairing != nil:
            Task { await refreshStatus() }
            statusTimer?.invalidate()
            statusTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
                Task { @MainActor in await self?.refreshStatus() }
            }
        default: break
        }
    }

    func stop() {
        socket?.stop(); socket = nil
        statusTimer?.invalidate(); statusTimer = nil
        hostOnline = false
    }

    // MARK: Crypto

    private func seal(_ m: BridgeMessage) throws -> String {
        guard let p = pairing else { throw BotError.failed("Not paired") }
        let box = try AES.GCM.seal(try JSONEncoder().encode(m), using: SymmetricKey(data: p.key))
        guard let c = box.combined else { throw BotError.failed("Encryption failed") }
        return c.base64EncodedString()
    }

    private func open(_ s: String) -> BridgeMessage? {
        guard let p = pairing, let d = Data(base64Encoded: s),
              let box = try? AES.GCM.SealedBox(combined: d),
              let plain = try? AES.GCM.open(box, using: SymmetricKey(data: p.key)) else { return nil }
        return try? JSONDecoder().decode(BridgeMessage.self, from: plain)
    }

    // MARK: Host side

    private func snapshot() -> [BridgeDevice] {
        let store = Store.shared
        return store.devices.map {
            BridgeDevice(id: $0.id.uuidString, name: $0.name, symbol: $0.symbol, colorIndex: $0.colorIndex,
                         isOn: store.isOn($0.id), battery: store.live[$0.id]?.battery, live: store.isLive($0.id))
        }
    }

    func publishStatus(replyTo: String? = nil) {
        guard isHost else { return }
        let m = BridgeMessage(t: "status", id: replyTo ?? UUID().uuidString, ts: Date().timeIntervalSince1970,
                              devices: snapshot(), name: pairing?.name)
        Task { if let s = try? seal(m) { try? await Relay.publish(stTopic, s) } }
    }

    private func handleCommand(_ text: String) {
        guard isHost, let m = open(text) else { return }
        guard abs(Date().timeIntervalSince1970 - m.ts) < 120, !seen.contains(m.id) else { return }
        seen.append(m.id)
        if seen.count > 200 { seen.removeFirst(100) }
        if m.t == "ping" { publishStatus(replyTo: m.id); return }
        guard m.t == "cmd", let ds = m.device, let id = UUID(uuidString: ds),
              let a = m.action.flatMap(BotAction.init(rawValue:)) else { return }
        let name = Store.shared.device(id)?.name ?? "Bot"
        Task {
            let ok = await Engine.shared.perform(a, on: id, source: .remote, hold: m.hold, quiet: true, allowBridge: false)
            let err = ok ? nil : Engine.errorText(Engine.shared.phase(id))
            withAnimation(.spring) {
                hostLog.insert(HostLogItem(date: Date(), text: "\(a.title) · \(name)", ok: ok), at: 0)
                if hostLog.count > 30 { hostLog.removeLast() }
            }
            let r = BridgeMessage(t: "result", id: m.id, ts: Date().timeIntervalSince1970, ok: ok, error: err,
                                  devices: snapshot(), name: pairing?.name)
            if let s = try? seal(r) { try? await Relay.publish(stTopic, s) }
        }
    }

    // MARK: Client side

    func canReach(_ dev: BotDevice) -> Bool { isClient && dev.bridgeID != nil }

    func remoteState(for dev: BotDevice?) -> Bool? {
        guard isClient, let b = dev?.bridgeID, remoteUpdated.map({ Date().timeIntervalSince($0) < 600 }) == true,
              let d = remoteDevices.first(where: { $0.id == b }) else { return nil }
        return d.isOn
    }

    func remote(_ action: BotAction, device: BotDevice, hold: Int) async throws {
        guard let bid = device.bridgeID else { throw BotError.failed("Not linked to the Home Bridge") }
        if demo { try await Task.sleep(nanoseconds: 700_000_000); return }
        let reqID = UUID().uuidString
        let since = Int(Date().timeIntervalSince1970) - 2
        let m = BridgeMessage(t: "cmd", id: reqID, ts: Date().timeIntervalSince1970, device: bid,
                              action: action.rawValue, hold: action == .hold ? hold : nil)
        try await Relay.publish(cmdTopic, try seal(m))
        let deadline = Date().addingTimeInterval(TimeInterval(hold + 18))
        while Date() < deadline {
            try await Task.sleep(nanoseconds: 1_100_000_000)
            guard let events = try? await Relay.poll(stTopic, since: "\(since)") else { continue }
            for e in events {
                guard let s = e.message, let r = open(s) else { continue }
                if let d = r.devices { apply(d, name: r.name) }
                if r.t == "result" && r.id == reqID {
                    if r.ok == true { return }
                    throw BotError.failed("Home Bridge: \(r.error ?? "failed")")
                }
            }
        }
        throw BotError.failed("Home Bridge didn't answer. Is it open at home?")
    }

    /// Asks the bridge to report in; returns true if it answered.
    func ping() async -> Bool {
        guard isClient else { return false }
        if demo { return true }
        let reqID = UUID().uuidString
        let since = Int(Date().timeIntervalSince1970) - 2
        guard let s = try? seal(BridgeMessage(t: "ping", id: reqID, ts: Date().timeIntervalSince1970)),
              (try? await Relay.publish(cmdTopic, s)) != nil else { return false }
        for _ in 0..<8 {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            for e in (try? await Relay.poll(stTopic, since: "\(since)")) ?? [] {
                if let t = e.message, let r = open(t), r.id == reqID {
                    if let d = r.devices { apply(d, name: r.name) }
                    return true
                }
            }
        }
        return false
    }

    func refreshStatus() async {
        guard isClient, !demo else { return }
        guard let events = try? await Relay.poll(stTopic, since: "30m") else { return }
        for e in events.reversed() {
            if let s = e.message, let r = open(s), let d = r.devices {
                apply(d, name: r.name, at: e.time.map { Date(timeIntervalSince1970: $0) })
                return
            }
        }
    }

    private func apply(_ devices: [BridgeDevice], name: String?, at: Date? = nil) {
        let when = at ?? Date()
        if let u = remoteUpdated, when < u { return }
        withAnimation(.easeInOut) {
            remoteDevices = devices
            remoteUpdated = when
            if let n = name { remoteName = n }
        }
        // link local Bots to bridge Bots with the same name
        let store = Store.shared
        for var d in store.devices where d.bridgeID == nil {
            if let match = devices.first(where: { $0.name.caseInsensitiveCompare(d.name) == .orderedSame }) {
                d.bridgeID = match.id
                store.update(d)
            }
        }
    }

    func addLocal(_ d: BridgeDevice) {
        Store.shared.add(BotDevice(id: UUID(), name: d.name, symbol: d.symbol, colorIndex: d.colorIndex, bridgeID: d.id))
    }

    private func loadDemo() {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("-bridgeClient") || args.contains("-bridgeHost") else { return }
        pairing = BridgePairing.generate(name: "Living room iPad")
        role = args.contains("-bridgeHost") ? .host : .client
        hostOnline = true
        remoteName = "Living room iPad"
        remoteUpdated = Date().addingTimeInterval(-40)
        remoteDevices = [BridgeDevice(id: "A", name: "Bedroom Light", symbol: "lightbulb.fill", colorIndex: 0, isOn: true, battery: 87, live: true),
                         BridgeDevice(id: "B", name: "Desk PC", symbol: "desktopcomputer", colorIndex: 1, isOn: false, battery: 64, live: true),
                         BridgeDevice(id: "C", name: "Water Heater", symbol: "heater.vertical.fill", colorIndex: 6, isOn: false, battery: 71, live: true)]
        hostLog = [HostLogItem(date: Date().addingTimeInterval(-120), text: "Turn on · Bedroom Light", ok: true),
                   HostLogItem(date: Date().addingTimeInterval(-3600), text: "Press · Desk PC", ok: true),
                   HostLogItem(date: Date().addingTimeInterval(-7200), text: "Turn off · Water Heater", ok: false)]
    }
}

// MARK: - Small helpers

enum Secret {
    private static let service = "com.aalqayim.botremote.secret"
    static func get(_ account: String) -> Data? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data { return d }
        return UserDefaults.standard.data(forKey: "secretfallback." + account)
    }
    static func set(_ v: Data?, _ account: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                   kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        UserDefaults.standard.removeObject(forKey: "secretfallback." + account)
        guard let v else { return }
        var add = base
        add[kSecValueData as String] = v
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        if SecItemAdd(add as CFDictionary, nil) != errSecSuccess {
            UserDefaults.standard.set(v, forKey: "secretfallback." + account)
        }
    }
}

extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
    init?(base64URL s: String) {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        self.init(base64Encoded: b)
    }
}
