import Foundation
import CryptoKit
import SwiftUI
import Security

struct CloudBot: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var hubID: String
    var hasHub: Bool { !hubID.isEmpty && Set(hubID) != ["0"] }
}

/// Control away from home through SwitchBot's official cloud API and a SwitchBot hub.
/// The token and secret stay in this phone's keychain.
@MainActor
final class Cloud: ObservableObject {
    static let shared = Cloud()

    struct Credentials: Codable { var token: String; var secret: String }
    struct Seen { var on: Bool; var at: Date }

    @Published private(set) var isConnected = false
    @Published private(set) var bots: [CloudBot] = []
    @Published private(set) var hubs: [String] = []
    @Published private(set) var error: String?
    @Published private var states: [String: Seen] = [:]
    @Published var always = UserDefaults.standard.bool(forKey: "cloud.always") {
        didSet { UserDefaults.standard.set(always, forKey: "cloud.always") }
    }

    private var creds: Credentials?
    private var poll: Task<Void, Never>?
    private let demo = ProcessInfo.processInfo.arguments.contains("-demo")

    init() {
        if demo {
            guard ProcessInfo.processInfo.arguments.contains("-cloud") else { return }
            isConnected = true
            hubs = ["Living room hub"]
            bots = [CloudBot(id: "A", name: "Bedroom Light", hubID: "F1"), CloudBot(id: "B", name: "Desk PC", hubID: "F1")]
            return
        }
        if let d = Secret.get("cloud"), let c = try? JSONDecoder().decode(Credentials.self, from: d) {
            creds = c
            isConnected = true
            if let b = UserDefaults.standard.data(forKey: "cloud.bots") {
                bots = (try? JSONDecoder().decode([CloudBot].self, from: b)) ?? []
            }
        }
        BLEManager.shared.connectTimeout = isConnected ? 4 : 10
    }

    // MARK: Setup

    func connect(token: String, secret: String) async throws {
        let old = creds
        creds = Credentials(token: token.trimmingCharacters(in: .whitespacesAndNewlines),
                            secret: secret.trimmingCharacters(in: .whitespacesAndNewlines))
        do { try await loadDevices() } catch { creds = old; throw error }
        Secret.set(try? JSONEncoder().encode(creds), "cloud")
        isConnected = true
        BLEManager.shared.connectTimeout = 4
        start()
    }

    func disconnect() {
        poll?.cancel()
        creds = nil; isConnected = false; bots = []; hubs = []; states = [:]; error = nil; always = false
        Secret.set(nil, "cloud")
        UserDefaults.standard.removeObject(forKey: "cloud.bots")
        BLEManager.shared.connectTimeout = 10
        for var d in Store.shared.devices where d.cloudID != nil { d.cloudID = nil; Store.shared.update(d) }
    }

    func loadDevices() async throws {
        if demo { return }
        let body = try await call("GET", "devices")
        let list = body["deviceList"] as? [[String: Any]] ?? []
        func str(_ d: [String: Any], _ k: String) -> String { d[k] as? String ?? "" }
        bots = list.filter { str($0, "deviceType") == "Bot" }
            .map { CloudBot(id: str($0, "deviceId"), name: str($0, "deviceName"), hubID: str($0, "hubDeviceId")) }
        hubs = list.filter { str($0, "deviceType").contains("Hub") }.map { str($0, "deviceName") }
        UserDefaults.standard.set(try? JSONEncoder().encode(bots), forKey: "cloud.bots")
        // link by name, or directly when there is only one Bot on each side
        let store = Store.shared
        for var d in store.devices where d.cloudID == nil {
            let match = bots.first { $0.name.caseInsensitiveCompare(d.name) == .orderedSame }
                ?? (store.devices.count == 1 && bots.count == 1 ? bots.first : nil)
            if let match { d.cloudID = match.id; store.update(d) }
        }
    }

    // MARK: Control

    func canReach(_ dev: BotDevice, _ action: BotAction) -> Bool {
        guard isConnected, dev.cloudID != nil else { return false }
        return [.on, .off, .press].contains(action)
    }

    func send(_ action: BotAction, to dev: BotDevice) async throws {
        guard let id = dev.cloudID else { throw BotError.failed("Not linked to your SwitchBot account") }
        if demo { return }
        let command = action == .on ? "turnOn" : action == .off ? "turnOff" : "press"
        _ = try await call("POST", "devices/\(id)/commands",
                           ["command": command, "parameter": "default", "commandType": "command"])
        if action != .press { states[id] = Seen(on: action == .on, at: Date().addingTimeInterval(5)) }
    }

    /// Raw arm state from the cloud, if it is recent and newer than `since`.
    func state(for dev: BotDevice?, since: Date) -> Bool? {
        guard isConnected, let id = dev?.cloudID, let s = states[id], s.at > since,
              Date().timeIntervalSince(s.at) < 180 else { return nil }
        return s.on
    }

    /// While the app is open and a Bot is out of Bluetooth range, check its state once a minute.
    func start() {
        guard isConnected, !demo else { return }
        poll?.cancel()
        poll = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 9_000_000_000)
            while !Task.isCancelled {
                guard let self else { return }
                if UIApplication.shared.applicationState == .active {
                    for d in Store.shared.devices where self.always || Store.shared.likelyAway(d.id) {
                        guard let id = d.cloudID else { continue }
                        let asked = Date()
                        if let b = try? await self.call("GET", "devices/\(id)/status"), let p = b["power"] as? String {
                            if (self.states[id]?.at ?? .distantPast) < asked { self.states[id] = Seen(on: p.lowercased() == "on", at: asked) }
                        }
                    }
                }
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
    }

    // MARK: Signed requests

    private func call(_ method: String, _ path: String, _ json: [String: String]? = nil) async throws -> [String: Any] {
        guard let c = creds else { throw BotError.failed("Not connected to SwitchBot") }
        var r = URLRequest(url: URL(string: "https://api.switch-bot.com/v1.1/\(path)")!)
        r.httpMethod = method
        r.timeoutInterval = 12
        let t = String(Int(Date().timeIntervalSince1970 * 1000)), nonce = UUID().uuidString
        let mac = HMAC<SHA256>.authenticationCode(for: Data((c.token + t + nonce).utf8), using: SymmetricKey(data: Data(c.secret.utf8)))
        r.setValue(c.token, forHTTPHeaderField: "Authorization")
        r.setValue(Data(mac).base64EncodedString(), forHTTPHeaderField: "sign")
        r.setValue(t, forHTTPHeaderField: "t")
        r.setValue(nonce, forHTTPHeaderField: "nonce")
        r.setValue("application/json; charset=utf8", forHTTPHeaderField: "Content-Type")
        if let json { r.httpBody = try JSONSerialization.data(withJSONObject: json) }
        do {
            let (data, resp) = try await URLSession.shared.data(for: r)
            if (resp as? HTTPURLResponse)?.statusCode == 401 { throw BotError.failed("SwitchBot didn't accept the token or secret") }
            let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            let code = obj["statusCode"] as? Int ?? -1
            guard code == 100 else {
                switch code {
                case 161: throw BotError.failed("The hub can't reach this Bot")
                case 171: throw BotError.failed("Your hub is offline")
                default: throw BotError.failed("SwitchBot: \(obj["message"] as? String ?? "error \(code)")")
                }
            }
            error = nil
            return obj["body"] as? [String: Any] ?? [:]
        } catch let e {
            let shown = e is URLError ? BotError.failed("No internet connection to SwitchBot") : e
            error = shown.localizedDescription
            throw shown
        }
    }
}

enum Secret {
    private static let service = "com.aalqayim.botremote.secret"
    private static func base(_ a: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: a]
    }
    static func get(_ account: String) -> Data? {
        var q = base(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data { return d }
        return UserDefaults.standard.data(forKey: "secretfallback." + account)
    }
    static func set(_ v: Data?, _ account: String) {
        SecItemDelete(base(account) as CFDictionary)
        UserDefaults.standard.removeObject(forKey: "secretfallback." + account)
        guard let v else { return }
        var add = base(account)
        add[kSecValueData as String] = v
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        // some sideload containers have no keychain access; keep it on the phone instead
        if SecItemAdd(add as CFDictionary, nil) != errSecSuccess { UserDefaults.standard.set(v, forKey: "secretfallback." + account) }
    }
}
