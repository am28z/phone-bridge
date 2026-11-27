import Foundation
import XCTest
@testable import BridgeProtocol

/// Tests that do not need the shared vectors.
final class UnitTests: XCTestCase {
    // MARK: Framing

    func testFrameReaderOneByteChunks() throws {
        let payloads = [Data([1]), Data(repeating: 7, count: 300), Data([9, 8, 7])]
        var stream = Data()
        for p in payloads { stream += try Framing.encode(p) }
        let reader = FrameReader()
        var out: [Data] = []
        for b in stream { out += try reader.feed(Data([b])) }
        XCTAssertEqual(out, payloads)
        XCTAssertEqual(reader.bufferedByteCount, 0)
    }

    func testFrameReaderSlice() throws {
        let frame = try Framing.encode(Data("hello".utf8))
        let big = Data([0xAA, 0xBB, 0xCC]) + frame + Data([0xDD])
        let slice = big[3..<(3 + frame.count)]
        XCTAssertNotEqual(slice.startIndex, 0)
        XCTAssertEqual(try FrameReader().feed(slice), [Data("hello".utf8)])
    }

    func testFrameReaderPoisoned() throws {
        let reader = FrameReader()
        XCTAssertThrowsError(try reader.feed(Data([0x00, 0x04, 0x00, 0x01]))) {
            XCTAssertEqual($0 as? FrameError, .payloadTooLarge(length: 262_145))
        }
        let good = try Framing.encode(Data([1]))
        XCTAssertThrowsError(try reader.feed(good)) {
            XCTAssertEqual($0 as? FrameError, .payloadTooLarge(length: 262_145))
        }
    }

    func testFramingEncodeLimits() throws {
        XCTAssertThrowsError(try Framing.encode(Data())) { XCTAssertEqual($0 as? FrameError, .emptyPayload) }
        let max = Data(count: ProtocolConstants.maxFramePayload)
        XCTAssertEqual(try Framing.encode(max).count, max.count + 4)
        XCTAssertThrowsError(try Framing.encode(max + Data([0]))) {
            XCTAssertEqual(errorCode($0), "payloadTooLarge")
        }
    }

    // MARK: Codec robustness

    func testHostileVarintLengths() {
        // ping type with a field whose length is 2^64 - 1.
        let huge: [UInt8] = [0x00, 0x01, 0x05] + [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x01]
        assertThrowsCode("truncated", "2^64-1 length") { try Message.decode(Data(huge)) }
        // Length 2^63.
        let half: [UInt8] = [0x02, 0x03, 0x01] + [0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x01]
        assertThrowsCode("truncated", "2^63 length") { try Message.decode(Data(half)) }
        // Length Int.max exactly.
        let intMax: [UInt8] = [0x02, 0x03, 0x01] + Varint.encode(UInt64(Int.max))
        assertThrowsCode("truncated", "Int.max length") { try Message.decode(Data(intMax)) }
        // 11-byte varint.
        let long: [UInt8] = [0x00, 0x01, 0x05] + [UInt8](repeating: 0x80, count: 10) + [0x00]
        assertThrowsCode("invalidVarint", "11-byte length") { try Message.decode(Data(long)) }
        // Tag with no length.
        assertThrowsCode("truncated", "tag only") { try Message.decode(Data([0x00, 0x01, 0x07])) }
        // One byte message.
        assertThrowsCode("truncated", "one byte") { try Message.decode(Data([0x00])) }
    }

    func testVarintEdges() throws {
        for value: UInt64 in [0, 1, 127, 128, 300, 16_383, 16_384, UInt64(Int64.max), UInt64.max] {
            let bytes = Varint.encode(value)
            var i = 0
            XCTAssertEqual(try Varint.decode(bytes, at: &i), value)
            XCTAssertEqual(i, bytes.count)
        }
        XCTAssertEqual(Varint.encode(UInt64.max).count, 10)
        var i = 0
        XCTAssertThrowsError(try Varint.decode([0x80, 0x00], at: &i)) { XCTAssertEqual($0 as? CodecError, .invalidVarint) }
        i = 0
        XCTAssertThrowsError(try Varint.decode([0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x02], at: &i)) {
            XCTAssertEqual($0 as? CodecError, .invalidVarint)
        }
    }

    func testRoundTripAllMessages() throws {
        let sms = Sms(id: 1, threadId: 2, address: "+989121234567", body: "سلام 👋", timestampMillis: 1_732_400_000_000,
                      direction: .incoming, read: false, simSlot: 1)
        let messages: [Message] = [
            .ping, .pong, .bye(Bye(reason: .unpaired)), .error(ErrorMessage(code: ErrorCodes.notFound, message: "x")),
            .gatewayStatus(GatewayStatus(batteryPercent: 88, charging: true,
                                         sims: [SimInfo(slot: 0, carrierName: "MCI", signalLevel: 4, networkType: .lte)],
                                         hotspotEnabled: false, deviceName: "Note")),
            .smsSyncRequest(SmsSyncRequest(sinceMillis: 0)),
            .smsBatch(SmsBatch(messages: [sms, sms], isLast: true)),
            .smsReceived(SmsReceived(message: sms)),
            .smsSend(SmsSend(requestId: 5, address: "+1", body: "")),
            .smsSendResult(SmsSendResult(requestId: 5, ok: false, error: ErrorInfo(code: 6, message: "no service"))),
            .contactsSyncRequest,
            .contactsBatch(ContactsBatch(contacts: [Contact(id: "a", displayName: "A", phones: [PhoneNumber(number: "1", label: "mobile")],
                                                            photoJpeg: Data([0xFF, 0xD8]))], isLast: false)),
            .callLogSyncRequest(CallLogSyncRequest(sinceMillis: -1)),
            .callLogBatch(CallLogBatch(entries: [CallLogEntry(id: Int64.max, number: "1", timestampMillis: 1, durationSec: Int32.max, kind: .blocked)], isLast: true)),
            .callIncoming(CallIncoming(callId: "c1", number: "+1")),
            .callStateChanged(CallStateChanged(callId: "c1", state: .ended, endReason: .answeredOnGateway)),
            .callAnswer(CallAnswer(callId: "c1")), .callReject(CallReject(callId: "c1")), .callEnd(CallEnd(callId: "c1")),
            .callDial(CallDial(requestId: 9, number: "*123#", simSlot: Int32.min)),
            .callDialResult(CallDialResult(requestId: 9, ok: true, callId: "c2")),
            .callDtmf(CallDtmf(callId: "c2", digits: "12#")),
            .hotspotSet(HotspotSet(enabled: true)),
            .hotspotState(HotspotState(enabled: true, ssid: "AndroidShare", passphrase: "pw")),
            .ringGateway(RingGateway(start: false)),
            .unknown(typeCode: 0x7FFF, body: Data([1, 2, 3])),
        ]
        var types = Set<UInt16>()
        for m in messages {
            XCTAssertEqual(try Message.decode(m.encode()), m)
            types.insert(m.typeCode)
        }
        for t in MessageType.allCases { XCTAssertTrue(types.contains(t.rawValue), "\(t)") }
    }

    func testDecodeErrors() {
        // CallAnswer with callId written twice.
        assertThrowsCode("duplicateField", "duplicate") {
            try Message.decode(Data([0x05, 0x02, 0x01, 0x01, 0x61, 0x01, 0x01, 0x62]))
        }
        // SmsSyncRequest without its field.
        assertThrowsCode("missingField", "missing") { try Message.decode(Data([0x02, 0x00])) }
        // HotspotSet enabled = 2.
        assertThrowsCode("invalidBool", "bool") { try Message.decode(Data([0x06, 0x00, 0x01, 0x01, 0x02])) }
        // CallAnswer callId = 0xFF.
        assertThrowsCode("invalidUtf8", "utf8") { try Message.decode(Data([0x05, 0x02, 0x01, 0x01, 0xFF])) }
        // Bye reason 2^31 does not fit int32.
        assertThrowsCode("valueOutOfRange", "range") {
            try Message.decode(Data([0x00, 0x03, 0x01, 0x05, 0x80, 0x80, 0x80, 0x80, 0x08]))
        }
        // CallState 9 has no unknown fallback.
        assertThrowsCode("invalidEnumValue", "enum") {
            try Message.decode(Data([0x05, 0x01, 0x01, 0x01, 0x61, 0x02, 0x01, 0x09]))
        }
        // Empty int value.
        assertThrowsCode("invalidVarint", "empty int") { try Message.decode(Data([0x02, 0x00, 0x01, 0x00])) }
        // Int value with a trailing byte.
        assertThrowsCode("invalidVarint", "trailing") { try Message.decode(Data([0x02, 0x00, 0x01, 0x02, 0x01, 0x01])) }
    }

    func testUnknownEnumFallbackAndUnknownTags() throws {
        // CallStateChanged: callId "a", state ended, endReason 99, plus unknown tag 9.
        let bytes: [UInt8] = [0x05, 0x01, 0x09, 0x01, 0x00, 0x01, 0x01, 0x61, 0x02, 0x01, 0x04, 0x03, 0x01, 0x63]
        let decoded = try Message.decode(Data(bytes))
        XCTAssertEqual(decoded, .callStateChanged(CallStateChanged(callId: "a", state: .ended, endReason: .unknown)))
    }

    // MARK: Crypto known answers

    func testRfc7748() throws {
        let alice = try X25519KeyPair(privateKey: Hex.decode("77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a"))
        let bob = try X25519KeyPair(privateKey: Hex.decode("5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb"))
        XCTAssertEqual(Hex.encode(alice.publicKey), "8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a")
        XCTAssertEqual(Hex.encode(bob.publicKey), "de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f")
        let shared = "4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742"
        XCTAssertEqual(Hex.encode(try Crypto.dh(privateKey: alice.privateKey, publicKey: bob.publicKey)), shared)
        XCTAssertEqual(Hex.encode(try Crypto.dh(privateKey: bob.privateKey, publicKey: alice.publicKey)), shared)
        assertThrowsCode("weakKey", "zero point") { try Crypto.dh(privateKey: alice.privateKey, publicKey: Data(count: 32)) }
    }

    func testRfc5869() throws {
        let ikm = Data(repeating: 0x0B, count: 22)
        let okm1 = Crypto.hkdf(ikm: ikm, salt: try Hex.decode("000102030405060708090a0b0c"),
                               info: try Hex.decode("f0f1f2f3f4f5f6f7f8f9"), length: 42)
        XCTAssertEqual(Hex.encode(okm1), "3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865")
        let okm3 = Crypto.hkdf(ikm: ikm, salt: Data(), info: Data(), length: 42)
        XCTAssertEqual(Hex.encode(okm3), "8da4e775a563c18f715f802a063c5a31b8a11f5c5ee1879ec3454e5f3c738d2d9d201395faa4b61a96c8")
    }

    // MARK: Pairing

    func testPairingRoundTripAndEncoding() throws {
        let payload = try PairingPayload(
            gatewayId: "00ff3c9a12b4e5d6",
            gatewayName: "Note 10+ & co = 100% گوشی",
            gatewayStaticPublicKey: Data(repeating: 0xFB, count: 32),
            pairingSecret: PairingPayload.generateSecret()
        )
        let uri = payload.uri()
        XCTAssertTrue(uri.contains("n=Note%2010%2B%20%26%20co%20%3D%20100%25%20%DA%AF%D9%88%D8%B4%DB%8C"), uri)
        XCTAssertEqual(try PairingPayload.parse(uri), payload)
        XCTAssertThrowsError(try PairingPayload(gatewayId: "00FF3C9A12B4E5D6", gatewayName: "x", gatewayStaticPublicKey: Data(count: 32),
                                                pairingSecret: Data(count: 16))) {
            XCTAssertEqual($0 as? PairingError, .invalidParameter("id"))
        }
    }

    // MARK: Handshake and session

    private func pair() throws -> (client: SecureSession, gateway: SecureSession) {
        let clientStatic = X25519KeyPair.generate()
        let gatewayStatic = X25519KeyPair.generate()
        let secret = PairingPayload.generateSecret()
        let client = try ClientHandshake(clientStaticKey: clientStatic, gatewayStaticPublicKey: gatewayStatic.publicKey,
                                         auth: .pairing(secret: secret))
        let result = try GatewayHandshake(gatewayStaticKey: gatewayStatic)
            .respond(to: client.hello, pairingSecret: secret, isTrustedClient: { _ in false })
        return (try client.finish(response: result.response), result.session)
    }

    func testRandomHandshakePairThenReconnect() throws {
        let clientStatic = X25519KeyPair.generate()
        let gatewayStatic = X25519KeyPair.generate()
        let secret = PairingPayload.generateSecret()

        let c1 = try ClientHandshake(clientStaticKey: clientStatic, gatewayStaticPublicKey: gatewayStatic.publicKey,
                                     auth: .pairing(secret: secret))
        let r1 = try GatewayHandshake(gatewayStaticKey: gatewayStatic)
            .respond(to: c1.hello, pairingSecret: secret, isTrustedClient: { _ in false })
        XCTAssertEqual(r1.mode, .pair)
        let s1 = try c1.finish(response: r1.response)
        XCTAssertEqual(s1.handshakeHash, r1.session.handshakeHash)

        let trusted = r1.clientStaticPublicKey
        let c2 = try ClientHandshake(clientStaticKey: clientStatic, gatewayStaticPublicKey: gatewayStatic.publicKey, auth: .reconnect)
        let r2 = try GatewayHandshake(gatewayStaticKey: gatewayStatic)
            .respond(to: c2.hello, pairingSecret: nil, isTrustedClient: { $0 == trusted })
        let s2 = try c2.finish(response: r2.response)
        XCTAssertEqual(r2.mode, .reconnect)
        XCTAssertNotEqual(s2.clientToGatewayKey, s1.clientToGatewayKey, "fresh keys per connection")

        // A stranger with its own static key computes a valid reconnect mac but is not trusted.
        let stranger = try ClientHandshake(clientStaticKey: .generate(), gatewayStaticPublicKey: gatewayStatic.publicKey, auth: .reconnect)
        assertThrowsCode("unknownClient", "stranger") {
            try GatewayHandshake(gatewayStaticKey: gatewayStatic)
                .respond(to: stranger.hello, pairingSecret: nil, isTrustedClient: { $0 == trusted })
        }
        // Pair mode with no active secret.
        assertThrowsCode("pairingNotAllowed", "no secret") {
            try GatewayHandshake(gatewayStaticKey: gatewayStatic)
                .respond(to: c1.hello, pairingSecret: nil, isTrustedClient: { _ in true })
        }
    }

    func testSealOpenBothDirections() throws {
        let (client, gateway) = try pair()
        for i in 0..<5 {
            let m = Message.smsSend(SmsSend(requestId: Int64(i), address: "+1", body: "hi \(i)"))
            XCTAssertEqual(try gateway.openMessage(client.seal(m)), m)
            let r = Message.smsSendResult(SmsSendResult(requestId: Int64(i), ok: true))
            XCTAssertEqual(try client.openMessage(gateway.seal(r)), r)
        }
        // A client envelope does not open as a gateway envelope.
        let envelope = try client.seal(Data("x".utf8))
        assertThrowsCode("authenticationFailed", "wrong direction") { try client.open(envelope) }
    }

    func testReplayAndTamperThenValid() throws {
        let key = Data(repeating: 0x42, count: 32)
        let sealer = EnvelopeSealer(key: key, direction: .clientToGateway)
        let opener = EnvelopeOpener(key: key, direction: .clientToGateway)
        let e0 = try sealer.seal(Data("zero".utf8))
        let e1 = try sealer.seal(Data("one".utf8))
        XCTAssertEqual(try opener.open(e0), Data("zero".utf8))
        assertThrowsCode("replay", "same envelope twice") { try opener.open(e0) }

        var tampered = e1
        tampered[tampered.startIndex + 11] ^= 0x01
        assertThrowsCode("authenticationFailed", "tampered") { try opener.open(tampered) }
        XCTAssertEqual(try opener.open(e1), Data("one".utf8), "valid envelope at the same counter still opens")
        assertThrowsCode("replay", "older counter") { try opener.open(e0) }
    }

    func testPlaintextLimits() throws {
        let sealer = EnvelopeSealer(key: Data(count: 32), direction: .gatewayToClient)
        let max = Data(count: ProtocolConstants.maxPlaintext)
        let envelope = try sealer.seal(max)
        XCTAssertEqual(envelope.count, ProtocolConstants.maxFramePayload)
        XCTAssertNoThrow(try Framing.encode(envelope))
        assertThrowsCode("plaintextTooLarge", "too large") { try sealer.seal(max + Data([0])) }
    }

    func testCounterExhausted() throws {
        let key = Data(count: 32)
        let sealer = EnvelopeSealer(key: key, direction: .clientToGateway, nextCounter: UInt64.max)
        let last = try sealer.seal(Data([1]))
        assertThrowsCode("counterExhausted", "after max") { try sealer.seal(Data([2])) }
        let opener = EnvelopeOpener(key: key, direction: .clientToGateway)
        XCTAssertEqual(try opener.open(last), Data([1]))
    }

    func testSecondFinishIsInvalidState() throws {
        let clientStatic = X25519KeyPair.generate()
        let gatewayStatic = X25519KeyPair.generate()
        let secret = PairingPayload.generateSecret()
        let client = try ClientHandshake(clientStaticKey: clientStatic, gatewayStaticPublicKey: gatewayStatic.publicKey,
                                         auth: .pairing(secret: secret))
        let gateway = GatewayHandshake(gatewayStaticKey: gatewayStatic)
        let result = try gateway.respond(to: client.hello, pairingSecret: secret, isTrustedClient: { _ in false })
        _ = try client.finish(response: result.response)
        assertThrowsCode("invalidState", "second finish") { try client.finish(response: result.response) }
        assertThrowsCode("invalidState", "second respond") {
            try gateway.respond(to: client.hello, pairingSecret: secret, isTrustedClient: { _ in false })
        }
    }

    func testRejectHandling() throws {
        let client = try ClientHandshake(clientStaticKey: .generate(), gatewayStaticPublicKey: X25519KeyPair.generate().publicKey,
                                         auth: .reconnect)
        XCTAssertThrowsError(try client.finish(response: HandshakeReject.encode(.unknownClient))) {
            XCTAssertEqual($0 as? HandshakeError, .rejected(reason: 3))
        }
        XCTAssertEqual(HandshakeError.weakKey.rejectReason, .authenticationFailed)
        XCTAssertEqual(HandshakeError.invalidMode(9).rejectReason, .malformed)
        XCTAssertNil(HandshakeError.invalidState.rejectReason)
    }

    func testLowOrderGatewayKey() {
        assertThrowsCode("weakKey", "zero gateway key") {
            try ClientHandshake(clientStaticKey: .generate(), gatewayStaticPublicKey: Data(count: 32), auth: .reconnect)
        }
    }

    func testConcurrentSealAndOpen() throws {
        let (client, gateway) = try pair()
        let incoming = try (0..<200).map { try gateway.seal(Data("g\($0)".utf8)) }
        let group = DispatchGroup()
        nonisolated(unsafe) var sealed: [Data] = []
        nonisolated(unsafe) var opened: [Data] = []
        group.enter()
        DispatchQueue.global().async {
            sealed = (0..<200).compactMap { try? client.seal(Data("c\($0)".utf8)) }
            group.leave()
        }
        group.enter()
        DispatchQueue.global().async {
            opened = incoming.compactMap { try? client.open($0) }
            group.leave()
        }
        group.wait()
        XCTAssertEqual(sealed.count, 200)
        XCTAssertEqual(opened.count, 200)
        for (i, e) in sealed.enumerated() { XCTAssertEqual(try gateway.open(e), Data("c\(i)".utf8)) }
    }

    // MARK: Audio channel

    func testAudioRoundTripWithoutTouchingControlCounters() throws {
        let (clientSession, gatewaySession) = try pair()
        let client = AudioChannelCrypto(session: clientSession)
        let gateway = AudioChannelCrypto(session: gatewaySession)
        let start = Data([0x01, 0x00, 0x00, 0x3e, 0x80, 0x00, 0x14])
        let opus = Data((0..<80).map { UInt8($0) })
        let sent: [(AudioFrameKind, Data)] = [(.hello, Data()), (.start, start), (.opus, opus), (.stop, Data())]
        for (i, (kind, payload)) in sent.enumerated() {
            let frame = try client.seal(kind: kind, payload: payload)
            XCTAssertEqual(frame.count, AudioChannelCrypto.headerLength + payload.count + ProtocolConstants.tagLength)
            XCTAssertEqual(try gateway.open(frame), AudioFrame(kind: kind, seq: UInt64(i), payload: payload))
        }
        XCTAssertEqual(try client.open(gateway.seal(kind: .opus, payload: opus)), AudioFrame(kind: .opus, seq: 0, payload: opus))

        // A side cannot open its own frames, and the control channel still starts at counter 0.
        let own = try client.seal(kind: .opus, payload: opus)
        assertThrowsCode("authenticationFailed", "own frame") { try client.open(own) }
        XCTAssertEqual(try clientSession.seal(Message.ping)[2..<10], Data(count: 8))
        XCTAssertEqual(try gatewaySession.seal(Message.pong)[2..<10], Data(count: 8))
        XCTAssertEqual(try gatewaySession.openMessage(clientSession.seal(Message.ping)), .ping)
    }

    func testAudioSeqBelongsToTheSession() throws {
        let (clientSession, gatewaySession) = try pair()
        // First audio channel.
        let hello1 = try AudioChannelCrypto(session: clientSession).seal(kind: .hello, payload: Data())
        XCTAssertEqual(try AudioChannelCrypto(session: gatewaySession).open(hello1), AudioFrame(kind: .hello, seq: 0, payload: Data()))

        // The audio channel reopens: new instances, same session. The seq continues, so no nonce repeats,
        // a captured HELLO cannot bind the new channel, and a fresh HELLO can.
        let client2 = AudioChannelCrypto(session: clientSession)
        let gateway2 = AudioChannelCrypto(session: gatewaySession)
        assertThrowsCode("replay", "captured hello") { try gateway2.open(hello1) }
        let hello2 = try client2.seal(kind: .hello, payload: Data())
        XCTAssertEqual(hello2[2..<10], Data([0, 0, 0, 0, 0, 0, 0, 1]))
        XCTAssertEqual(try gateway2.open(hello2), AudioFrame(kind: .hello, seq: 1, payload: Data()))
        let down = try gateway2.seal(kind: .opus, payload: Data("x".utf8))
        XCTAssertEqual(try client2.open(down), AudioFrame(kind: .opus, seq: 0, payload: Data("x".utf8)))

        // Instances built from raw keys own their state and start at 0.
        let keys = AudioChannelCrypto.deriveKeys(clientToGatewayKey: clientSession.clientToGatewayKey,
                                                 gatewayToClientKey: clientSession.gatewayToClientKey,
                                                 handshakeHash: clientSession.handshakeHash)
        let raw = AudioChannelCrypto(role: .client, audioClientToGatewayKey: keys.clientToGateway,
                                     audioGatewayToClientKey: keys.gatewayToClient)
        XCTAssertEqual(try raw.seal(kind: .hello, payload: Data()), hello1)
    }

    func testAudioHelloForAnotherSessionChangesNothing() throws {
        let a = try pair()
        let b = try pair()
        let helloA = try AudioChannelCrypto(session: a.client).seal(kind: .hello, payload: Data())
        // The gateway tries each live session in turn, as AudioRelay.bind does.
        assertThrowsCode("authenticationFailed", "other session") { try AudioChannelCrypto(session: b.gateway).open(helloA) }
        XCTAssertEqual(try AudioChannelCrypto(session: a.gateway).open(helloA), AudioFrame(kind: .hello, seq: 0, payload: Data()))
        // The failed attempt did not move session B's last seq: B's own seq 0 still opens.
        let helloB = try AudioChannelCrypto(session: b.client).seal(kind: .hello, payload: Data())
        XCTAssertEqual(try AudioChannelCrypto(session: b.gateway).open(helloB), AudioFrame(kind: .hello, seq: 0, payload: Data()))
    }

    func testAudioLimitsAndExhaustion() throws {
        let (clientSession, gatewaySession) = try pair()
        let client = AudioChannelCrypto(session: clientSession)
        let frame = try client.seal(kind: .opus, payload: Data(count: AudioChannelCrypto.maxPayload))
        XCTAssertEqual(frame.count, ProtocolConstants.maxFramePayload)
        XCTAssertNoThrow(try Framing.encode(frame))
        assertThrowsCode("plaintextTooLarge", "too large") {
            try client.seal(kind: .opus, payload: Data(count: AudioChannelCrypto.maxPayload + 1))
        }
        XCTAssertEqual(try AudioChannelCrypto(session: gatewaySession).open(frame).kind, .opus)

        let key = Data(repeating: 7, count: 32)
        let sealer = AudioChannelCrypto(role: .client, audioClientToGatewayKey: key, audioGatewayToClientKey: key,
                                        nextSeq: UInt64.max - 1)
        let opener = AudioChannelCrypto(role: .gateway, audioClientToGatewayKey: key, audioGatewayToClientKey: key)
        XCTAssertEqual(try opener.open(sealer.seal(kind: .opus, payload: Data())).seq, UInt64.max - 1)
        let last = try sealer.seal(kind: .stop, payload: Data())
        XCTAssertEqual(last[2..<10], Data(repeating: 0xff, count: 8))
        XCTAssertEqual(try opener.open(last).seq, UInt64.max)
        assertThrowsCode("counterExhausted", "after max") { try sealer.seal(kind: .opus, payload: Data()) }
        XCTAssertNil(AudioFrameKind(rawValue: 0))
        XCTAssertEqual(AudioFrameKind(rawValue: 4), .hello)
    }

    func testAudioConcurrentSealAndOpen() throws {
        let (clientSession, gatewaySession) = try pair()
        let client = AudioChannelCrypto(session: clientSession)
        let gateway = AudioChannelCrypto(session: gatewaySession)
        let incoming = try (0..<500).map { try gateway.seal(kind: .opus, payload: Data("g\($0)".utf8)) }
        let group = DispatchGroup()
        nonisolated(unsafe) var sealed: [Data] = []
        nonisolated(unsafe) var opened: [AudioFrame] = []
        group.enter()
        DispatchQueue.global().async {
            sealed = (0..<500).compactMap { try? client.seal(kind: .opus, payload: Data("c\($0)".utf8)) }
            group.leave()
        }
        group.enter()
        DispatchQueue.global().async {
            opened = incoming.compactMap { try? client.open($0) }
            group.leave()
        }
        group.wait()
        XCTAssertEqual(sealed.count, 500)
        XCTAssertEqual(opened.map(\.seq), (0..<500).map { UInt64($0) })
        for (i, f) in sealed.enumerated() {
            XCTAssertEqual(try gateway.open(f), AudioFrame(kind: .opus, seq: UInt64(i), payload: Data("c\(i)".utf8)))
        }
    }
}
