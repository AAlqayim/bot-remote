import Foundation

/// One of the Bot's 5 built-in timers, in the phone's local time.
struct BotTimer: Codable, Identifiable, Equatable, Hashable {
    enum Job: Int, Codable, CaseIterable { case press = 0, on = 1, off = 2 }
    enum Mode: Int, Codable, CaseIterable { case single = 0, repeatCount = 1, repeatForever = 2 }

    var id = UUID()
    var enabled = true
    var hour: Int = 7
    var minute: Int = 0
    /// bit0 = Monday … bit6 = Sunday (local days)
    var days: Int = 0b0011111
    var once: Bool = false
    var job: Job = .on
    var mode: Mode = .single
    var count: Int = 2
    var intervalSeconds: Int = 60

    /// Same schedule, ignoring the local identifier.
    func sameContent(as o: BotTimer) -> Bool { var c = o; c.id = id; return c == self }
}

/// Raw timer bytes on the wire: repeat, HH, MM, mode, job, sum, iH, iM, iS
struct RawTimer: Equatable {
    var repeatByte: UInt8 = 0, hh: UInt8 = 0, mm: UInt8 = 0, mode: UInt8 = 0, job: UInt8 = 0
    var sum: UInt8 = 0, ih: UInt8 = 0, im: UInt8 = 0, isec: UInt8 = 0
    var isEmpty: Bool { self == RawTimer() }
    var bytes: [UInt8] { [repeatByte, hh, mm, mode, job, sum, ih, im, isec] }

    init() {}
    /// Bot response: status, count, index, then the 9 timer bytes.
    init?(response b: [UInt8]) {
        guard b.count >= 11, b[0] == 0x01 else { return nil }
        repeatByte = b[3]; hh = b[4]; mm = b[5]; mode = b[6]; job = b[7]
        sum = b[8]; ih = b[9]; im = b[10]; isec = b.count > 11 ? b[11] : 0
    }
}

/// The official app stores plain local wall-clock times, and switches a schedule off by zeroing the
/// repeat byte and parking it in the high halves of the mode and job bytes.
/// `shiftMinutes` is 0 normally; it is the time-zone offset for Bots that keep UTC times.
enum TimerCodec {
    static func decode(_ r: RawTimer, shiftMinutes: Int = 0) -> BotTimer? {
        guard !r.isEmpty, r.hh < 24, r.mm < 60 else { return nil }
        let enabled = r.repeatByte != 0
        let rep = enabled ? r.repeatByte : ((r.mode & 0xF0) | (r.job >> 4))
        let (m, d) = shift(Int(r.hh) * 60 + Int(r.mm), shiftMinutes)
        let days = rotate(Int(rep & 0x7F), by: d)
        return BotTimer(enabled: enabled, hour: m / 60, minute: m % 60, days: days,
                        once: rep & 0x80 != 0 || days == 0,
                        job: BotTimer.Job(rawValue: Int(r.job & 0x0F)) ?? .press,
                        mode: BotTimer.Mode(rawValue: Int(r.mode & 0x0F)) ?? .single,
                        count: max(1, Int(r.sum)),
                        intervalSeconds: Int(r.ih) * 3600 + Int(r.im) * 60 + Int(r.isec))
    }

    static func encode(_ t: BotTimer, shiftMinutes: Int = 0) -> RawTimer {
        let (m, d) = shift(t.hour * 60 + t.minute, -shiftMinutes)
        var rep = UInt8(rotate(t.days, by: d))
        if t.once || rep == 0 { rep |= 0x80 }
        var r = RawTimer()
        r.hh = UInt8(m / 60); r.mm = UInt8(m % 60)
        r.mode = UInt8(t.mode.rawValue); r.job = UInt8(t.job.rawValue)
        if t.enabled { r.repeatByte = rep } else { r.mode |= rep & 0xF0; r.job |= (rep & 0x0F) << 4 }
        if t.mode != .single {
            let iv = max(0, min(5 * 3600 + 59 * 60 + 50, t.intervalSeconds))
            r.sum = t.mode == .repeatCount ? UInt8(clamping: t.count) : 0
            r.ih = UInt8(iv / 3600); r.im = UInt8((iv % 3600) / 60); r.isec = UInt8((iv % 60) / 10 * 10)
        }
        return r
    }

    private static func shift(_ minutes: Int, _ by: Int) -> (Int, Int) {
        var t = minutes + by, d = 0
        while t < 0 { t += 1440; d -= 1 }
        while t >= 1440 { t -= 1440; d += 1 }
        return (t, d)
    }

    private static func rotate(_ mask: Int, by days: Int) -> Int {
        let k = ((days % 7) + 7) % 7
        return k == 0 ? mask & 0x7F : ((mask << k) | (mask >> (7 - k))) & 0x7F
    }
}
