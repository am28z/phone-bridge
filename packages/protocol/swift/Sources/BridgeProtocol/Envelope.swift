import CryptoKit
import Foundation

/// Which way an envelope travels. Each direction has its own key, nonce constant, and counter.
public enum Direction: Sendable, Equatable {
    case clientToGateway
    case gatewayToClient

    var nonceConstant: [UInt8] {
        switch self {
        case .clientToGateway: return [0, 0, 0, 1]
        case .gatewayToClient: return [0, 0, 0, 2]
        }
    }
}

/// Seals plaintexts into envelopes:
/// `u8 version | u8 flags | u64 counter | ciphertext | 16-byte tag`.
/// Thread-safe.
public final class EnvelopeSealer: @unchecked Sendable {
    private let key: SymmetricKey
    private let direction: Direction
    private let lock = NSLock()
    private var nextCounter: UInt64
    private var exhausted = false

    /// - Parameter key: the 32-byte AES-256 key for this direction.
    public convenience init(key: Data, direction: Direction) {
        self.init(key: key, direction: direction, nextCounter: 0)
    }

    /// Test hook: starts at an arbitrary counter. Never reuse a counter with the same key.
    init(key: Data, direction: Direction, nextCounter: UInt64) {
        precondition(key.count == 32, "AES-256-GCM needs a 32-byte key")
        self.key = SymmetricKey(data: key)
        self.direction = direction
        self.nextCounter = nextCounter
    }

    /// Seals one plaintext with the next counter.
    /// - Throws: `EnvelopeError.plaintextTooLarge` or `EnvelopeError.counterExhausted`.
    public func seal(_ plaintext: Data) throws -> Data {
        try seal(plaintext, flags: 0)
    }

    /// Test hook: version 1 senders always use flags 0.
    func seal(_ plaintext: Data, flags: UInt8) throws -> Data {
        guard plaintext.count <= ProtocolConstants.maxPlaintext else {
            throw EnvelopeError.plaintextTooLarge(length: plaintext.count)
        }
        let counter: UInt64 = try lock.withLock {
            guard !exhausted else { throw EnvelopeError.counterExhausted }
            let value = nextCounter
            if value == UInt64.max { exhausted = true } else { nextCounter = value + 1 }
            return value
        }

        var header: [UInt8] = [ProtocolConstants.version, flags]
        Bytes.appendUInt64(counter, to: &header)
        var nonceBytes = direction.nonceConstant
        Bytes.appendUInt64(counter, to: &nonceBytes)

        let nonce = try AES.GCM.Nonce(data: nonceBytes)
        let box = try AES.GCM.seal(plaintext, using: key, nonce: nonce, authenticating: header)

        var out = Data(header)
        out.reserveCapacity(header.count + plaintext.count + ProtocolConstants.tagLength)
        out.append(box.ciphertext)
        out.append(box.tag)
        return out
    }
}

/// Opens envelopes and rejects counters that do not strictly increase. Thread-safe.
public final class EnvelopeOpener: @unchecked Sendable {
    private let key: SymmetricKey
    private let direction: Direction
    private let lock = NSLock()
    private var lastCounter: UInt64?

    /// - Parameter key: the 32-byte AES-256 key for this direction.
    public init(key: Data, direction: Direction) {
        precondition(key.count == 32, "AES-256-GCM needs a 32-byte key")
        self.key = SymmetricKey(data: key)
        self.direction = direction
    }

    /// Opens one envelope, following the receive steps in PROTOCOL.md in order.
    public func open(_ envelope: Data) throws -> Data {
        let bytes = [UInt8](envelope)
        let minimum = ProtocolConstants.envelopeHeaderLength + ProtocolConstants.tagLength
        guard bytes.count >= minimum else { throw EnvelopeError.truncated }
        guard bytes[0] == ProtocolConstants.version else { throw EnvelopeError.unsupportedVersion(bytes[0]) }
        let flags = bytes[1]
        let counter = Bytes.readUInt64(bytes, at: 2)

        return try lock.withLock {
            if let last = lastCounter, counter <= last {
                throw EnvelopeError.replay(counter: counter, lastAccepted: last)
            }
            let header = Data(bytes[0..<ProtocolConstants.envelopeHeaderLength])
            let tagStart = bytes.count - ProtocolConstants.tagLength
            let ciphertext = Data(bytes[ProtocolConstants.envelopeHeaderLength..<tagStart])
            let tag = Data(bytes[tagStart...])
            var nonceBytes = direction.nonceConstant
            Bytes.appendUInt64(counter, to: &nonceBytes)

            let plaintext: Data
            do {
                let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: nonceBytes), ciphertext: ciphertext, tag: tag)
                plaintext = try AES.GCM.open(box, using: key, authenticating: header)
            } catch {
                throw EnvelopeError.authenticationFailed
            }
            lastCounter = counter
            guard flags == 0 else { throw EnvelopeError.unsupportedFlags(flags) }
            return plaintext
        }
    }
}
