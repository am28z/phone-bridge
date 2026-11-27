package io.github.am28z.phonebridge.protocol

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertTrue
import kotlin.test.fail

/**
 * Checks the Kotlin implementation against vectors/vectors.json, byte for byte and in both
 * directions. Inputs are rebuilt from the JSON here; nothing is taken from the generator.
 */
class VectorTests {
    private val root: Json.Obj = run {
        val path = System.getProperty("phonebridge.vectors") ?: "../vectors/vectors.json"
        Json.parse(File(path).readText()).obj()
    }

    private fun section(path: String): Json.Obj = path.split('.').fold(root) { o, key -> o.objAt(key) }
    private fun list(path: String): List<Json.Obj> {
        val parts = path.split('.')
        return parts.dropLast(1).fold(root) { o, key -> o.objAt(key) }.objs(parts.last())
    }

    private inline fun <reified E : ProtocolException> errorCode(name: String, block: () -> Unit): String {
        try {
            block()
        } catch (e: ProtocolException) {
            assertTrue(e is E, "$name: expected ${E::class.simpleName}, got ${e::class.simpleName} (${e.code})")
            return e.code
        }
        fail("$name: expected an error, got success")
    }

    // Primitives

    @Test
    fun varints() {
        for (c in list("primitives.varint")) {
            val bits = java.lang.Long.parseUnsignedLong(c.str("value"))
            assertEquals(c.str("hex"), Varint.encode(bits).toHex(), "encode ${c.str("value")}")
            val bytes = c.hex("hex")
            assertEquals(bits to bytes.size, Varint.read(bytes, 0, bytes.size), "decode ${c.str("value")}")
        }
        for (c in list("primitives.int64")) {
            val value = c.str("value").toLong()
            assertEquals(c.str("hex"), Varint.encode(value).toHex(), "encode ${c.str("value")}")
            val bytes = c.hex("hex")
            assertEquals(value, Varint.read(bytes, 0, bytes.size).first)
        }
        for (c in list("primitives.invalidVarint")) {
            val bytes = c.hex("hex")
            assertEquals(c.str("error"), errorCode<CodecException>(c.str("name")) { Varint.read(bytes, 0, bytes.size) })
        }
    }

    @Test
    fun x25519() {
        for (c in list("primitives.x25519")) {
            assertEquals(c.str("publicKey"), X25519KeyPair.fromPrivateKey(c.hex("privateKey")).publicKey.toHex())
            assertEquals(c.str("sharedSecret"), Crypto.x25519(c.hex("privateKey"), c.hex("peerPublicKey"))!!.toHex())
        }
    }

    @Test
    fun hkdf() {
        for (c in list("primitives.hkdf")) {
            val okm = Crypto.hkdf(c.hex("ikm"), c.hex("salt"), c.hex("info"), c.int("length"))
            assertEquals(c.str("okm"), okm.toHex(), c.str("name"))
        }
    }

    // Framing

    @Test
    fun framingValid() {
        assertEquals(ProtocolConstants.MAX_FRAME_PAYLOAD, section("framing").int("maxPayloadLength"))
        for (c in list("framing.valid")) {
            assertEquals(c.str("frame"), Framing.encode(c.hex("payload")).toHex(), c.str("name"))
            val frames = FrameReader().feed(c.hex("frame"))
            assertEquals(listOf(c.str("payload")), frames.map { it.toHex() }, c.str("name"))
        }
    }

    @Test
    fun framingStream() {
        val stream = section("framing.stream")
        val reader = FrameReader()
        val frames = stream.arr("chunks").flatMap { reader.feed((it as Json.Str).value.hexToBytes()) }
        assertEquals(stream.arr("frames").map { (it as Json.Str).value }, frames.map { it.toHex() })
        assertEquals(0, reader.bufferedByteCount)
    }

    @Test
    fun framingInvalid() {
        for (c in list("framing.invalid")) {
            val reader = FrameReader()
            assertEquals(c.str("error"), errorCode<FrameException>(c.str("name")) { reader.feed(c.hex("stream")) })
            // The reader stays failed.
            assertEquals(c.str("error"), errorCode<FrameException>(c.str("name")) { reader.feed(byteArrayOf(0)) })
        }
    }

    // Pairing

    @Test
    fun pairingValid() {
        for (c in list("pairing.valid")) {
            val payload = PairingPayload(c.str("gatewayId"), c.str("gatewayName"), c.hex("gatewayStaticPublicKey"), c.hex("pairingSecret"))
            assertEquals(c.str("uri"), payload.uri(), c.str("name"))
            assertEquals(payload, PairingPayload.parse(c.str("uri")), c.str("name"))
        }
    }

    @Test
    fun pairingParseOnly() {
        for (c in list("pairing.parseOnly")) {
            val parsed = PairingPayload.parse(c.str("uri"))
            val expected = PairingPayload(c.str("gatewayId"), c.str("gatewayName"), c.hex("gatewayStaticPublicKey"), c.hex("pairingSecret"))
            assertEquals(expected, parsed, c.str("name"))
            assertEquals(c.str("canonicalUri"), parsed.uri(), c.str("name"))
        }
    }

    @Test
    fun pairingInvalid() {
        for (c in list("pairing.invalid")) {
            assertEquals(c.str("error"), errorCode<PairingException>(c.str("name")) { PairingPayload.parse(c.str("uri")) }, c.str("name"))
        }
    }

    // Handshake

    private fun auth(c: Json.Obj): ClientAuth = when (c.str("mode")) {
        "pair" -> ClientAuth.Pairing(c.hex("pairingSecret"))
        "reconnect" -> ClientAuth.Reconnect
        else -> error("bad mode")
    }

    @Test
    fun handshakeSessions() {
        for (c in list("handshake.sessions")) {
            val name = c.str("name")
            val clientStatic = X25519KeyPair.fromPrivateKey(c.hex("clientStaticPrivateKey"))
            val clientEph = X25519KeyPair.fromPrivateKey(c.hex("clientEphemeralPrivateKey"))
            val gatewayStatic = X25519KeyPair.fromPrivateKey(c.hex("gatewayStaticPrivateKey"))
            val gatewayEph = X25519KeyPair.fromPrivateKey(c.hex("gatewayEphemeralPrivateKey"))
            assertEquals(c.str("clientStaticPublicKey"), clientStatic.publicKey.toHex())
            assertEquals(c.str("clientEphemeralPublicKey"), clientEph.publicKey.toHex())
            assertEquals(c.str("gatewayStaticPublicKey"), gatewayStatic.publicKey.toHex())
            assertEquals(c.str("gatewayEphemeralPublicKey"), gatewayEph.publicKey.toHex())
            assertEquals(c.str("ss"), Crypto.x25519(clientStatic.privateKey, gatewayStatic.publicKey)!!.toHex())
            assertEquals(c.str("ee"), Crypto.x25519(clientEph.privateKey, gatewayEph.publicKey)!!.toHex())

            val client = ClientHandshake(clientStatic, gatewayStatic.publicKey, auth(c), clientEph)
            assertEquals(c.str("hello"), client.hello.toHex(), "$name hello")

            val secret = if (c.has("pairingSecret")) c.hex("pairingSecret") else null
            val result = GatewayHandshake(gatewayStatic, gatewayEph)
                .respond(c.hex("hello"), secret) { it.contentEquals(clientStatic.publicKey) }
            assertEquals(c.str("helloAck"), result.response.toHex(), "$name helloAck")
            assertEquals(c.str("mode"), result.mode.name)
            assertEquals(c.str("clientStaticPublicKey"), result.clientStaticPublicKey.toHex())

            val clientSession = client.finish(c.hex("helloAck"))
            for (session in listOf(clientSession, result.session)) {
                assertEquals(c.str("handshakeHash"), session.handshakeHash.toHex(), "$name hash")
                assertEquals(c.str("clientToGatewayKey"), session.clientToGatewayKey.toHex(), "$name c2g")
                assertEquals(c.str("gatewayToClientKey"), session.gatewayToClientKey.toHex(), "$name g2c")
            }
            assertEquals(c.str("gatewayStaticPublicKey"), clientSession.peerStaticPublicKey.toHex())
            assertEquals(c.str("clientStaticPublicKey"), result.session.peerStaticPublicKey.toHex())

            // The two sessions talk to each other in both directions.
            assertEquals(Message.Ping, result.session.openMessage(clientSession.seal(Message.Ping)))
            assertEquals(Message.Pong, clientSession.openMessage(result.session.seal(Message.Pong)))
        }
    }

    @Test
    fun handshakeGatewayFailures() {
        for (c in list("handshake.gatewayFailures")) {
            val trusted = c.arr("trustedClientKeys").map { (it as Json.Str).value.hexToBytes() }
            val secret = if (c.has("pairingSecret")) c.hex("pairingSecret") else null
            val gateway = GatewayHandshake(
                X25519KeyPair.fromPrivateKey(c.hex("gatewayStaticPrivateKey")),
                X25519KeyPair.fromPrivateKey(c.hex("gatewayEphemeralPrivateKey")),
            )
            val code = errorCode<HandshakeException>(c.str("name")) {
                gateway.respond(c.hex("hello"), secret) { key -> trusted.any { it.contentEquals(key) } }
            }
            assertEquals(c.str("error"), code, c.str("name"))
        }
    }

    @Test
    fun handshakeClientFailures() {
        for (c in list("handshake.clientFailures")) {
            val name = c.str("name")
            var rejectByte: Int? = null
            val code = errorCode<HandshakeException>(name) {
                val client = ClientHandshake(
                    X25519KeyPair.fromPrivateKey(c.hex("clientStaticPrivateKey")),
                    c.hex("gatewayStaticPublicKey"),
                    auth(c),
                    X25519KeyPair.fromPrivateKey(c.hex("clientEphemeralPrivateKey")),
                )
                try {
                    client.finish(c.hex("response"))
                } catch (e: HandshakeException) {
                    rejectByte = e.rejectReasonByte
                    throw e
                }
            }
            assertEquals(c.str("error"), code, name)
            assertEquals(c.optInt("rejectReason"), rejectByte, name)
        }
    }

    // Envelopes

    private fun direction(c: Json.Obj) = Direction.valueOf(c.str("direction"))

    @Test
    fun envelopesValid() {
        for (c in list("envelopes.valid")) {
            val sealer = EnvelopeSealer(c.hex("key"), direction(c), c.u64("counter"))
            assertEquals(c.str("envelope"), sealer.seal(c.hex("plaintext"), c.int("flags")).toHex(), c.str("name"))
            assertEquals(c.str("plaintext"), EnvelopeOpener(c.hex("key"), direction(c)).open(c.hex("envelope")).toHex())
        }
    }

    @Test
    fun envelopeSequences() {
        for (c in list("envelopes.sequences")) {
            val opener = EnvelopeOpener(c.hex("key"), direction(c))
            c.objs("steps").forEachIndexed { i, step ->
                val label = "${c.str("name")} step $i"
                val error = step.optStr("error")
                if (error == null) {
                    assertEquals(step.str("plaintext"), opener.open(step.hex("envelope")).toHex(), label)
                } else {
                    assertEquals(error, errorCode<EnvelopeException>(label) { opener.open(step.hex("envelope")) }, label)
                }
            }
        }
    }

    // Audio

    private fun senderRole(dir: Direction) = if (dir == Direction.clientToGateway) Role.client else Role.gateway
    private fun receiverRole(dir: Direction) = if (dir == Direction.clientToGateway) Role.gateway else Role.client
    private fun audioCrypto(c: Json.Obj, role: Role, nextSeq: Long = 0L) =
        AudioChannelCrypto(role, c.hex("audioClientToGatewayKey"), c.hex("audioGatewayToClientKey"), nextSeq)
    private fun audioFrame(c: Json.Obj) =
        AudioFrame(AudioFrameKind.fromCode(c.int("kind")) ?: error("bad kind"), c.u64("seq"), c.hex("payload"))

    /** Runs the `handshake.sessions` entry [name] and returns the live (client, gateway) sessions. */
    private fun liveSessions(name: String): Pair<SecureSession, SecureSession> {
        val c = list("handshake.sessions").first { it.str("name") == name }
        val clientStatic = X25519KeyPair.fromPrivateKey(c.hex("clientStaticPrivateKey"))
        val gatewayStatic = X25519KeyPair.fromPrivateKey(c.hex("gatewayStaticPrivateKey"))
        val client = ClientHandshake(clientStatic, gatewayStatic.publicKey, auth(c), X25519KeyPair.fromPrivateKey(c.hex("clientEphemeralPrivateKey")))
        val secret = if (c.has("pairingSecret")) c.hex("pairingSecret") else null
        val result = GatewayHandshake(gatewayStatic, X25519KeyPair.fromPrivateKey(c.hex("gatewayEphemeralPrivateKey")))
            .respond(client.hello, secret) { it.contentEquals(clientStatic.publicKey) }
        return client.finish(result.response) to result.session
    }

    @Test
    fun audioKeys() {
        var checkedFrames = 0
        for (c in list("audio.keys")) {
            val name = c.str("name")
            val (c2g, g2c) = AudioChannelCrypto.deriveKeys(c.hex("clientToGatewayKey"), c.hex("gatewayToClientKey"), c.hex("handshakeHash"))
            assertEquals(c.str("audioClientToGatewayKey"), c2g.toHex(), "$name c2g")
            assertEquals(c.str("audioGatewayToClientKey"), g2c.toHex(), "$name g2c")

            // The session constructor reaches the same keys from a live session, for both roles.
            val (clientSession, gatewaySession) = liveSessions(name)
            assertEquals(c.str("handshakeHash"), clientSession.handshakeHash.toHex(), name)
            val hello = AudioChannelCrypto(clientSession).seal(AudioFrameKind.HELLO, ByteArray(0))
            assertEquals(audioCrypto(c, Role.client).seal(AudioFrameKind.HELLO, ByteArray(0)).toHex(), hello.toHex(), name)
            assertEquals(AudioFrame(AudioFrameKind.HELLO, 0, ByteArray(0)), AudioChannelCrypto(gatewaySession).open(hello), name)
            val stop = AudioChannelCrypto(gatewaySession).seal(AudioFrameKind.STOP, ByteArray(0))
            assertEquals(audioCrypto(c, Role.gateway).seal(AudioFrameKind.STOP, ByteArray(0)).toHex(), stop.toHex(), name)
            assertEquals(AudioFrame(AudioFrameKind.STOP, 0, ByteArray(0)), AudioChannelCrypto(clientSession).open(stop), name)

            // A fresh session's first frame in each direction matches the vector bytes.
            for (v in list("audio.valid").filter { it.str("seq") == "0" && it.str("audioClientToGatewayKey") == c.str("audioClientToGatewayKey") }) {
                val (client, gateway) = liveSessions(name)
                val dir = direction(v)
                val (sender, receiver) = if (dir == Direction.clientToGateway) client to gateway else gateway to client
                val frame = AudioChannelCrypto(sender).seal(audioFrame(v).kind, v.hex("payload"))
                assertEquals(v.str("frame"), frame.toHex(), "$name ${v.str("name")}")
                assertEquals(audioFrame(v), AudioChannelCrypto(receiver).open(frame), "$name ${v.str("name")}")
                checkedFrames++
            }
        }
        assertTrue(checkedFrames >= 2, "no audio.valid frame at seq 0 for a session's keys")
    }

    @Test
    fun audioValid() {
        for (c in list("audio.valid")) {
            val name = c.str("name")
            val dir = direction(c)
            val expected = audioFrame(c)
            assertEquals(c.str("nonce"), AudioChannelCrypto.nonce(dir, expected.seq).toHex(), "$name nonce")
            val frame = audioCrypto(c, senderRole(dir), expected.seq).seal(expected.kind, expected.payload)
            assertEquals(c.str("frame"), frame.toHex(), name)
            assertEquals(expected, audioCrypto(c, receiverRole(dir)).open(c.hex("frame")), name)
        }
    }

    @Test
    fun audioSequences() {
        for (c in list("audio.sequences")) {
            val opener = audioCrypto(c, receiverRole(direction(c)))
            c.objs("steps").forEachIndexed { i, step ->
                val label = "${c.str("name")} step $i"
                val error = step.optStr("error")
                if (error == null) {
                    assertEquals(audioFrame(step), opener.open(step.hex("frame")), label)
                } else {
                    assertEquals(error, errorCode<EnvelopeException>(label) { opener.open(step.hex("frame")) }, label)
                }
            }
        }
    }

    // Messages

    @Test
    fun messagesValid() {
        for (c in list("messages.valid")) {
            val message = messageFromJson(c.objAt("message"))
            assertEquals(c.str("hex"), MessageCodec.encode(message).toHex(), "${c.str("name")} encode")
            assertEquals(message, MessageCodec.decode(c.hex("hex")), "${c.str("name")} decode")
        }
    }

    @Test
    fun messagesDecodeOnly() {
        for (c in list("messages.decodeOnly")) {
            val decoded = MessageCodec.decode(c.hex("hex"))
            assertEquals(messageFromJson(c.objAt("message")), decoded, c.str("name"))
            assertEquals(c.str("canonicalHex"), MessageCodec.encode(decoded).toHex(), c.str("name"))
        }
    }

    @Test
    fun messagesInvalid() {
        for (c in list("messages.invalid")) {
            assertEquals(c.str("error"), errorCode<CodecException>(c.str("name")) { MessageCodec.decode(c.hex("hex")) }, c.str("name"))
        }
    }

    @Test
    fun everyMessageTypeHasAVector() {
        val covered = list("messages.valid").map { messageFromJson(it.objAt("message")).typeCode }.toSet()
        val missing = MessageType.entries.filter { it.code !in covered }
        assertTrue(missing.isEmpty(), "message types without a vector: $missing")
    }

    @Test
    fun everySectionIsPresent() {
        for (path in listOf(
            "primitives.varint", "primitives.int64", "primitives.invalidVarint", "primitives.x25519", "primitives.hkdf",
            "framing.valid", "framing.invalid", "pairing.valid", "pairing.parseOnly", "pairing.invalid",
            "handshake.sessions", "handshake.gatewayFailures", "handshake.clientFailures",
            "envelopes.valid", "envelopes.sequences", "audio.keys", "audio.valid", "audio.sequences",
            "messages.valid", "messages.decodeOnly", "messages.invalid",
        )) {
            assertTrue(list(path).isNotEmpty(), "$path is empty")
        }
        assertFailsWith<IllegalStateException> { list("no.such") }
    }
}
