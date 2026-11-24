package io.github.am28z.phonebridge.protocol

// Enum constants use the same case names as the Swift implementation and PROTOCOL.md.
// Enums whose value 0 is `unknown` decode any value they do not know as `unknown`.

@Suppress("EnumEntryName")
enum class ByeReason(val wire: Int) {
    unknown(0), normal(1), unpaired(2), shuttingDown(3), protocolError(4);

    companion object {
        fun fromWire(value: Int): ByeReason = entries.firstOrNull { it.wire == value } ?: unknown
    }
}

@Suppress("EnumEntryName")
enum class NetworkType(val wire: Int) {
    unknown(0), twoG(1), threeG(2), lte(3), nr(4);

    companion object {
        fun fromWire(value: Int): NetworkType = entries.firstOrNull { it.wire == value } ?: unknown
    }
}

@Suppress("EnumEntryName")
enum class SmsDirection(val wire: Int) {
    incoming(0), outgoing(1);

    companion object {
        fun fromWire(value: Int): SmsDirection? = entries.firstOrNull { it.wire == value }
    }
}

@Suppress("EnumEntryName")
enum class CallLogKind(val wire: Int) {
    incoming(0), outgoing(1), missed(2), rejected(3), blocked(4);

    companion object {
        fun fromWire(value: Int): CallLogKind? = entries.firstOrNull { it.wire == value }
    }
}

@Suppress("EnumEntryName")
enum class CallState(val wire: Int) {
    ringing(0), dialing(1), active(2), held(3), ended(4);

    companion object {
        fun fromWire(value: Int): CallState? = entries.firstOrNull { it.wire == value }
    }
}

@Suppress("EnumEntryName")
enum class CallEndReason(val wire: Int) {
    unknown(0),

    /** The client ended or rejected the call. */
    localHangup(1),
    remoteHangup(2),
    missed(3),
    rejected(4),
    busy(5),
    failed(6),

    /** Answered on the Android phone itself (CallKit `answeredElsewhere`). */
    answeredOnGateway(7),

    /** Declined on the Android phone itself (CallKit `declinedElsewhere`). */
    declinedOnGateway(8);

    companion object {
        fun fromWire(value: Int): CallEndReason = entries.firstOrNull { it.wire == value } ?: unknown
    }
}

/** Codes for [Message.Error.code] and [ErrorInfo.code]. The list is open. */
object ErrorCodes {
    const val unspecified: Int = 0
    const val unsupportedMessage: Int = 1
    const val malformedMessage: Int = 2
    const val permissionDenied: Int = 3
    const val invalidState: Int = 4
    const val notFound: Int = 5
    const val noService: Int = 6
    const val busy: Int = 7
    const val timeout: Int = 8
    const val internal: Int = 9
}
