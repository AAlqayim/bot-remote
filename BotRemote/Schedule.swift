import Foundation

extension BotTimer {
    static let dayLetters = ["M", "T", "W", "T", "F", "S", "S"]
    static let dayNames = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

    var timeText: String { String(format: "%02d:%02d", hour, minute) }

    var daysText: String {
        if once { return "Once" }
        switch days {
        case 0b1111111: return "Every day"
        case 0b0011111: return "Weekdays"
        case 0b1100000: return "Weekends"
        case 0: return "Never"
        default:
            return (0..<7).filter { days & (1 << $0) != 0 }.map { Self.dayNames[$0] }.joined(separator: " ")
        }
    }

    var jobAction: BotAction {
        switch job { case .press: return .press; case .on: return .on; case .off: return .off }
    }

    var repeatText: String? {
        switch mode {
        case .single: return nil
        case .repeatCount: return "×\(count) every \(Engine.fmt(Double(intervalSeconds)))"
        case .repeatForever: return "Repeats every \(Engine.fmt(Double(intervalSeconds)))"
        }
    }

    /// Next time this timer fires after `from` (local calendar).
    func nextFire(after from: Date = Date()) -> Date? {
        guard enabled else { return nil }
        let cal = Calendar.current
        for dayOffset in 0..<8 {
            guard let day = cal.date(byAdding: .day, value: dayOffset, to: cal.startOfDay(for: from)),
                  let t = cal.date(bySettingHour: hour, minute: minute, second: 0, of: day), t > from else { continue }
            if once && days == 0 { return t }
            // Calendar weekday: 1 = Sunday … 7 = Saturday → our bit index (Mon = 0)
            let wd = cal.component(.weekday, from: t)
            let bit = (wd + 5) % 7
            if days & (1 << bit) != 0 { return t }
        }
        return nil
    }
}

/// What we know about a Bot's schedules and clock.
struct ScheduleState: Codable, Equatable {
    var timers: [BotTimer]
    /// How far the Bot's clock is off, in seconds.
    var drift: Int
    var readAt: Date

    func next(after d: Date = Date()) -> (BotTimer, Date)? {
        timers.compactMap { t in t.nextFire(after: d).map { (t, $0) } }.min { $0.1 < $1.1 }
    }
}

extension BotProtocol {
    static let maxTimers = 5
    static let getClock: [UInt8] = [0x57, 0x08, 0x01]
    static func getTimer(_ n: Int) -> [UInt8] { [0x57, 0x08, UInt8((n << 4) | 0x03)] }
    static func setClock(_ epoch: Int64) -> [UInt8] {
        [0x57, 0x09, 0x01] + (0..<8).reversed().map { UInt8(truncatingIfNeeded: epoch >> ($0 * 8)) }
    }
    static func setTimer(_ n: Int, total: Int, _ r: RawTimer) -> [UInt8] {
        [0x57, 0x09, UInt8((n << 4) | 0x03), UInt8(total), 0] + r.bytes
    }
    static func parseClock(_ d: Data) -> Int64? {
        let b = [UInt8](d)
        guard b.count >= 9, b[0] == 0x01 else { return nil }
        return b[1...8].reduce(Int64(0)) { ($0 << 8) | Int64($1) }
    }
}

extension Engine {
    private func keepsUTC(_ id: UUID) -> Bool { Store.shared.device(id)?.clockUTC ?? false }
    private func shift(_ id: UUID) -> Int { keepsUTC(id) ? TimeZone.current.secondsFromGMT() / 60 : 0 }
    /// What the Bot's clock should read now: local wall time, like the SwitchBot app sets it.
    private func targetClock(_ id: UUID) -> Int64 {
        Int64(Date().timeIntervalSince1970) + (keepsUTC(id) ? 0 : Int64(TimeZone.current.secondsFromGMT()))
    }

    func readSchedules(_ id: UUID) async throws -> ScheduleState {
        let clock = BotProtocol.parseClock(try await sendRaw(BotProtocol.getClock, to: id))
        let drift = clock.map { Int(clamping: $0 - targetClock(id)) } ?? 0
        var timers: [BotTimer] = []
        for n in 0..<BotProtocol.maxTimers {
            let r = [UInt8](try await sendRaw(BotProtocol.getTimer(n), to: id))
            guard let raw = RawTimer(response: r) else { throw BotError.failed("Couldn't read schedule \(n + 1)") }
            if let t = TimerCodec.decode(raw, shiftMinutes: shift(id)) { timers.append(t) }
        }
        let state = ScheduleState(timers: timers, drift: drift, readAt: Date())
        Store.shared.schedules[id] = state
        return state
    }

    /// Writes all 5 slots, then reads them back to be sure the Bot kept them.
    func writeSchedules(_ id: UUID, _ timers: [BotTimer]) async throws {
        let list = Array(timers.prefix(BotProtocol.maxTimers))
        try await syncClock(id)
        for n in 0..<BotProtocol.maxTimers {
            let raw = n < list.count ? TimerCodec.encode(list[n], shiftMinutes: shift(id)) : RawTimer()
            try await sendRaw(BotProtocol.setTimer(n, total: list.count, raw), to: id)
        }
        let back = try await readSchedules(id).timers
        let want = list.map { TimerCodec.encode($0) }
        guard back.map({ TimerCodec.encode($0) }) == want else {
            throw BotError.failed("The Bot didn't keep every change. Showing what it has now")
        }
    }

    func syncClock(_ id: UUID) async throws {
        try await sendRaw(BotProtocol.setClock(targetClock(id)), to: id)
        if var s = Store.shared.schedules[id] { s.drift = 0; Store.shared.schedules[id] = s }
    }
}
