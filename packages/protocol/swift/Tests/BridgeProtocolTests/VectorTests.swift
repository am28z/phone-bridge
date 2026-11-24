import Foundation
import XCTest
@testable import BridgeProtocol

/// Checks the Swift implementation against the shared `vectors/vectors.json`.
final class VectorTests: XCTestCase {
    private var v: J!

    override func setUpWithError() throws {
        v = try Vectors.load()
    }

    // MARK: - Primitives

    func testVarint() throws {
        for c in try v["primitives"]["varint"].array() {
            let value = try c["value"].uint64()
            let hex = try c["hex"].data()
            XCTAssertEqual(Data(Varint.encode(value)), hex, c.path)
            var index = 0
            XCTAssertEqual(try Varint.decode([UInt8](hex), at: &index), value, c.path)
            XCTAssertEqual(index, hex.count, c.path)
        }
    }

    func testInt64Varint() throws {
        for c in try v["primitives"]["int64"].array() {
            guard let value = Int64(try c["value"].string()) else { throw VectorError("\(c.path): bad value") }
            let hex = try c["hex"].data()
            XCTAssertEqual(Data(Varint.encode(UInt64(bitPattern: value))), hex, c.path)
            var index = 0
            XCTAssertEqual(Int64(bitPattern: try Varint.decode([UInt8](hex), at: &index)), value, c.path)
        }
    }

    func testInvalidVarint() throws {
        for c in try v["primitives"]["invalidVarint"].array() {
            let bytes = [UInt8](try c["hex"].data())
            assertThrowsCode(try c["error"].string(), "\(c.path) \(try c["name"].string())") {
                var index = 0
                return try Varint.decode(bytes, at: &index)
            }
        }
    }

    func testX25519() throws {
        for c in try v["primitives"]["x25519"].array() {
            let pair = try X25519KeyPair(privateKey: c["privateKey"].data())
            XCTAssertEqual(pair.publicKey, try c["publicKey"].data(), c.path)
            let shared = try Crypto.dh(privateKey: pair.privateKey, publicKey: c["peerPublicKey"].data())
            XCTAssertEqual(shared, try c["sharedSecret"].data(), c.path)
        }
    }

    func testHkdf() throws {
        for c in try v["primitives"]["hkdf"].array() {
            let okm = Crypto.hkdf(
                ikm: try c["ikm"].data(),
                salt: try c["salt"].data(),
                info: try c["info"].data(),
                length: try c["length"].int()
            )
            let name = try c["name"].string()
            XCTAssertEqual(okm, try c["okm"].data(), "\(c.path) \(name)")
        }
    }

    // MARK: - Framing

    func testFraming() throws {
        let framing = v["framing"]
        XCTAssertEqual(try framing["maxPayloadLength"].int(), ProtocolConstants.maxFramePayload)

        for c in try framing["valid"].array() {
            let payload = try c["payload"].data()
            let frame = try c["frame"].data()
            XCTAssertEqual(try Framing.encode(payload), frame, c.path)
            XCTAssertEqual(try FrameReader().feed(frame), [payload], c.path)
        }

        let reader = FrameReader()
        var frames: [Data] = []
        for chunk in try framing["stream"]["chunks"].array() {
            frames += try reader.feed(chunk.data())
        }
        XCTAssertEqual(frames, try framing["stream"]["frames"].array().map { try $0.data() })
        XCTAssertEqual(reader.bufferedByteCount, 0)

        for c in try framing["invalid"].array() {
            let stream = try c["stream"].data()
            let code = try c["error"].string()
            assertThrowsCode(code, c.path) { try FrameReader().feed(stream) }
            // Byte by byte must fail the same way.
            assertThrowsCode(code, "\(c.path) bytewise") {
                let r = FrameReader()
                for b in stream { _ = try r.feed(Data([b])) }
            }
        }
    }

    // MARK: - Pairing

    func testPairing() throws {
        let pairing = v["pairing"]
        for c in try pairing["valid"].array() {
            let payload = try PairingPayload(
                gatewayId: c["gatewayId"].string(),
                gatewayName: c["gatewayName"].string(),
                gatewayStaticPublicKey: c["gatewayStaticPublicKey"].data(),
                pairingSecret: c["pairingSecret"].data()
            )
            let uri = try c["uri"].string()
            XCTAssertEqual(payload.uri(), uri, c.path)
            XCTAssertEqual(try PairingPayload.parse(uri), payload, c.path)
            XCTAssertEqual(try PairingPayload.parse(uri).gatewayName.utf8.elementsEqual(payload.gatewayName.utf8), true, c.path)
        }
        for c in try pairing["parseOnly"].array() {
            let parsed = try PairingPayload.parse(c["uri"].string())
            XCTAssertEqual(parsed.gatewayId, try c["gatewayId"].string(), c.path)
            XCTAssertTrue(parsed.gatewayName.utf8.elementsEqual(try c["gatewayName"].string().utf8), c.path)
            XCTAssertEqual(parsed.gatewayStaticPublicKey, try c["gatewayStaticPublicKey"].data(), c.path)
            XCTAssertEqual(parsed.pairingSecret, try c["pairingSecret"].data(), c.path)
            XCTAssertEqual(parsed.uri(), try c["canonicalUri"].string(), c.path)
        }
        for c in try pairing["invalid"].array() {
            let uri = try c["uri"].string()
            assertThrowsCode(try c["error"].string(), "\(c.path) \(try c["name"].string())") {
                try PairingPayload.parse(uri)
            }
        }
    }

    // MARK: - Handshake

    private func auth(_ c: J) throws -> ClientAuth {
        switch try c["mode"].string() {
        case "pair": return .pairing(secret: try c["pairingSecret"].data())
        case "reconnect": return .reconnect
        case let other: throw VectorError("\(c.path): bad mode \(other)")
        }
    }

    func testHandshakeSessions() throws {
        let sessions = try v["handshake"]["sessions"].array()
        XCTAssertFalse(sessions.isEmpty)
        for c in sessions {
            let name = try c["name"].string()
            let clientStatic = try X25519KeyPair(privateKey: c["clientStaticPrivateKey"].data())
            let clientEphemeral = try X25519KeyPair(privateKey: c["clientEphemeralPrivateKey"].data())
            let gatewayStatic = try X25519KeyPair(privateKey: c["gatewayStaticPrivateKey"].data())
            let gatewayEphemeral = try X25519KeyPair(privateKey: c["gatewayEphemeralPrivateKey"].data())

            XCTAssertEqual(clientStatic.publicKey, try c["clientStaticPublicKey"].data(), name)
            XCTAssertEqual(clientEphemeral.publicKey, try c["clientEphemeralPublicKey"].data(), name)
            XCTAssertEqual(gatewayStatic.publicKey, try c["gatewayStaticPublicKey"].data(), name)
            XCTAssertEqual(gatewayEphemeral.publicKey, try c["gatewayEphemeralPublicKey"].data(), name)

            XCTAssertEqual(try Crypto.dh(privateKey: clientStatic.privateKey, publicKey: gatewayStatic.publicKey), try c["ss"].data(), name)
            XCTAssertEqual(try Crypto.dh(privateKey: clientEphemeral.privateKey, publicKey: gatewayEphemeral.publicKey), try c["ee"].data(), name)

            let client = try ClientHandshake(
                clientStaticKey: clientStatic,
                gatewayStaticPublicKey: gatewayStatic.publicKey,
                auth: try auth(c),
                ephemeralKey: clientEphemeral
            )
            XCTAssertEqual(client.hello, try c["hello"].data(), "\(name) hello")

            let mode = try c["mode"].string()
            let gateway = GatewayHandshake(gatewayStaticKey: gatewayStatic, ephemeralKey: gatewayEphemeral)
            let result = try gateway.respond(
                to: try c["hello"].data(),
                pairingSecret: mode == "pair" ? try c["pairingSecret"].data() : nil,
                isTrustedClient: { $0 == clientStatic.publicKey }
            )
            XCTAssertEqual(result.response, try c["helloAck"].data(), "\(name) helloAck")
            XCTAssertEqual(result.clientStaticPublicKey, clientStatic.publicKey, name)
            XCTAssertEqual(result.mode, mode == "pair" ? .pair : .reconnect, name)

            let clientSession = try client.finish(response: try c["helloAck"].data())
            for session in [clientSession, result.session] {
                XCTAssertEqual(session.handshakeHash, try c["handshakeHash"].data(), "\(name) hash")
                XCTAssertEqual(session.clientToGatewayKey, try c["clientToGatewayKey"].data(), "\(name) c2g")
                XCTAssertEqual(session.gatewayToClientKey, try c["gatewayToClientKey"].data(), "\(name) g2c")
            }
            XCTAssertEqual(clientSession.peerStaticPublicKey, gatewayStatic.publicKey)
            XCTAssertEqual(result.session.peerStaticPublicKey, clientStatic.publicKey)

            // The two sessions talk to each other.
            let ping = try clientSession.seal(Message.ping)
            XCTAssertEqual(try result.session.openMessage(ping), .ping)
            let pong = try result.session.seal(Message.pong)
            XCTAssertEqual(try clientSession.openMessage(pong), .pong)
        }
    }

    func testHandshakeGatewayFailures() throws {
        let cases = try v["handshake"]["gatewayFailures"].array()
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let name = try c["name"].string()
            let gateway = GatewayHandshake(
                gatewayStaticKey: try X25519KeyPair(privateKey: c["gatewayStaticPrivateKey"].data()),
                ephemeralKey: try X25519KeyPair(privateKey: c["gatewayEphemeralPrivateKey"].data())
            )
            let secret = try c["pairingSecret"].optionalData()
            let trusted = try MessageMapper.list(c["trustedClientKeys"]).map { try $0.data() }
            let hello = try c["hello"].data()
            assertThrowsCode(try c["error"].string(), name) {
                try gateway.respond(to: hello, pairingSecret: secret, isTrustedClient: { trusted.contains($0) })
            }
        }
    }

    func testHandshakeClientFailures() throws {
        let cases = try v["handshake"]["clientFailures"].array()
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let name = try c["name"].string()
            let expected = try c["error"].string()
            do {
                let client = try ClientHandshake(
                    clientStaticKey: try X25519KeyPair(privateKey: c["clientStaticPrivateKey"].data()),
                    gatewayStaticPublicKey: try c["gatewayStaticPublicKey"].data(),
                    auth: try auth(c),
                    ephemeralKey: try X25519KeyPair(privateKey: c["clientEphemeralPrivateKey"].data())
                )
                _ = try client.finish(response: try c["response"].data())
                XCTFail("\(name): expected \(expected), got success")
            } catch let error as VectorError {
                throw error
            } catch {
                XCTAssertEqual(errorCode(error), expected, name)
                if expected == "rejected" {
                    let reason = UInt8(try c["rejectReason"].int())
                    XCTAssertEqual(error as? HandshakeError, .rejected(reason: reason), name)
                }
            }
        }
    }

    // MARK: - Envelopes

    private func direction(_ j: J) throws -> Direction {
        switch try j.string() {
        case "clientToGateway": return .clientToGateway
        case "gatewayToClient": return .gatewayToClient
        case let other: throw VectorError("\(j.path): bad direction \(other)")
        }
    }

    func testEnvelopes() throws {
        for c in try v["envelopes"]["valid"].array() {
            let name = try c["name"].string()
            let key = try c["key"].data()
            let dir = try direction(c["direction"])
            let sealer = EnvelopeSealer(key: key, direction: dir, nextCounter: try c["counter"].uint64())
            let flags = UInt8(try c["flags"].int())
            let plaintext = try c["plaintext"].data()
            let envelope = try c["envelope"].data()
            XCTAssertEqual(try sealer.seal(plaintext, flags: flags), envelope, name)
            XCTAssertEqual(try EnvelopeOpener(key: key, direction: dir).open(envelope), plaintext, name)
        }
    }

    func testEnvelopeSequences() throws {
        for c in try v["envelopes"]["sequences"].array() {
            let name = try c["name"].string()
            let opener = EnvelopeOpener(key: try c["key"].data(), direction: try direction(c["direction"]))
            for (i, step) in try c["steps"].array().enumerated() {
                let envelope = try step["envelope"].data()
                if step.has("error") {
                    assertThrowsCode(try step["error"].string(), "\(name) step \(i)") { try opener.open(envelope) }
                } else {
                    XCTAssertEqual(try opener.open(envelope), try step["plaintext"].data(), "\(name) step \(i)")
                }
            }
        }
    }

    // MARK: - Messages

    func testMessagesValid() throws {
        for c in try v["messages"]["valid"].array() {
            let name = try c["name"].string()
            let built = try MessageMapper.message(c["message"])
            let hex = try c["hex"].data()
            XCTAssertEqual(Hex.encode(built.encode()), Hex.encode(hex), "\(name) encode")
            XCTAssertEqual(try Message.decode(hex), built, "\(name) decode")
            // Decoding from a slice whose indices do not start at 0.
            let padded = Data([0xEE]) + hex
            XCTAssertEqual(try Message.decode(padded[1...]), built, "\(name) slice decode")
        }
    }

    func testMessagesDecodeOnly() throws {
        for c in try v["messages"]["decodeOnly"].array() {
            let name = try c["name"].string()
            let built = try MessageMapper.message(c["message"])
            XCTAssertEqual(try Message.decode(c["hex"].data()), built, "\(name) decode")
            XCTAssertEqual(Hex.encode(built.encode()), Hex.encode(try c["canonicalHex"].data()), "\(name) canonical")
        }
    }

    func testMessagesInvalid() throws {
        for c in try v["messages"]["invalid"].array() {
            let hex = try c["hex"].data()
            assertThrowsCode(try c["error"].string(), try c["name"].string()) { try Message.decode(hex) }
        }
    }

    func testEveryMessageTypeHasAVector() throws {
        var seen = Set<UInt16>()
        for c in try v["messages"]["valid"].array() {
            let built = try MessageMapper.message(c["message"])
            if built.type != nil { seen.insert(built.typeCode) }
        }
        for type in MessageType.allCases {
            XCTAssertTrue(seen.contains(type.rawValue), "no messages.valid vector for \(type)")
        }
    }
}
