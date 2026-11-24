package io.github.am28z.phonebridge.protocol

/** Fixed sizes and the protocol version. See PROTOCOL.md. */
object ProtocolConstants {
    /** Protocol version carried in handshake messages and envelopes. */
    const val VERSION: Int = 1

    /** Largest frame payload, in bytes (256 KiB). */
    const val MAX_FRAME_PAYLOAD: Int = 262_144

    /** Envelope header: version, flags, and the 8-byte counter. */
    const val ENVELOPE_HEADER_LENGTH: Int = 10

    /** AES-GCM tag length. */
    const val TAG_LENGTH: Int = 16

    /** Largest plaintext that still fits in one frame after sealing. */
    const val MAX_PLAINTEXT: Int = MAX_FRAME_PAYLOAD - ENVELOPE_HEADER_LENGTH - TAG_LENGTH
}
