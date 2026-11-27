import CryptoKit
import Foundation

/// The kind byte of an audio frame. See PROTOCOL.md, "Audio channel".
public enum AudioFrameKind: UInt8, Sendable, CaseIterable {
    /// The body is one Opus packet.
    case opus = 1
    /// The body is codec `u8` (1 = Opus), sample rate `u32`, and frame duration in ms `u16`, big-endian.
    case start = 2
    /// The body is empty.
    case stop = 3
    /// The body is empty. The client's first frame, so the gateway can match the channel to a session.
    case hello = 4
}

/// One opened audio frame.
public struct AudioFrame: Equatable, Sendable {
    public let kind: AudioFrameKind
    public let seq: UInt64
    public let payload: Data

    public init(kind: AudioFrameKind, seq: UInt64, payload: Data) {
        self.kind = kind
        self.seq = seq
        self.payload = payload
    }
}

/// Seals and opens frames on the audio channel:
/// `u8 version | u8 kind | u64 seq | ciphertext | 16-byte tag`.
/// Wrap each sealed frame with `Framing.encode` before sending.
///
/// The audio keys and sequence numbers belong to the `SecureSession`. Every instance made
/// from the same session shares them, so a reopened audio channel continues the sequence
/// instead of reusing a nonce. `seal` and `open` each lock their own state, so one thread
/// can seal while another opens.
public final class AudioChannelCrypto: @unchecked Sendable {
    /// Version byte of every audio frame.
    public static let version: UInt8 = 1
    /// Header: version, kind, and the 8-byte sequence number. It is also the AEAD additional data.
    public static let headerLength = 10
    /// Largest frame body that still fits in one frame after sealing.
    public static let maxPayload = ProtocolConstants.maxFramePayload - headerLength - ProtocolConstants.tagLength

    static let infoClientToGateway = Data("phonebridge audio v1 c2g".utf8)
    static let infoGatewayToClient = Data("phonebridge audio v1 g2c".utf8)

    private let sealer: AudioSealer
    private let opener: AudioOpener

    /// Uses the audio keys and sequence state of `session`.
    public convenience init(session: SecureSession) {
        self.init(sealer: session.audioSealer, opener: session.audioOpener)
    }

    /// Builds an instance from raw audio keys with its own sequence state, starting at 0.
    /// For tests and vectors. The app uses `init(session:)`, which never reuses a sequence number.
    public convenience init(role: SecureSession.Role, audioClientToGatewayKey: Data, audioGatewayToClientKey: Data) {
        self.init(role: role, audioClientToGatewayKey: audioClientToGatewayKey,
                  audioGatewayToClientKey: audioGatewayToClientKey, nextSeq: 0)
    }

    /// Test hook: the first sealed frame uses `nextSeq`.
    convenience init(role: SecureSession.Role, audioClientToGatewayKey: Data, audioGatewayToClientKey: Data, nextSeq: UInt64) {
        let pair = Self.makeState(role: role, clientToGateway: audioClientToGatewayKey,
                                  gatewayToClient: audioGatewayToClientKey, nextSeq: nextSeq)
        self.init(sealer: pair.sealer, opener: pair.opener)
    }

    private init(sealer: AudioSealer, opener: AudioOpener) {
        self.sealer = sealer
        self.opener = opener
    }

    /// Seals `payload` as a `kind` frame with the next sequence number.
    /// - Throws: `EnvelopeError.plaintextTooLarge` or `EnvelopeError.counterExhausted`.
    public func seal(kind: AudioFrameKind, payload: Data) throws -> Data {
        try sealer.seal(kindCode: kind.rawValue, payload: payload)
    }

    /// Opens one frame from the peer, following the receive steps in PROTOCOL.md in order.
    /// - Throws: `EnvelopeError` with code `truncated`, `unsupportedVersion`, `replay`,
    ///   `authenticationFailed`, or `invalidKind`.
    public func open(_ frame: Data) throws -> AudioFrame {
        try opener.open(frame)
    }

    /// Test hook: seals any kind byte, including ones version 1 does not define.
    func seal(kindCode: UInt8, payload: Data) throws -> Data {
        try sealer.seal(kindCode: kindCode, payload: payload)
    }

    /// Derives the two audio keys from a session's keys. Both roles use the same input order;
    /// only the choice of seal and open key depends on the role.
    static func deriveKeys(clientToGatewayKey: Data, gatewayToClientKey: Data, handshakeHash: Data)
        -> (clientToGateway: Data, gatewayToClient: Data) {
        let ikm = clientToGatewayKey + gatewayToClientKey
        return (
            Crypto.hkdf(ikm: ikm, salt: handshakeHash, info: infoClientToGateway, length: 32),
            Crypto.hkdf(ikm: ikm, salt: handshakeHash, info: infoGatewayToClient, length: 32)
        )
    }

    /// The 12-byte nonce: direction byte, three zero bytes, then the `u64` seq. Not the envelope layout.
    static func nonce(direction: Direction, seq: UInt64) -> [UInt8] {
        var bytes: [UInt8]
        switch direction {
        case .clientToGateway: bytes = [0x01, 0, 0, 0]
        case .gatewayToClient: bytes = [0x02, 0, 0, 0]
        }
        Bytes.appendUInt64(seq, to: &bytes)
        return bytes
    }

    static func makeState(role: SecureSession.Role, clientToGateway: Data, gatewayToClient: Data, nextSeq: UInt64)
        -> (sealer: AudioSealer, opener: AudioOpener) {
        switch role {
        case .client:
            return (AudioSealer(key: clientToGateway, direction: .clientToGateway, nextSeq: nextSeq),
                    AudioOpener(key: gatewayToClient, direction: .gatewayToClient))
        case .gateway:
            return (AudioSealer(key: gatewayToClient, direction: .gatewayToClient, nextSeq: nextSeq),
                    AudioOpener(key: clientToGateway, direction: .clientToGateway))
        }
    }
}

/// Seal state for one direction of the audio channel. Thread-safe.
final class AudioSealer: @unchecked Sendable {
    private let key: SymmetricKey
    private let direction: Direction
    private let lock = NSLock()
    private var nextSeq: UInt64
    private var exhausted = false

    init(key: Data, direction: Direction, nextSeq: UInt64) {
        precondition(key.count == 32, "AES-256-GCM needs a 32-byte key")
        self.key = SymmetricKey(data: key)
        self.direction = direction
        self.nextSeq = nextSeq
    }

    func seal(kindCode: UInt8, payload: Data) throws -> Data {
        guard payload.count <= AudioChannelCrypto.maxPayload else {
            throw EnvelopeError.plaintextTooLarge(length: payload.count)
        }
        return try lock.withLock {
            guard !exhausted else { throw EnvelopeError.counterExhausted }
            let seq = nextSeq
            var header: [UInt8] = [AudioChannelCrypto.version, kindCode]
            Bytes.appendUInt64(seq, to: &header)
            let nonce = try AES.GCM.Nonce(data: AudioChannelCrypto.nonce(direction: direction, seq: seq))
            let box = try AES.GCM.seal(payload, using: key, nonce: nonce, authenticating: header)
            if seq == UInt64.max { exhausted = true } else { nextSeq = seq + 1 }

            var out = Data(header)
            out.reserveCapacity(header.count + payload.count + ProtocolConstants.tagLength)
            out.append(box.ciphertext)
            out.append(box.tag)
            return out
        }
    }
}

/// Open state for one direction of the audio channel. Rejects a seq that is not above the
/// last accepted one, and advances only after the tag verifies. Thread-safe.
final class AudioOpener: @unchecked Sendable {
    private let key: SymmetricKey
    private let direction: Direction
    private let lock = NSLock()
    private var lastSeq: UInt64?

    init(key: Data, direction: Direction) {
        precondition(key.count == 32, "AES-256-GCM needs a 32-byte key")
        self.key = SymmetricKey(data: key)
        self.direction = direction
    }

    func open(_ frame: Data) throws -> AudioFrame {
        let bytes = [UInt8](frame)
        let headerLength = AudioChannelCrypto.headerLength
        guard bytes.count >= headerLength + ProtocolConstants.tagLength else { throw EnvelopeError.truncated }
        guard bytes[0] == AudioChannelCrypto.version else { throw EnvelopeError.unsupportedVersion(bytes[0]) }
        let kindCode = bytes[1]
        let seq = Bytes.readUInt64(bytes, at: 2)

        return try lock.withLock {
            if let last = lastSeq, seq <= last {
                throw EnvelopeError.replay(counter: seq, lastAccepted: last)
            }
            let header = Data(bytes[0..<headerLength])
            let tagStart = bytes.count - ProtocolConstants.tagLength
            let ciphertext = Data(bytes[headerLength..<tagStart])
            let tag = Data(bytes[tagStart...])

            let payload: Data
            do {
                let nonce = try AES.GCM.Nonce(data: AudioChannelCrypto.nonce(direction: direction, seq: seq))
                let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
                payload = try AES.GCM.open(box, using: key, authenticating: header)
            } catch {
                throw EnvelopeError.authenticationFailed
            }
            lastSeq = seq
            guard let kind = AudioFrameKind(rawValue: kindCode) else { throw EnvelopeError.invalidKind(kindCode) }
            return AudioFrame(kind: kind, seq: seq, payload: payload)
        }
    }
}
