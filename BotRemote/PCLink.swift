import Foundation
import SwiftUI
import Security

/// Away-from-home control: sends Bot commands, end-to-end encrypted, to Bot Remote Helper on a PC at home.
@MainActor
final class PCLink: ObservableObject {
    static let shared = PCLink()
    static let download = "https://github.com/AAlqayim/bot-remote/releases/tag/windows"

    enum Health { case unknown, checking, online, offline }

    @Published private(set) var isPaired = false
    @Published private(set) var health: Health = .unknown
    @Published private(set) var bots: [RelayBot] = []
    @Published var always = UserDefaults.standard.bool(forKey: "pc.always") {
        didSet { UserDefaults.standard.set(always, forKey: "pc.always") }
    }

    private var channel: RelayChannel?
    private var socket: URLSessionWebSocketTask?
    private var socketGen = 0
    private var waiters: [String: CheckedContinuation<RelayMsg, Error>] = [:]
    private var states: [String: (on: Bool, at: Date)] = [:]
    private let demo = ProcessInfo.processInfo.arguments.contains("-demo")

    init() {
        if demo {
            guard ProcessInfo.processInfo.arguments.contains("-pc") else { return }
            isPaired = true; health = .online
            bots = [RelayBot(id: "A", on: true, battery: 87, rssi: -58), RelayBot(id: "B", on: nil, battery: 64, rssi: -74)]
            return
        }
        if let d = Secret.get("pc.code"), let c = RelayChannel(code: String(decoding: d, as: UTF8.self)) {
            channel = c; isPaired = true
        }
        BLEManager.shared.connectTimeout = isPaired ? 3.5 : 10
    }

    // MARK: Pairing

    func pair(code: String) async throws {
        guard let c = RelayChannel(code: code) else { throw BotError.failed("The code has 16 letters and numbers. Check it and try again") }
        let old = channel
        closeSocket(); channel = c
        do { try await ping() } catch {
            closeSocket(); channel = old
            health = old == nil ? .unknown : health
            throw BotError.failed("No PC answered. Check the code, and that the helper on the PC says Online")
        }
        Secret.set(Data(c.code.utf8), "pc.code")
        isPaired = true
        BLEManager.shared.connectTimeout = 3.5
    }

    func unpair() {
        closeSocket()
        channel = nil; isPaired = false; bots = []; states = [:]; health = .unknown; always = false
        Secret.set(nil, "pc.code")
        BLEManager.shared.connectTimeout = 10
        for var d in Store.shared.devices where d.pcBotID != nil { d.pcBotID = nil; Store.shared.update(d) }
    }

    // MARK: Use

    func canReach(_ d: BotDevice?) -> Bool { isPaired && d?.pcBotID != nil }

    /// Checks the PC and picks up each Bot's current state.
    func ping() async throws {
        if demo { return }
        if health != .online { health = .checking }
        do {
            let r = try await exchange(RelayMsg(t: "ping", id: UUID().uuidString, ts: Date().timeIntervalSince1970), timeout: 10)
            let now = Date()
            bots = r.bots ?? []
            for b in bots { if let on = b.on { states[b.id] = (on, now) } }
            health = .online
            let store = Store.shared
            if store.devices.count == 1, bots.count == 1, var d = store.devices.first, d.pcBotID == nil {
                d.pcBotID = bots[0].id; store.update(d)
            }
        } catch { health = .offline; throw error }
    }

    func request(_ dev: BotDevice, _ frame: Data) async throws -> Data {
        guard let bot = dev.pcBotID else { throw BotError.failed("Link this Bot to the PC in its settings") }
        let m = RelayMsg(t: "req", id: UUID().uuidString, ts: Date().timeIntervalSince1970, bot: bot, frame: frame.hex)
        let r: RelayMsg
        do { r = try await exchange(m, timeout: 24) } catch { health = .offline; throw error }
        health = .online
        guard r.ok == true, let d = r.data.flatMap(Data.init(hex:)) else { throw BotError.failed(r.err ?? "The PC couldn't reach the Bot") }
        return d
    }

    /// The arm's state as the PC last saw it, if newer than `since`.
    func state(for dev: BotDevice?, since: Date) -> Bool? {
        guard isPaired, let id = dev?.pcBotID, let s = states[id], s.at > since, Date().timeIntervalSince(s.at) < 300 else { return nil }
        return s.on
    }

    /// Called when the app opens. Asks the PC only if a Bot is out of Bluetooth range, to stay
    /// well under the free relay's daily message limit.
    func start() {
        guard isPaired, !demo else { return }
        Task {
            try? await Task.sleep(nanoseconds: 9_000_000_000)
            guard UIApplication.shared.applicationState == .active else { return }
            if always || Store.shared.devices.contains(where: { canReach($0) && Store.shared.likelyAway($0.id) }) { try? await ping() }
        }
    }

    // MARK: Relay

    private func exchange(_ m: RelayMsg, timeout: Double) async throws -> RelayMsg {
        guard let ch = channel else { throw BotError.failed("Not paired with a PC") }
        let body = try ch.seal(m)
        connect(ch)
        return try await withCheckedThrowingContinuation { c in
            waiters[m.id] = c
            Task {
                // the second copy covers a PC that was reconnecting; it ignores repeats of the same id
                for wait in [6.0, timeout - 6] {
                    guard waiters[m.id] != nil else { return }
                    do { try await Self.publish(ch.topic + "c", body) } catch { finish(m.id, .failure(error)); return }
                    try? await Task.sleep(nanoseconds: UInt64(wait * 1e9))
                }
                finish(m.id, .failure(BotError.failed("Your PC isn't answering. Is it on, with the helper running?")))
            }
        }
    }

    private func finish(_ id: String, _ r: Result<RelayMsg, Error>) { waiters.removeValue(forKey: id)?.resume(with: r) }

    private static func publish(_ topic: String, _ body: Data) async throws {
        var r = URLRequest(url: URL(string: "https://ntfy.sh/\(topic)")!)
        r.httpMethod = "POST"; r.httpBody = body; r.timeoutInterval = 10
        r.setValue("no", forHTTPHeaderField: "Cache")
        let code: Int
        do { code = ((try await URLSession.shared.data(for: r)).1 as? HTTPURLResponse)?.statusCode ?? 0 }
        catch { throw BotError.failed("No internet connection") }
        if code == 429 { throw BotError.failed("Too many remote commands today. Try again later") }
        guard code == 200 else { throw BotError.failed("The message relay is unavailable (\(code))") }
    }

    private func connect(_ ch: RelayChannel) {
        guard socket == nil else { return }
        socketGen += 1
        // replies are kept briefly by the relay, so one sent before we connect still arrives
        let since = Int(Date().timeIntervalSince1970) - 5
        let s = URLSession.shared.webSocketTask(with: URL(string: "wss://ntfy.sh/\(ch.topic)s/ws?since=\(since)")!)
        socket = s
        s.resume()
        let gen = socketGen
        Task {
            struct Event: Decodable { let event: String; let message: String? }
            while gen == socketGen {
                do {
                    guard case .string(let text) = try await s.receive() else { continue }
                    guard let e = try? JSONDecoder().decode(Event.self, from: Data(text.utf8)), e.event == "message",
                          let r = e.message.flatMap(ch.open) else { continue }
                    finish(r.id, .success(r))
                } catch {
                    guard gen == socketGen else { return }
                    socket = nil
                    if waiters.isEmpty { return }
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    if gen == socketGen, socket == nil { connect(ch) }
                    return
                }
            }
        }
    }

    private func closeSocket() {
        socketGen += 1
        socket?.cancel(with: .goingAway, reason: nil); socket = nil
        for id in Array(waiters.keys) { finish(id, .failure(BotError.failed("Cancelled"))) }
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
