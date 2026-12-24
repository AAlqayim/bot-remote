import Foundation
// Vectors from yasuoza/switchbot-ble-go's tests (captured from real Bots)
func dec(_ b: [UInt8], _ s: Int = 0) -> BotTimer? { RawTimer(response: b).flatMap { TimerCodec.decode($0, shiftMinutes: s) } }
precondition(dec([1,0,0,0,0,0,0,0,0,0,0,0]) == nil)
let a = dec([1,2,0,121,10,11,0,0,0,0,0,0])!
precondition(a.enabled && a.hour == 10 && a.minute == 11 && a.days == 0b1111001 && a.job == .press && !a.once)
let b = dec([1,2,0,0,12,0,64,0,0,0,0,0])!
precondition(!b.enabled && b.hour == 12 && b.days == 0b1000000 && b.job == .press && b.mode == .single)
let c = dec([1,3,0,31,10,11,0,1,0,0,0,0])!
precondition(c.enabled && c.days == 0b0011111 && c.job == .on)
// Every combination survives a write + read
for en in [true, false] { for days in 1..<128 { for job in BotTimer.Job.allCases { for h in 0..<24 { for s in [0, 180, -300] {
    let t = BotTimer(enabled: en, hour: h, minute: 30, days: days, job: job, count: 1, intervalSeconds: 0)
    let r = TimerCodec.decode(TimerCodec.encode(t, shiftMinutes: s), shiftMinutes: s)!
    precondition(r.sameContent(as: t), "\(t) -> \(r)")
}}}}}
let once = BotTimer(enabled: false, hour: 0, minute: 0, days: 0, once: true, job: .off, count: 1, intervalSeconds: 0)
precondition(TimerCodec.decode(TimerCodec.encode(once))!.sameContent(as: once))
print("timer codec OK")

let ch = RelayChannel(code: "o123-4567-89ab-cdef")!
precondition(ch.topic == "br92bd02b55003011bbfc97bc5aef3")
let msg = ch.open("AAECAwQFBgcICQoLQ1iww5kX66YOH8wGvBweTeHIar/HD4bik1kzdBThzYN1GITw4iQRYsORVpLXZ7sh6IpfcmWB2UzM6ioPVJG+mpNOwjOwP48CiDp2a6CWpRQuwF6irxi7iQppGxOyMta2LOhzF5jw6/wtElCg+Ld3adcdnIKiOkneJWpV/24S7zr3DfWH6l/HXlI/rw2eg4me7oDE4Dxt4830USnVKAsSAYdpv5FoBT+3NO0mE0+rNy2ruKwCbQ==")!
precondition(msg.ok == true && msg.data == "01" && msg.bots?.count == 2 && msg.bots?[1].on == nil)
let sealed = try ch.seal(RelayMsg(t: "req", id: "1", ts: 2, bot: "AA", frame: Data([0x57, 1, 1]).hex))
precondition(ch.open(String(decoding: sealed, as: UTF8.self))?.frame == "570101" && Data(hex: "570101") == Data([0x57, 1, 1]))
print("relay codec OK")
