# Phone Bridge wire protocol, version 1

This document defines every byte that the gateway (the Android phone with the SIM) and the client (the iPhone) exchange over the BLE L2CAP control channel and the audio channel. It is the single source of truth. The Swift implementation in `swift/` and the Kotlin implementation in `kotlin/` follow it, and `vectors/vectors.json` pins it down with fixed inputs and expected outputs. When an implementation disagrees with this document, the implementation is wrong.

The key words MUST, MUST NOT, SHOULD, and MAY are used as in RFC 2119.

## Layers

The protocol has five layers. Each one sits inside the one above it in this list.

1. **Byte stream.** One L2CAP connection-oriented channel. It is reliable and ordered.
2. **Frames.** The stream carries length-prefixed frames.
3. **Handshake.** The first two frames of a connection are plaintext handshake messages. They authenticate both sides and derive the session keys.
4. **Envelopes.** Every later frame is one envelope: a small header and an AES-256-GCM ciphertext.
5. **Messages.** Each envelope's plaintext is one message: a 2-byte type and a TLV body.

Call audio uses a second L2CAP channel with the same framing. Its frames have their own format, keys, and sequence numbers. See [Audio channel](#audio-channel).

## Bluetooth transport

The gateway is a BLE peripheral and the client is the central. The gateway advertises one GATT service and listens on two L2CAP connection-oriented channels. Both channels are opened without link-layer pairing, because every payload is already encrypted end to end.

| UUID | Item | Use |
|---|---|---|
| `6B9E0001-5F3A-4D8C-9E21-7A4C2F1B3D50` | Service | Advertised. The client scans for it, also in the background. |
| `6B9E0002-5F3A-4D8C-9E21-7A4C2F1B3D50` | Control PSM, read | `u16` PSM of the control channel. |
| `6B9E0003-5F3A-4D8C-9E21-7A4C2F1B3D50` | Gateway ID, read | The 8 raw `id` bytes from the pairing URI. |
| `6B9E0004-5F3A-4D8C-9E21-7A4C2F1B3D50` | Wake, notify | One counter byte. The gateway notifies it after it queues a call or an SMS on the control channel. |
| `6B9E0005-5F3A-4D8C-9E21-7A4C2F1B3D50` | Audio PSM, read | `u16` PSM of the audio channel. Absent on a gateway without call audio. |

The client connects, reads the gateway ID and disconnects if it is not the paired gateway. It then subscribes to the wake characteristic, opens the control channel, and runs the handshake. It opens the audio channel after the handshake.

A client that has read the PSMs from the paired gateway before MAY open the control channel as soon as it connects, while it reads the gateway ID. This saves the time that GATT discovery takes after a link drop. The gateway ID is not a secret and proves nothing. It only spares the client a handshake with someone else's gateway. The handshake is what authenticates the gateway. If the remembered PSM is no longer valid, the open fails and the client reads the current PSM.

The gateway's advertising address changes over time: the Note 10+ (Android 12) picks a new one about every 15 minutes. A client cannot recognise the gateway by its address, or by an identifier that the client's platform derives from the address. It scans for the service UUID again.

The wake characteristic exists because iOS wakes a suspended app for a GATT notification but not for data on an L2CAP channel. The byte carries no meaning. A client that is woken reads the control channel as usual.

## Conventions

- All multi-byte integers in fixed layouts are big-endian.
- `||` is byte concatenation.
- Hex in this document and in the vectors is lowercase. Parsers of the vector file accept either case.
- Strings are UTF-8. Text constants (such as `phonebridge-v1`) are ASCII with no terminator.
- `u8`, `u16`, `u32`, and `u64` are unsigned fixed-width integers.

## Framing

A frame is a `u32` payload length followed by that many payload bytes.

| Offset | Size | Field |
|---|---|---|
| 0 | 4 | `length`, `u32` big-endian |
| 4 | `length` | payload |

- `MAX_FRAME_PAYLOAD` is 262144 bytes (256 KiB).
- A length of 0 is invalid (`emptyPayload`). No valid payload is empty.
- A length above `MAX_FRAME_PAYLOAD` is invalid (`payloadTooLarge`). The reader reports it as soon as the 4 length bytes arrive. It does not wait for the payload.
- If one chunk completes some frames and then reaches an invalid length, the reader fails on that call and does not return the earlier frames.
- After a framing error, the stream is unusable. The reader keeps failing, and the owner MUST close the channel.

Both implementations provide an incremental reader. The caller feeds it chunks of any size, including chunks that split the length field. Each call returns the frames that became complete, in order.

## Pairing URI

The gateway shows the pairing URI as a QR code. The client scans it once, then stores the gateway's static public key.

```
phonebridge://pair?v=1&id=<gatewayId>&n=<name>&k=<publicKey>&s=<secret>
```

| Parameter | Meaning | Rule |
|---|---|---|
| `v` | URI version | Exactly `1`. |
| `id` | Gateway ID | Exactly 16 characters from `0-9 a-f`: 8 bytes in lowercase hex. |
| `n` | Gateway display name | Percent-encoded UTF-8. 1 to 128 bytes after decoding. |
| `k` | Gateway static X25519 public key | 32 bytes, base64url without padding (exactly 43 characters). |
| `s` | Pairing secret | 16 random bytes, base64url without padding (exactly 22 characters). |

The gateway serves the same 8 `id` bytes, raw, on a GATT characteristic. The client reads them to find its own gateway before it starts the handshake.

### Encoding

1. Write the prefix `phonebridge://pair?`.
2. Write the parameters in the order `v`, `id`, `n`, `k`, `s`, as `key=value`, joined by `&`.
3. Write `id` as is. Its alphabet needs no escaping.
4. Percent-encode `n`: take its UTF-8 bytes. Write each byte in `A-Z a-z 0-9 - . _ ~` as that character. Write every other byte as `%` and two uppercase hex digits. A space becomes `%20` and `+` becomes `%2B`.
5. Write `k` and `s` in base64url (RFC 4648 section 5) without `=` padding.

The encoder MUST refuse values that break the rules in the table (`invalidParameter`).

### Parsing

The parser applies these steps in order and stops at the first error.

1. The string MUST start with exactly `phonebridge://pair?`, in lowercase. Otherwise, fail with `invalidUri`.
2. The string MUST NOT contain `#`. Otherwise, fail with `invalidUri`.
3. Split the rest on `&`. Each part MUST contain `=` and MUST have a non-empty key before the first `=`. Otherwise, fail with `invalidUri`. The key is the text before the first `=`, and the raw value is the text after it.
4. Ignore parts whose key is not `v`, `id`, `n`, `k`, or `s`. If a known key appears twice, fail with `duplicateParameter`.
5. Check `v`. If it is missing, fail with `missingParameter`. If its raw value is not exactly `1`, fail with `unsupportedVersion`.
6. Check `id`, `n`, `k`, and `s`, in that order. If one is missing, fail with `missingParameter`. If one breaks its rule, fail with `invalidParameter`.

Only `n` is percent-decoded. The parser checks `id`, `k`, and `s` exactly as written, so an escape in one of them makes it invalid.

Percent-decoding of `n`: read the raw value left to right. `%` followed by two hex digits (either case) is one byte. `%` followed by anything else is an error. Every other character contributes its own UTF-8 bytes, so `+` stays `+`. The resulting bytes MUST be valid UTF-8.

Base64url values MUST use only `A-Z a-z 0-9 - _`, MUST have the exact length in the table, and MUST be canonical: decoding then encoding again gives the same text. A value with nonzero unused trailing bits fails that check.

### Pairing secret lifetime

The gateway generates a new secret each time it shows the QR code. It keeps the secret only while the pairing screen is open, and drops it after one successful pairing. A secret that leaks after pairing is therefore useless.

## Keys and primitives

| Primitive | Definition |
|---|---|
| X25519 | RFC 7748. Private keys are 32 random bytes. Public keys and shared secrets are 32 bytes. |
| SHA-256 | FIPS 180-4. |
| HMAC | HMAC-SHA256, RFC 2104. |
| HKDF | HKDF-SHA256, RFC 5869. An empty salt means 32 zero bytes. |
| AEAD | AES-256-GCM with a 12-byte nonce and a 16-byte tag. |

`DH(priv, pub)` is X25519. Both sides MUST check every DH output. If the output is 32 zero bytes, the peer sent a low-order point, and the handshake fails with `weakKey`. Implementations MUST make this check themselves rather than rely on the crypto library.

Both sides MUST compare macs in constant time.

Each side has a long-lived **static** key pair. The gateway creates its pair once and puts the public key in the pairing URI. The client creates its pair once and sends the public key in its first `Hello`. Each connection also uses a fresh **ephemeral** key pair on each side.

## Handshake

The handshake is two plaintext frames: the client sends `Hello`, and the gateway answers with `HelloAck` or `HandshakeReject`. After a `HelloAck`, both sides hold the same two session keys, and every later frame is an envelope.

### Modes

| Mode | Value | When | Hello mac key |
|---|---|---|---|
| `pair` | `0x01` | First pairing, from a scanned QR code | The 16-byte pairing secret |
| `reconnect` | `0x02` | Every later connection | `HKDF(ss, empty salt, "phonebridge-v1 hello mac", 32)` |

### Hello (client to gateway, 99 bytes)

| Offset | Size | Field |
|---|---|---|
| 0 | 1 | `kind` = `0x10` |
| 1 | 1 | `version` = `0x01` |
| 2 | 1 | `mode` |
| 3 | 32 | `clientStaticPub` (`Cs`) |
| 35 | 32 | `clientEphemeralPub` (`Ce`) |
| 67 | 32 | `mac` |

### HelloAck (gateway to client, 66 bytes)

| Offset | Size | Field |
|---|---|---|
| 0 | 1 | `kind` = `0x11` |
| 1 | 1 | `version` = `0x01` |
| 2 | 32 | `gatewayEphemeralPub` (`Ge`) |
| 34 | 32 | `mac` |

### HandshakeReject (gateway to client, 3 bytes)

| Offset | Size | Field |
|---|---|---|
| 0 | 1 | `kind` = `0x12` |
| 1 | 1 | `version`: the highest protocol version the gateway speaks |
| 2 | 1 | `reason` |

| Reason | Value | Gateway error that causes it |
|---|---|---|
| `unsupportedVersion` | `0x01` | `unsupportedVersion` |
| `authenticationFailed` | `0x02` | `authenticationFailed`, `weakKey` |
| `unknownClient` | `0x03` | `unknownClient` |
| `pairingNotAllowed` | `0x04` | `pairingNotAllowed` |
| `malformed` | `0x05` | `malformed`, `invalidMode` |

The gateway SHOULD send a `HandshakeReject` before it closes the channel, so the client can tell the user what to do: update the app, scan the QR code again, or open the pairing screen. A reject is not authenticated. An attacker in radio range can forge one, but that attacker can also jam the link, so this costs nothing.

### Derivations

`Gs` is the gateway static public key, `S` is the pairing secret, and `P` is the 14-byte text `phonebridge-v1`.

```
ss  = DH(clientStaticPriv, Gs)     = DH(gatewayStaticPriv, Cs)
ee  = DH(clientEphemeralPriv, Ge)  = DH(gatewayEphemeralPriv, Ce)

T1  = P || Gs || Hello[0..<67]                  # Hello without its mac
Hello.mac = HMAC(helloMacKey, T1)               # key from the mode table

ackMacKey = HKDF(ss, empty salt, "phonebridge-v1 ack mac", 32)
T2  = P || Gs || Hello || HelloAck[0..<34]      # full Hello, HelloAck without its mac
HelloAck.mac = HMAC(ackMacKey, T2)

T   = P || Gs || Hello || HelloAck              # 211 bytes
handshakeHash = SHA-256(T)

ikm = ee || ss                                  # 64 bytes
clientToGatewayKey = HKDF(ikm, handshakeHash, "phonebridge-v1 c2g key", 32)
gatewayToClientKey = HKDF(ikm, handshakeHash, "phonebridge-v1 g2c key", 32)
```

`HKDF(ikm, salt, info, length)` is extract-then-expand from RFC 5869. The `info` strings are ASCII.

### Client steps

1. Generate a fresh ephemeral key pair.
2. Compute `ss`. If it is all zeros, fail with `weakKey`. Both implementations do steps 1 to 3 when the client handshake object is created, so a bad gateway key fails there.
3. Build `Hello` with the mode's mac key and send it as one frame.
4. Read one frame and process it:
   1. If it is empty, or its first byte is not `0x11` or `0x12`, fail with `malformed`.
   2. If the first byte is `0x12` and the length is not 3, fail with `malformed`. If the first byte is `0x12` and the length is 3, fail with `rejected`, carrying the reason byte.
   3. If `version` is not `0x01`, fail with `unsupportedVersion`.
   4. If the length is not 66, fail with `malformed`.
   5. Verify `HelloAck.mac`. On mismatch, fail with `authenticationFailed`.
   6. Compute `ee`. If it is all zeros, fail with `weakKey`.
   7. Derive the session keys.
5. Send the first envelope right away. Send a `Ping` if there is nothing else to send.

A client handshake object runs once. Asking it to finish a second time is an error (`invalidState`), even when the first attempt failed, because a second session with the same keys would reuse nonces. A gateway handshake object is single use in the same way.

The handshake uses the pairing secret it is given as the HMAC key, whatever its length. The pairing URI code checks the 16-byte rule.

### Gateway steps

The gateway processes a `Hello` in this order and stops at the first error.

1. If the payload is shorter than 2 bytes, or `kind` is not `0x10`, fail with `malformed`.
2. If `version` is not `0x01`, fail with `unsupportedVersion`.
3. If the length is not 99, fail with `malformed`.
4. If `mode` is not `0x01` or `0x02`, fail with `invalidMode`.
5. In `pair` mode:
   1. If no pairing secret is active (the pairing screen is closed), fail with `pairingNotAllowed`.
   2. Verify `Hello.mac` with the secret as key. On mismatch, fail with `authenticationFailed`.
   3. Compute `ss`. If it is all zeros, fail with `weakKey`.
6. In `reconnect` mode:
   1. If `Cs` is not one of the gateway's stored client keys, fail with `unknownClient`.
   2. Compute `ss`. If it is all zeros, fail with `weakKey`.
   3. Verify `Hello.mac`. On mismatch, fail with `authenticationFailed`.
7. Generate a fresh ephemeral key pair. Compute `ee`. If it is all zeros, fail with `weakKey`.
8. Build `HelloAck`, derive the session keys, and send `HelloAck` as one frame.
9. After a `pair` handshake, store `Cs` as a paired client and drop the pairing secret.

The `unknownClient` check in reconnect mode is what makes reconnect safe. Anyone who knows `Gs` can compute a valid reconnect mac for a static key of their own, so the mac alone proves nothing. The gateway MUST check `Cs` against its stored keys. Both implementations take the stored-key check and the pairing secret as required inputs, so the app cannot skip them.

The gateway treats the client as authenticated only after it opens the first envelope from that client. The gateway sends no envelope before that point.

### What the handshake guarantees

- **Fresh keys per connection.** Both ephemeral keys feed `ikm`, so each connection gets new session keys.
- **Forward secrecy.** If a static private key leaks later, recorded sessions stay secret, because their keys also depend on `ee`, which both sides discard.
- **Gateway authentication.** Only the holder of the gateway static private key can compute `ackMacKey`. The client already knows `Gs` from the QR code.
- **Client authentication.** In `pair` mode the mac proves that the client scanned the QR code. In `reconnect` mode the gateway checks the stored key. In both modes, only the holder of the client static private key can compute `ss`, so only that holder can open the gateway's envelopes or produce valid ones.
- **Replayed `Hello`.** A replayed `Hello` passes the mac check, but the replaying party cannot compute `ee` or `ss`, so its first envelope fails. That is why the gateway waits for the first envelope.

## Encrypted envelope

Every frame after the handshake is one envelope.

| Offset | Size | Field |
|---|---|---|
| 0 | 1 | `version` = `0x01` |
| 1 | 1 | `flags` |
| 2 | 8 | `counter`, `u64` big-endian |
| 10 | n | ciphertext (same length as the plaintext) |
| 10 + n | 16 | GCM tag |

- The key is `clientToGatewayKey` for envelopes the client sends and `gatewayToClientKey` for envelopes the gateway sends.
- The nonce is 12 bytes: a 4-byte direction constant, then the 8-byte counter. The constant is `00000001` from client to gateway and `00000002` from gateway to client.
- The additional authenticated data is the 10-byte header.
- `MAX_PLAINTEXT` is `MAX_FRAME_PAYLOAD − 26` = 262118 bytes. The sender MUST refuse a larger plaintext (`plaintextTooLarge`).
- Version 1 defines no flags. Senders MUST set `flags` to 0.

### Sending

Each direction has its own counter. The first envelope uses counter 0, and each later envelope adds 1. After the sender has used counter 2^64 − 1, it MUST refuse to seal (`counterExhausted`).

### Receiving

The receiver keeps the last counter it accepted, starting with none. It processes each envelope in this order:

1. If the envelope is shorter than 26 bytes, fail with `truncated`.
2. If `version` is not `0x01`, fail with `unsupportedVersion`.
3. If a last counter exists and `counter` is not greater than it (unsigned comparison), fail with `replay`.
4. Decrypt and verify the tag. If the tag does not verify, fail with `authenticationFailed`.
5. Record `counter` as the last accepted counter.
6. If `flags` is not 0, fail with `unsupportedFlags`.

Counters must strictly increase but may skip values. The receiver updates its state only after the tag verifies, so a forged envelope cannot move the counter forward. Any receive error SHOULD end the session.

## Message encoding

A message is a `u16` type followed by a TLV body.

```
message = type (u16 big-endian) || body
body    = field*
field   = tag (u8) || length (varint) || value (length bytes)
```

### Varint

A varint is unsigned LEB128: 7 bits per byte, least significant group first, high bit set on every byte except the last. It holds values from 0 to 2^64 − 1 in 1 to 10 bytes.

Decoders reject:

- input that ends inside a varint (`truncated`). This includes an integer value whose bytes end inside its varint,
- a varint longer than 10 bytes, or a 10th byte above `0x01` (`invalidVarint`),
- a non-minimal varint, meaning a multi-byte varint whose last byte is `0x00` (`invalidVarint`).

### Value types

| Type | Value bytes | Decoder rule |
|---|---|---|
| `int32` | Varint of the value sign-extended to 64 bits, as two's complement | The value MUST be exactly one varint. The result MUST fit in a signed 32-bit integer (`valueOutOfRange`). |
| `int64` | Varint of the 64-bit two's-complement value | The value MUST be exactly one varint. |
| `bool` | Varint `0` or `1` (one byte, `00` or `01`) | The value MUST be exactly the byte `00` or `01`. Anything else, including an empty value or a two-byte varint, is `invalidBool`. |
| `enum` | Same as `int32` | See [Enums](#enums). |
| `string` | UTF-8 bytes | Invalid UTF-8: `invalidUtf8`. |
| `bytes` | Raw bytes | None. |
| message | The nested message's body, with no type prefix | Decoded with the same rules. |

"Exactly one varint" means the varint uses every byte of the value. Trailing bytes, or an empty value, are `invalidVarint`.

Negative numbers are legal for the codec and take 10 bytes. No field in version 1 has a meaningful negative value.

### Field rules

Each field in the catalogue is required, optional, or repeated.

Encoders:

- write fields in ascending tag order,
- always write required fields, even when the value is 0, false, or empty,
- write optional fields only when they are present,
- write a repeated field as one entry per element, in list order. An empty list writes nothing.

Decoders:

- accept fields in any order,
- skip any tag the message does not define, at every nesting level,
- fail with `missingField` when a required field is absent,
- fail with `duplicateField` when a required or optional field appears more than once,
- collect repeated entries in the order they appear,
- fail with `truncated` when a tag has no length, or when the length runs past the end of the body.

Decoders report errors in a fixed order, so both implementations name the same error for the same bytes:

1. The decoder checks the tag and length of every field in the body first. A body with a bad length fails with `truncated` or `invalidVarint` before any field is read. This applies to messages without fields too.
2. It then reads the defined fields in ascending tag order and stops at the first error.
3. For each field, it checks presence (`missingField`, `duplicateField`) before it decodes the value.
4. A nested message goes through steps 1 to 3 when its field is read.

Tag 0 is never assigned.

These rules make encoding canonical: one message has exactly one encoding. Decoding and encoding again drops unknown fields and sorts fields by tag.

### Unknown message types

A decoder that meets a type code it does not know returns an `unknown` message that holds the type code and the raw body. It does not parse the body. Encoding an `unknown` message writes the type code and the body back unchanged. A receiver SHOULD ignore unknown messages. It MAY answer with `ErrorMessage` code `unsupportedMessage`.

A message shorter than 2 bytes is `truncated`.

## Message catalogue

Type codes group by area: `0x00xx` session, `0x01xx` status, `0x02xx` SMS, `0x03xx` contacts, `0x04xx` call log, `0x05xx` calls, `0x06xx` device.

The direction column shows who sends the message: C is the client and G is the gateway.

| Code | Message | Direction | Fields |
|---|---|---|---|
| `0x0001` | `Ping` | C→G, G→C | none |
| `0x0002` | `Pong` | C→G, G→C | none |
| `0x0003` | `Bye` | C→G, G→C | `reason` |
| `0x0004` | `ErrorMessage` | C→G, G→C | `code`, `message` |
| `0x0100` | `GatewayStatus` | G→C | `batteryPercent`, `charging`, `sims`, `hotspotEnabled`, `deviceName` |
| `0x0200` | `SmsSyncRequest` | C→G | `sinceMillis` |
| `0x0201` | `SmsBatch` | G→C | `messages`, `isLast` |
| `0x0202` | `SmsReceived` | G→C | `message` |
| `0x0203` | `SmsSend` | C→G | `requestId`, `address`, `body`, `simSlot` |
| `0x0204` | `SmsSendResult` | G→C | `requestId`, `ok`, `error`, `message` |
| `0x0300` | `ContactsSyncRequest` | C→G | none |
| `0x0301` | `ContactsBatch` | G→C | `contacts`, `isLast` |
| `0x0400` | `CallLogSyncRequest` | C→G | `sinceMillis` |
| `0x0401` | `CallLogBatch` | G→C | `entries`, `isLast` |
| `0x0500` | `CallIncoming` | G→C | `callId`, `number`, `simSlot` |
| `0x0501` | `CallStateChanged` | G→C | `callId`, `state`, `endReason` |
| `0x0502` | `CallAnswer` | C→G | `callId` |
| `0x0503` | `CallReject` | C→G | `callId` |
| `0x0504` | `CallEnd` | C→G | `callId` |
| `0x0505` | `CallDial` | C→G | `requestId`, `number`, `simSlot` |
| `0x0506` | `CallDialResult` | G→C | `requestId`, `ok`, `callId`, `error` |
| `0x0507` | `CallDtmf` | C→G | `callId`, `digits` |
| `0x0600` | `HotspotSet` | C→G | `enabled` |
| `0x0601` | `HotspotState` | G→C | `enabled`, `ssid`, `passphrase` |
| `0x0602` | `RingGateway` | C→G | `start` |

### Field tables

In the tables below, "req" is required, "opt" is optional, and "rep" is repeated.

#### Session

`Bye` (`0x0003`). The sender sends it, then closes the channel.

| Tag | Field | Type | Presence |
|---|---|---|---|
| 1 | `reason` | `ByeReason` | req |

`ErrorMessage` (`0x0004`). It reports a problem with a message that its sender received. It does not close the session.

| Tag | Field | Type | Presence |
|---|---|---|---|
| 1 | `code` | `int32`, see [Error codes](#error-codes) | req |
| 2 | `message` | `string`, for logs, not for the UI | req |

#### Status

`GatewayStatus` (`0x0100`). The gateway sends it after it opens the client's first envelope, and again whenever a value changes.

| Tag | Field | Type | Presence |
|---|---|---|---|
| 1 | `batteryPercent` | `int32`, 0 to 100 | req |
| 2 | `charging` | `bool` | req |
| 3 | `sims` | `SimInfo` | rep |
| 4 | `hotspotEnabled` | `bool` | req |
| 5 | `deviceName` | `string` | req |

`SimInfo` (nested).

| Tag | Field | Type | Presence |
|---|---|---|---|
| 1 | `slot` | `int32`, 0-based SIM slot index | req |
| 2 | `carrierName` | `string`, empty when unknown | req |
| 3 | `signalLevel` | `int32`, 0 to 4 | req |
| 4 | `networkType` | `NetworkType` | req |

#### SMS

`Sms` (nested). `id` and `threadId` are the gateway's SMS provider row IDs.

| Tag | Field | Type | Presence |
|---|---|---|---|
| 1 | `id` | `int64` | req |
| 2 | `threadId` | `int64` | req |
| 3 | `address` | `string` | req |
| 4 | `body` | `string` | req |
| 5 | `timestampMillis` | `int64`, Unix epoch milliseconds | req |
| 6 | `direction` | `SmsDirection` | req |
| 7 | `read` | `bool` | req |
| 8 | `simSlot` | `int32` | opt |

`ErrorInfo` (nested). Carries a failure inside a result message.

| Tag | Field | Type | Presence |
|---|---|---|---|
| 1 | `code` | `int32`, see [Error codes](#error-codes) | req |
| 2 | `message` | `string`, for logs | req |

`SmsSyncRequest` (`0x0200`). It asks for every SMS with `timestampMillis >= sinceMillis`. Use 0 for a full sync. The client removes duplicates by `id`.

| Tag | Field | Type | Presence |
|---|---|---|---|
| 1 | `sinceMillis` | `int64` | req |

`SmsBatch` (`0x0201`). The gateway answers `SmsSyncRequest` with one or more batches, oldest first. Only the last batch has `isLast` set. When nothing matches, the gateway sends one empty batch with `isLast` set.

| Tag | Field | Type | Presence |
|---|---|---|---|
| 1 | `messages` | `Sms` | rep |
| 2 | `isLast` | `bool` | req |

`SmsReceived` (`0x0202`). The gateway sends it when it receives an SMS.

| Tag | Field | Type | Presence |
|---|---|---|---|
| 1 | `message` | `Sms` | req |

`SmsSend` (`0x0203`). Without `simSlot`, the gateway uses its default SMS SIM.

| Tag | Field | Type | Presence |
|---|---|---|---|
| 1 | `requestId` | `int64` | req |
| 2 | `address` | `string` | req |
| 3 | `body` | `string` | req |
| 4 | `simSlot` | `int32` | opt |

`SmsSendResult` (`0x0204`). On success, `ok` is true and `message` holds the stored outgoing SMS. On failure, `ok` is false and `error` says why.

| Tag | Field | Type | Presence |
|---|---|---|---|
| 1 | `requestId` | `int64` | req |
| 2 | `ok` | `bool` | req |
| 3 | `error` | `ErrorInfo` | opt |
| 4 | `message` | `Sms` | opt |

#### Contacts

`ContactsSyncRequest` (`0x0300`) has no fields. It asks for every contact that has at least one phone number.

`ContactsBatch` (`0x0301`). Batching works as for `SmsBatch`.

| Tag | Field | Type | Presence |
|---|---|---|---|
| 1 | `contacts` | `Contact` | rep |
| 2 | `isLast` | `bool` | req |

`Contact` (nested). `id` is the Android contact lookup key, which survives contact aggregation better than the row ID.

| Tag | Field | Type | Presence |
|---|---|---|---|
| 1 | `id` | `string` | req |
| 2 | `displayName` | `string` | req |
| 3 | `phones` | `PhoneNumber` | rep |
| 4 | `photoJpeg` | `bytes`, a thumbnail, SHOULD be at most 64 KiB | opt |

`PhoneNumber` (nested). `label` is one of `mobile`, `home`, `work`, `main`, `homeFax`, `workFax`, `pager`, or `other`. Any other text is a custom label that the client shows as is.

| Tag | Field | Type | Presence |
|---|---|---|---|
| 1 | `number` | `string` | req |
| 2 | `label` | `string` | req |

#### Call log

`CallLogSyncRequest` (`0x0400`). It follows the rules of `SmsSyncRequest`, applied to call log entries.

| Tag | Field | Type | Presence |
|---|---|---|---|
| 1 | `sinceMillis` | `int64` | req |

`CallLogBatch` (`0x0401`). Batching works as for `SmsBatch`.

| Tag | Field | Type | Presence |
|---|---|---|---|
| 1 | `entries` | `CallLogEntry` | rep |
| 2 | `isLast` | `bool` | req |

`CallLogEntry` (nested).

| Tag | Field | Type | Presence |
|---|---|---|---|
| 1 | `id` | `int64` | req |
| 2 | `number` | `string` | req |
| 3 | `cachedName` | `string` | opt |
| 4 | `timestampMillis` | `int64` | req |
| 5 | `durationSec` | `int32` | req |
| 6 | `kind` | `CallLogKind` | req |
| 7 | `simSlot` | `int32` | opt |

#### Calls

`callId` is a string the gateway assigns. It is unique within a session.

`CallIncoming` (`0x0500`).

| Tag | Field | Type | Presence |
|---|---|---|---|
| 1 | `callId` | `string` | req |
| 2 | `number` | `string`, E.164 when the network provides it | req |
| 3 | `simSlot` | `int32` | opt |

`CallStateChanged` (`0x0501`). `endReason` is present only when `state` is `ended`.

| Tag | Field | Type | Presence |
|---|---|---|---|
| 1 | `callId` | `string` | req |
| 2 | `state` | `CallState` | req |
| 3 | `endReason` | `CallEndReason` | opt |

`CallAnswer` (`0x0502`), `CallReject` (`0x0503`), and `CallEnd` (`0x0504`) share one layout.

| Tag | Field | Type | Presence |
|---|---|---|---|
| 1 | `callId` | `string` | req |

`CallDial` (`0x0505`). Without `simSlot`, the gateway uses its default calling SIM.

| Tag | Field | Type | Presence |
|---|---|---|---|
| 1 | `requestId` | `int64` | req |
| 2 | `number` | `string` | req |
| 3 | `simSlot` | `int32` | opt |

`CallDialResult` (`0x0506`). On success, `callId` names the new call. On failure, `error` says why.

| Tag | Field | Type | Presence |
|---|---|---|---|
| 1 | `requestId` | `int64` | req |
| 2 | `ok` | `bool` | req |
| 3 | `callId` | `string` | opt |
| 4 | `error` | `ErrorInfo` | opt |

`CallDtmf` (`0x0507`). `digits` holds characters from `0-9 * #`.

| Tag | Field | Type | Presence |
|---|---|---|---|
| 1 | `callId` | `string` | req |
| 2 | `digits` | `string` | req |

#### Device

`HotspotSet` (`0x0600`). The gateway answers with `HotspotState`.

| Tag | Field | Type | Presence |
|---|---|---|---|
| 1 | `enabled` | `bool` | req |

`HotspotState` (`0x0601`). The gateway sends it after `HotspotSet` and whenever the hotspot changes. `ssid` and `passphrase` are present only while the hotspot is on. The client needs the passphrase when Android picks the credentials itself, as `LocalOnlyHotspot` does.

| Tag | Field | Type | Presence |
|---|---|---|---|
| 1 | `enabled` | `bool` | req |
| 2 | `ssid` | `string` | opt |
| 3 | `passphrase` | `string` | opt |

`RingGateway` (`0x0602`). It starts or stops a loud ring on the gateway, so the user can find the phone.

| Tag | Field | Type | Presence |
|---|---|---|---|
| 1 | `start` | `bool` | req |

### Enums

Enums use the `int32` encoding. Each value has a case name, the same in both implementations and in `vectors.json`.

An enum whose value 0 is `unknown` decodes any value it does not know as `unknown`. Any other enum fails on an unknown value with `invalidEnumValue`. Adding a value to an enum without `unknown` breaks older decoders, so it needs a new protocol version.

`ByeReason`: 0 `unknown`, 1 `normal`, 2 `unpaired`, 3 `shuttingDown`, 4 `protocolError`.

`NetworkType`: 0 `unknown`, 1 `twoG`, 2 `threeG`, 3 `lte`, 4 `nr`.

`SmsDirection`: 0 `incoming`, 1 `outgoing`.

`CallLogKind`: 0 `incoming`, 1 `outgoing`, 2 `missed`, 3 `rejected`, 4 `blocked`.

`CallState`: 0 `ringing`, 1 `dialing`, 2 `active`, 3 `held`, 4 `ended`.

`CallEndReason`: 0 `unknown`, 1 `localHangup`, 2 `remoteHangup`, 3 `missed`, 4 `rejected`, 5 `busy`, 6 `failed`, 7 `answeredOnGateway`, 8 `declinedOnGateway`.

`localHangup` means the client ended or rejected the call. `answeredOnGateway` and `declinedOnGateway` mean someone used the Android phone itself. They map to CallKit's `answeredElsewhere` and `declinedElsewhere`.

### Error codes

`ErrorMessage.code` and `ErrorInfo.code` use this list. The list is open: receivers treat a code they do not know as `unspecified`.

| Code | Name | Meaning |
|---|---|---|
| 0 | `unspecified` | No better code fits. |
| 1 | `unsupportedMessage` | The receiver does not handle this message type. |
| 2 | `malformedMessage` | The message did not decode. |
| 3 | `permissionDenied` | An Android permission is missing. |
| 4 | `invalidState` | The request does not fit the current state, for example answering a call that already ended. |
| 5 | `notFound` | The `callId` or other ID is unknown. |
| 6 | `noService` | No SIM, no signal, or airplane mode. |
| 7 | `busy` | The gateway is already doing something that blocks the request. |
| 8 | `timeout` | The operation did not finish in time. |
| 9 | `internal` | The gateway hit an unexpected error. |

## Session rules

- The client chooses each `requestId`. It MUST be unique for the pairing, not only within one session: a request can be repeated in a later session (see "Delivery across link drops"). A counter that starts at the current time in milliseconds works.
- Every request with a `requestId` gets one result with the same `requestId`. The result can arrive in a later session than the request.
- Either side MAY send `Ping`. The receiver answers with `Pong`.
- Batches MUST fit in `MAX_PLAINTEXT` after encoding. The sender splits large syncs into several batches.

## Delivery across link drops

The Bluetooth link can die without notice and come back a second later. Whatever was written in the moments before either side noticed is lost, and each side learns of the loss only after the supervision timeout. The rules below keep a drop from losing or repeating an action.

- The client MAY send a command again in the next session when it cannot know whether the gateway received it. This applies to `SmsSend`, `CallDial`, `CallAnswer`, `CallReject`, `CallEnd`, `HotspotSet` and `RingGateway`. It MUST NOT repeat `CallDtmf`: a repeated tone presses the key twice.
- The gateway MUST carry out `SmsSend` and `CallDial` once per `requestId`. For a repeated `SmsSend` it sends nothing. For a repeated `CallDial` it answers with the earlier `CallDialResult`.
- The gateway MUST apply `CallAnswer`, `CallReject`, `CallEnd` and `CallDtmf` only when `callId` names the call that is ringing, dialing or active at that moment. A command for any other call is ignored.
- The gateway sends a result to the session that is up when the result is ready, which need not be the session that carried the request.
- When a session starts, the gateway tells the client where the phone's call stands: `CallIncoming` for a call that is ringing, `CallStateChanged` with `active` for a call in progress, and `CallStateChanged` with `ended` for a call that ended in the last 30 seconds. The client MUST treat a `callId` it already knows as a repeat, not as a new call.
- An SMS that arrives while no session is up is not sent as `SmsReceived`. The client gets it from the SMS sync it requests at the start of the next session.

## Audio channel

Phase 2 sends two-way call audio on a second L2CAP channel. The audio channel has its own keys, frame format, and sequence numbers, so it never changes the control channel's envelope counters.

The audio channel uses the same [framing](#framing) as the control channel. Each frame payload is one audio frame. The audio channel has no handshake of its own. Its keys come from an established control session.

### Audio keys

```
ikm      = clientToGatewayKey || gatewayToClientKey      # 64 bytes, same order on both sides
audioC2G = HKDF(ikm, handshakeHash, "phonebridge audio v1 c2g", 32)
audioG2C = HKDF(ikm, handshakeHash, "phonebridge audio v1 g2c", 32)
```

The client seals with `audioC2G` and opens with `audioG2C`. The gateway seals with `audioG2C` and opens with `audioC2G`.

The keys come from the session keys, not from `handshakeHash` alone. `handshakeHash` covers only public values: `P`, `Gs`, and the two plaintext handshake messages. It is not secret.

### Audio frame

| Offset | Size | Field |
|---|---|---|
| 0 | 1 | `version` = `0x01` |
| 1 | 1 | `kind` |
| 2 | 8 | `seq`, `u64` big-endian |
| 10 | n | ciphertext (same length as the body) |
| 10 + n | 16 | GCM tag |

- The additional authenticated data is the 10-byte header.
- The nonce is 12 bytes: the direction byte, three zero bytes, then `seq` as a `u64` big-endian. The direction byte is `0x01` from client to gateway and `0x02` from gateway to client. The envelope nonce puts its direction constant last, so the two layouts differ.
- The largest body is `MAX_FRAME_PAYLOAD − 26` = 262118 bytes. The sender MUST refuse a larger body (`plaintextTooLarge`). Both implementations call the body `payload` and the limit `AudioChannelCrypto.MAX_PAYLOAD` (Kotlin) or `AudioChannelCrypto.maxPayload` (Swift).

| Kind | Value | Body |
|---|---|---|
| `opus` | `1` | One Opus packet. |
| `start` | `2` | 7 bytes: codec `u8` (`1` is Opus), sample rate in Hz `u32` big-endian, frame duration in ms `u16` big-endian. |
| `stop` | `3` | Empty. |
| `hello` | `4` | Empty. |

For example, the `start` body for Opus at 16000 Hz with 20 ms frames is `0100003e800014`. Opening a frame does not check its body. The receiver checks a `start` body before it uses the values.

The client's first frame on a new audio channel MUST be `hello`. The gateway tries to open it with the audio keys of each live control session. The session whose keys open it owns the channel.

### Sequence numbers

Each direction has its own `seq`. The first frame a side seals uses `seq` 0, and each later frame adds 1. After the sender has used `2^64 − 1`, it MUST refuse to seal (`counterExhausted`). A sender MAY drop a sealed frame instead of sending it, for example when the radio falls behind. The receiver then sees a gap, which is allowed.

`seq` belongs to the control session, not to one L2CAP channel. If the audio channel closes and the client opens a new one during the same control session, both sides continue from the last `seq` they used. A `hello` on a later channel therefore has a `seq` above 0, and the gateway MUST NOT expect 0. Starting again at 0 would reuse an AES-GCM nonce under the same key. It would also let a recorded `hello` from an earlier channel bind a new channel.

Both implementations keep the audio keys and both `seq` states in `SecureSession`. Every `AudioChannelCrypto` made from one session shares them.

### Receiving audio frames

The receiver keeps the last `seq` it accepted, starting with none. It processes each frame in this order:

1. If the frame is shorter than 26 bytes, fail with `truncated`.
2. If `version` is not `0x01`, fail with `unsupportedVersion`.
3. If a last `seq` exists and `seq` is not greater than it (unsigned comparison), fail with `replay`.
4. Decrypt and verify the tag. If the tag does not verify, fail with `authenticationFailed`.
5. Record `seq` as the last accepted `seq`.
6. If `kind` is not `1`, `2`, `3`, or `4`, fail with `invalidKind`.

`seq` must strictly increase but may skip values. A replayed or reordered frame fails at step 3. Only a frame that passes step 4 changes the receiver's state. The receiver drops every frame that fails. An `invalidKind` frame passed authentication, so the peer did send it. The receiver SHOULD ignore it and keep the channel open.

## Implementation error codes

Both implementations raise typed errors. Each error has a code string, the same in both languages. The vectors refer to errors by these strings.

| Layer | Codes |
|---|---|
| Framing | `emptyPayload`, `payloadTooLarge` |
| Pairing URI | `invalidUri`, `unsupportedVersion`, `missingParameter`, `duplicateParameter`, `invalidParameter` |
| Handshake | `malformed`, `unsupportedVersion`, `invalidMode`, `authenticationFailed`, `unknownClient`, `pairingNotAllowed`, `weakKey`, `rejected`, `invalidState` |
| Envelope | `truncated`, `unsupportedVersion`, `replay`, `authenticationFailed`, `unsupportedFlags`, `plaintextTooLarge`, `counterExhausted` |
| Audio frame | `truncated`, `unsupportedVersion`, `replay`, `authenticationFailed`, `invalidKind`, `plaintextTooLarge`, `counterExhausted` |
| Message codec | `truncated`, `invalidVarint`, `valueOutOfRange`, `invalidBool`, `invalidUtf8`, `invalidEnumValue`, `missingField`, `duplicateField` |

Audio frame errors use the envelope error type: `EnvelopeError` in Swift and `EnvelopeException` in Kotlin.

## Versioning

The `version` byte in `Hello`, `HelloAck`, `HandshakeReject`, every envelope, and every audio frame is 1. A gateway that does not speak the client's version answers with `HandshakeReject` reason `unsupportedVersion`, and puts its own version in the reject.

These changes keep version 1:

- a new message type (older peers see `unknown` and ignore it),
- a new optional field in an existing message (older peers skip the tag),
- a new value in an enum that has `unknown`,
- a new audio frame kind (older receivers fail it with `invalidKind` and ignore it).

Any other change needs version 2. That includes a new required field, a new value in an enum without `unknown`, and any change to the handshake, the envelope, the audio keys, or the audio frame.

## Implementations and tests

| Path | Contents |
|---|---|
| `swift/` | Swift package `BridgeProtocol` (CryptoKit only) and `BridgeProtocol.podspec` for the iOS app. |
| `kotlin/` | Kotlin sources for the Android app, with a standalone JVM Gradle build for the tests. X25519 comes from BouncyCastle (`org.bouncycastle.math.ec.rfc7748.X25519`). |
| `vectors/vectors.json` | The shared test vectors. |

Run the tests from the repository root:

```
swift test --package-path packages/protocol/swift
android/gradlew -p packages/protocol/kotlin test
```

## Test vectors

The Kotlin implementation generates `vectors/vectors.json`. After a deliberate change to the protocol, regenerate it from the repository root, then run both suites:

```
android/gradlew -p packages/protocol/kotlin generateVectors
```

The `test` task never regenerates the file, so a behavior change shows up as a failing test first.

Both test suites read the same file and assert byte-exact results in both directions. All hex is lowercase. A `u64` counter or `seq` is a decimal string, because it can exceed what a JSON number holds exactly. Every other number is a JSON number. An `int64` message field MAY also be a decimal string.

Top-level keys:

| Key | Contents |
|---|---|
| `primitives.varint` | `[{value, hex}]`. `value` is an unsigned decimal string. Encode and decode. |
| `primitives.int64` | `[{value, hex}]`. `value` is a signed decimal string. Two's-complement varint. |
| `primitives.invalidVarint` | `[{name, hex, error}]`. Decoding a single varint from `hex` fails with `error`. |
| `primitives.x25519` | `[{name, privateKey, publicKey, peerPublicKey, sharedSecret}]`. RFC 7748 section 6.1. |
| `primitives.hkdf` | `[{name, ikm, salt, info, length, okm}]`. RFC 5869 appendix A. `info` is hex. |
| `framing.maxPayloadLength` | 262144. |
| `framing.valid` | `[{name, payload, frame}]`. Encode `payload` to `frame`, and read `frame` back. |
| `framing.stream` | `{chunks, frames}`. Feeding `chunks` in order to one reader yields exactly `frames`. |
| `framing.invalid` | `[{name, stream, error}]`. Feeding `stream` fails with `error`. |
| `pairing.valid` | `[{name, gatewayId, gatewayName, gatewayStaticPublicKey, pairingSecret, uri}]`. Encode to `uri`, and parse `uri` back. |
| `pairing.parseOnly` | `[{name, uri, gatewayId, gatewayName, gatewayStaticPublicKey, pairingSecret, canonicalUri}]`. Parse `uri`, then encode to `canonicalUri`. |
| `pairing.invalid` | `[{name, uri, error}]`. |
| `handshake.sessions` | See below. |
| `handshake.gatewayFailures` | See below. |
| `handshake.clientFailures` | See below. |
| `envelopes.valid` | `[{name, key, direction, counter, flags, plaintext, envelope}]`. |
| `envelopes.sequences` | `[{name, key, direction, steps}]`. |
| `audio.keys` | `[{name, handshakeHash, clientToGatewayKey, gatewayToClientKey, audioClientToGatewayKey, audioGatewayToClientKey}]`. `name` matches a `handshake.sessions` entry. |
| `audio.valid` | `[{name, audioClientToGatewayKey, audioGatewayToClientKey, direction, seq, kind, payload, nonce, frame}]`. |
| `audio.sequences` | `[{name, audioClientToGatewayKey, audioGatewayToClientKey, direction, steps}]`. |
| `messages.valid` | `[{name, message, hex}]`. |
| `messages.decodeOnly` | `[{name, hex, message, canonicalHex}]`. |
| `messages.invalid` | `[{name, hex, error}]`. |

`handshake.sessions` entries hold the inputs `name`, `mode` (`pair` or `reconnect`), `pairingSecret` (hex, or `null` in reconnect mode), `clientStaticPrivateKey`, `clientEphemeralPrivateKey`, `gatewayStaticPrivateKey`, and `gatewayEphemeralPrivateKey`. They also hold the expected outputs `clientStaticPublicKey`, `clientEphemeralPublicKey`, `gatewayStaticPublicKey`, `gatewayEphemeralPublicKey`, `ss`, `ee`, `hello`, `helloAck`, `handshakeHash`, `clientToGatewayKey`, and `gatewayToClientKey`. A test runs both sides with the fixed keys and compares every output.

`handshake.gatewayFailures` entries hold `name`, `gatewayStaticPrivateKey`, `gatewayEphemeralPrivateKey`, `pairingSecret` (hex or `null`), `trustedClientKeys` (a list of hex public keys), `hello`, and `error`. The gateway processes `hello` and fails with `error`.

`handshake.clientFailures` entries hold `name`, `mode`, `pairingSecret` (hex or `null`), `clientStaticPrivateKey`, `clientEphemeralPrivateKey`, `gatewayStaticPublicKey`, `response`, `error`, and `rejectReason` (a number, present only when `error` is `rejected`). The client builds its `Hello`, processes `response`, and fails with `error`.

In `envelopes`, `direction` is `clientToGateway` or `gatewayToClient`. A `valid` entry seals `plaintext` at counter `counter` with `flags` (always 0 there) and must produce `envelope`. Opening `envelope` with a fresh receiver for that direction gives `plaintext` back. A `sequences` entry feeds each step's `envelope` to one receiver for `direction`, in order. A step has either `plaintext` (the open succeeds with that result) or `error`.

In `audio`, `direction` is `clientToGateway` or `gatewayToClient`, and `kind` is the kind value as a number. An `audio.keys` entry derives both audio keys from its three inputs. The test also runs the named handshake and checks that an `AudioChannelCrypto` built from each live session seals the `audio.valid` frames at `seq` 0 for those keys. A `valid` entry seals `payload` as `kind` at `seq`, on the side that sends in `direction`, and must produce `nonce` and `frame`. Opening `frame` with a fresh receiver gives `kind`, `seq`, and `payload` back. A `sequences` entry feeds each step's `frame` to one receiver for `direction`, in order. A step has either `kind`, `seq`, and `payload` (the open succeeds with that result) or `error`.

In `messages`, `message` is a JSON object. Its `type` key is the message name from the catalogue, such as `SmsSend`. Its other keys are the field names. Optional fields are absent when they have no value. Nested messages are objects, repeated fields are arrays, `bytes` are hex strings, and enums are case names. The `unknown` message is `{"type": "Unknown", "typeCode": <number>, "body": "<hex>"}`. A `valid` entry must encode to `hex`, and `hex` must decode to an equal message. A `decodeOnly` entry decodes `hex` to `message`, and encoding that message gives `canonicalHex`.
