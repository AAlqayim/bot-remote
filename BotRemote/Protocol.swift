import Foundation
import CoreBluetooth

/// Everything a Bot can be asked to do.
enum BotAction: String, Codable, CaseIterable, Identifiable, Hashable {
    case toggle, on, off, press, hold, down, up

    var id: String { rawValue }

    var title: String {
        switch self {
        case .toggle: return "Toggle"
        case .on: return "Turn on"
        case .off: return "Turn off"
        case .press: return "Press"
        case .hold: return "Long press"
        case .down: return "Arm down"
        case .up: return "Arm up"
        }
    }

    var short: String {
        switch self {
        case .toggle: return "Toggle"
        case .on: return "On"
        case .off: return "Off"
        case .press: return "Press"
        case .hold: return "Hold"
        case .down: return "Down"
        case .up: return "Up"
        }
    }

    var symbol: String {
        switch self {
        case .toggle: return "power"
        case .on: return "bolt.fill"
        case .off: return "moon.fill"
        case .press: return "hand.tap.fill"
        case .hold: return "hand.point.down.fill"
        case .down: return "arrow.down.to.line"
        case .up: return "arrow.up.to.line"
        }
    }
}

struct BotInfo: Codable, Equatable {
    var battery: Int
    var firmware: Double
    var strength: Int
    var timers: Int
    var switchMode: Bool
    var inverse: Bool
    var holdSeconds: Int
}

struct Advert: Equatable {
    var switchMode: Bool
    var isOn: Bool?
    var battery: Int
}

enum BotError: LocalizedError, Equatable {
    case bluetoothOff, unauthorized, unsupported
    case notFound, timeout, busy
    case passwordRequired, wrongPassword
    case rejected(Int), failed(String)

    var errorDescription: String? {
        switch self {
        case .bluetoothOff: return "Bluetooth is off"
        case .unauthorized: return "Bluetooth permission not granted"
        case .unsupported: return "Bluetooth isn't available"
        case .notFound: return "Bot not reachable. Is it nearby?"
        case .timeout: return "The Bot didn't answer in time"
        case .busy: return "Bot is busy, try again"
        case .passwordRequired: return "This Bot has a password. Add it in the Bot's settings"
        case .wrongPassword: return "Wrong Bot password"
        case .rejected(let c): return "Bot rejected the command (code \(c))"
        case .failed(let m): return m
        }
    }
}

/// Wire format of the SwitchBot Bot (WoHand).
enum BotProtocol {
    static let service = CBUUID(string: "cba20d00-224d-11e6-9fb8-0002a5d5c51b")
    static let tx = CBUUID(string: "cba20002-224d-11e6-9fb8-0002a5d5c51b")
    static let rx = CBUUID(string: "cba20003-224d-11e6-9fb8-0002a5d5c51b")
    static let adKeys = [CBUUID(string: "FD3D"), CBUUID(string: "0D00")]

    // Raw commands (before password wrapping)
    static func command(for action: BotAction) -> [UInt8]? {
        switch action {
        case .press: return [0x57, 0x01, 0x00]
        case .on: return [0x57, 0x01, 0x01]
        case .off: return [0x57, 0x01, 0x02]
        case .down: return [0x57, 0x01, 0x03]
        case .up: return [0x57, 0x01, 0x04]
        case .toggle, .hold: return nil
        }
    }
    static let getInfo: [UInt8] = [0x57, 0x02]
    static func setMode(switchMode: Bool, inverse: Bool, strength: Int) -> [UInt8] {
        // mode byte is two "binary digits" written as hex: 0x10 switch, 0x01 inverse
        let mode: UInt8 = (switchMode ? 0x10 : 0x00) | (inverse ? 0x01 : 0x00)
        return [0x57, 0x03, UInt8(clamping: strength), mode]
    }
    static func setHold(seconds: Int) -> [UInt8] {
        [0x57, 0x0F, 0x08, UInt8(clamping: max(0, min(255, seconds)))]
    }

    /// Wraps a command with the device password (CRC32 of the password, big-endian).
    static func frame(_ cmd: [UInt8], password: String?) -> Data {
        guard let pw = password, !pw.isEmpty, cmd.count >= 2 else { return Data(cmd) }
        let crc = crc32(Array(pw.utf8))
        let crcBytes: [UInt8] = [UInt8(crc >> 24 & 0xFF), UInt8(crc >> 16 & 0xFF),
                                 UInt8(crc >> 8 & 0xFF), UInt8(crc & 0xFF)]
        return Data([0x57, 0x10 | (cmd[1] & 0x0F)] + crcBytes + Array(cmd.dropFirst(2)))
    }

    /// Validates the first response byte.
    static func check(_ resp: Data) throws {
        guard let s = resp.first else { throw BotError.failed("Empty response") }
        switch s {
        case 0x01, 0x05: return
        case 0x07: throw BotError.passwordRequired
        case 0x09: throw BotError.wrongPassword
        case 0x03: throw BotError.busy
        default: throw BotError.rejected(Int(s))
        }
    }

    static func parseInfo(_ d: Data) -> BotInfo? {
        let b = [UInt8](d)
        guard b.count >= 11, b[0] == 0x01 else { return nil }
        return BotInfo(battery: Int(b[1]), firmware: Double(b[2]) / 10.0, strength: Int(b[3]),
                       timers: Int(b[8]), switchMode: b[9] & 0x10 != 0, inverse: b[9] & 0x01 != 0,
                       holdSeconds: Int(b[10]))
    }

    /// Returns (isSwitchBot, advert-if-Bot)
    static func parseAdvertisement(_ ad: [String: Any], name: String?) -> (Bool, Advert?) {
        let sd = ad[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data] ?? [:]
        let svc = ad[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        var isSB = (name?.lowercased().contains("wohand") ?? false) || svc.contains(service)
        for key in adKeys {
            guard let d = sd[key] else { continue }
            isSB = true
            let b = [UInt8](d)
            guard b.count >= 3, (b[0] & 0x7F) == 0x48 else { continue } // 'H' = Bot
            let sw = b[1] & 0x80 != 0
            return (true, Advert(switchMode: sw, isOn: sw ? (b[1] & 0x40 == 0) : nil,
                                 battery: Int(b[2] & 0x7F)))
        }
        return (isSB, nil)
    }

    private static let crcTable: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1) }
        return c
    }

    static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        for b in bytes { c = crcTable[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFFFFFF
    }
}
