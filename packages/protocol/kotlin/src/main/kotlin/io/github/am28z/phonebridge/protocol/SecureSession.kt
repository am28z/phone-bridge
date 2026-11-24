package io.github.am28z.phonebridge.protocol

/** Which side of the connection a session belongs to. */
@Suppress("EnumEntryName")
enum class Role { client, gateway }

/**
 * An established encrypted session, produced by [ClientHandshake.finish] or [GatewayHandshake.respond].
 *
 * [seal] and [open] each lock their own state, so one thread can seal while another opens.
 * Every result of [seal] is one frame payload: wrap it with [Framing.encode].
 */
class SecureSession internal constructor(
    val role: Role,
    internal val clientToGatewayKey: ByteArray,
    internal val gatewayToClientKey: ByteArray,
    handshakeHash: ByteArray,
    peerStaticPublicKey: ByteArray,
) {
    private val hash = handshakeHash.copyOf()
    private val peer = peerStaticPublicKey.copyOf()

    private val sealer = when (role) {
        Role.client -> EnvelopeSealer(clientToGatewayKey, Direction.clientToGateway)
        Role.gateway -> EnvelopeSealer(gatewayToClientKey, Direction.gatewayToClient)
    }
    private val opener = when (role) {
        Role.client -> EnvelopeOpener(gatewayToClientKey, Direction.gatewayToClient)
        Role.gateway -> EnvelopeOpener(clientToGatewayKey, Direction.clientToGateway)
    }

    /** SHA-256 of the handshake transcript. Both sides hold the same value. */
    val handshakeHash: ByteArray get() = hash.copyOf()

    /** The other side's static public key. */
    val peerStaticPublicKey: ByteArray get() = peer.copyOf()

    /** Seals raw plaintext into an envelope. Throws [EnvelopeException]. */
    fun seal(plaintext: ByteArray): ByteArray = sealer.seal(plaintext)

    /** Encodes [message] and seals it into an envelope. Throws [EnvelopeException]. */
    fun seal(message: Message): ByteArray = sealer.seal(MessageCodec.encode(message))

    /** Opens an envelope and returns the raw plaintext. Throws [EnvelopeException]. */
    fun open(envelope: ByteArray): ByteArray = opener.open(envelope)

    /** Opens an envelope and decodes its message. Throws [EnvelopeException] or [CodecException]. */
    fun openMessage(envelope: ByteArray): Message = MessageCodec.decode(opener.open(envelope))
}
