import Foundation
import CryptoKit

struct RelayBot: Codable, Identifiable, Equatable { var id: String; var on: Bool?; var battery: Int; var rssi: Int }

struct RelayMsg: Codable {
    var t: String
    var id: String
    var ts: Double
    var bot: String? = nil
    var frame: String? = nil
    var ok: Bool? = nil
    var err: String? = nil
    var data: String? = nil
    var bots: [RelayBot]? = nil
}

/// Pairing code → relay topic + AES-256-GCM key. Must match windows/Relay.cs.
struct RelayChannel {
    static let alphabet = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"
    let code: String
    let topic: String
    private let key: SymmetricKey

    init?(code raw: String) {
        // letters people mix up when typing
        let fixed = raw.uppercased().map { $0 == "O" ? "0" : ($0 == "I" || $0 == "L") ? "1" : $0 }
        code = String(fixed.filter { Self.alphabet.contains($0) })
        guard code.count == 16 else { return nil }
        key = SymmetricKey(data: SHA256.hash(data: Data("botremote-key-\(code)".utf8)))
        topic = "br" + SHA256.hash(data: Data("botremote-topic-\(code)".utf8)).map { String(format: "%02x", $0) }.joined().prefix(28)
    }

    func seal(_ m: RelayMsg) throws -> Data {
        try AES.GCM.seal(try JSONEncoder().encode(m), using: key).combined!.base64EncodedData()
    }

    func open(_ s: String) -> RelayMsg? {
        guard let d = Data(base64Encoded: s), let box = try? AES.GCM.SealedBox(combined: d),
              let plain = try? AES.GCM.open(box, using: key) else { return nil }
        return try? JSONDecoder().decode(RelayMsg.self, from: plain)
    }
}

extension Data {
    var hex: String { map { String(format: "%02X", $0) }.joined() }
    init?(hex: String) {
        let c = Array(hex)
        guard c.count % 2 == 0 else { return nil }
        var out = Data()
        for i in stride(from: 0, to: c.count, by: 2) {
            guard let b = UInt8(String(c[i...i + 1]), radix: 16) else { return nil }
            out.append(b)
        }
        self = out
    }
}
