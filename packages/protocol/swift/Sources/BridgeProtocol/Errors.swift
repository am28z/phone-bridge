import Foundation

/// An error raised by this library. `code` is the string from the
/// "Implementation error codes" table in PROTOCOL.md, identical in Swift and Kotlin.
public protocol BridgeProtocolError: Error {
    var code: String { get }
}

/// Framing errors. After one of these the stream is unusable.
public enum FrameError: BridgeProtocolError, Equatable, Sendable {
    case emptyPayload
    case payloadTooLarge(length: Int)

    public var code: String {
        switch self {
        case .emptyPayload: return "emptyPayload"
        case .payloadTooLarge: return "payloadTooLarge"
        }
    }
}

/// Pairing URI errors. The associated string names the URI parameter.
public enum PairingError: BridgeProtocolError, Equatable, Sendable {
    case invalidUri
    case unsupportedVersion(String)
    case missingParameter(String)
    case duplicateParameter(String)
    case invalidParameter(String)

    public var code: String {
        switch self {
        case .invalidUri: return "invalidUri"
        case .unsupportedVersion: return "unsupportedVersion"
        case .missingParameter: return "missingParameter"
        case .duplicateParameter: return "duplicateParameter"
        case .invalidParameter: return "invalidParameter"
        }
    }
}

/// Handshake errors, on either side.
public enum HandshakeError: BridgeProtocolError, Equatable, Sendable {
    case malformed
    case unsupportedVersion(UInt8)
    case invalidMode(UInt8)
    case authenticationFailed
    case unknownClient
    case pairingNotAllowed
    case weakKey
    /// The gateway sent a `HandshakeReject` with this reason byte.
    case rejected(reason: UInt8)
    /// The handshake object was used more than once.
    case invalidState

    public var code: String {
        switch self {
        case .malformed: return "malformed"
        case .unsupportedVersion: return "unsupportedVersion"
        case .invalidMode: return "invalidMode"
        case .authenticationFailed: return "authenticationFailed"
        case .unknownClient: return "unknownClient"
        case .pairingNotAllowed: return "pairingNotAllowed"
        case .weakKey: return "weakKey"
        case .rejected: return "rejected"
        case .invalidState: return "invalidState"
        }
    }

    /// The reason a gateway puts in its `HandshakeReject` for this error.
    /// `nil` for `rejected` and `invalidState`, which never come from processing a `Hello`.
    public var rejectReason: HandshakeRejectReason? {
        switch self {
        case .unsupportedVersion: return .unsupportedVersion
        case .authenticationFailed, .weakKey: return .authenticationFailed
        case .unknownClient: return .unknownClient
        case .pairingNotAllowed: return .pairingNotAllowed
        case .malformed, .invalidMode: return .malformed
        case .rejected, .invalidState: return nil
        }
    }
}

/// Envelope and audio frame errors. `invalidKind` comes only from `AudioChannelCrypto`,
/// and `unsupportedFlags` only from envelopes. For an audio frame, `replay` carries seq values.
public enum EnvelopeError: BridgeProtocolError, Equatable, Sendable {
    case truncated
    case unsupportedVersion(UInt8)
    case replay(counter: UInt64, lastAccepted: UInt64)
    case authenticationFailed
    case unsupportedFlags(UInt8)
    case plaintextTooLarge(length: Int)
    case counterExhausted
    /// An authentic audio frame whose kind byte version 1 does not define.
    case invalidKind(UInt8)

    public var code: String {
        switch self {
        case .truncated: return "truncated"
        case .unsupportedVersion: return "unsupportedVersion"
        case .replay: return "replay"
        case .authenticationFailed: return "authenticationFailed"
        case .unsupportedFlags: return "unsupportedFlags"
        case .plaintextTooLarge: return "plaintextTooLarge"
        case .counterExhausted: return "counterExhausted"
        case .invalidKind: return "invalidKind"
        }
    }
}

/// Message codec errors. `tag` is the TLV tag of the field that failed.
public enum CodecError: BridgeProtocolError, Equatable, Sendable {
    case truncated
    case invalidVarint
    case valueOutOfRange(tag: UInt8)
    case invalidBool(tag: UInt8)
    case invalidUtf8(tag: UInt8)
    case invalidEnumValue(tag: UInt8, value: Int64)
    case missingField(tag: UInt8)
    case duplicateField(tag: UInt8)

    public var code: String {
        switch self {
        case .truncated: return "truncated"
        case .invalidVarint: return "invalidVarint"
        case .valueOutOfRange: return "valueOutOfRange"
        case .invalidBool: return "invalidBool"
        case .invalidUtf8: return "invalidUtf8"
        case .invalidEnumValue: return "invalidEnumValue"
        case .missingField: return "missingField"
        case .duplicateField: return "duplicateField"
        }
    }
}

/// Raised when a caller passes a key of the wrong size. This is a programming
/// error, not a protocol error, so it has no shared code.
public enum KeyError: Error, Equatable, Sendable {
    case invalidLength(expected: Int, actual: Int)
}
