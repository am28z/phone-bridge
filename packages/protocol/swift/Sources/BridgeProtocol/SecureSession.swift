import Foundation

/// An encrypted session produced by a successful handshake.
///
/// `seal` and `open` may run on two different threads at the same time; each
/// direction has its own lock.
///
/// The session also owns the audio channel keys and sequence numbers. Use them
/// through `AudioChannelCrypto(session:)`.
public final class SecureSession: @unchecked Sendable {
    public enum Role: Sendable, Equatable {
        case client
        case gateway
    }

    public let role: Role
    /// SHA-256 of the full handshake transcript. Same value on both sides.
    public let handshakeHash: Data
    /// The other side's static public key: the gateway's for a client session,
    /// the client's for a gateway session.
    public let peerStaticPublicKey: Data

    let clientToGatewayKey: Data
    let gatewayToClientKey: Data

    private let sealer: EnvelopeSealer
    private let opener: EnvelopeOpener

    // Audio channel state lives here, not in AudioChannelCrypto, so every audio channel opened
    // during this session continues the same sequence numbers and never reuses a nonce.
    let audioSealer: AudioSealer
    let audioOpener: AudioOpener

    init(role: Role, clientToGatewayKey: Data, gatewayToClientKey: Data, handshakeHash: Data, peerStaticPublicKey: Data) {
        self.role = role
        self.clientToGatewayKey = clientToGatewayKey
        self.gatewayToClientKey = gatewayToClientKey
        self.handshakeHash = handshakeHash
        self.peerStaticPublicKey = peerStaticPublicKey
        switch role {
        case .client:
            sealer = EnvelopeSealer(key: clientToGatewayKey, direction: .clientToGateway)
            opener = EnvelopeOpener(key: gatewayToClientKey, direction: .gatewayToClient)
        case .gateway:
            sealer = EnvelopeSealer(key: gatewayToClientKey, direction: .gatewayToClient)
            opener = EnvelopeOpener(key: clientToGatewayKey, direction: .clientToGateway)
        }
        let audioKeys = AudioChannelCrypto.deriveKeys(
            clientToGatewayKey: clientToGatewayKey,
            gatewayToClientKey: gatewayToClientKey,
            handshakeHash: handshakeHash
        )
        (audioSealer, audioOpener) = AudioChannelCrypto.makeState(
            role: role,
            clientToGateway: audioKeys.clientToGateway,
            gatewayToClient: audioKeys.gatewayToClient,
            nextSeq: 0
        )
    }

    /// Seals a plaintext into an envelope. Wrap the result with `Framing.encode` before sending.
    public func seal(_ plaintext: Data) throws -> Data {
        try sealer.seal(plaintext)
    }

    /// Opens an envelope received from the peer.
    public func open(_ envelope: Data) throws -> Data {
        try opener.open(envelope)
    }

    /// Encodes and seals one message.
    public func seal(_ message: Message) throws -> Data {
        try sealer.seal(message.encode())
    }

    /// Opens an envelope and decodes the message inside.
    public func openMessage(_ envelope: Data) throws -> Message {
        try Message.decode(opener.open(envelope))
    }
}
