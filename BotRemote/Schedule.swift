import Foundation

/// One of the Bot's 5 built-in timers, expressed in the phone's local time.
struct BotTimer: Codable, Identifiable, Equatable, Hashable {
    enum Job: Int, Codable, CaseIterable { case press = 0, on = 1, off = 2 }
    enum Mode: Int, Codable, CaseIterable { case single = 0, repeatCount = 1, repeatForever = 2 }

    var id = UUID()
    var hour: Int = 7
    var minute: Int = 0
    /// bit0 = Monday … bit6 = Sunday (local days)
    var days: Int = 0b0011111
    var once: Bool = false
    var job: Job = .on
    var mode: Mode = .single
    var count: Int = 2
    var intervalSeconds: Int = 60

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
    /// Seconds the Bot's clock runs ahead of UTC (0 if it keeps UTC, or your time-zone offset if it keeps local time).
    var clockOffset: Int
    /// How far the Bot's clock is off from the phone, in seconds (after accounting for clockOffset).
    var drift: Int
    var readAt: Date

    func next(after d: Date = Date()) -> (BotTimer, Date)? {
        timers.compactMap { t in t.nextFire(after: d).map { (t, $0) } }.min { $0.1 < $1.1 }
    }
}

extension BotProtocol {
    static let maxTimers = 5

    static let getClock: [UInt8] = [0x57, 0x08, 0x01]
    static let getTimerCount: [UInt8] = [0x57, 0x08, 0x02]
    static func getTimer(_ n: Int) -> [UInt8] { [0x57, 0x08, UInt8((n << 4) | 0x03)] }

    static func setClock(_ epoch: Int64) -> [UInt8] {
        [0x57, 0x09, 0x01] + (0..<8).reversed().map { UInt8(truncatingIfNeeded: epoch >> ($0 * 8)) }
    }
    static func setTimerCount(_ n: Int) -> [UInt8] { [0x57, 0x09, 0x02, UInt8(n)] }

    /// Raw timer bytes on the wire: repeat, HH, MM, mode, job, sum, iH, iM, iS  (device clock)
    struct RawTimer: Equatable {
        var repeatByte: UInt8, hh: UInt8, mm: UInt8, mode: UInt8, job: UInt8, sum: UInt8, ih: UInt8, im: UInt8, isec: UInt8
        static let empty = RawTimer(repeatByte: 0, hh: 0, mm: 0, mode: 0, job: 0, sum: 0, ih: 0, im: 0, isec: 0)
    }

    static func setTimer(_ n: Int, total: Int, _ r: RawTimer) -> [UInt8] {
        [0x57, 0x09, UInt8((n << 4) | 0x03), UInt8(total), UInt8(n),
         r.repeatByte, r.hh, r.mm, r.mode, r.job, r.sum, r.ih, r.im, r.isec]
    }

    static func parseTimer(_ d: Data) -> RawTimer? {
        let b = [UInt8](d)
        guard b.count >= 12, b[0] == 0x01 else { return nil }
        return RawTimer(repeatByte: b[3], hh: b[4], mm: b[5], mode: b[6], job: b[7], sum: b[8], ih: b[9], im: b[10], isec: b[11])
    }

    static func parseClock(_ d: Data) -> Int64? {
        let b = [UInt8](d)
        guard b.count >= 9, b[0] == 0x01 else { return nil }
        return b[1...8].reduce(Int64(0)) { ($0 << 8) | Int64($1) }
    }

    // MARK: Local ⇄ device conversion

    /// Device bits: bit6 = Sunday … bit0 = Monday — same layout as BotTimer.days.
    private static func rotate(_ mask: Int, by days: Int) -> Int {
        let k = ((days % 7) + 7) % 7
        guard k != 0 else { return mask & 0x7F }
        return ((mask << k) | (mask >> (7 - k))) & 0x7F
    }

    static func toRaw(_ t: BotTimer, clockOffset: Int) -> RawTimer {
        let local = TimeZone.current.secondsFromGMT()
        let shift = (clockOffset - local) / 60
        var total = t.hour * 60 + t.minute + shift
        var dayShift = 0
        while total < 0 { total += 1440; dayShift -= 1 }
        while total >= 1440 { total -= 1440; dayShift += 1 }
        let rep = UInt8(rotate(t.days, by: dayShift)) | (t.once ? 0x80 : 0)
        let iv = max(0, min(5 * 3600 + 59 * 60 + 50, t.intervalSeconds))
        return RawTimer(repeatByte: rep, hh: UInt8(total / 60), mm: UInt8(total % 60), mode: UInt8(t.mode.rawValue),
                        job: UInt8(t.job.rawValue), sum: UInt8(clamping: t.mode == .repeatCount ? t.count : 0),
                        ih: UInt8(iv / 3600), im: UInt8((iv % 3600) / 60), isec: UInt8((iv % 60) / 10 * 10))
    }

    static func fromRaw(_ r: RawTimer, clockOffset: Int) -> BotTimer {
        let local = TimeZone.current.secondsFromGMT()
        let shift = (local - clockOffset) / 60
        var total = Int(r.hh) * 60 + Int(r.mm) + shift
        var dayShift = 0
        while total < 0 { total += 1440; dayShift -= 1 }
        while total >= 1440 { total -= 1440; dayShift += 1 }
        return BotTimer(hour: total / 60, minute: total % 60,
                        days: rotate(Int(r.repeatByte & 0x7F), by: dayShift),
                        once: r.repeatByte & 0x80 != 0,
                        job: BotTimer.Job(rawValue: Int(r.job)) ?? .press,
                        mode: BotTimer.Mode(rawValue: Int(r.mode)) ?? .single,
                        count: max(1, Int(r.sum)),
                        intervalSeconds: Int(r.ih) * 3600 + Int(r.im) * 60 + Int(r.isec))
    }

    /// Works out whether the Bot keeps UTC or local time from its clock reading.
    static func detectOffset(deviceEpoch: Int64, now: Date = Date()) -> (offset: Int, drift: Int) {
        let diff = Int(deviceEpoch) - Int(now.timeIntervalSince1970)
        let local = TimeZone.current.secondsFromGMT()
        let offset = (local != 0 && abs(diff - local) < abs(diff)) ? local : 0
        return (offset, diff - offset)
    }
}

extension Engine {
    func readSchedules(_ id: UUID) async throws -> ScheduleState {
        let clock = try await sendRaw(BotProtocol.getClock, to: id)
        let epoch = BotProtocol.parseClock(clock) ?? Int64(Date().timeIntervalSince1970)
        let (offset, drift) = BotProtocol.detectOffset(deviceEpoch: epoch)
        let countResp = try await sendRaw(BotProtocol.getTimerCount, to: id)
        let count = min(BotProtocol.maxTimers, Int(countResp.count > 1 ? countResp[countResp.startIndex + 1] : 0))
        var timers: [BotTimer] = []
        for n in 0..<count {
            let r = try await sendRaw(BotProtocol.getTimer(n), to: id)
            if let raw = BotProtocol.parseTimer(r) { timers.append(BotProtocol.fromRaw(raw, clockOffset: offset)) }
        }
        let state = ScheduleState(timers: timers, clockOffset: offset, drift: drift, readAt: Date())
        Store.shared.schedules[id] = state
        return state
    }

    func writeSchedules(_ id: UUID, _ timers: [BotTimer]) async throws {
        let offset = Store.shared.schedules[id]?.clockOffset ?? 0
        let list = Array(timers.prefix(BotProtocol.maxTimers))
        // keep the Bot's clock right so the timers fire on time
        try await syncClock(id, offset: offset)
        for n in 0..<BotProtocol.maxTimers {
            let raw = n < list.count ? BotProtocol.toRaw(list[n], clockOffset: offset) : .empty
            try await sendRaw(BotProtocol.setTimer(n, total: list.count, raw), to: id)
        }
        try await sendRaw(BotProtocol.setTimerCount(list.count), to: id)
        Store.shared.schedules[id] = ScheduleState(timers: list, clockOffset: offset, drift: 0, readAt: Date())
        _ = try? await readInfo(id)
    }

    func syncClock(_ id: UUID, offset: Int? = nil) async throws {
        let off = offset ?? Store.shared.schedules[id]?.clockOffset ?? 0
        try await sendRaw(BotProtocol.setClock(Int64(Date().timeIntervalSince1970) + Int64(off)), to: id)
        if var s = Store.shared.schedules[id] { s.drift = 0; Store.shared.schedules[id] = s }
    }
}
