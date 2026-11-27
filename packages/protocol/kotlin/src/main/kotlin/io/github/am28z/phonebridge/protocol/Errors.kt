package io.github.am28z.phonebridge.protocol

/**
 * Base class for every protocol error. [code] is the shared error code string from
 * PROTOCOL.md ("Implementation error codes"). The Swift implementation uses the same strings,
 * and each `Kind` constant is named after its code.
 */
sealed class ProtocolException(val code: String, message: String) : Exception(message)

/** Framing errors. After one, the stream is unusable and must be closed. */
class FrameException(val kind: Kind, message: String) : ProtocolException(kind.name, message) {
    @Suppress("EnumEntryName")
    enum class Kind { emptyPayload, payloadTooLarge }
}

/** Pairing URI errors. [parameter] names the offending parameter when there is one. */
class PairingException(val kind: Kind, val parameter: String?, message: String) :
    ProtocolException(kind.name, message) {
    @Suppress("EnumEntryName")
    enum class Kind { invalidUri, unsupportedVersion, missingParameter, duplicateParameter, invalidParameter }
}

/**
 * Handshake errors. For [Kind.rejected], [rejectReasonByte] holds the reason byte the gateway sent.
 *
 * On the gateway, [rejectReason] says which reject applies, and [rejectPayload] is the
 * `HandshakeReject` payload to send before closing. Wrap it with [Framing.encode] like any payload.
 */
class HandshakeException(
    val kind: Kind,
    message: String,
    val rejectReasonByte: Int? = null,
) : ProtocolException(kind.name, message) {
    @Suppress("EnumEntryName")
    enum class Kind {
        malformed,
        unsupportedVersion,
        invalidMode,
        authenticationFailed,
        unknownClient,
        pairingNotAllowed,
        weakKey,
        rejected,
        invalidState,
    }

    /** The reject reason a gateway sends for this error, or null when no reject applies. */
    val rejectReason: HandshakeRejectReason?
        get() = when (kind) {
            Kind.unsupportedVersion -> HandshakeRejectReason.unsupportedVersion
            Kind.authenticationFailed, Kind.weakKey -> HandshakeRejectReason.authenticationFailed
            Kind.unknownClient -> HandshakeRejectReason.unknownClient
            Kind.pairingNotAllowed -> HandshakeRejectReason.pairingNotAllowed
            Kind.malformed, Kind.invalidMode -> HandshakeRejectReason.malformed
            Kind.rejected, Kind.invalidState -> null
        }

    /** The 3-byte `HandshakeReject` payload for [rejectReason], or null when no reject applies. */
    val rejectPayload: ByteArray?
        get() = rejectReason?.let { HandshakeReject.encode(it) }
}

/**
 * Envelope and audio frame errors. Any envelope receive error should end the session.
 * [Kind.invalidKind] comes only from [AudioChannelCrypto], and [Kind.unsupportedFlags] only from envelopes.
 */
class EnvelopeException(val kind: Kind, message: String) : ProtocolException(kind.name, message) {
    @Suppress("EnumEntryName")
    enum class Kind {
        truncated,
        unsupportedVersion,
        replay,
        authenticationFailed,
        unsupportedFlags,
        plaintextTooLarge,
        counterExhausted,
        invalidKind,
    }
}

/** Message decoding errors. [tag] is the field tag involved, when there is one. */
class CodecException(val kind: Kind, val tag: Int?, message: String) : ProtocolException(kind.name, message) {
    @Suppress("EnumEntryName")
    enum class Kind {
        truncated,
        invalidVarint,
        valueOutOfRange,
        invalidBool,
        invalidUtf8,
        invalidEnumValue,
        missingField,
        duplicateField,
    }
}
