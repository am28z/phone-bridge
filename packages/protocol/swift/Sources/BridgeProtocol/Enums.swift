import Foundation

public enum ByeReason: Int32, Sendable, CaseIterable, WireEnum {
    case unknown = 0
    case normal = 1
    case unpaired = 2
    case shuttingDown = 3
    case protocolError = 4

    static var unknownFallback: ByeReason? { .unknown }
}

public enum NetworkType: Int32, Sendable, CaseIterable, WireEnum {
    case unknown = 0
    case twoG = 1
    case threeG = 2
    case lte = 3
    case nr = 4

    static var unknownFallback: NetworkType? { .unknown }
}

public enum SmsDirection: Int32, Sendable, CaseIterable, WireEnum {
    case incoming = 0
    case outgoing = 1

    static var unknownFallback: SmsDirection? { nil }
}

public enum CallLogKind: Int32, Sendable, CaseIterable, WireEnum {
    case incoming = 0
    case outgoing = 1
    case missed = 2
    case rejected = 3
    case blocked = 4

    static var unknownFallback: CallLogKind? { nil }
}

public enum CallState: Int32, Sendable, CaseIterable, WireEnum {
    case ringing = 0
    case dialing = 1
    case active = 2
    case held = 3
    case ended = 4

    static var unknownFallback: CallState? { nil }
}

public enum CallEndReason: Int32, Sendable, CaseIterable, WireEnum {
    case unknown = 0
    /// The client ended or rejected the call.
    case localHangup = 1
    case remoteHangup = 2
    case missed = 3
    case rejected = 4
    case busy = 5
    case failed = 6
    /// Answered on the Android phone itself. Maps to CallKit `answeredElsewhere`.
    case answeredOnGateway = 7
    /// Declined on the Android phone itself. Maps to CallKit `declinedElsewhere`.
    case declinedOnGateway = 8

    static var unknownFallback: CallEndReason? { .unknown }
}

/// Values for `ErrorMessage.code` and `ErrorInfo.code`. The list is open:
/// treat any other code as `unspecified`.
public enum ErrorCodes {
    public static let unspecified: Int32 = 0
    public static let unsupportedMessage: Int32 = 1
    public static let malformedMessage: Int32 = 2
    public static let permissionDenied: Int32 = 3
    public static let invalidState: Int32 = 4
    public static let notFound: Int32 = 5
    public static let noService: Int32 = 6
    public static let busy: Int32 = 7
    public static let timeout: Int32 = 8
    public static let `internal`: Int32 = 9
}
