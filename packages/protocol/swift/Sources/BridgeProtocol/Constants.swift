import Foundation

/// Fixed numbers from PROTOCOL.md.
public enum ProtocolConstants {
    /// Protocol version carried in the handshake and in every envelope.
    public static let version: UInt8 = 1

    /// Largest frame payload, in bytes (256 KiB).
    public static let maxFramePayload = 262_144

    /// Envelope header length: version, flags, and an 8-byte counter.
    public static let envelopeHeaderLength = 10

    /// AES-GCM tag length.
    public static let tagLength = 16

    /// Largest plaintext that still fits in one frame once sealed (262118 bytes).
    public static let maxPlaintext = maxFramePayload - envelopeHeaderLength - tagLength
}
