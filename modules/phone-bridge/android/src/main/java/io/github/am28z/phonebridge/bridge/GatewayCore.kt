package io.github.am28z.phonebridge.bridge

import android.annotation.SuppressLint
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ApplicationInfo
import android.graphics.Bitmap
import android.graphics.Color
import android.os.Build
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
    registerLinkTests()
    notifyState()
  }

  /**
   * Link experiments from a computer, without a rebuild:
   * `adb shell am broadcast -a io.github.am28z.phonebridge.LINK_TEST -p io.github.am28z.phonebridge
   * --ez linkParameters false --ez advertiseConnected false`.
   * The receiver demands the DUMP permission, which adb shell holds and installed apps cannot get.
   */
  private val linkTestReceiver = object : BroadcastReceiver() {
    override fun onReceive(c: Context, intent: Intent) {
      val ble = servers.filterIsInstance<BleLinkServer>().firstOrNull() ?: return
      val extras = intent.extras
      if (extras?.containsKey("linkParameters") == true) ble.requestsLinkParameters = extras.getBoolean("linkParameters")
      if (extras?.containsKey("advertiseConnected") == true) ble.advertisesWhileConnected = extras.getBoolean("advertiseConnected")
      if (extras?.containsKey("signal") == true) ble.logsSignal = extras.getBoolean("signal")
      extras?.getString("parameters")?.let { ble.linkParameterChoice = it }
      // Debug builds only: opens pairing so a test client can pair without the screen
      // (the pairing link then appears in logcat, see beginPairing).
      if (isDebuggable() && extras?.getBoolean("beginPairing") == true) beginPairing()
      if (extras?.containsKey("advertise") == true) ble.advertisesAtAll = extras.getBoolean("advertise")
      val startProbe = extras?.containsKey("probe") == true && extras.getBoolean("probe")
      if (extras?.containsKey("probe") == true && !startProbe) linkProbe.stop()
      if (extras?.getBoolean("drop") == true || startProbe) {
        ble.dropCentrals()
        main.postDelayed({
          sessions.forEach { it.close("link test") }
          audio.stop()
        }, 400)
      }
      if (startProbe) {
        // The reverse link replaces the normal one: stop advertising, let the iPhone's link
        // end, then connect back to the address it used.
        val iphone = ble.lastCentral
        if (iphone == null) {
          log("probe: no iPhone has connected yet")
        } else {
          ble.advertisesAtAll = false
          val priority = when (extras?.getString("probePriority")) {
            "high" -> android.bluetooth.BluetoothGatt.CONNECTION_PRIORITY_HIGH
            "balanced" -> android.bluetooth.BluetoothGatt.CONNECTION_PRIORITY_BALANCED
            else -> null
          }
          val keep1m = extras?.getString("probePhy") == "1m"
          main.postDelayed({ linkProbe.start(iphone, priority, keep1m) }, 4000)
        }
      }
      fun onOff(value: Boolean) = if (value) "on" else "off"
      log("test: advertising ${onOff(ble.advertisesAtAll)}, while connected ${onOff(ble.advertisesWhileConnected)}, link parameters ${onOff(ble.requestsLinkParameters)} (${ble.linkParameterChoice}), signal log ${onOff(ble.logsSignal)}, probe ${onOff(startProbe || linkProbe.isRunning)}")
    }
  }
  private var linkTestsRegistered = false
  private val linkProbe by lazy { io.github.am28z.phonebridge.bridge.transport.LinkProbe(context, ::log) }

  private fun registerLinkTests() {
    if (linkTestsRegistered) return
    val filter = IntentFilter(ACTION_LINK_TEST)
    runCatching {
      if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        context.registerReceiver(linkTestReceiver, filter, android.Manifest.permission.DUMP, null, Context.RECEIVER_EXPORTED)
      } else {
        context.registerReceiver(linkTestReceiver, filter, android.Manifest.permission.DUMP, null)
      }
      linkTestsRegistered = true
    }
  }

  fun stopLink() {
    main.removeCallbacksAndMessages(null)
    if (linkTestsRegistered) {
      runCatching { context.unregisterReceiver(linkTestReceiver) }
      linkTestsRegistered = false
    }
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

  /**
   * The iPhone sends a command again when the link died around the time it was written, so
   * the same request can arrive twice. These remember what was already carried out.
   */
  private val seenSmsRequests = object : LinkedHashMap<Long, Boolean>() {
    override fun removeEldestEntry(eldest: MutableMap.MutableEntry<Long, Boolean>) = size > 500
  }
  private val dialResults = object : LinkedHashMap<Long, String?>() {
    override fun removeEldestEntry(eldest: MutableMap.MutableEntry<Long, String?>) = size > 100
  }

  /**
   * True the first time an SMS request ID is seen; false for a repeat, which must not send
   * again. The newest IDs are also kept on disk, so a gateway that restarts between the two
   * copies of a request still recognises the second one.
   */
  fun firstSmsRequest(requestId: Long): Boolean = synchronized(seenSmsRequests) {
    if (seenSmsRequests.isEmpty()) {
      prefs.getString("recentSmsRequests", "")!!.split(',').mapNotNull { it.toLongOrNull() }.forEach { seenSmsRequests[it] = true }
    }
    val first = seenSmsRequests.put(requestId, true) == null
    if (first) prefs.edit().putString("recentSmsRequests", seenSmsRequests.keys.toList().takeLast(50).joinToString(",")).apply()
    first
  }

  /** The call ID given to an earlier dial with this request ID, or null if it is new or failed. */
  fun earlierDial(requestId: Long): Pair<Boolean, String?> = synchronized(dialResults) {
    dialResults.containsKey(requestId) to dialResults[requestId]
  }

  fun rememberDial(requestId: Long, callId: String?) = synchronized(dialResults) { dialResults[requestId] = callId }

  /**
   * True when [callId] names the call the phone is in, ringing or dialing right now. With no
   * call ID on record (the phone is idle, or the gateway restarted mid-call) the command is
   * let through: it cannot hit a different call that the gateway knows about.
   */
  fun isCurrentCall(callId: String): Boolean {
    val monitor = callMonitor ?: return true
    val current = monitor.activeCallId() ?: monitor.pendingOutgoingId
    return current == null || current == callId
  }

  /** Sends to whichever session is up now: a reply can outlive the session that asked. */
  fun deliver(message: io.github.am28z.phonebridge.protocol.Message) {
    sessions.filter { it.isReady }.forEach { it.post(message) }
  }

  fun onSessionReady(session: GatewaySession) {
    notifyState()
    updateNotification()
    // The link drops for a second or two now and then. A call that started, was answered or
    // ended in that gap never reached the iPhone, so tell it where the call stands now.
    when (val call = callMonitor?.snapshot()) {
      is CallMonitor.Snapshot.Ringing -> session.sendCallIncoming(call.callId, call.number)
      is CallMonitor.Snapshot.Active -> session.sendCallState(call.callId, active = true)
      is CallMonitor.Snapshot.Ended -> session.sendCallState(call.callId, active = false)
      null -> Unit
    }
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
    private const val ACTION_LINK_TEST = "io.github.am28z.phonebridge.LINK_TEST"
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
