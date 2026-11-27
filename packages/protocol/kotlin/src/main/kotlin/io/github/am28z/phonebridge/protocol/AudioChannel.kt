package io.github.am28z.phonebridge.protocol

/** The kind byte of an audio frame. See PROTOCOL.md, "Audio channel". */
enum class AudioFrameKind(val code: Int) {
    /** The body is one Opus packet. */
    OPUS(1),

    /** The body is codec `u8` (1 = Opus), sample rate `u32`, and frame duration in ms `u16`, big-endian. */
    START(2),

    /** The body is empty. */
    STOP(3),

    /** The body is empty. The client's first frame, so the gateway can match the channel to a session. */
    HELLO(4);

    companion object {
        /** The kind for [code], or null when version 1 does not define it. */
        fun fromCode(code: Int): AudioFrameKind? = entries.firstOrNull { it.code == code }
    }
}

/** One opened audio frame. [seq] is unsigned. Two frames are equal when kind, seq, and payload bytes match. */
class AudioFrame(val kind: AudioFrameKind, val seq: Long, val payload: ByteArray) {
    override fun equals(other: Any?): Boolean =
        other is AudioFrame && kind == other.kind && seq == other.seq && payload.contentEquals(other.payload)

    override fun hashCode(): Int = (kind.hashCode() * 31 + seq.hashCode()) * 31 + payload.contentHashCode()

    override fun toString(): String =
        "AudioFrame(kind=$kind, seq=${java.lang.Long.toUnsignedString(seq)}, payload=${payload.size} bytes)"
}

/**
 * Seals and opens frames on the audio channel: `u8 version | u8 kind | u64 seq || AES-256-GCM`.
 * Every result of [seal] is one frame payload: wrap it with [Framing.encode].
 *
 * The audio keys and sequence numbers belong to the [SecureSession]. Every instance made from
 * the same session shares them, so a reopened audio channel continues the sequence instead of
 * reusing a nonce. [seal] and [open] each lock their own state, so one thread can seal while
 * another opens.
 */
class AudioChannelCrypto private constructor(
    private val sealer: AudioSealer,
    private val opener: AudioOpener,
) {
    /** Uses the audio keys and sequence state of [session]. */
    constructor(session: SecureSession) : this(session.audioSealer, session.audioOpener)

    /**
     * Builds an instance from raw audio keys with its own sequence state, starting at 0.
     * For tests and vectors. The app uses the session constructor, which never reuses a sequence number.
     */
    constructor(role: Role, audioClientToGatewayKey: ByteArray, audioGatewayToClientKey: ByteArray) :
        this(role, audioClientToGatewayKey, audioGatewayToClientKey, 0L)

    /** Test hook: the first sealed frame uses [nextSeq] (unsigned). */
    internal constructor(role: Role, audioClientToGatewayKey: ByteArray, audioGatewayToClientKey: ByteArray, nextSeq: Long) :
        this(
            newAudioSealer(role, audioClientToGatewayKey, audioGatewayToClientKey, nextSeq),
            newAudioOpener(role, audioClientToGatewayKey, audioGatewayToClientKey),
        )

    /** Seals [payload] as a [kind] frame with the next sequence number. Throws [EnvelopeException]. */
    fun seal(kind: AudioFrameKind, payload: ByteArray): ByteArray = sealer.seal(kind.code, payload)

    /** Opens a frame from the peer. Throws [EnvelopeException]. */
    fun open(frame: ByteArray): AudioFrame = opener.open(frame)

    /** Test hook: seals any kind byte, including ones version 1 does not define. */
    internal fun sealRawKind(kindCode: Int, payload: ByteArray): ByteArray = sealer.seal(kindCode, payload)

    companion object {
        /** Version byte of every audio frame. */
        const val VERSION: Int = 1

        /** Header: version, kind, and the 8-byte sequence number. It is also the AEAD additional data. */
        const val HEADER_LENGTH: Int = 10

        /** Largest frame body that still fits in one frame after sealing. */
        const val MAX_PAYLOAD: Int = ProtocolConstants.MAX_FRAME_PAYLOAD - HEADER_LENGTH - ProtocolConstants.TAG_LENGTH

        internal const val INFO_C2G = "phonebridge audio v1 c2g"
        internal const val INFO_G2C = "phonebridge audio v1 g2c"

        /**
         * Derives `(audioClientToGatewayKey, audioGatewayToClientKey)` from a session's keys.
         * Both roles use the same input order; only the choice of seal and open key depends on the role.
         */
        internal fun deriveKeys(
            clientToGatewayKey: ByteArray,
            gatewayToClientKey: ByteArray,
            handshakeHash: ByteArray,
        ): Pair<ByteArray, ByteArray> {
            val ikm = concat(clientToGatewayKey, gatewayToClientKey)
            return Pair(
                Crypto.hkdf(ikm, handshakeHash, INFO_C2G.toByteArray(Charsets.US_ASCII), 32),
                Crypto.hkdf(ikm, handshakeHash, INFO_G2C.toByteArray(Charsets.US_ASCII), 32),
            )
        }

        /** The 12-byte nonce: direction byte, three zero bytes, then the `u64` seq. Not the envelope layout. */
        internal fun nonce(direction: Direction, seq: Long): ByteArray {
            val nonce = ByteArray(12)
            nonce[0] = when (direction) {
                Direction.clientToGateway -> 0x01
                Direction.gatewayToClient -> 0x02
            }.toByte()
            writeU64(nonce, 4, seq)
            return nonce
        }
    }
}

internal fun newAudioSealer(role: Role, audioClientToGatewayKey: ByteArray, audioGatewayToClientKey: ByteArray, nextSeq: Long) =
    when (role) {
        Role.client -> AudioSealer(audioClientToGatewayKey, Direction.clientToGateway, nextSeq)
        Role.gateway -> AudioSealer(audioGatewayToClientKey, Direction.gatewayToClient, nextSeq)
    }

internal fun newAudioOpener(role: Role, audioClientToGatewayKey: ByteArray, audioGatewayToClientKey: ByteArray) =
    when (role) {
        Role.client -> AudioOpener(audioGatewayToClientKey, Direction.gatewayToClient)
        Role.gateway -> AudioOpener(audioClientToGatewayKey, Direction.clientToGateway)
    }

/** Seal state for one direction of the audio channel. Thread-safe. */
internal class AudioSealer(key: ByteArray, private val direction: Direction, nextSeq: Long) {
    private val key: ByteArray = key.copyOf()
    private var nextSeq: Long = nextSeq // unsigned
    private var exhausted = false

    init {
        require(this.key.size == 32) { "audio key must be 32 bytes" }
    }

    @Synchronized
    fun seal(kindCode: Int, payload: ByteArray): ByteArray {
        if (payload.size > AudioChannelCrypto.MAX_PAYLOAD) {
            throw EnvelopeException(
                EnvelopeException.Kind.plaintextTooLarge,
                "audio payload of ${payload.size} bytes exceeds ${AudioChannelCrypto.MAX_PAYLOAD}",
            )
        }
        if (exhausted) throw EnvelopeException(EnvelopeException.Kind.counterExhausted, "audio sequence exhausted")
        val seq = nextSeq
        val header = ByteArray(AudioChannelCrypto.HEADER_LENGTH)
        header[0] = AudioChannelCrypto.VERSION.toByte()
        header[1] = kindCode.toByte()
        writeU64(header, 2, seq)
        val sealed = Crypto.aesGcmSeal(key, AudioChannelCrypto.nonce(direction, seq), header, payload)
        if (seq == -1L) exhausted = true else nextSeq = seq + 1
        return concat(header, sealed)
    }
}

/**
 * Open state for one direction of the audio channel. Rejects a seq that is not above the last
 * accepted one, and advances only after the tag verifies. Thread-safe.
 */
internal class AudioOpener(key: ByteArray, private val direction: Direction) {
    private val key: ByteArray = key.copyOf()
    private var hasLast = false
    private var lastSeq: Long = 0 // unsigned

    init {
        require(this.key.size == 32) { "audio key must be 32 bytes" }
    }

    @Synchronized
    fun open(frame: ByteArray): AudioFrame {
        val headerLength = AudioChannelCrypto.HEADER_LENGTH
        if (frame.size < headerLength + ProtocolConstants.TAG_LENGTH) {
            throw EnvelopeException(EnvelopeException.Kind.truncated, "audio frame of ${frame.size} bytes is too short")
        }
        val version = frame[0].toInt() and 0xff
        if (version != AudioChannelCrypto.VERSION) {
            throw EnvelopeException(EnvelopeException.Kind.unsupportedVersion, "unsupported audio frame version $version")
        }
        val kindCode = frame[1].toInt() and 0xff
        val seq = readU64(frame, 2)
        if (hasLast && java.lang.Long.compareUnsigned(seq, lastSeq) <= 0) {
            throw EnvelopeException(
                EnvelopeException.Kind.replay,
                "audio seq ${java.lang.Long.toUnsignedString(seq)} is not above ${java.lang.Long.toUnsignedString(lastSeq)}",
            )
        }
        val header = frame.copyOfRange(0, headerLength)
        val payload = Crypto.aesGcmOpen(key, AudioChannelCrypto.nonce(direction, seq), header, frame, headerLength, frame.size - headerLength)
            ?: throw EnvelopeException(EnvelopeException.Kind.authenticationFailed, "audio frame failed authentication")
        hasLast = true
        lastSeq = seq
        val kind = AudioFrameKind.fromCode(kindCode)
            ?: throw EnvelopeException(EnvelopeException.Kind.invalidKind, "unknown audio frame kind $kindCode")
        return AudioFrame(kind, seq, payload)
    }
}
