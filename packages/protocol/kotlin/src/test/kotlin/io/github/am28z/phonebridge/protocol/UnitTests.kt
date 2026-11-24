package io.github.am28z.phonebridge.protocol

import java.util.concurrent.CountDownLatch
import kotlin.concurrent.thread
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** Behaviour that does not need the shared vectors: random keys, state, and hostile input. */
class UnitTests {
    @Test
    fun frameReaderHandlesOneByteChunksAndOffsets() {
        val payloads = listOf(byteArrayOf(1), ByteArray(1000) { it.toByte() }, byteArrayOf(9, 9))
        val stream = concat(*payloads.map { Framing.encode(it) }.toTypedArray())
        val reader = FrameReader()
        val out = ArrayList<ByteArray>()
        for (i in stream.indices) out += reader.feed(stream, i, 1)
        assertEquals(payloads.map { it.toHex() }, out.map { it.toHex() })

        // A chunk given as a slice of a larger array.
        val padded = concat(byteArrayOf(7, 7, 7), Framing.encode(byteArrayOf(5)), byteArrayOf(7))
        assertEquals(listOf("05"), FrameReader().feed(padded, 3, 5).map { it.toHex() })
    }

    @Test
    fun framingRejectsEmptyAndOversizedPayloads() {
        assertEquals("emptyPayload", assertFailsWith<FrameException> { Framing.encode(ByteArray(0)) }.code)
        assertEquals(
            "payloadTooLarge",
            assertFailsWith<FrameException> { Framing.encode(ByteArray(ProtocolConstants.MAX_FRAME_PAYLOAD + 1)) }.code,
        )
        assertEquals(ProtocolConstants.MAX_FRAME_PAYLOAD + 4, Framing.encode(ByteArray(ProtocolConstants.MAX_FRAME_PAYLOAD)).size)
    }

    private fun pairThenReconnect(): Triple<X25519KeyPair, X25519KeyPair, ByteArray> {
        val gatewayStatic = X25519KeyPair.generate()
        val clientStatic = X25519KeyPair.generate()
        val secret = PairingPayload.generateSecret()
        val client = ClientHandshake(clientStatic, gatewayStatic.publicKey, ClientAuth.Pairing(secret))
        val result = GatewayHandshake(gatewayStatic).respond(client.hello, secret) { false }
        assertEquals(HandshakeMode.pair, result.mode)
        assertContentEquals(clientStatic.publicKey, result.clientStaticPublicKey)
        val session = client.finish(result.response)
        assertContentEquals(session.handshakeHash, result.session.handshakeHash)
        return Triple(gatewayStatic, clientStatic, result.clientStaticPublicKey)
    }

    @Test
    fun randomKeysPairThenReconnectAndTalk() {
        val (gatewayStatic, clientStatic, stored) = pairThenReconnect()
        val client = ClientHandshake(clientStatic, gatewayStatic.publicKey, ClientAuth.Reconnect)
        val result = GatewayHandshake(gatewayStatic).respond(client.hello, null) { it.contentEquals(stored) }
        val clientSession = client.finish(result.response)
        val gatewaySession = result.session
        assertEquals(Role.client, clientSession.role)
        assertEquals(Role.gateway, gatewaySession.role)

        val send = Message.SmsSend(1, "+15550100", "hi", 0)
        assertEquals(send, gatewaySession.openMessage(clientSession.seal(send)))
        val status = Message.HotspotState(true, "ssid", "pass")
        assertEquals(status, clientSession.openMessage(gatewaySession.seal(status)))
        repeat(5) { assertEquals(Message.Ping, gatewaySession.openMessage(clientSession.seal(Message.Ping))) }
    }

    @Test
    fun strangerWithOwnKeyCannotReconnect() {
        val (gatewayStatic, _, stored) = pairThenReconnect()
        val stranger = X25519KeyPair.generate()
        val hello = ClientHandshake(stranger, gatewayStatic.publicKey, ClientAuth.Reconnect).hello
        val e = assertFailsWith<HandshakeException> {
            GatewayHandshake(gatewayStatic).respond(hello, null) { it.contentEquals(stored) }
        }
        assertEquals(HandshakeException.Kind.unknownClient, e.kind)
        assertEquals("120103", e.rejectPayload!!.toHex())
    }

    @Test
    fun pairModeNeedsAnActiveSecret() {
        val gatewayStatic = X25519KeyPair.generate()
        val secret = PairingPayload.generateSecret()
        val hello = ClientHandshake(X25519KeyPair.generate(), gatewayStatic.publicKey, ClientAuth.Pairing(secret)).hello
        val e = assertFailsWith<HandshakeException> { GatewayHandshake(gatewayStatic).respond(hello, null) { true } }
        assertEquals(HandshakeException.Kind.pairingNotAllowed, e.kind)
        assertEquals(HandshakeRejectReason.pairingNotAllowed, e.rejectReason)
    }

    @Test
    fun handshakeObjectsAreSingleUse() {
        val gatewayStatic = X25519KeyPair.generate()
        val secret = PairingPayload.generateSecret()
        val client = ClientHandshake(X25519KeyPair.generate(), gatewayStatic.publicKey, ClientAuth.Pairing(secret))
        val gateway = GatewayHandshake(gatewayStatic)
        val result = gateway.respond(client.hello, secret) { false }
        client.finish(result.response)
        assertEquals(HandshakeException.Kind.invalidState, assertFailsWith<HandshakeException> { client.finish(result.response) }.kind)
        assertEquals(
            HandshakeException.Kind.invalidState,
            assertFailsWith<HandshakeException> { gateway.respond(client.hello, secret) { false } }.kind,
        )
        assertNull(HandshakeException(HandshakeException.Kind.invalidState, "x").rejectPayload)
    }

    @Test
    fun envelopeReplayAndTamperThenValid() {
        val key = ByteArray(32) { 3 }
        val sealer = EnvelopeSealer(key, Direction.gatewayToClient)
        val opener = EnvelopeOpener(key, Direction.gatewayToClient)
        val first = sealer.seal("a".toByteArray())
        val second = sealer.seal("b".toByteArray())
        assertEquals("a", String(opener.open(first)))
        assertEquals("replay", assertFailsWith<EnvelopeException> { opener.open(first) }.code)
        val tampered = second.copyOf().also { it[12] = (it[12].toInt() xor 0x40).toByte() }
        assertEquals("authenticationFailed", assertFailsWith<EnvelopeException> { opener.open(tampered) }.code)
        assertEquals("b", String(opener.open(second)))
    }

    @Test
    fun maxPlaintextFillsOneFrameExactly() {
        val sealer = EnvelopeSealer(ByteArray(32), Direction.clientToGateway)
        val envelope = sealer.seal(ByteArray(ProtocolConstants.MAX_PLAINTEXT))
        assertEquals(ProtocolConstants.MAX_FRAME_PAYLOAD, envelope.size)
        Framing.encode(envelope)
        assertEquals(
            "plaintextTooLarge",
            assertFailsWith<EnvelopeException> { sealer.seal(ByteArray(ProtocolConstants.MAX_PLAINTEXT + 1)) }.code,
        )
    }

    @Test
    fun counterExhaustsAfterMaxValue() {
        val sealer = EnvelopeSealer(ByteArray(32), Direction.clientToGateway, -2L)
        sealer.seal(ByteArray(1))
        val last = sealer.seal(ByteArray(1))
        assertEquals("ffffffffffffffff", last.copyOfRange(2, 10).toHex())
        assertEquals("counterExhausted", assertFailsWith<EnvelopeException> { sealer.seal(ByteArray(1)) }.code)
    }

    @Test
    fun sealAndOpenRunOnDifferentThreads() {
        val (gatewayStatic, clientStatic, stored) = pairThenReconnect()
        val client = ClientHandshake(clientStatic, gatewayStatic.publicKey, ClientAuth.Reconnect)
        val result = GatewayHandshake(gatewayStatic).respond(client.hello, null) { it.contentEquals(stored) }
        val clientSession = client.finish(result.response)
        val outbound = (0 until 200).map { clientSession.seal(Message.CallDtmf("c", it.toString())) }
        val inbound = (0 until 200).map { result.session.seal(Message.Pong) }
        val start = CountDownLatch(1)
        var opened = 0
        val opener = thread { start.await(); inbound.forEach { clientSession.openMessage(it); opened++ } }
        val sealer = thread { start.await(); repeat(200) { clientSession.seal(Message.Ping) } }
        start.countDown()
        opener.join()
        sealer.join()
        assertEquals(200, opened)
        outbound.forEachIndexed { i, e -> assertEquals(Message.CallDtmf("c", i.toString()), result.session.openMessage(e)) }
    }

    @Test
    fun keyPairChecksItsPublicKey() {
        val pair = X25519KeyPair.generate()
        assertContentEquals(pair.publicKey, X25519KeyPair(pair.privateKey, pair.publicKey).publicKey)
        assertFailsWith<IllegalArgumentException> { X25519KeyPair(pair.privateKey, X25519KeyPair.generate().publicKey) }
        assertFailsWith<IllegalArgumentException> { X25519KeyPair.fromPrivateKey(ByteArray(31)) }
    }

    @Test
    fun pairingPayloadValidatesAndHidesTheSecret() {
        val secret = PairingPayload.generateSecret()
        val payload = PairingPayload("00ff3c9a12b4e5d6", "Note 10+", X25519KeyPair.generate().publicKey, secret)
        assertEquals(payload, PairingPayload.parse(payload.uri()))
        assertFalse(payload.toString().contains(secret.toHex()))
        assertEquals("invalidParameter", assertFailsWith<PairingException> { payload.copy(gatewayId = "00FF3C9A12B4E5D6") }.code)
        assertEquals("invalidParameter", assertFailsWith<PairingException> { payload.copy(gatewayName = "") }.code)
        assertEquals("invalidParameter", assertFailsWith<PairingException> { payload.copy(pairingSecret = ByteArray(15)) }.code)
    }

    @Test
    fun hostileLengthsNeverCrash() {
        val cases = listOf(
            "0502" + "01" + "ffffffffffffffff7f",
            "0502" + "01" + "ffffffff0f",
            "0502" + "01" + "8080808008",
            "0201" + "01" + "ffffffff07" + "00",
        )
        for (hex in cases) {
            assertTrue(runCatching { MessageCodec.decode(hex.hexToBytes()) }.exceptionOrNull() is CodecException, hex)
        }
    }

    @Test
    fun unknownMessagesRoundTrip() {
        val bytes = "abcd0102ff".hexToBytes()
        val message = MessageCodec.decode(bytes)
        assertEquals(Message.Unknown(0xabcd, "0102ff".hexToBytes()), message)
        assertNull(message.type)
        assertContentEquals(bytes, message.encode())
    }
}
