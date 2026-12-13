import Foundation
import AVFoundation
import Network

/// Shared command runner used by links, the local server and the UI.
enum BotActions {
    static func run(_ action: String) async throws -> String {
        switch action.lowercased() {
        case "on": try await BotController.shared.send(.on); return "Bot on"
        case "off": try await BotController.shared.send(.off); return "Bot off"
        case "press": try await BotController.shared.send(.press); return "Pressed"
        case "toggle":
            let on = try await BotController.shared.toggle()
            return on ? "Bot on" : "Bot off"
        case "ping", "status":
            return BotController.shared.lastState ? "ready (last: on)" : "ready (last: off)"
        default:
            throw BotError.writeFailed("unknown action '\(action)'")
        }
    }
}

/// Keeps the app (and LiveContainer, which declares the audio background mode)
/// running in the background by playing silence that mixes with other audio.
final class KeepAlive: ObservableObject {
    static let shared = KeepAlive()
    @Published private(set) var running = false

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var configured = false
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!

    init() {
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(interrupted(_:)),
                       name: AVAudioSession.interruptionNotification, object: nil)
        nc.addObserver(self, selector: #selector(restartSoon),
                       name: .AVAudioEngineConfigurationChange, object: engine)
        nc.addObserver(self, selector: #selector(restartSoon),
                       name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
    }

    func start() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            if !configured {
                engine.attach(player)
                engine.connect(player, to: engine.mainMixerNode, format: format)
                configured = true
            }
            if !engine.isRunning { try engine.start() }
            if !player.isPlaying {
                let frames: AVAudioFrameCount = 44_100
                let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
                buf.frameLength = frames
                if let ch = buf.floatChannelData {
                    for c in 0..<Int(format.channelCount) { ch[c].update(repeating: 0, count: Int(frames)) }
                }
                player.scheduleBuffer(buf, at: nil, options: .loops)
                player.play()
            }
            setRunning(true)
        } catch {
            setRunning(false)
        }
    }

    func stop() {
        player.stop()
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        setRunning(false)
    }

    private func setRunning(_ r: Bool) { DispatchQueue.main.async { self.running = r } }

    @objc private func interrupted(_ n: Notification) {
        guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        if type == .ended { restartSoon() } else { setRunning(false) }
    }

    @objc private func restartSoon() {
        guard SilentMode.enabled else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            self.player.stop()
            self.start()
        }
    }
}

/// Tiny HTTP server bound to 127.0.0.1 only (not reachable from other devices).
/// GET /toggle | /on | /off | /press | /ping
final class LocalServer: ObservableObject {
    static let shared = LocalServer()
    static let port: UInt16 = 47823
    @Published private(set) var listening = false

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "bot.server")

    func start() {
        queue.async {
            guard self.listener == nil else { return }
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1",
                                                     port: NWEndpoint.Port(rawValue: Self.port)!)
            guard let l = try? NWListener(using: params) else { self.retry(); return }
            l.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready: self.setListening(true)
                case .failed, .cancelled:
                    self.setListening(false)
                    self.queue.async { self.listener = nil }
                    if case .failed = state { self.retry() }
                default: break
                }
            }
            l.newConnectionHandler = { [weak self] c in self?.serve(c) }
            self.listener = l
            l.start(queue: self.queue)
        }
    }

    func stop() {
        queue.async { self.listener?.cancel(); self.listener = nil; self.setListening(false) }
    }

    private func retry() {
        guard SilentMode.enabled else { return }
        queue.asyncAfter(deadline: .now() + 2) { self.start() }
    }

    private func setListening(_ v: Bool) { DispatchQueue.main.async { self.listening = v } }

    private func serve(_ c: NWConnection) {
        c.start(queue: queue)
        c.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, _ in
            let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let firstLine = text.split(separator: "\r\n", maxSplits: 1).first ?? ""
            let parts = firstLine.split(separator: " ")
            var path = parts.count > 1 ? String(parts[1]) : "/"
            if let q = path.firstIndex(of: "?") { path = String(path[..<q]) }
            let action = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            Task {
                var code = "200 OK", body: String
                do { body = try await BotActions.run(action.isEmpty ? "ping" : action) }
                catch { code = "500 Internal Server Error"; body = error.localizedDescription }
                let bytes = Data(body.utf8)
                let head = "HTTP/1.1 \(code)\r\nContent-Type: text/plain; charset=utf-8\r\n" +
                           "Content-Length: \(bytes.count)\r\nConnection: close\r\n\r\n"
                c.send(content: Data(head.utf8) + bytes, completion: .contentProcessed { _ in c.cancel() })
            }
        }
    }
}

enum SilentMode {
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "silentMode") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "silentMode") }
    }
    static func apply() {
        if enabled { KeepAlive.shared.start(); LocalServer.shared.start() }
        else { LocalServer.shared.stop(); KeepAlive.shared.stop() }
    }
    static func url(_ action: String) -> String { "http://127.0.0.1:\(LocalServer.port)/\(action)" }
}
