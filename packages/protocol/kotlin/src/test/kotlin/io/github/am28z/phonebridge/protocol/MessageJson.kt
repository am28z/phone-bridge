package io.github.am28z.phonebridge.protocol

// Mapping between messages and their JSON form in vectors.json. The two directions are written
// separately on purpose: the generator uses messageToJson, the tests use messageFromJson, so a
// mistake in either shows up as a mismatch.

fun messageFromJson(o: Json.Obj): Message = when (val type = o.str("type")) {
    "Ping" -> Message.Ping
    "Pong" -> Message.Pong
    "Bye" -> Message.Bye(ByeReason.valueOf(o.str("reason")))
    "ErrorMessage" -> Message.Error(o.int("code"), o.str("message"))
    "GatewayStatus" -> Message.GatewayStatus(
        batteryPercent = o.int("batteryPercent"),
        charging = o.bool("charging"),
        sims = o.optObjs("sims").map(::simFromJson),
        hotspotEnabled = o.bool("hotspotEnabled"),
        deviceName = o.str("deviceName"),
    )
    "SmsSyncRequest" -> Message.SmsSyncRequest(o.long("sinceMillis"))
    "SmsBatch" -> Message.SmsBatch(o.optObjs("messages").map(::smsFromJson), o.bool("isLast"))
    "SmsReceived" -> Message.SmsReceived(smsFromJson(o.objAt("message")))
    "SmsSend" -> Message.SmsSend(o.long("requestId"), o.str("address"), o.str("body"), o.optInt("simSlot"))
    "SmsSendResult" -> Message.SmsSendResult(
        requestId = o.long("requestId"),
        ok = o.bool("ok"),
        error = o.optObj("error")?.let(::errorInfoFromJson),
        message = o.optObj("message")?.let(::smsFromJson),
    )
    "ContactsSyncRequest" -> Message.ContactsSyncRequest
    "ContactsBatch" -> Message.ContactsBatch(o.optObjs("contacts").map(::contactFromJson), o.bool("isLast"))
    "CallLogSyncRequest" -> Message.CallLogSyncRequest(o.long("sinceMillis"))
    "CallLogBatch" -> Message.CallLogBatch(o.optObjs("entries").map(::callLogEntryFromJson), o.bool("isLast"))
    "CallIncoming" -> Message.CallIncoming(o.str("callId"), o.str("number"), o.optInt("simSlot"))
    "CallStateChanged" -> Message.CallStateChanged(
        callId = o.str("callId"),
        state = CallState.valueOf(o.str("state")),
        endReason = o.optStr("endReason")?.let { CallEndReason.valueOf(it) },
    )
    "CallAnswer" -> Message.CallAnswer(o.str("callId"))
    "CallReject" -> Message.CallReject(o.str("callId"))
    "CallEnd" -> Message.CallEnd(o.str("callId"))
    "CallDial" -> Message.CallDial(o.long("requestId"), o.str("number"), o.optInt("simSlot"))
    "CallDialResult" -> Message.CallDialResult(
        requestId = o.long("requestId"),
        ok = o.bool("ok"),
        callId = o.optStr("callId"),
        error = o.optObj("error")?.let(::errorInfoFromJson),
    )
    "CallDtmf" -> Message.CallDtmf(o.str("callId"), o.str("digits"))
    "HotspotSet" -> Message.HotspotSet(o.bool("enabled"))
    "HotspotState" -> Message.HotspotState(o.bool("enabled"), o.optStr("ssid"), o.optStr("passphrase"))
    "RingGateway" -> Message.RingGateway(o.bool("start"))
    "Unknown" -> Message.Unknown(o.int("typeCode"), o.hex("body"))
    else -> error("unknown message type '$type' in vectors")
}

private fun simFromJson(o: Json.Obj) =
    SimInfo(o.int("slot"), o.str("carrierName"), o.int("signalLevel"), NetworkType.valueOf(o.str("networkType")))

private fun smsFromJson(o: Json.Obj) = Sms(
    id = o.long("id"),
    threadId = o.long("threadId"),
    address = o.str("address"),
    body = o.str("body"),
    timestampMillis = o.long("timestampMillis"),
    direction = SmsDirection.valueOf(o.str("direction")),
    read = o.bool("read"),
    simSlot = o.optInt("simSlot"),
)

private fun errorInfoFromJson(o: Json.Obj) = ErrorInfo(o.int("code"), o.str("message"))

private fun contactFromJson(o: Json.Obj) = Contact(
    id = o.str("id"),
    displayName = o.str("displayName"),
    phones = o.optObjs("phones").map { PhoneNumber(it.str("number"), it.str("label")) },
    photoJpeg = o.optHex("photoJpeg"),
)

private fun callLogEntryFromJson(o: Json.Obj) = CallLogEntry(
    id = o.long("id"),
    number = o.str("number"),
    cachedName = o.optStr("cachedName"),
    timestampMillis = o.long("timestampMillis"),
    durationSec = o.int("durationSec"),
    kind = CallLogKind.valueOf(o.str("kind")),
    simSlot = o.optInt("simSlot"),
)

/** Int64 values beyond 2^53 are written as strings so every JSON reader keeps them exact. */
private fun int64Json(v: Long): Any = if (v > (1L shl 53) || v < -(1L shl 53)) v.toString() else v

private class Fields {
    val pairs = ArrayList<Pair<String, Any?>>()
    fun put(key: String, value: Any?) { if (value != null) pairs.add(key to value) }
    fun build(): Json.Obj = Json.obj(*pairs.toTypedArray())
}

private fun fields(type: String?, block: Fields.() -> Unit): Json.Obj =
    Fields().apply { if (type != null) put("type", type) }.apply(block).build()

fun messageToJson(m: Message): Json.Obj = when (m) {
    Message.Ping -> fields("Ping") {}
    Message.Pong -> fields("Pong") {}
    is Message.Bye -> fields("Bye") { put("reason", m.reason.name) }
    is Message.Error -> fields("ErrorMessage") { put("code", m.code); put("message", m.message) }
    is Message.GatewayStatus -> fields("GatewayStatus") {
        put("batteryPercent", m.batteryPercent)
        put("charging", m.charging)
        put("sims", m.sims.map(::simToJson))
        put("hotspotEnabled", m.hotspotEnabled)
        put("deviceName", m.deviceName)
    }
    is Message.SmsSyncRequest -> fields("SmsSyncRequest") { put("sinceMillis", int64Json(m.sinceMillis)) }
    is Message.SmsBatch -> fields("SmsBatch") { put("messages", m.messages.map(::smsToJson)); put("isLast", m.isLast) }
    is Message.SmsReceived -> fields("SmsReceived") { put("message", smsToJson(m.message)) }
    is Message.SmsSend -> fields("SmsSend") {
        put("requestId", int64Json(m.requestId)); put("address", m.address); put("body", m.body); put("simSlot", m.simSlot)
    }
    is Message.SmsSendResult -> fields("SmsSendResult") {
        put("requestId", int64Json(m.requestId)); put("ok", m.ok)
        put("error", m.error?.let(::errorInfoToJson)); put("message", m.message?.let(::smsToJson))
    }
    Message.ContactsSyncRequest -> fields("ContactsSyncRequest") {}
    is Message.ContactsBatch -> fields("ContactsBatch") { put("contacts", m.contacts.map(::contactToJson)); put("isLast", m.isLast) }
    is Message.CallLogSyncRequest -> fields("CallLogSyncRequest") { put("sinceMillis", int64Json(m.sinceMillis)) }
    is Message.CallLogBatch -> fields("CallLogBatch") { put("entries", m.entries.map(::callLogEntryToJson)); put("isLast", m.isLast) }
    is Message.CallIncoming -> fields("CallIncoming") { put("callId", m.callId); put("number", m.number); put("simSlot", m.simSlot) }
    is Message.CallStateChanged -> fields("CallStateChanged") {
        put("callId", m.callId); put("state", m.state.name); put("endReason", m.endReason?.name)
    }
    is Message.CallAnswer -> fields("CallAnswer") { put("callId", m.callId) }
    is Message.CallReject -> fields("CallReject") { put("callId", m.callId) }
    is Message.CallEnd -> fields("CallEnd") { put("callId", m.callId) }
    is Message.CallDial -> fields("CallDial") { put("requestId", int64Json(m.requestId)); put("number", m.number); put("simSlot", m.simSlot) }
    is Message.CallDialResult -> fields("CallDialResult") {
        put("requestId", int64Json(m.requestId)); put("ok", m.ok); put("callId", m.callId); put("error", m.error?.let(::errorInfoToJson))
    }
    is Message.CallDtmf -> fields("CallDtmf") { put("callId", m.callId); put("digits", m.digits) }
    is Message.HotspotSet -> fields("HotspotSet") { put("enabled", m.enabled) }
    is Message.HotspotState -> fields("HotspotState") { put("enabled", m.enabled); put("ssid", m.ssid); put("passphrase", m.passphrase) }
    is Message.RingGateway -> fields("RingGateway") { put("start", m.start) }
    is Message.Unknown -> fields("Unknown") { put("typeCode", m.typeCode); put("body", m.body) }
}

private fun simToJson(s: SimInfo) = fields(null) {
    put("slot", s.slot); put("carrierName", s.carrierName); put("signalLevel", s.signalLevel); put("networkType", s.networkType.name)
}

private fun smsToJson(s: Sms) = fields(null) {
    put("id", int64Json(s.id)); put("threadId", int64Json(s.threadId)); put("address", s.address); put("body", s.body)
    put("timestampMillis", int64Json(s.timestampMillis)); put("direction", s.direction.name); put("read", s.read); put("simSlot", s.simSlot)
}

private fun errorInfoToJson(e: ErrorInfo) = fields(null) { put("code", e.code); put("message", e.message) }

private fun contactToJson(c: Contact) = fields(null) {
    put("id", c.id); put("displayName", c.displayName)
    put("phones", c.phones.map { p -> fields(null) { put("number", p.number); put("label", p.label) } })
    put("photoJpeg", c.photoJpeg)
}

private fun callLogEntryToJson(e: CallLogEntry) = fields(null) {
    put("id", int64Json(e.id)); put("number", e.number); put("cachedName", e.cachedName)
    put("timestampMillis", int64Json(e.timestampMillis)); put("durationSec", e.durationSec); put("kind", e.kind.name); put("simSlot", e.simSlot)
}
