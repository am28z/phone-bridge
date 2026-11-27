package io.github.am28z.phonebridge.bridge

import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.ApplicationInfo
import android.graphics.Bitmap
import android.graphics.Color
import android.os.Handler
import android.os.Looper
import android.util.Base64
import android.util.Log
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import io.github.am28z.phonebridge.bridge.data.CallLogRepository
import io.github.am28z.phonebridge.bridge.data.ContactsRepository
import io.github.am28z.phonebridge.bridge.data.SmsRepository
import io.github.am28z.phonebridge.bridge.device.HotspotController
import io.github.am28z.phonebridge.bridge.device.RingController
import io.github.am28z.phonebridge.bridge.device.StatusMonitor
import io.github.am28z.phonebridge.bridge.telephony.CallController
import io.github.am28z.phonebridge.bridge.telephony.CallMonitor
import io.github.am28z.phonebridge.bridge.transport.BleLinkServer
import io.github.am28z.phonebridge.bridge.transport.Link
import io.github.am28z.phonebridge.bridge.transport.LinkServer
import io.github.am28z.phonebridge.bridge.transport.TcpLinkServer
import io.github.am28z.phonebridge.protocol.PairingPayload
import io.github.am28z.phonebridge.protocol.X25519KeyPair
import java.io.ByteArrayOutputStream
import java.security.SecureRandom
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.CopyOnWriteArrayList

/**
 * Process-wide gateway state: keys and pairing, link servers, active sessions, and the
 * telephony/SMS sources that feed them. Message content is never logged; logs carry counts.
 */
class GatewayCore private constructor(val context: Context) {
  private val prefs = context.getSharedPreferences("phonebridge", Context.MODE_PRIVATE)
  private val main = Handler(Looper.getMainLooper())

  val sms = SmsRepository(context)
  val contacts = ContactsRepository(context)
  val callLog = CallLogRepository(context)
  val status = StatusMonitor(context)
  val calls = CallController(context)
  val ring = RingController(context)
  val hotspot = HotspotController(context) { on -> broadcast { it.sendHotspotState(on) }; notifyState() }

  private val servers = mutableListOf<LinkServer>()
  val helper = io.github.am28z.phonebridge.bridge.audio.HelperServer(context, ::log)
  private val audio = io.github.am28z.phonebridge.bridge.audio.AudioRelay(
    helper, { sessions.mapNotNull { it.secureSession } }, ::log,
  )
  private val sessions = CopyOnWriteArrayList<GatewaySession>()
  private var callMonitor: CallMonitor? = null
  @Volatile private var pairingSecret: ByteArray? = null
  private val logLines = ArrayDeque<String>()

  /** Listener for the JS module: state changes and log lines. */
  var listener: ((event: String, payload: Map<String, Any?>) -> Unit)? = null

  // MARK: Keys and pairing

  val gatewayId: String
    get() = prefs.getString("gatewayId", null) ?: randomHex(8).also { prefs.edit().putString("gatewayId", it).apply() }

  val gatewayIdBytes: ByteArray get() = gatewayId.chunked(2).map { it.toInt(16).toByte() }.toByteArray()

  val staticKey: X25519KeyPair
    get() {
      prefs.getString("staticKey", null)?.let { return X25519KeyPair.fromPrivateKey(Base64.decode(it, Base64.NO_WRAP)) }
      val key = X25519KeyPair.generate()
      prefs.edit().putString("staticKey", Base64.encodeToString(key.privateKey, Base64.NO_WRAP)).apply()
      return key
    }

  fun isTrusted(clientStaticPublicKey: ByteArray): Boolean =
    trustedClients().contains(Base64.encodeToString(clientStaticPublicKey, Base64.NO_WRAP))

  private fun trustedClients(): Set<String> = prefs.getStringSet("trustedClients", emptySet()) ?: emptySet()

  fun trust(clientStaticPublicKey: ByteArray) {
    // One iPhone per gateway: a new pairing replaces the previous one.
    prefs.edit().putStringSet("trustedClients", setOf(Base64.encodeToString(clientStaticPublicKey, Base64.NO_WRAP))).apply()
    pairingSecret = null
    log("pairing: iPhone paired")
    notifyState()
  }

  fun isPaired(): Boolean = trustedClients().isNotEmpty()

  fun activePairingSecret(): ByteArray? = pairingSecret

  fun beginPairing(): Pair<String, String> {
    val secret = PairingPayload.generateSecret()
    pairingSecret = secret
    val payload = PairingPayload(gatewayId, utf8Prefix(status.snapshot().deviceName, 120).ifEmpty { "Android" }, staticKey.publicKey, secret)
    val uri = payload.uri()
    log("pairing: code shown")
    // Debug builds only: lets the iOS simulator pair with an emulator gateway in tests.
    if (isDebuggable()) Log.d(TAG, "pairing-uri $uri")
    return uri to qrPngBase64(uri)
  }

  fun endPairing() {
    pairingSecret = null
  }

  fun unpair() {
    prefs.edit().remove("trustedClients").apply()
    sessions.forEach { it.close("unpaired") }
    log("pairing: removed")
    notifyState()
  }

  fun isEnabled(): Boolean = prefs.getBoolean("enabled", false)

  fun setEnabled(enabled: Boolean) {
    prefs.edit().putBoolean("enabled", enabled).apply()
  }

  // MARK: Link

  fun startLink() {
    if (servers.isNotEmpty()) return
    val ble = BleLinkServer(context, gatewayIdBytes, ::log)
    ble.onAudioLink = { link -> audio.serve(link) }
    servers += ble
    helper.start()
    runCatching { ble.start(::onLink) }.onFailure { log("ble: start failed ${it.javaClass.simpleName}") }
    if (isDebuggable()) {
      val tcp = TcpLinkServer(TcpLinkServer.DEFAULT_PORT, ::log)
      servers += tcp
      runCatching { tcp.start(::onLink) }.onFailure { log("tcp: start failed ${it.javaClass.simpleName}") }
    }
    callMonitor = CallMonitor(context, callListener).also { runCatching { it.start() } }
    runCatching { hotspot.start() }
    scheduleStatus()
    notifyState()
  }

  fun stopLink() {
    main.removeCallbacksAndMessages(null)
    sessions.forEach { it.close("shutdown") }
    servers.forEach { it.stop() }
    servers.clear()
    audio.stop()
    helper.stop()
    callMonitor?.stop()
    callMonitor = null
    hotspot.stop()
    ring.stop()
    notifyState()
  }

  private fun onLink(link: Link) {
    val session = GatewaySession(this, link)
    sessions += session
    notifyState()
    session.run()
    sessions -= session
    notifyState()
  }

  /** Remembers the call ID returned to the iPhone so later state changes use the same ID. */
  fun expectOutgoingCall(callId: String) {
    callMonitor?.pendingOutgoingId = callId
  }

  fun onSessionReady() {
    notifyState()
    updateNotification()
  }

  /** iOS does not wake a suspended app for L2CAP data; a GATT notification does. */
  private fun wakeClients() {
    // Let the session writer put the message on the channel first.
    main.postDelayed({ servers.filterIsInstance<BleLinkServer>().forEach { it.wake() } }, 50)
  }

  private inline fun broadcast(block: (GatewaySession) -> Unit) {
    sessions.filter { it.isReady }.forEach(block)
  }

  private fun scheduleStatus() {
    main.postDelayed(object : Runnable {
      override fun run() {
        broadcast { it.sendStatus() }
        updateNotification()
        main.postDelayed(this, STATUS_INTERVAL_MS)
      }
    }, STATUS_INTERVAL_MS)
  }

  // MARK: Sources

  fun onSmsReceived(address: String, body: String, timestamp: Long, subscriptionId: Int?) {
    log("sms: received (${body.length} chars)")
    val threadId = sms.threadIdFor(address)
    val slot = status.subscriptionSlot(subscriptionId)
    broadcast { it.sendSmsReceived(address, body, timestamp, threadId, slot) }
    wakeClients()
  }

  private val callListener = object : CallMonitor.Listener {
    override fun onRinging(callId: String, number: String) {
      log("call: ringing")
      broadcast { it.sendCallIncoming(callId, number) }
      wakeClients()
    }

    override fun onOffHook(callId: String) {
      log("call: active")
      broadcast { it.sendCallState(callId, active = true) }
      wakeClients()
      audio.setCallActive(true)
    }

    override fun onIdle(callId: String) {
      log("call: ended")
      broadcast { it.sendCallState(callId, active = false) }
      wakeClients()
      audio.setCallActive(false)
    }
  }

  // MARK: State for the UI

  fun stateMap(): Map<String, Any?> = mapOf(
    "running" to servers.isNotEmpty(),
    "bluetoothOn" to (context.getSystemService(android.bluetooth.BluetoothManager::class.java)?.adapter?.isEnabled == true),
    "connected" to sessions.any { it.isReady },
    "linkKind" to sessions.firstOrNull { it.isReady }?.linkKind,
    "paired" to isPaired(),
    "pairing" to (pairingSecret != null),
    "audioHelper" to helper.isConnected,
  )

  fun statusLine(): String {
    val fa = context.resources.configuration.locales[0].language == "fa"
    val connected = sessions.any { it.isReady }
    return when {
      connected -> if (fa) "به آیفون وصل است" else "Connected to iPhone"
      isPaired() -> if (fa) "در انتظار آیفون" else "Waiting for iPhone"
      else -> if (fa) "برای جفت کردن آیفون، برنامه را باز کنید" else "Open the app to pair your iPhone"
    }
  }

  private fun updateNotification() {
    if (servers.isNotEmpty()) GatewayService.updateNotification(context, statusLine())
  }

  fun notifyState() {
    main.post {
      listener?.invoke("state", stateMap())
      updateNotification()
    }
  }

  @SuppressLint("SimpleDateFormat")
  fun log(line: String) {
    val stamped = "${SimpleDateFormat("HH:mm:ss", Locale.US).format(Date())} $line"
    synchronized(logLines) {
      logLines.addLast(stamped)
      while (logLines.size > 300) logLines.removeFirst()
    }
    Log.i(TAG, line)
    main.post { listener?.invoke("log", mapOf("line" to stamped)) }
  }

  fun logs(): List<String> = synchronized(logLines) { logLines.toList() }

  private fun isDebuggable() = (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0

  private fun qrPngBase64(text: String): String {
    val size = 720
    val matrix = QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, size, size, mapOf(EncodeHintType.MARGIN to 1))
    val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
    for (x in 0 until size) for (y in 0 until size) bitmap.setPixel(x, y, if (matrix[x, y]) Color.BLACK else Color.WHITE)
    val out = ByteArrayOutputStream()
    bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)
    return Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP)
  }

  companion object {
    private const val TAG = "PhoneBridge"
    private const val STATUS_INTERVAL_MS = 60_000L
    @Volatile private var instance: GatewayCore? = null

    fun get(context: Context): GatewayCore =
      instance ?: synchronized(this) { instance ?: GatewayCore(context.applicationContext).also { instance = it } }

    /** Longest prefix of [text] whose UTF-8 encoding fits in [maxBytes], cut on code point boundaries. */
    private fun utf8Prefix(text: String, maxBytes: Int): String {
      val out = StringBuilder()
      var used = 0
      var i = 0
      while (i < text.length) {
        val cp = text.codePointAt(i)
        val size = String(Character.toChars(cp)).toByteArray(Charsets.UTF_8).size
        if (used + size > maxBytes) break
        out.appendCodePoint(cp)
        used += size
        i += Character.charCount(cp)
      }
      return out.toString()
    }

    private fun randomHex(bytes: Int): String {
      val b = ByteArray(bytes)
      SecureRandom().nextBytes(b)
      return b.joinToString("") { "%02x".format(it) }
    }
  }
}
