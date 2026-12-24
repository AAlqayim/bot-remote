import Foundation
import SwiftUI
import UIKit

/// Runs commands, routines and timers; logs everything; drives UI state.
@MainActor
final class Engine: ObservableObject {
    static let shared = Engine()

    enum Phase: Equatable { case idle, working(BotAction), success(String), failure(String) }

    @Published var phase: [UUID: Phase] = [:]
    @Published var routineRun: RoutineRun?
    @Published var timer: ScheduledTimer?

    struct RoutineRun: Equatable {
        var routineID: UUID
        var step: Int
        var total: Int
        var label: String
        var failed: String?
        var progress: Double { total == 0 ? 0 : Double(step) / Double(total) }
    }

    struct ScheduledTimer: Equatable {
        enum Kind: Equatable { case delay(BotAction), pulse(seconds: Int) }
        var deviceID: UUID
        var kind: Kind
        var fireAt: Date
        var started: Date
        var title: String
    }

    private var store: Store { .shared }
    private var resetTasks: [UUID: Task<Void, Never>] = [:]
    private var routineTask: Task<Void, Never>?
    private var timerTask: Task<Void, Never>?

    func phase(_ id: UUID) -> Phase { phase[id] ?? .idle }
    func isWorking(_ id: UUID) -> Bool { if case .working = phase(id) { return true }; return false }

    // MARK: Actions

    /// On/off taps made while a command is still being sent. Only the latest one matters.
    private var queued: [UUID: BotAction] = [:]

    @discardableResult
    func perform(_ action: BotAction, on id: UUID, source: LogEntry.Source = .app,
                 hold: Int? = nil, quiet: Bool = false) async -> Bool {
        guard let dev = store.device(id) else { return false }
        // resolve toggle against best-known state
        var resolved = action
        if action == .toggle { resolved = store.isOn(id) ? .off : .on }
        let wasOn = store.isOn(id)
        let isState = resolved == .on || resolved == .off

        if isWorking(id) {
            guard isState && source == .app else { return false }
            queued[id] = resolved
            store.expect(id, on: resolved == .on, settle: 20)
            Haptic.tap()
            return true
        }
        resetTasks[id]?.cancel()
        if !quiet { Haptic.tap() }
        phase[id] = .working(resolved)
        // show the new state right away; it is undone if the Bot can't be reached
        if isState { store.expect(id, on: resolved == .on, settle: 20) }

        // invertState flips what on/off mean for this Bot
        var wire = resolved
        if dev.invertState { if resolved == .on { wire = .off } else if resolved == .off { wire = .on } }

        let start = Date()
        var lastError: Error?
        var source = source
        viaPC.remove(id)
        let attempts = 1 + (PCLink.shared.canReach(dev) ? 0 : max(0, AppSettings.retries))
        for attempt in 0..<attempts {
            do {
                try await execute(wire, on: id, hold: hold ?? dev.holdSeconds)
                lastError = nil
                break
            } catch let e as BotError where e == .passwordRequired || e == .wrongPassword {
                lastError = e; break
            } catch {
                lastError = error
                if attempt < attempts - 1 { try? await Task.sleep(nanoseconds: 300_000_000) }
            }
        }
        if viaPC.contains(id) { source = .away }
        let ms = Int(Date().timeIntervalSince(start) * 1000)

        let next = queued.removeValue(forKey: id)
        if let e = lastError {
            if isState { store.undoExpect(id, to: wasOn) }
            store.log(LogEntry(deviceID: id, deviceName: dev.name, action: resolved, success: false,
                               latencyMs: ms, detail: e.localizedDescription, source: source))
            if !quiet { Haptic.error() }
            withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { phase[id] = .failure(e.localizedDescription) }
            scheduleReset(id, 5)
            return false
        }
        if isState && next == nil { store.expect(id, on: resolved == .on, settle: 1.5) }
        if resolved == .down { store.expect(id, on: true, settle: 1.5) }
        if resolved == .up { store.expect(id, on: false, settle: 1.5) }
        store.log(LogEntry(deviceID: id, deviceName: dev.name, action: resolved, success: true,
                           latencyMs: ms, detail: nil, source: source))
        if let next, next != resolved {
            phase[id] = .idle
            return await perform(next, on: id, source: .app, quiet: true)
        }
        if next != nil { store.expect(id, on: resolved == .on, settle: 1.5) }
        if !quiet { Haptic.success() }
        let msg: String = {
            switch resolved {
            case .on: return "Switched on"
            case .off: return "Switched off"
            case .press: return "Pressed"
            case .hold: return "Held \(hold ?? dev.holdSeconds)s"
            case .down: return "Arm lowered"
            case .up: return "Arm raised"
            case .toggle: return "Done"
            }
        }()
        withAnimation(.spring(response: 0.45, dampingFraction: 0.72)) { phase[id] = .success(msg) }
        scheduleReset(id, 2.2)
        return true
    }

    private func execute(_ action: BotAction, on id: UUID, hold: Int) async throws {
        if action == .hold {
            let restore = store.live[id]?.info?.holdSeconds ?? 0
            try await send(BotProtocol.setHold(seconds: max(1, hold)), to: id)
            try await send(BotProtocol.command(for: .press)!, to: id)
            // the Bot holds for `hold` seconds; restore its normal press afterwards
            try? await Task.sleep(nanoseconds: UInt64(max(1, hold)) * 1_000_000_000 + 600_000_000)
            try? await send(BotProtocol.setHold(seconds: restore), to: id)
            return
        }
        guard let cmd = BotProtocol.command(for: action) else { return }
        try await send(cmd, to: id)
    }

    /// Bots whose last command went through the PC, and until when to keep using it.
    private var viaPC: Set<UUID> = []
    private var pcUntil: [UUID: Date] = [:]

    /// Errors that mean nothing reached the Bot, so trying another way can't press twice.
    private static func neverSent(_ e: Error) -> Bool {
        guard let b = e as? BotError else { return false }
        return [.notFound, .bluetoothOff, .unauthorized, .unsupported].contains(b)
    }

    /// Raw command access for schedules and other device features.
    @discardableResult
    func sendRaw(_ cmd: [UInt8], to id: UUID) async throws -> Data {
        try await send(cmd, to: id)
    }

    @discardableResult
    private func send(_ cmd: [UInt8], to id: UUID) async throws -> Data {
        let frame = BotProtocol.frame(cmd, password: Keychain.get(id))
        let link = PCLink.shared, dev = store.device(id)
        let resp: Data
        if let dev, link.canReach(dev), link.always || store.likelyAway(id) || (pcUntil[id] ?? .distantPast) > Date() {
            viaPC.insert(id)
            resp = try await link.request(dev, frame)
        } else {
            do { resp = try await BLEManager.shared.request(id, frame) } catch {
                guard let dev, link.canReach(dev), Self.neverSent(error) else { throw error }
                pcUntil[id] = Date().addingTimeInterval(45)
                viaPC.insert(id)
                resp = try await link.request(dev, frame)
            }
        }
        try BotProtocol.check(resp)
        return resp
    }

    private func scheduleReset(_ id: UUID, _ s: Double) {
        resetTasks[id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(s * 1e9))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.4)) { self?.phase[id] = .idle }
        }
    }

    // MARK: Device configuration

    func readInfo(_ id: UUID) async throws -> BotInfo {
        let resp = try await send(BotProtocol.getInfo, to: id)
        guard let info = BotProtocol.parseInfo(resp) else { throw BotError.failed("Couldn't read Bot info") }
        store.setInfo(id, info)
        return info
    }

    func applyMode(_ id: UUID, switchMode: Bool, inverse: Bool) async throws {
        let strength = store.live[id]?.info?.strength ?? 100
        try await send(BotProtocol.setMode(switchMode: switchMode, inverse: inverse, strength: strength), to: id)
        _ = try? await readInfo(id)
    }

    func applyHold(_ id: UUID, seconds: Int) async throws {
        try await send(BotProtocol.setHold(seconds: seconds), to: id)
        _ = try? await readInfo(id)
    }

    // MARK: Routines

    @discardableResult
    func run(_ r: Routine, source: LogEntry.Source = .routine) async -> Bool {
        guard routineRun == nil else { return false }
        let steps = Array(repeating: r.steps, count: max(1, r.repeatCount)).flatMap { $0 }
        guard !steps.isEmpty else { return false }
        Haptic.tap()
        withAnimation(.spring) { routineRun = RoutineRun(routineID: r.id, step: 0, total: steps.count, label: "Starting…") }
        var ok = true
        for (i, s) in steps.enumerated() {
            if Task.isCancelled { ok = false; break }
            switch s.kind {
            case .wait:
                routineRun?.label = "Waiting \(Self.fmt(s.seconds))"
                try? await Task.sleep(nanoseconds: UInt64(s.seconds * 1e9))
            case .action:
                guard let id = s.deviceID, let d = store.device(id) else { continue }
                routineRun?.label = "\(s.action.title) · \(d.name)"
                let good = await perform(s.action, on: id, source: source, hold: s.action == .hold ? Int(s.seconds) : nil, quiet: true)
                if !good {
                    ok = false
                    routineRun?.failed = "\(d.name): \(Self.errorText(phase(id)))"
                }
            }
            withAnimation(.easeInOut(duration: 0.3)) { routineRun?.step = i + 1 }
            if !ok { break }
        }
        ok ? Haptic.success() : Haptic.error()
        routineRun?.label = ok ? "Done" : "Stopped"
        try? await Task.sleep(nanoseconds: ok ? 900_000_000 : 2_500_000_000)
        withAnimation(.spring) { routineRun = nil }
        return ok
    }

    func startRoutine(_ r: Routine) {
        routineTask = Task { await run(r) }
    }

    func cancelRoutine() {
        routineTask?.cancel()
    }

    // MARK: Timers (app must stay open)

    func schedule(_ kind: ScheduledTimer.Kind, on id: UUID, after seconds: Int) {
        cancelTimer()
        let title: String
        switch kind {
        case .delay(let a): title = a.title
        case .pulse(let s): title = "On for \(Self.fmt(Double(s)))"
        }
        let fire = Date().addingTimeInterval(Double(kind.isPulse ? 0 : seconds))
        withAnimation(.spring) {
            timer = ScheduledTimer(deviceID: id, kind: kind, fireAt: kind.isPulse ? Date().addingTimeInterval(Double(seconds)) : fire,
                                   started: Date(), title: title)
        }
        timerTask = Task { [weak self] in
            guard let self else { return }
            switch kind {
            case .delay(let a):
                try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
                if Task.isCancelled { return }
                await self.perform(a, on: id, source: .timer)
            case .pulse(let s):
                let ok = await self.perform(.on, on: id, source: .timer)
                guard ok else { break }
                try? await Task.sleep(nanoseconds: UInt64(s) * 1_000_000_000)
                if Task.isCancelled { return }
                await self.perform(.off, on: id, source: .timer)
            }
            withAnimation(.spring) { self.timer = nil }
        }
    }

    func cancelTimer() {
        timerTask?.cancel(); timerTask = nil
        withAnimation(.spring) { timer = nil }
    }

    // MARK: Helpers

    nonisolated static func fmt(_ s: Double) -> String {
        if s < 60 { return s == s.rounded() ? "\(Int(s))s" : String(format: "%.1fs", s) }
        let m = Int(s) / 60, r = Int(s) % 60
        return r == 0 ? "\(m)m" : "\(m)m \(r)s"
    }

    static func errorText(_ p: Phase) -> String {
        if case .failure(let m) = p { return m }
        return "failed"
    }
}

extension Engine.ScheduledTimer.Kind {
    var isPulse: Bool { if case .pulse = self { return true }; return false }
}

// MARK: - Links

/// botremote://run?d=<device>&a=<action>[&h=<hold>]   botremote://routine?id=<routine>
/// Legacy: botremote://on | off | toggle | press  (selected Bot)
enum Links {
    static func handle(_ url: URL) {
        guard url.scheme == "botremote" else { return }
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let qi = Dictionary((comps?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        let host = (url.host ?? "").lowercased()
        let stay = qi["stay"] != nil
        Task { @MainActor in
            let store = Store.shared, engine = Engine.shared
            try? await Task.sleep(nanoseconds: 150_000_000)
            var ok = false
            switch host {
            case "routine":
                if let r = qi["id"].flatMap({ store.routine(short: $0) }) { ok = await engine.run(r, source: .link) }
            case "run":
                let dev = qi["d"].flatMap { store.device(short: $0) } ?? store.selected
                let action = qi["a"].flatMap(BotAction.init(rawValue:)) ?? .toggle
                if let dev {
                    store.selectedID = dev.id
                    ok = await engine.perform(action, on: dev.id, source: .link, hold: qi["h"].flatMap(Int.init))
                }
            default:
                if let a = BotAction(rawValue: host), let dev = store.selected {
                    ok = await engine.perform(a, on: dev.id, source: .link)
                }
            }
            if ok && !stay && AppSettings.returnHome {
                try? await Task.sleep(nanoseconds: 650_000_000)
                goHome()
            }
        }
    }

    @MainActor static func goHome() {
        UIControl().sendAction(NSSelectorFromString("suspend"), to: UIApplication.shared, for: nil)
    }

    static func inner(device: BotDevice, action: BotAction, hold: Int? = nil) -> String {
        var s = "botremote://run?d=\(device.shortID)&a=\(action.rawValue)"
        if action == .hold, let h = hold { s += "&h=\(h)" }
        return s
    }

    static func inner(routine: Routine) -> String { "botremote://routine?id=\(routine.shortID)" }

    /// The name LiveContainer uses for this app's folder.
    static var lcBundleName: String { Bundle.main.bundleURL.lastPathComponent }

    static func liveContainer(_ inner: String) -> String {
        var safe = CharacterSet.alphanumerics
        safe.insert(charactersIn: "-._~")
        let b64 = Data(inner.utf8).base64EncodedString().addingPercentEncoding(withAllowedCharacters: safe) ?? ""
        let name = lcBundleName.addingPercentEncoding(withAllowedCharacters: safe) ?? lcBundleName
        return "livecontainer://livecontainer-launch?bundle-name=\(name)&open-url=\(b64)"
    }
}

// MARK: - Haptics (respects the setting)

enum Haptic {
    static func tap() { guard AppSettings.haptics else { return }; UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
    static func heavy() { guard AppSettings.haptics else { return }; UIImpactFeedbackGenerator(style: .rigid).impactOccurred() }
    static func success() { guard AppSettings.haptics else { return }; UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func error() { guard AppSettings.haptics else { return }; UINotificationFeedbackGenerator().notificationOccurred(.error) }
    static func select() { guard AppSettings.haptics else { return }; UISelectionFeedbackGenerator().selectionChanged() }
}
