package io.github.am28z.phonebridge.protocol

/** Handshake mode byte in `Hello`. */
@Suppress("EnumEntryName")
enum class HandshakeMode(val wire: Int) {
    /** First pairing; the Hello mac is keyed by the pairing secret from the QR code. */
    pair(1),

    /** Later connections; the gateway checks the client's stored static key. */
    reconnect(2),
}

/** How the client authenticates its `Hello`. */
sealed class ClientAuth {
    /** First pairing with the 16-byte secret from the QR code. */
    class Pairing(secret: ByteArray) : ClientAuth() {
        internal val secret: ByteArray = secret.copyOf()
    }

    /** Reconnect to a gateway that already stores this client's static key. */
    data object Reconnect : ClientAuth()
}

/** Reason byte in `HandshakeReject`. */
@Suppress("EnumEntryName")
enum class HandshakeRejectReason(val wire: Int) {
    unsupportedVersion(1),
    authenticationFailed(2),
    unknownClient(3),
    pairingNotAllowed(4),
    malformed(5),
    ;

    companion object {
        fun fromWire(value: Int): HandshakeRejectReason? = entries.firstOrNull { it.wire == value }
    }
}

/** Builds the plaintext `HandshakeReject` payload: `0x12 | version | reason`. */
object HandshakeReject {
    fun encode(reason: HandshakeRejectReason): ByteArray =
        byteArrayOf(HandshakeWire.KIND_REJECT.toByte(), ProtocolConstants.VERSION.toByte(), reason.wire.toByte())
}

/** Result of a successful gateway handshake. Send [response] as one frame, then use [session]. */
class GatewayHandshakeResult internal constructor(
    response: ByteArray,
    val session: SecureSession,
    clientStaticPublicKey: ByteArray,
    val mode: HandshakeMode,
) {
    private val responseBytes = response.copyOf()
    private val clientKey = clientStaticPublicKey.copyOf()

    /** The `HelloAck` payload. Wrap it with [Framing.encode]. */
    val response: ByteArray get() = responseBytes.copyOf()

    /** The client's static public key. After a [HandshakeMode.pair] handshake, store it as a paired client. */
    val clientStaticPublicKey: ByteArray get() = clientKey.copyOf()
}

internal object HandshakeWire {
    const val KIND_HELLO = 0x10
    const val KIND_ACK = 0x11
    const val KIND_REJECT = 0x12
    const val HELLO_LENGTH = 99
    const val HELLO_BODY_LENGTH = 67
    const val ACK_LENGTH = 66
    const val ACK_BODY_LENGTH = 34
    const val REJECT_LENGTH = 3

    val PROLOGUE: ByteArray = "phonebridge-v1".toByteArray(Charsets.US_ASCII)
    private val INFO_HELLO_MAC = "phonebridge-v1 hello mac".toByteArray(Charsets.US_ASCII)
    private val INFO_ACK_MAC = "phonebridge-v1 ack mac".toByteArray(Charsets.US_ASCII)
    private val INFO_C2G = "phonebridge-v1 c2g key".toByteArray(Charsets.US_ASCII)
    private val INFO_G2C = "phonebridge-v1 g2c key".toByteArray(Charsets.US_ASCII)

    fun dh(privateKey: ByteArray, publicKey: ByteArray): ByteArray =
        Crypto.x25519(privateKey, publicKey)
            ?: throw HandshakeException(HandshakeException.Kind.weakKey, "X25519 output is all zeros")

    fun reconnectMacKey(ss: ByteArray): ByteArray = Crypto.hkdf(ss, ByteArray(0), INFO_HELLO_MAC, 32)

    fun ackMacKey(ss: ByteArray): ByteArray = Crypto.hkdf(ss, ByteArray(0), INFO_ACK_MAC, 32)

    fun deriveSession(
        role: Role,
        ee: ByteArray,
        ss: ByteArray,
        transcript: ByteArray,
        peerStaticPublicKey: ByteArray,
    ): SecureSession {
        val handshakeHash = Crypto.sha256(transcript)
        val ikm = concat(ee, ss)
        return SecureSession(
            role = role,
            clientToGatewayKey = Crypto.hkdf(ikm, handshakeHash, INFO_C2G, 32),
            gatewayToClientKey = Crypto.hkdf(ikm, handshakeHash, INFO_G2C, 32),
            handshakeHash = handshakeHash,
            peerStaticPublicKey = peerStaticPublicKey,
        )
    }

    fun error(kind: HandshakeException.Kind, message: String) = HandshakeException(kind, message)
}

/**
 * Client side of the handshake. The constructor builds [hello]; send it as one frame, then pass
 * the gateway's reply frame to [finish]. Single use.
 */
class ClientHandshake(
    clientStaticKey: X25519KeyPair,
    gatewayStaticPublicKey: ByteArray,
    auth: ClientAuth,
    ephemeralKey: X25519KeyPair = X25519KeyPair.generate(),
) {
    val mode: HandshakeMode = when (auth) {
        is ClientAuth.Pairing -> HandshakeMode.pair
        ClientAuth.Reconnect -> HandshakeMode.reconnect
    }

    private val gatewayStatic: ByteArray = gatewayStaticPublicKey.copyOf()
    private val clientStaticPublic: ByteArray = clientStaticKey.publicKey
    private val ephemeral: X25519KeyPair = ephemeralKey
    private val ss: ByteArray
    private val helloBytes: ByteArray
    private var used = false

    init {
        require(gatewayStatic.size == X25519KeyPair.KEY_LENGTH) { "gateway static public key must be 32 bytes" }
        ss = HandshakeWire.dh(clientStaticKey.privateKeyRef(), gatewayStatic)
        val body = concat(
            byteArrayOf(HandshakeWire.KIND_HELLO.toByte(), ProtocolConstants.VERSION.toByte(), mode.wire.toByte()),
            clientStaticPublic,
            ephemeral.publicKeyRef(),
        )
        val macKey = when (auth) {
            is ClientAuth.Pairing -> auth.secret
            ClientAuth.Reconnect -> HandshakeWire.reconnectMacKey(ss)
        }
        val mac = Crypto.hmacSha256(macKey, HandshakeWire.PROLOGUE, gatewayStatic, body)
        helloBytes = concat(body, mac)
    }

    /** The `Hello` payload. Wrap it with [Framing.encode]. */
    val hello: ByteArray get() = helloBytes.copyOf()

    /**
     * Processes the gateway's reply (`HelloAck` or `HandshakeReject`) and returns the session.
     * Throws [HandshakeException]. A second call throws [HandshakeException.Kind.invalidState].
     */
    fun finish(response: ByteArray): SecureSession {
        if (used) throw HandshakeWire.error(HandshakeException.Kind.invalidState, "handshake already finished")
        used = true

        if (response.isEmpty()) throw HandshakeWire.error(HandshakeException.Kind.malformed, "empty handshake response")
        when (response[0].toInt() and 0xff) {
            HandshakeWire.KIND_REJECT -> {
                if (response.size != HandshakeWire.REJECT_LENGTH) {
                    throw HandshakeWire.error(HandshakeException.Kind.malformed, "reject has ${response.size} bytes")
                }
                val reason = response[2].toInt() and 0xff
                throw HandshakeException(HandshakeException.Kind.rejected, "gateway rejected the handshake (reason $reason)", reason)
            }
            HandshakeWire.KIND_ACK -> Unit
            else -> throw HandshakeWire.error(HandshakeException.Kind.malformed, "unexpected handshake message kind")
        }
        if (response.size < 2) throw HandshakeWire.error(HandshakeException.Kind.malformed, "HelloAck is too short")
        val version = response[1].toInt() and 0xff
        if (version != ProtocolConstants.VERSION) {
            throw HandshakeWire.error(HandshakeException.Kind.unsupportedVersion, "gateway speaks version $version")
        }
        if (response.size != HandshakeWire.ACK_LENGTH) {
            throw HandshakeWire.error(HandshakeException.Kind.malformed, "HelloAck has ${response.size} bytes")
        }

        val ackBody = response.copyOfRange(0, HandshakeWire.ACK_BODY_LENGTH)
        val expected = Crypto.hmacSha256(HandshakeWire.ackMacKey(ss), HandshakeWire.PROLOGUE, gatewayStatic, helloBytes, ackBody)
        if (!constantTimeEquals(expected, response.copyOfRange(HandshakeWire.ACK_BODY_LENGTH, HandshakeWire.ACK_LENGTH))) {
            throw HandshakeWire.error(HandshakeException.Kind.authenticationFailed, "HelloAck mac does not verify")
        }
        val gatewayEphemeral = response.copyOfRange(2, HandshakeWire.ACK_BODY_LENGTH)
        val ee = HandshakeWire.dh(ephemeral.privateKeyRef(), gatewayEphemeral)
        val transcript = concat(HandshakeWire.PROLOGUE, gatewayStatic, helloBytes, response)
        return HandshakeWire.deriveSession(Role.client, ee, ss, transcript, gatewayStatic)
    }
}

/**
 * Gateway side of the handshake. Single use: create one per incoming connection.
 *
 * On failure, [respond] throws [HandshakeException]; send its [HandshakeException.rejectPayload]
 * (when not null) as one frame, then close the channel.
 */
class GatewayHandshake(
    gatewayStaticKey: X25519KeyPair,
    ephemeralKey: X25519KeyPair = X25519KeyPair.generate(),
) {
    private val staticKey = gatewayStaticKey
    private val ephemeral = ephemeralKey
    private var used = false

    /**
     * Processes a `Hello`.
     *
     * @param pairingSecret the secret shown in the QR code while the pairing screen is open, else null.
     *   A `pair` Hello without an active secret fails with [HandshakeException.Kind.pairingNotAllowed].
     * @param isTrustedClient returns true when the given static public key belongs to a paired client.
     *   A `reconnect` Hello from any other key fails with [HandshakeException.Kind.unknownClient].
     */
    fun respond(
        hello: ByteArray,
        pairingSecret: ByteArray?,
        isTrustedClient: (ByteArray) -> Boolean,
    ): GatewayHandshakeResult {
        if (used) throw HandshakeWire.error(HandshakeException.Kind.invalidState, "handshake already used")
        used = true

        if (hello.size < 2 || (hello[0].toInt() and 0xff) != HandshakeWire.KIND_HELLO) {
            throw HandshakeWire.error(HandshakeException.Kind.malformed, "not a Hello")
        }
        val version = hello[1].toInt() and 0xff
        if (version != ProtocolConstants.VERSION) {
            throw HandshakeWire.error(HandshakeException.Kind.unsupportedVersion, "client speaks version $version")
        }
        if (hello.size != HandshakeWire.HELLO_LENGTH) {
            throw HandshakeWire.error(HandshakeException.Kind.malformed, "Hello has ${hello.size} bytes")
        }
        val mode = when (hello[2].toInt() and 0xff) {
            HandshakeMode.pair.wire -> HandshakeMode.pair
            HandshakeMode.reconnect.wire -> HandshakeMode.reconnect
            else -> throw HandshakeWire.error(HandshakeException.Kind.invalidMode, "invalid handshake mode ${hello[2].toInt() and 0xff}")
        }
        val clientStatic = hello.copyOfRange(3, 35)
        val clientEphemeral = hello.copyOfRange(35, 67)
        val mac = hello.copyOfRange(67, 99)
        val gatewayStatic = staticKey.publicKeyRef()
        val helloBody = hello.copyOfRange(0, HandshakeWire.HELLO_BODY_LENGTH)

        val ss: ByteArray
        when (mode) {
            HandshakeMode.pair -> {
                val secret = pairingSecret
                    ?: throw HandshakeWire.error(HandshakeException.Kind.pairingNotAllowed, "no pairing is active")
                val expected = Crypto.hmacSha256(secret, HandshakeWire.PROLOGUE, gatewayStatic, helloBody)
                if (!constantTimeEquals(expected, mac)) {
                    throw HandshakeWire.error(HandshakeException.Kind.authenticationFailed, "Hello mac does not verify")
                }
                ss = HandshakeWire.dh(staticKey.privateKeyRef(), clientStatic)
            }
            HandshakeMode.reconnect -> {
                if (!isTrustedClient(clientStatic.copyOf())) {
                    throw HandshakeWire.error(HandshakeException.Kind.unknownClient, "client static key is not paired")
                }
                ss = HandshakeWire.dh(staticKey.privateKeyRef(), clientStatic)
                val expected = Crypto.hmacSha256(HandshakeWire.reconnectMacKey(ss), HandshakeWire.PROLOGUE, gatewayStatic, helloBody)
                if (!constantTimeEquals(expected, mac)) {
                    throw HandshakeWire.error(HandshakeException.Kind.authenticationFailed, "Hello mac does not verify")
                }
            }
        }
        val ee = HandshakeWire.dh(ephemeral.privateKeyRef(), clientEphemeral)

        val ackBody = concat(
            byteArrayOf(HandshakeWire.KIND_ACK.toByte(), ProtocolConstants.VERSION.toByte()),
            ephemeral.publicKeyRef(),
        )
        val ackMac = Crypto.hmacSha256(HandshakeWire.ackMacKey(ss), HandshakeWire.PROLOGUE, gatewayStatic, hello, ackBody)
        val ack = concat(ackBody, ackMac)
        val transcript = concat(HandshakeWire.PROLOGUE, gatewayStatic, hello, ack)
        val session = HandshakeWire.deriveSession(Role.gateway, ee, ss, transcript, clientStatic)
        return GatewayHandshakeResult(ack, session, clientStatic, mode)
    }
}
