import Foundation
import Security

/// The data in the pairing QR code:
/// `phonebridge://pair?v=1&id=<gatewayId>&n=<name>&k=<publicKey>&s=<secret>`.
public struct PairingPayload: Equatable, Sendable {
    public static let uriPrefix = "phonebridge://pair?"
    public static let secretLength = 16
    /// Length of `gatewayId`: 16 lowercase hex characters (8 bytes).
    public static let gatewayIdLength = 16

    public let gatewayId: String
    public let gatewayName: String
    /// The gateway's static X25519 public key, 32 bytes.
    public let gatewayStaticPublicKey: Data
    /// The one-time pairing secret, 16 bytes.
    public let pairingSecret: Data

    /// Validates every value against the rules in PROTOCOL.md.
    /// - Throws: `PairingError.invalidParameter` naming the bad parameter (`id`, `n`, `k`, or `s`).
    public init(gatewayId: String, gatewayName: String, gatewayStaticPublicKey: Data, pairingSecret: Data) throws {
        guard Self.isValidGatewayId(Array(gatewayId.utf8)) else { throw PairingError.invalidParameter("id") }
        let nameBytes = gatewayName.utf8.count
        guard nameBytes >= 1 && nameBytes <= 128 else { throw PairingError.invalidParameter("n") }
        guard gatewayStaticPublicKey.count == 32 else { throw PairingError.invalidParameter("k") }
        guard pairingSecret.count == Self.secretLength else { throw PairingError.invalidParameter("s") }
        self.gatewayId = gatewayId
        self.gatewayName = gatewayName
        self.gatewayStaticPublicKey = Data(gatewayStaticPublicKey)
        self.pairingSecret = Data(pairingSecret)
    }

    /// 16 bytes from the system's secure random source.
    public static func generateSecret() -> Data {
        var bytes = [UInt8](repeating: 0, count: secretLength)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status != errSecSuccess {
            var rng = SystemRandomNumberGenerator()
            for i in bytes.indices { bytes[i] = rng.next() }
        }
        return Data(bytes)
    }

    /// The canonical URI: parameters in the order v, id, n, k, s.
    public func uri() -> String {
        var out = Self.uriPrefix
        out += "v=1"
        out += "&id=" + gatewayId
        out += "&n=" + Self.percentEncode(Array(gatewayName.utf8))
        out += "&k=" + Base64URL.encode(Array(gatewayStaticPublicKey))
        out += "&s=" + Base64URL.encode(Array(pairingSecret))
        return out
    }

    /// Parses a scanned URI, following the steps in PROTOCOL.md in order.
    public static func parse(_ uri: String) throws -> PairingPayload {
        let bytes = Array(uri.utf8)
        let prefix = Array(uriPrefix.utf8)
        guard bytes.count >= prefix.count, Array(bytes[0..<prefix.count]) == prefix else {
            throw PairingError.invalidUri
        }
        guard !bytes.contains(UInt8(ascii: "#")) else { throw PairingError.invalidUri }

        let rest = Array(bytes[prefix.count...])
        let parts = rest.split(separator: UInt8(ascii: "&"), omittingEmptySubsequences: false)
        var raw: [String: [UInt8]] = [:]
        let known: Set<String> = ["v", "id", "n", "k", "s"]
        var collected: [(String, [UInt8])] = []
        for part in parts {
            guard let eq = part.firstIndex(of: UInt8(ascii: "=")), eq > part.startIndex else {
                throw PairingError.invalidUri
            }
            let key = Array(part[part.startIndex..<eq])
            let value = Array(part[(eq + 1)...])
            collected.append((String(decoding: key, as: UTF8.self), value))
        }
        for (key, value) in collected where known.contains(key) {
            guard raw[key] == nil else { throw PairingError.duplicateParameter(key) }
            raw[key] = value
        }

        guard let version = raw["v"] else { throw PairingError.missingParameter("v") }
        guard version == [UInt8(ascii: "1")] else {
            throw PairingError.unsupportedVersion(String(decoding: version, as: UTF8.self))
        }

        guard let idBytes = raw["id"] else { throw PairingError.missingParameter("id") }
        guard isValidGatewayId(idBytes) else { throw PairingError.invalidParameter("id") }

        guard let nameRaw = raw["n"] else { throw PairingError.missingParameter("n") }
        guard let nameBytes = percentDecode(nameRaw),
              nameBytes.count >= 1, nameBytes.count <= 128,
              let name = Bytes.string(fromUTF8: nameBytes) else {
            throw PairingError.invalidParameter("n")
        }

        guard let keyRaw = raw["k"] else { throw PairingError.missingParameter("k") }
        guard let key = Base64URL.decodeCanonical(keyRaw, expectedLength: 43), key.count == 32 else {
            throw PairingError.invalidParameter("k")
        }

        guard let secretRaw = raw["s"] else { throw PairingError.missingParameter("s") }
        guard let secret = Base64URL.decodeCanonical(secretRaw, expectedLength: 22), secret.count == secretLength else {
            throw PairingError.invalidParameter("s")
        }

        return try PairingPayload(
            gatewayId: String(decoding: idBytes, as: UTF8.self),
            gatewayName: name,
            gatewayStaticPublicKey: Data(key),
            pairingSecret: Data(secret)
        )
    }

    // MARK: - Helpers

    /// The gateway ID is 8 bytes as 16 lowercase hex characters. The gateway serves the same
    /// 8 raw bytes on a GATT characteristic, so the client can find its gateway before the handshake.
    private static func isValidGatewayId(_ bytes: [UInt8]) -> Bool {
        guard bytes.count == gatewayIdLength else { return false }
        return bytes.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }
    }

    private static func isUnreserved(_ b: UInt8) -> Bool {
        switch b {
        case UInt8(ascii: "A")...UInt8(ascii: "Z"),
             UInt8(ascii: "a")...UInt8(ascii: "z"),
             UInt8(ascii: "0")...UInt8(ascii: "9"),
             UInt8(ascii: "-"), UInt8(ascii: "."), UInt8(ascii: "_"), UInt8(ascii: "~"):
            return true
        default:
            return false
        }
    }

    private static let upperHex = Array("0123456789ABCDEF".utf8)

    static func percentEncode(_ bytes: [UInt8]) -> String {
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count * 3)
        for b in bytes {
            if isUnreserved(b) {
                out.append(b)
            } else {
                out.append(UInt8(ascii: "%"))
                out.append(upperHex[Int(b >> 4)])
                out.append(upperHex[Int(b & 0x0F)])
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static func hexValue(_ b: UInt8) -> UInt8? {
        switch b {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): return b - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): return b - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): return b - UInt8(ascii: "A") + 10
        default: return nil
        }
    }

    /// Percent-decodes raw URI bytes. Bytes other than `%XX` pass through, so a
    /// raw non-ASCII character contributes its own UTF-8 bytes and `+` stays `+`.
    static func percentDecode(_ raw: [UInt8]) -> [UInt8]? {
        var out: [UInt8] = []
        out.reserveCapacity(raw.count)
        var i = 0
        while i < raw.count {
            let b = raw[i]
            if b == UInt8(ascii: "%") {
                guard raw.count - i >= 3,
                      let hi = hexValue(raw[i + 1]),
                      let lo = hexValue(raw[i + 2]) else { return nil }
                out.append(hi << 4 | lo)
                i += 3
            } else {
                out.append(b)
                i += 1
            }
        }
        return out
    }
}

/// Base64url (RFC 4648 section 5) without padding.
enum Base64URL {
    private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_".utf8)

    static func isAlphabet(_ b: UInt8) -> Bool {
        switch b {
        case UInt8(ascii: "A")...UInt8(ascii: "Z"),
             UInt8(ascii: "a")...UInt8(ascii: "z"),
             UInt8(ascii: "0")...UInt8(ascii: "9"),
             UInt8(ascii: "-"), UInt8(ascii: "_"):
            return true
        default:
            return false
        }
    }

    private static func value(_ b: UInt8) -> UInt32? {
        switch b {
        case UInt8(ascii: "A")...UInt8(ascii: "Z"): return UInt32(b - UInt8(ascii: "A"))
        case UInt8(ascii: "a")...UInt8(ascii: "z"): return UInt32(b - UInt8(ascii: "a")) + 26
        case UInt8(ascii: "0")...UInt8(ascii: "9"): return UInt32(b - UInt8(ascii: "0")) + 52
        case UInt8(ascii: "-"): return 62
        case UInt8(ascii: "_"): return 63
        default: return nil
        }
    }

    static func encode(_ bytes: [UInt8]) -> String {
        var out: [UInt8] = []
        out.reserveCapacity((bytes.count * 4 + 2) / 3)
        var i = 0
        while i + 3 <= bytes.count {
            let n = UInt32(bytes[i]) << 16 | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2])
            out.append(alphabet[Int((n >> 18) & 63)])
            out.append(alphabet[Int((n >> 12) & 63)])
            out.append(alphabet[Int((n >> 6) & 63)])
            out.append(alphabet[Int(n & 63)])
            i += 3
        }
        let remaining = bytes.count - i
        if remaining == 1 {
            let n = UInt32(bytes[i]) << 16
            out.append(alphabet[Int((n >> 18) & 63)])
            out.append(alphabet[Int((n >> 12) & 63)])
        } else if remaining == 2 {
            let n = UInt32(bytes[i]) << 16 | UInt32(bytes[i + 1]) << 8
            out.append(alphabet[Int((n >> 18) & 63)])
            out.append(alphabet[Int((n >> 12) & 63)])
            out.append(alphabet[Int((n >> 6) & 63)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// Decodes `raw` only if it has exactly `expectedLength` characters, uses only the
    /// base64url alphabet, and re-encodes to the same text (canonical).
    static func decodeCanonical(_ raw: [UInt8], expectedLength: Int) -> [UInt8]? {
        guard raw.count == expectedLength, raw.count % 4 != 1 else { return nil }
        var out: [UInt8] = []
        var acc: UInt32 = 0
        var bits = 0
        for b in raw {
            guard let v = value(b) else { return nil }
            acc = (acc << 6) | v
            bits += 6
            if bits >= 8 {
                bits -= 8
                out.append(UInt8(truncatingIfNeeded: acc >> UInt32(bits)))
                acc &= (1 << UInt32(bits)) - 1
            }
        }
        guard encode(out) == String(decoding: raw, as: UTF8.self) else { return nil }
        return out
    }
}
