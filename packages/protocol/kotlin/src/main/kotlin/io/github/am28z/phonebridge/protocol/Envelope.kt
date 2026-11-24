package io.github.am28z.phonebridge.protocol

/** Which way an envelope travels. Each direction has its own key, nonce constant, and counter. */
@Suppress("EnumEntryName")
enum class Direction(internal val nonceConstant: Long) {
    clientToGateway(1),
    gatewayToClient(2),
}

private fun nonce(direction: Direction, counter: Long): ByteArray {
    val nonce = ByteArray(12)
    writeU32(nonce, 0, direction.nonceConstant)
    writeU64(nonce, 4, counter)
    return nonce
}

/**
 * Seals plaintexts into envelopes for one direction: `version | flags | u64 counter || AES-256-GCM`.
 * The first envelope uses counter 0. Thread-safe.
 */
class EnvelopeSealer internal constructor(key: ByteArray, val direction: Direction, nextCounter: Long) {
    constructor(key: ByteArray, direction: Direction) : this(key, direction, 0L)

    private val key: ByteArray = key.copyOf()
    private var nextCounter: Long = nextCounter // unsigned
    private var exhausted = false

    init {
        require(this.key.size == 32) { "envelope key must be 32 bytes" }
    }

    /** Seals [plaintext] with the next counter. Throws [EnvelopeException]. */
    fun seal(plaintext: ByteArray): ByteArray = seal(plaintext, 0)

    @Synchronized
    internal fun seal(plaintext: ByteArray, flags: Int): ByteArray {
        if (plaintext.size > ProtocolConstants.MAX_PLAINTEXT) {
            throw EnvelopeException(
                EnvelopeException.Kind.plaintextTooLarge,
                "plaintext of ${plaintext.size} bytes exceeds ${ProtocolConstants.MAX_PLAINTEXT}",
            )
        }
        if (exhausted) throw EnvelopeException(EnvelopeException.Kind.counterExhausted, "send counter exhausted")
        val counter = nextCounter
        val header = ByteArray(ProtocolConstants.ENVELOPE_HEADER_LENGTH)
        header[0] = ProtocolConstants.VERSION.toByte()
        header[1] = flags.toByte()
        writeU64(header, 2, counter)
        val sealed = Crypto.aesGcmSeal(key, nonce(direction, counter), header, plaintext)
        if (counter == -1L) exhausted = true else nextCounter = counter + 1
        return concat(header, sealed)
    }
}

/**
 * Opens envelopes for one direction and rejects counters that do not strictly increase.
 * The last accepted counter advances only after the tag verifies. Thread-safe.
 */
class EnvelopeOpener(key: ByteArray, val direction: Direction) {
    private val key: ByteArray = key.copyOf()
    private var hasLast = false
    private var lastCounter: Long = 0 // unsigned

    init {
        require(this.key.size == 32) { "envelope key must be 32 bytes" }
    }

    /** Opens [envelope] and returns its plaintext. Throws [EnvelopeException]. */
    @Synchronized
    fun open(envelope: ByteArray): ByteArray {
        val headerLength = ProtocolConstants.ENVELOPE_HEADER_LENGTH
        if (envelope.size < headerLength + ProtocolConstants.TAG_LENGTH) {
            throw EnvelopeException(EnvelopeException.Kind.truncated, "envelope of ${envelope.size} bytes is too short")
        }
        val version = envelope[0].toInt() and 0xff
        if (version != ProtocolConstants.VERSION) {
            throw EnvelopeException(EnvelopeException.Kind.unsupportedVersion, "unsupported envelope version $version")
        }
        val flags = envelope[1].toInt() and 0xff
        val counter = readU64(envelope, 2)
        if (hasLast && java.lang.Long.compareUnsigned(counter, lastCounter) <= 0) {
            throw EnvelopeException(
                EnvelopeException.Kind.replay,
                "counter ${java.lang.Long.toUnsignedString(counter)} is not above ${java.lang.Long.toUnsignedString(lastCounter)}",
            )
        }
        val header = envelope.copyOfRange(0, headerLength)
        val plaintext = Crypto.aesGcmOpen(key, nonce(direction, counter), header, envelope, headerLength, envelope.size - headerLength)
            ?: throw EnvelopeException(EnvelopeException.Kind.authenticationFailed, "envelope failed authentication")
        hasLast = true
        lastCounter = counter
        if (flags != 0) throw EnvelopeException(EnvelopeException.Kind.unsupportedFlags, "unsupported envelope flags $flags")
        return plaintext
    }
}
