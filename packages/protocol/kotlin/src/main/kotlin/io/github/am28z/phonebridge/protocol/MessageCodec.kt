package io.github.am28z.phonebridge.protocol

/** Encodes and decodes messages: `u16 type || TLV body`. Field tags follow PROTOCOL.md. */
object MessageCodec {
    fun encode(message: Message): ByteArray {
        val w = TlvWriter()
        when (message) {
            Message.Ping, Message.Pong, Message.ContactsSyncRequest -> Unit
            is Message.Bye -> w.int32(1, message.reason.wire)
            is Message.Error -> {
                w.int32(1, message.code)
                w.string(2, message.message)
            }
            is Message.GatewayStatus -> {
                w.int32(1, message.batteryPercent)
                w.bool(2, message.charging)
                for (sim in message.sims) w.message(3) { writeSimInfo(sim) }
                w.bool(4, message.hotspotEnabled)
                w.string(5, message.deviceName)
            }
            is Message.SmsSyncRequest -> w.int64(1, message.sinceMillis)
            is Message.SmsBatch -> {
                for (sms in message.messages) w.message(1) { writeSms(sms) }
                w.bool(2, message.isLast)
            }
            is Message.SmsReceived -> w.message(1) { writeSms(message.message) }
            is Message.SmsSend -> {
                w.int64(1, message.requestId)
                w.string(2, message.address)
                w.string(3, message.body)
                w.int32OrSkip(4, message.simSlot)
            }
            is Message.SmsSendResult -> {
                w.int64(1, message.requestId)
                w.bool(2, message.ok)
                message.error?.let { e -> w.message(3) { writeErrorInfo(e) } }
                message.message?.let { s -> w.message(4) { writeSms(s) } }
            }
            is Message.ContactsBatch -> {
                for (contact in message.contacts) w.message(1) { writeContact(contact) }
                w.bool(2, message.isLast)
            }
            is Message.CallLogSyncRequest -> w.int64(1, message.sinceMillis)
            is Message.CallLogBatch -> {
                for (entry in message.entries) w.message(1) { writeCallLogEntry(entry) }
                w.bool(2, message.isLast)
            }
            is Message.CallIncoming -> {
                w.string(1, message.callId)
                w.string(2, message.number)
                w.int32OrSkip(3, message.simSlot)
            }
            is Message.CallStateChanged -> {
                w.string(1, message.callId)
                w.int32(2, message.state.wire)
                message.endReason?.let { w.int32(3, it.wire) }
            }
            is Message.CallAnswer -> w.string(1, message.callId)
            is Message.CallReject -> w.string(1, message.callId)
            is Message.CallEnd -> w.string(1, message.callId)
            is Message.CallDial -> {
                w.int64(1, message.requestId)
                w.string(2, message.number)
                w.int32OrSkip(3, message.simSlot)
            }
            is Message.CallDialResult -> {
                w.int64(1, message.requestId)
                w.bool(2, message.ok)
                w.stringOrSkip(3, message.callId)
                message.error?.let { e -> w.message(4) { writeErrorInfo(e) } }
            }
            is Message.CallDtmf -> {
                w.string(1, message.callId)
                w.string(2, message.digits)
            }
            is Message.HotspotSet -> w.bool(1, message.enabled)
            is Message.HotspotState -> {
                w.bool(1, message.enabled)
                w.stringOrSkip(2, message.ssid)
                w.stringOrSkip(3, message.passphrase)
            }
            is Message.RingGateway -> w.bool(1, message.start)
            is Message.Unknown -> return concat(typePrefix(message.typeCode), message.body)
        }
        return concat(typePrefix(message.typeCode), w.toByteArray())
    }

    /** Decodes `u16 type || TLV body`. Unknown type codes decode to [Message.Unknown]. Throws [CodecException]. */
    fun decode(data: ByteArray): Message {
        if (data.size < 2) throw CodecException(CodecException.Kind.truncated, null, "message shorter than its type code")
        val typeCode = ((data[0].toInt() and 0xff) shl 8) or (data[1].toInt() and 0xff)
        val type = MessageType.fromCode(typeCode)
            ?: return Message.Unknown(typeCode, data.copyOfRange(2, data.size))
        val r = TlvReader.parse(data, 2, data.size - 2)
        return when (type) {
            MessageType.ping -> Message.Ping
            MessageType.pong -> Message.Pong
            MessageType.bye -> Message.Bye(r.enum(1, ByeReason::fromWire))
            MessageType.error -> Message.Error(r.int32(1), r.string(2))
            MessageType.gatewayStatus -> Message.GatewayStatus(
                batteryPercent = r.int32(1),
                charging = r.bool(2),
                sims = r.repeated(3, ::readSimInfo),
                hotspotEnabled = r.bool(4),
                deviceName = r.string(5),
            )
            MessageType.smsSyncRequest -> Message.SmsSyncRequest(r.int64(1))
            MessageType.smsBatch -> Message.SmsBatch(r.repeated(1, ::readSms), r.bool(2))
            MessageType.smsReceived -> Message.SmsReceived(r.message(1, ::readSms))
            MessageType.smsSend -> Message.SmsSend(r.int64(1), r.string(2), r.string(3), r.int32OrNull(4))
            MessageType.smsSendResult -> Message.SmsSendResult(
                requestId = r.int64(1),
                ok = r.bool(2),
                error = r.messageOrNull(3, ::readErrorInfo),
                message = r.messageOrNull(4, ::readSms),
            )
            MessageType.contactsSyncRequest -> Message.ContactsSyncRequest
            MessageType.contactsBatch -> Message.ContactsBatch(r.repeated(1, ::readContact), r.bool(2))
            MessageType.callLogSyncRequest -> Message.CallLogSyncRequest(r.int64(1))
            MessageType.callLogBatch -> Message.CallLogBatch(r.repeated(1, ::readCallLogEntry), r.bool(2))
            MessageType.callIncoming -> Message.CallIncoming(r.string(1), r.string(2), r.int32OrNull(3))
            MessageType.callStateChanged -> Message.CallStateChanged(
                callId = r.string(1),
                state = r.enum(2, CallState::fromWire),
                endReason = r.enumOrNull(3, CallEndReason::fromWire),
            )
            MessageType.callAnswer -> Message.CallAnswer(r.string(1))
            MessageType.callReject -> Message.CallReject(r.string(1))
            MessageType.callEnd -> Message.CallEnd(r.string(1))
            MessageType.callDial -> Message.CallDial(r.int64(1), r.string(2), r.int32OrNull(3))
            MessageType.callDialResult -> Message.CallDialResult(
                requestId = r.int64(1),
                ok = r.bool(2),
                callId = r.stringOrNull(3),
                error = r.messageOrNull(4, ::readErrorInfo),
            )
            MessageType.callDtmf -> Message.CallDtmf(r.string(1), r.string(2))
            MessageType.hotspotSet -> Message.HotspotSet(r.bool(1))
            MessageType.hotspotState -> Message.HotspotState(r.bool(1), r.stringOrNull(2), r.stringOrNull(3))
            MessageType.ringGateway -> Message.RingGateway(r.bool(1))
        }
    }

    private fun typePrefix(typeCode: Int) = byteArrayOf((typeCode ushr 8).toByte(), typeCode.toByte())

    private fun TlvWriter.writeSimInfo(sim: SimInfo) {
        int32(1, sim.slot)
        string(2, sim.carrierName)
        int32(3, sim.signalLevel)
        int32(4, sim.networkType.wire)
    }

    private fun readSimInfo(r: TlvReader) = SimInfo(
        slot = r.int32(1),
        carrierName = r.string(2),
        signalLevel = r.int32(3),
        networkType = r.enum(4, NetworkType::fromWire),
    )

    private fun TlvWriter.writeSms(sms: Sms) {
        int64(1, sms.id)
        int64(2, sms.threadId)
        string(3, sms.address)
        string(4, sms.body)
        int64(5, sms.timestampMillis)
        int32(6, sms.direction.wire)
        bool(7, sms.read)
        int32OrSkip(8, sms.simSlot)
    }

    private fun readSms(r: TlvReader) = Sms(
        id = r.int64(1),
        threadId = r.int64(2),
        address = r.string(3),
        body = r.string(4),
        timestampMillis = r.int64(5),
        direction = r.enum(6, SmsDirection::fromWire),
        read = r.bool(7),
        simSlot = r.int32OrNull(8),
    )

    private fun TlvWriter.writeErrorInfo(error: ErrorInfo) {
        int32(1, error.code)
        string(2, error.message)
    }

    private fun readErrorInfo(r: TlvReader) = ErrorInfo(r.int32(1), r.string(2))

    private fun TlvWriter.writeContact(contact: Contact) {
        string(1, contact.id)
        string(2, contact.displayName)
        for (phone in contact.phones) {
            message(3) {
                string(1, phone.number)
                string(2, phone.label)
            }
        }
        bytesOrSkip(4, contact.photoJpeg)
    }

    private fun readContact(r: TlvReader) = Contact(
        id = r.string(1),
        displayName = r.string(2),
        phones = r.repeated(3) { p -> PhoneNumber(p.string(1), p.string(2)) },
        photoJpeg = r.bytesOrNull(4),
    )

    private fun TlvWriter.writeCallLogEntry(entry: CallLogEntry) {
        int64(1, entry.id)
        string(2, entry.number)
        stringOrSkip(3, entry.cachedName)
        int64(4, entry.timestampMillis)
        int32(5, entry.durationSec)
        int32(6, entry.kind.wire)
        int32OrSkip(7, entry.simSlot)
    }

    private fun readCallLogEntry(r: TlvReader) = CallLogEntry(
        id = r.int64(1),
        number = r.string(2),
        cachedName = r.stringOrNull(3),
        timestampMillis = r.int64(4),
        durationSec = r.int32(5),
        kind = r.enum(6, CallLogKind::fromWire),
        simSlot = r.int32OrNull(7),
    )
}
