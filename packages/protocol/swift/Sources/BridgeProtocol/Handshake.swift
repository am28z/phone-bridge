import Foundation

/// Handshake mode byte in `Hello`.
public enum HandshakeMode: UInt8, Sendable, Equatable {
    /// First pairing, from a scanned QR code. The Hello mac is keyed by the pairing secret.
    case pair = 1
    /// Every later connection. The Hello mac is keyed by a value derived from the static-static DH.
    case reconnect = 2
}

/// How the client authenticates its `Hello`.
public enum ClientAuth: Sendable, Equatable {
    case pairing(secret: Data)
    case reconnect
}

/// Reason byte in `HandshakeReject`.
public enum HandshakeRejectReason: UInt8, Sendable, Equatable, CaseIterable {
    case unsupportedVersion = 1
    case authenticationFailed = 2
    case unknownClient = 3
    case pairingNotAllowed = 4
    case malformed = 5
}

/// The plaintext frame a gateway sends instead of `HelloAck` when it refuses a `Hello`.
public enum HandshakeReject {
    /// `0x12 | version | reason`. Send it as one frame, then close the channel.
    public static func encode(_ reason: HandshakeRejectReason) -> Data {
        Data([HandshakeWire.kindReject, ProtocolConstants.version, reason.rawValue])
    }
}

enum HandshakeWire {
    static let kindHello: UInt8 = 0x10
    static let kindHelloAck: UInt8 = 0x11
    static let kindReject: UInt8 = 0x12

    static let helloLength = 99
    static let helloAckLength = 66
    static let rejectLength = 3

    static let prologue = Data("phonebridge-v1".utf8)
    static let helloMacInfo = Data("phonebridge-v1 hello mac".utf8)
    static let ackMacInfo = Data("phonebridge-v1 ack mac".utf8)
    static let c2gInfo = Data("phonebridge-v1 c2g key".utf8)
    static let g2cInfo = Data("phonebridge-v1 g2c key".utf8)

    static func reconnectMacKey(ss: Data) -> Data {
        Crypto.hkdf(ikm: ss, salt: Data(), info: helloMacInfo, length: 32)
    }

    static func ackMacKey(ss: Data) -> Data {
        Crypto.hkdf(ikm: ss, salt: Data(), info: ackMacInfo, length: 32)
    }

    struct Keys {
        let handshakeHash: Data
        let clientToGateway: Data
        let gatewayToClient: Data
    }

    /// `transcript` is `P || Gs || Hello || HelloAck`.
    static func sessionKeys(transcript: Data, ee: Data, ss: Data) -> Keys {
        let hash = Crypto.sha256(transcript)
        let ikm = ee + ss
        return Keys(
            handshakeHash: hash,
            clientToGateway: Crypto.hkdf(ikm: ikm, salt: hash, info: c2gInfo, length: 32),
            gatewayToClient: Crypto.hkdf(ikm: ikm, salt: hash, info: g2cInfo, length: 32)
        )
    }
}

/// Client side of the handshake. Single use: create one per connection.
///
/// 1. Send `hello` as one frame.
/// 2. Pass the gateway's answer frame to `finish(response:)`.
/// 3. Send the first envelope right away (a `Ping` if there is nothing else).
public final class ClientHandshake {
    /// The `Hello` payload to send as the first frame.
    public let hello: Data
    public let mode: HandshakeMode

    private let gatewayStaticPublicKey: Data
    private let ephemeralKey: X25519KeyPair
    private let ss: Data
    private var finished = false

    /// - Throws: `HandshakeError.weakKey` when the gateway static key is a low-order point.
    public init(
        clientStaticKey: X25519KeyPair,
        gatewayStaticPublicKey: Data,
        auth: ClientAuth,
        ephemeralKey: X25519KeyPair = .generate()
    ) throws {
        let gs = Data(gatewayStaticPublicKey)
        let ss = try Crypto.dh(privateKey: clientStaticKey.privateKey, publicKey: gs)

        let mode: HandshakeMode
        let macKey: Data
        switch auth {
        case .pairing(let secret):
            mode = .pair
            macKey = Data(secret)
        case .reconnect:
            mode = .reconnect
            macKey = HandshakeWire.reconnectMacKey(ss: ss)
        }

        var body = Data([HandshakeWire.kindHello, ProtocolConstants.version, mode.rawValue])
        body.append(clientStaticKey.publicKey)
        body.append(ephemeralKey.publicKey)
        let t1 = HandshakeWire.prologue + gs + body
        body.append(Crypto.hmac(key: macKey, message: t1))

        self.hello = body
        self.mode = mode
        self.gatewayStaticPublicKey = gs
        self.ephemeralKey = ephemeralKey
        self.ss = ss
    }

    /// Processes the gateway's `HelloAck` or `HandshakeReject` and returns the session.
    /// - Throws: `HandshakeError`. `rejected(reason:)` carries the gateway's reason byte.
    public func finish(response: Data) throws -> SecureSession {
        guard !finished else { throw HandshakeError.invalidState }
        finished = true

        let bytes = [UInt8](response)
        guard let kind = bytes.first,
              kind == HandshakeWire.kindHelloAck || kind == HandshakeWire.kindReject else {
            throw HandshakeError.malformed
        }
        if kind == HandshakeWire.kindReject {
            guard bytes.count == HandshakeWire.rejectLength else { throw HandshakeError.malformed }
            throw HandshakeError.rejected(reason: bytes[2])
        }
        guard bytes.count >= 2 else { throw HandshakeError.malformed }
        guard bytes[1] == ProtocolConstants.version else { throw HandshakeError.unsupportedVersion(bytes[1]) }
        guard bytes.count == HandshakeWire.helloAckLength else { throw HandshakeError.malformed }

        let ackBody = Data(bytes[0..<34])
        let gatewayEphemeral = Data(bytes[2..<34])
        let mac = Data(bytes[34..<66])

        let t2 = HandshakeWire.prologue + gatewayStaticPublicKey + hello + ackBody
        let expected = Crypto.hmac(key: HandshakeWire.ackMacKey(ss: ss), message: t2)
        guard Bytes.constantTimeEqual(expected, mac) else { throw HandshakeError.authenticationFailed }

        let ee = try Crypto.dh(privateKey: ephemeralKey.privateKey, publicKey: gatewayEphemeral)
        let keys = HandshakeWire.sessionKeys(transcript: t2 + mac, ee: ee, ss: ss)
        return SecureSession(
            role: .client,
            clientToGatewayKey: keys.clientToGateway,
            gatewayToClientKey: keys.gatewayToClient,
            handshakeHash: keys.handshakeHash,
            peerStaticPublicKey: gatewayStaticPublicKey
        )
    }
}

/// What a gateway gets from a successful handshake.
public struct GatewayHandshakeResult: Sendable {
    /// The `HelloAck` payload to send as one frame.
    public let response: Data
    public let session: SecureSession
    /// After a `pair` handshake, store this as a paired client and drop the pairing secret.
    public let clientStaticPublicKey: Data
    public let mode: HandshakeMode
}

/// Gateway side of the handshake. Single use: create one per connection.
///
/// On error, send `HandshakeReject.encode(reason)` with `error.rejectReason`
/// when it is non-nil, then close the channel. Treat the client as
/// authenticated only after its first envelope opens.
public final class GatewayHandshake {
    private let gatewayStaticKey: X25519KeyPair
    private let ephemeralKey: X25519KeyPair
    private var used = false

    public init(gatewayStaticKey: X25519KeyPair, ephemeralKey: X25519KeyPair = .generate()) {
        self.gatewayStaticKey = gatewayStaticKey
        self.ephemeralKey = ephemeralKey
    }

    /// Processes a `Hello`, following the gateway steps in PROTOCOL.md in order.
    /// - Parameters:
    ///   - pairingSecret: the active pairing secret while the pairing screen is open, otherwise `nil`.
    ///   - isTrustedClient: returns `true` when the 32-byte client static key is a stored paired client.
    public func respond(
        to hello: Data,
        pairingSecret: Data?,
        isTrustedClient: (Data) -> Bool
    ) throws -> GatewayHandshakeResult {
        guard !used else { throw HandshakeError.invalidState }
        used = true

        let bytes = [UInt8](hello)
        guard bytes.count >= 2, bytes[0] == HandshakeWire.kindHello else { throw HandshakeError.malformed }
        guard bytes[1] == ProtocolConstants.version else { throw HandshakeError.unsupportedVersion(bytes[1]) }
        guard bytes.count == HandshakeWire.helloLength else { throw HandshakeError.malformed }
        guard let mode = HandshakeMode(rawValue: bytes[2]) else { throw HandshakeError.invalidMode(bytes[2]) }

        let helloData = Data(bytes)
        let clientStatic = Data(bytes[3..<35])
        let clientEphemeral = Data(bytes[35..<67])
        let mac = Data(bytes[67..<99])
        let gs = gatewayStaticKey.publicKey
        let t1 = HandshakeWire.prologue + gs + Data(bytes[0..<67])

        let ss: Data
        switch mode {
        case .pair:
            guard let secret = pairingSecret else { throw HandshakeError.pairingNotAllowed }
            let expected = Crypto.hmac(key: Data(secret), message: t1)
            guard Bytes.constantTimeEqual(expected, mac) else { throw HandshakeError.authenticationFailed }
            ss = try Crypto.dh(privateKey: gatewayStaticKey.privateKey, publicKey: clientStatic)
        case .reconnect:
            guard isTrustedClient(clientStatic) else { throw HandshakeError.unknownClient }
            ss = try Crypto.dh(privateKey: gatewayStaticKey.privateKey, publicKey: clientStatic)
            let expected = Crypto.hmac(key: HandshakeWire.reconnectMacKey(ss: ss), message: t1)
            guard Bytes.constantTimeEqual(expected, mac) else { throw HandshakeError.authenticationFailed }
        }

        let ee = try Crypto.dh(privateKey: ephemeralKey.privateKey, publicKey: clientEphemeral)

        var ack = Data([HandshakeWire.kindHelloAck, ProtocolConstants.version])
        ack.append(ephemeralKey.publicKey)
        let t2 = HandshakeWire.prologue + gs + helloData + ack
        let ackMac = Crypto.hmac(key: HandshakeWire.ackMacKey(ss: ss), message: t2)
        ack.append(ackMac)

        let keys = HandshakeWire.sessionKeys(transcript: t2 + ackMac, ee: ee, ss: ss)
        let session = SecureSession(
            role: .gateway,
            clientToGatewayKey: keys.clientToGateway,
            gatewayToClientKey: keys.gatewayToClient,
            handshakeHash: keys.handshakeHash,
            peerStaticPublicKey: clientStatic
        )
        return GatewayHandshakeResult(response: ack, session: session, clientStaticPublicKey: clientStatic, mode: mode)
    }
}
