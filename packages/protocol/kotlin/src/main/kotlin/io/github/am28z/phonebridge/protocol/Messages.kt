package io.github.am28z.phonebridge.protocol

/** Message type codes from the PROTOCOL.md catalogue. Case names match the Swift `MessageType`. */
@Suppress("EnumEntryName")
enum class MessageType(val code: Int) {
    ping(0x0001),
    pong(0x0002),
    bye(0x0003),
    error(0x0004),
    gatewayStatus(0x0100),
    smsSyncRequest(0x0200),
    smsBatch(0x0201),
    smsReceived(0x0202),
    smsSend(0x0203),
    smsSendResult(0x0204),
    contactsSyncRequest(0x0300),
    contactsBatch(0x0301),
    callLogSyncRequest(0x0400),
    callLogBatch(0x0401),
    callIncoming(0x0500),
    callStateChanged(0x0501),
    callAnswer(0x0502),
    callReject(0x0503),
    callEnd(0x0504),
    callDial(0x0505),
    callDialResult(0x0506),
    callDtmf(0x0507),
    hotspotSet(0x0600),
    hotspotState(0x0601),
    ringGateway(0x0602),
    ;

    companion object {
        fun fromCode(code: Int): MessageType? = entries.firstOrNull { it.code == code }
    }
}

/**
 * One protocol message: a `u16` type and a TLV body. Encode and decode with [MessageCodec],
 * or seal and open through [SecureSession].
 */
sealed class Message {
    /** The `u16` type code. */
    abstract val typeCode: Int

    /** The catalogue type, or null for [Unknown]. */
    val type: MessageType? get() = MessageType.fromCode(typeCode)

    /** Encodes this message as `u16 type || TLV body`. */
    fun encode(): ByteArray = MessageCodec.encode(this)

    // Session

    data object Ping : Message() {
        override val typeCode: Int get() = MessageType.ping.code
    }

    data object Pong : Message() {
        override val typeCode: Int get() = MessageType.pong.code
    }

    data class Bye(val reason: ByeReason) : Message() {
        override val typeCode: Int get() = MessageType.bye.code
    }

    /** `ErrorMessage` (0x0004) in PROTOCOL.md. */
    data class Error(val code: Int, val message: String) : Message() {
        override val typeCode: Int get() = MessageType.error.code
    }

    // Status

    data class GatewayStatus(
        val batteryPercent: Int,
        val charging: Boolean,
        val sims: List<SimInfo>,
        val hotspotEnabled: Boolean,
        val deviceName: String,
    ) : Message() {
        override val typeCode: Int get() = MessageType.gatewayStatus.code
    }

    // SMS

    data class SmsSyncRequest(val sinceMillis: Long) : Message() {
        override val typeCode: Int get() = MessageType.smsSyncRequest.code
    }

    data class SmsBatch(val messages: List<Sms>, val isLast: Boolean) : Message() {
        override val typeCode: Int get() = MessageType.smsBatch.code
    }

    data class SmsReceived(val message: Sms) : Message() {
        override val typeCode: Int get() = MessageType.smsReceived.code
    }

    data class SmsSend(
        val requestId: Long,
        val address: String,
        val body: String,
        val simSlot: Int? = null,
    ) : Message() {
        override val typeCode: Int get() = MessageType.smsSend.code
    }

    data class SmsSendResult(
        val requestId: Long,
        val ok: Boolean,
        val error: ErrorInfo? = null,
        val message: Sms? = null,
    ) : Message() {
        override val typeCode: Int get() = MessageType.smsSendResult.code
    }

    // Contacts

    data object ContactsSyncRequest : Message() {
        override val typeCode: Int get() = MessageType.contactsSyncRequest.code
    }

    data class ContactsBatch(val contacts: List<Contact>, val isLast: Boolean) : Message() {
        override val typeCode: Int get() = MessageType.contactsBatch.code
    }

    // Call log

    data class CallLogSyncRequest(val sinceMillis: Long) : Message() {
        override val typeCode: Int get() = MessageType.callLogSyncRequest.code
    }

    data class CallLogBatch(val entries: List<CallLogEntry>, val isLast: Boolean) : Message() {
        override val typeCode: Int get() = MessageType.callLogBatch.code
    }

    // Calls

    data class CallIncoming(val callId: String, val number: String, val simSlot: Int? = null) : Message() {
        override val typeCode: Int get() = MessageType.callIncoming.code
    }

    data class CallStateChanged(
        val callId: String,
        val state: CallState,
        val endReason: CallEndReason? = null,
    ) : Message() {
        override val typeCode: Int get() = MessageType.callStateChanged.code
    }

    data class CallAnswer(val callId: String) : Message() {
        override val typeCode: Int get() = MessageType.callAnswer.code
    }

    data class CallReject(val callId: String) : Message() {
        override val typeCode: Int get() = MessageType.callReject.code
    }

    data class CallEnd(val callId: String) : Message() {
        override val typeCode: Int get() = MessageType.callEnd.code
    }

    data class CallDial(val requestId: Long, val number: String, val simSlot: Int? = null) : Message() {
        override val typeCode: Int get() = MessageType.callDial.code
    }

    data class CallDialResult(
        val requestId: Long,
        val ok: Boolean,
        val callId: String? = null,
        val error: ErrorInfo? = null,
    ) : Message() {
        override val typeCode: Int get() = MessageType.callDialResult.code
    }

    data class CallDtmf(val callId: String, val digits: String) : Message() {
        override val typeCode: Int get() = MessageType.callDtmf.code
    }

    // Device

    data class HotspotSet(val enabled: Boolean) : Message() {
        override val typeCode: Int get() = MessageType.hotspotSet.code
    }

    data class HotspotState(
        val enabled: Boolean,
        val ssid: String? = null,
        val passphrase: String? = null,
    ) : Message() {
        override val typeCode: Int get() = MessageType.hotspotState.code
    }

    data class RingGateway(val start: Boolean) : Message() {
        override val typeCode: Int get() = MessageType.ringGateway.code
    }

    /** A message whose type code this version does not know. [body] is kept unparsed. */
    class Unknown(override val typeCode: Int, body: ByteArray) : Message() {
        private val bodyBytes = body.copyOf()

        init {
            require(typeCode in 0..0xffff) { "type code must fit in u16" }
        }

        val body: ByteArray get() = bodyBytes.copyOf()

        override fun equals(other: Any?): Boolean =
            other is Unknown && other.typeCode == typeCode && other.bodyBytes.contentEquals(bodyBytes)

        override fun hashCode(): Int = typeCode * 31 + bodyBytes.contentHashCode()

        override fun toString(): String = "Unknown(typeCode=0x${typeCode.toString(16)}, body=${bodyBytes.size} bytes)"
    }
}

// Nested types

data class SimInfo(
    val slot: Int,
    val carrierName: String,
    val signalLevel: Int,
    val networkType: NetworkType,
)

data class Sms(
    val id: Long,
    val threadId: Long,
    val address: String,
    val body: String,
    val timestampMillis: Long,
    val direction: SmsDirection,
    val read: Boolean,
    val simSlot: Int? = null,
)

data class ErrorInfo(val code: Int, val message: String)

data class PhoneNumber(val number: String, val label: String)

data class Contact(
    val id: String,
    val displayName: String,
    val phones: List<PhoneNumber>,
    val photoJpeg: ByteArray? = null,
) {
    override fun equals(other: Any?): Boolean =
        other is Contact &&
            id == other.id &&
            displayName == other.displayName &&
            phones == other.phones &&
            photoJpeg.contentEquals(other.photoJpeg)

    override fun hashCode(): Int =
        ((id.hashCode() * 31 + displayName.hashCode()) * 31 + phones.hashCode()) * 31 + photoJpeg.contentHashCode()
}

data class CallLogEntry(
    val id: Long,
    val number: String,
    val cachedName: String? = null,
    val timestampMillis: Long,
    val durationSec: Int,
    val kind: CallLogKind,
    val simSlot: Int? = null,
)
