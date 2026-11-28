package io.github.am28z.phonebridge.bridge

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.telephony.SmsManager
import android.telephony.SubscriptionManager
import io.github.am28z.phonebridge.bridge.data.CallLogRepository
import io.github.am28z.phonebridge.bridge.transport.Link
import io.github.am28z.phonebridge.protocol.ByeReason
import io.github.am28z.phonebridge.protocol.CallEndReason
import io.github.am28z.phonebridge.protocol.CallLogEntry
import io.github.am28z.phonebridge.protocol.CallLogKind
import io.github.am28z.phonebridge.protocol.CallState
import io.github.am28z.phonebridge.protocol.Contact
import io.github.am28z.phonebridge.protocol.ErrorInfo
import io.github.am28z.phonebridge.protocol.FrameReader
import io.github.am28z.phonebridge.protocol.Framing
import io.github.am28z.phonebridge.protocol.GatewayHandshake
import io.github.am28z.phonebridge.protocol.HandshakeException
import io.github.am28z.phonebridge.protocol.Message
import io.github.am28z.phonebridge.protocol.NetworkType
import io.github.am28z.phonebridge.protocol.PhoneNumber
import io.github.am28z.phonebridge.protocol.SecureSession
import io.github.am28z.phonebridge.protocol.SimInfo
import io.github.am28z.phonebridge.protocol.Sms
import io.github.am28z.phonebridge.protocol.SmsDirection

/**
 * One encrypted session with the iPhone over a [Link]. Runs the gateway side of the handshake,
 * then serves sync requests and commands. Blocks the calling thread until the link closes.
 */
class GatewaySession(private val core: GatewayCore, private val link: Link) {
  private val reader = FrameReader()
  private var session: SecureSession? = null
  /** The control session's keys, once the client has confirmed it; used to bind audio. */
  val secureSession: SecureSession? get() = if (isReady) session else null
  private val writeLock = Any()
  /** Seals and writes on one thread: keeps envelope counters in order and off the main thread. */
  private val writer = java.util.concurrent.Executors.newSingleThreadExecutor()
  private val syncer = java.util.concurrent.Executors.newSingleThreadExecutor()
  /** Contacts can be tens of thousands of rows; a separate thread keeps SMS and calls first. */
  private val contactsSyncer = java.util.concurrent.Executors.newSingleThreadExecutor()
  /** True once the client's first envelope opened; the gateway sends nothing encrypted before that. */
  @Volatile var isReady = false
    private set
  @Volatile private var clientConfirmed = false
  val linkKind: String get() = link.kind
  private val ctx: Context get() = core.context

  fun run() {
    val buffer = ByteArray(8192)
    try {
      while (true) {
        val n = link.input.read(buffer)
        if (n < 0) break
        for (frame in reader.feed(buffer.copyOf(n))) onFrame(frame)
      }
    } catch (e: Exception) {
      core.log("session: closed (${e.javaClass.simpleName})")
    } finally {
      isReady = false
      syncer.shutdownNow()
      contactsSyncer.shutdownNow()
      writer.shutdownNow()
      runCatching { link.close() }
    }
  }

  fun close(reason: String) {
    if (reason == "unpaired") send(Message.Bye(ByeReason.unpaired))
    runCatching { link.close() }
  }

  private fun onFrame(frame: ByteArray) {
    val s = session
    if (s == null) {
      handshake(frame)
      return
    }
    val message = s.openMessage(frame)
    if (!clientConfirmed) {
      clientConfirmed = true
      isReady = true
      core.log("session: established over ${link.kind}")
      sendStatus()
      core.onSessionReady(this)
    }
    handle(message)
  }

  private fun handshake(hello: ByteArray) {
    try {
      val result = GatewayHandshake(core.staticKey).respond(hello, core.activePairingSecret()) { core.isTrusted(it) }
      writeRaw(result.response)
      session = result.session
      if (!core.isTrusted(result.clientStaticPublicKey)) core.trust(result.clientStaticPublicKey)
    } catch (e: HandshakeException) {
      core.log("session: handshake rejected (${e.kind}, pairing open=${core.activePairingSecret() != null})")
      e.rejectPayload?.let { writeRaw(it) }
      throw e
    }
  }

  // MARK: Incoming

  private fun handle(message: Message) {
    when (message) {
      is Message.Ping -> send(Message.Pong)
      is Message.Pong -> Unit
      is Message.Bye -> {
        if (message.reason == ByeReason.unpaired) core.unpair()
        runCatching { link.close() }
      }
      // Syncs read content providers and can take seconds; keep the reader free for calls.
      is Message.SmsSyncRequest -> background { syncSms(message.sinceMillis) }
      is Message.ContactsSyncRequest -> background(contactsSyncer) { syncContacts() }
      is Message.CallLogSyncRequest -> background { syncCallLog(message.sinceMillis) }
      is Message.SmsSend -> {
        // A repeat of a request that already went out must never send the SMS twice.
        if (core.firstSmsRequest(message.requestId)) sendSms(message.requestId, message.address, message.body, message.simSlot)
        else core.log("sms: repeated request ignored")
      }
      // A command can arrive late, after a reconnect. It must only act on the call it names.
      is Message.CallAnswer -> if (core.isCurrentCall(message.callId)) core.calls.answer() else core.log("call: answer for another call ignored")
      is Message.CallReject -> if (core.isCurrentCall(message.callId)) core.calls.reject() else core.log("call: reject for another call ignored")
      is Message.CallEnd -> if (core.isCurrentCall(message.callId)) core.calls.end() else core.log("call: end for another call ignored")
      is Message.CallDtmf -> if (core.isCurrentCall(message.callId)) core.calls.dtmf(message.digits)
      is Message.CallDial -> {
        val (seen, earlierId) = core.earlierDial(message.requestId)
        if (seen) {
          core.log("call: repeated dial request ignored")
          send(Message.CallDialResult(message.requestId, earlierId != null, earlierId,
            if (earlierId != null) null else ErrorInfo(1, "dial failed")))
        } else {
          val callId = "dial-${message.requestId}"
          core.expectOutgoingCall(callId)
          val ok = core.calls.dial(message.number, message.simSlot)
          core.rememberDial(message.requestId, if (ok) callId else null)
          send(Message.CallDialResult(message.requestId, ok, if (ok) callId else null,
            if (ok) null else ErrorInfo(1, "dial failed")))
        }
      }
      is Message.HotspotSet -> setHotspot(message.enabled)
      is Message.RingGateway -> if (message.start) core.ring.start() else core.ring.stop()
      else -> core.log("session: ignored ${message.javaClass.simpleName}")
    }
  }

  private fun syncSms(since: Long) {
    val rows = runCatching { core.sms.query(since) }.getOrElse { emptyList() }
    core.log("sync: sms ${rows.size}")
    val slots = core.status.slotsBySubscription()
    val messages = rows.map { r ->
      Sms(r.id, r.threadId, r.address, r.body, r.timestampMillis,
        if (r.outgoing) SmsDirection.outgoing else SmsDirection.incoming, r.read, r.subscriptionId?.let { slots[it] })
    }
    batched(messages, SMS_BATCH) { chunk, last -> send(Message.SmsBatch(chunk, last)) }
  }

  private fun syncContacts() {
    val rows = runCatching { core.contacts.query() }.getOrElse { emptyList() }
    core.log("sync: contacts ${rows.size}")
    val contacts = rows.map { c -> Contact(c.id.toString(), c.displayName, c.phones.map { PhoneNumber(it.number, it.label) }, c.photoJpeg) }
    // Batch by size: photos dominate, frames are capped at 256 KiB.
    val chunk = ArrayList<Contact>()
    var bytes = 0
    for (c in contacts) {
      val size = 64 + c.displayName.length * 3 + c.phones.size * 48 + (c.photoJpeg?.size ?: 0)
      if (chunk.isNotEmpty() && bytes + size > CONTACT_BATCH_BYTES) {
        send(Message.ContactsBatch(chunk.toList(), false))
        chunk.clear(); bytes = 0
      }
      chunk += c; bytes += size
    }
    send(Message.ContactsBatch(chunk.toList(), true))
  }

  private fun syncCallLog(since: Long) {
    val rows = runCatching { core.callLog.query(since) }.getOrElse { emptyList() }
    core.log("sync: calls ${rows.size}")
    val entries = rows.map { r ->
      CallLogEntry(r.id, r.number, r.cachedName, r.timestampMillis, r.durationSec.toInt(), kind(r.kind), null)
    }
    batched(entries, CALL_BATCH) { chunk, last -> send(Message.CallLogBatch(chunk, last)) }
  }

  private fun kind(k: CallLogRepository.Kind) = when (k) {
    CallLogRepository.Kind.INCOMING -> CallLogKind.incoming
    CallLogRepository.Kind.OUTGOING -> CallLogKind.outgoing
    CallLogRepository.Kind.MISSED -> CallLogKind.missed
    CallLogRepository.Kind.REJECTED -> CallLogKind.rejected
    CallLogRepository.Kind.BLOCKED -> CallLogKind.blocked
  }

  private fun background(executor: java.util.concurrent.ExecutorService = syncer, block: () -> Unit) {
    if (executor.isShutdown) return
    executor.execute {
      val started = System.currentTimeMillis()
      runCatching(block).onFailure { core.log("sync: failed ${it.javaClass.simpleName}") }
      core.log("sync: done in ${System.currentTimeMillis() - started} ms")
    }
  }

  private fun <T> batched(items: List<T>, size: Int, emit: (List<T>, Boolean) -> Unit) {
    if (items.isEmpty()) { emit(emptyList(), true); return }
    val chunks = items.chunked(size)
    chunks.forEachIndexed { i, c -> emit(c, i == chunks.lastIndex) }
  }

  @SuppressLint("MissingPermission")
  private fun sendSms(requestId: Long, address: String, body: String, simSlot: Int?) {
    core.log("sms: sending (${body.length} chars)")
    try {
      val manager = smsManagerFor(simSlot)
      val parts = manager.divideMessage(body)
      val action = "io.github.am28z.phonebridge.SMS_SENT.$requestId"
      val sent = PendingIntent.getBroadcast(ctx, requestId.toInt(), Intent(action).setPackage(ctx.packageName), PendingIntent.FLAG_IMMUTABLE)
      var remaining = parts.size
      var failed = false
      val receiver = object : BroadcastReceiver() {
        override fun onReceive(c: Context, i: Intent) {
          if (resultCode != android.app.Activity.RESULT_OK) failed = true
          remaining -= 1
          if (remaining <= 0) {
            runCatching { ctx.unregisterReceiver(this) }
            val stamp = System.currentTimeMillis()
            val sms = Sms(-requestId, core.sms.threadIdFor(address), address, body, stamp, SmsDirection.outgoing, true, simSlot)
            core.deliver(Message.SmsSendResult(requestId, !failed, if (failed) ErrorInfo(2, "send failed") else null, if (failed) null else sms))
            core.log(if (failed) "sms: send failed" else "sms: sent")
          }
        }
      }
      ctx.registerReceiver(receiver, IntentFilter(action), Context.RECEIVER_NOT_EXPORTED)
      val intents = ArrayList(List(parts.size) { sent })
      manager.sendMultipartTextMessage(address, null, parts, intents, null)
    } catch (e: Exception) {
      core.log("sms: send error ${e.javaClass.simpleName}")
      send(Message.SmsSendResult(requestId, false, ErrorInfo(2, e.javaClass.simpleName), null))
    }
  }

  @SuppressLint("MissingPermission")
  private fun smsManagerFor(simSlot: Int?): SmsManager {
    val base = ctx.getSystemService(SmsManager::class.java)
    if (simSlot == null) return base
    val subs = ctx.getSystemService(SubscriptionManager::class.java)
    val info = runCatching { subs.getActiveSubscriptionInfoForSimSlotIndex(simSlot) }.getOrNull() ?: return base
    return base.createForSubscriptionId(info.subscriptionId)
  }

  private fun setHotspot(enabled: Boolean) {
    // No public API can toggle tethering; ask on the phone and report the real state back.
    if (enabled != core.hotspot.enabled) HotspotPrompt.show(ctx, core.hotspot.settingsIntent())
    sendHotspotState(core.hotspot.enabled)
  }

  // MARK: Outgoing events

  fun sendStatus() {
    val s = core.status.snapshot()
    send(Message.GatewayStatus(
      s.batteryPercent, s.charging,
      s.sims.map { SimInfo(it.slot, it.carrierName, it.signalLevel, network(it.networkType)) },
      core.hotspot.enabled, s.deviceName,
    ))
  }

  private fun network(label: String) = when (label) {
    "5G" -> NetworkType.nr
    "4G" -> NetworkType.lte
    "3G" -> NetworkType.threeG
    "2G" -> NetworkType.twoG
    else -> NetworkType.unknown
  }

  fun sendSmsReceived(address: String, body: String, timestamp: Long, threadId: Long, slot: Int?) {
    send(Message.SmsReceived(Sms(timestamp, threadId, address, body, timestamp, SmsDirection.incoming, false, slot)))
  }

  fun sendCallIncoming(callId: String, number: String) {
    send(Message.CallIncoming(callId, number, null))
  }

  fun sendCallState(callId: String, active: Boolean) {
    send(Message.CallStateChanged(callId, if (active) CallState.active else CallState.ended,
      if (active) null else CallEndReason.unknown))
  }

  fun sendHotspotState(on: Boolean) {
    send(Message.HotspotState(on, null, null))
  }

  /** Queues a message for this session's client; used for replies that outlive a session. */
  fun post(message: Message) = send(message)

  private fun send(message: Message) {
    val s = session ?: return
    if (writer.isShutdown) return
    writer.execute {
      runCatching { writeRaw(s.seal(message)) }.onFailure { core.log("session: send failed ${it.javaClass.simpleName}") }
    }
  }

  private fun writeRaw(payload: ByteArray) {
    synchronized(writeLock) {
      link.output.write(Framing.encode(payload))
      link.output.flush()
    }
  }

  companion object {
    private const val SMS_BATCH = 200
    private const val CALL_BATCH = 300
    private const val CONTACT_BATCH_BYTES = 200 * 1024
  }
}
