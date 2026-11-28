package io.github.am28z.phonebridge.bridge.transport

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothGattServer
import android.bluetooth.BluetoothGattServerCallback
import android.bluetooth.BluetoothGattService
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothServerSocket
import android.bluetooth.BluetoothSocket
import android.bluetooth.le.AdvertiseCallback
import android.bluetooth.le.AdvertiseData
import android.bluetooth.le.AdvertiseSettings
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.ParcelUuid
import android.util.Log
import java.nio.ByteBuffer
import java.util.UUID
import kotlin.concurrent.thread

/**
 * BLE peripheral: advertises the service, serves the PSM over GATT, and accepts L2CAP CoC
 * connections. The channel is "insecure" at the link layer because every payload is already
 * encrypted end to end (AES-256-GCM, see PROTOCOL.md); this avoids a system pairing prompt.
 */
@SuppressLint("MissingPermission")
class BleLinkServer(
  private val context: Context,
  private val gatewayId: ByteArray,
  private val log: (String) -> Unit,
) : LinkServer {
  private val manager = context.getSystemService(BluetoothManager::class.java)
  private var serverSocket: BluetoothServerSocket? = null
  private var audioSocket: BluetoothServerSocket? = null
  /** Receives each accepted audio channel; runs on that channel's own thread. */
  var onAudioLink: ((Link) -> Unit)? = null
  private var gattServer: BluetoothGattServer? = null
  private var wakeCharacteristic: BluetoothGattCharacteristic? = null
  /** Centrals that subscribed to the wake characteristic. */
  private val wakeSubscribers = java.util.concurrent.CopyOnWriteArraySet<BluetoothDevice>()
  private var wakeCounter = 0
  @Volatile private var running = false
  /** Addresses of the centrals connected right now. */
  private val connected = java.util.concurrent.CopyOnWriteArraySet<String>()
  private var advertising = false

  /**
   * Switches for link experiments, set over adb (see GatewayCore.linkTestReceiver and
   * docs/testing-on-devices.md). They apply from the next connection.
   *
   * Parameter requests are off by default. Android's presets all carry a 5 s supervision
   * timeout. With an iPhone 13 on iOS 27.2 links died under either timeout, and a drop cost
   * 7.7 s with the 5 s timeout against 2 s with iOS's own 720 ms. See "The Bluetooth link"
   * in docs/decisions.md for the numbers.
   */
  @Volatile var requestsLinkParameters = false
  /** Off: the gateway stops advertising, so the iPhone cannot connect in the normal direction. */
  @Volatile var advertisesAtAll = true
    set(value) {
      field = value
      updateAdvertising()
    }
  /** The central that connected most recently; the reverse-link probe connects back to it. */
  @Volatile var lastCentral: BluetoothDevice? = null
    private set
  /**
   * Which of Android's presets to ask for: "balanced" (30-50 ms), "high" (11.25-15 ms, which
   * the iPhone grants as 15 ms) or "low" (100-125 ms). All three come with a 5 s supervision
   * timeout. Exact values need a framework method that Android 12 hides from apps.
   */
  @Volatile var linkParameterChoice = "balanced"
  @Volatile var advertisesWhileConnected = true
    set(value) {
      field = value
      updateAdvertising()
    }
  /**
   * Reads the link's signal strength once a second and logs a summary every ten reads, plus
   * the last read on the disconnect line. The value is this phone's view of the iPhone.
   */
  @Volatile var logsSignal = false
    set(value) {
      field = value
      if (!value) return
      connectedDevices().forEach { openLinkClient(it) }
      signalTimer.post { if (!signalTicking) { signalTicking = true; signalTick.run() } }
    }

  private val advertiseCallback = object : AdvertiseCallback() {
    override fun onStartSuccess(settingsInEffect: AdvertiseSettings) = log("ble: advertising")
    override fun onStartFailure(errorCode: Int) = log("ble: advertise failed code=$errorCode")
  }

  private var onLink: ((Link) -> Unit)? = null
  private var receiverRegistered = false

  /** Bluetooth can be off when the service starts, or toggled later: follow the adapter state. */
  private val stateReceiver = object : BroadcastReceiver() {
    override fun onReceive(c: Context, intent: Intent) {
      when (intent.getIntExtra(BluetoothAdapter.EXTRA_STATE, -1)) {
        BluetoothAdapter.STATE_ON -> {
          log("ble: bluetooth on")
          runCatching { open() }.onFailure { log("ble: start failed ${it.javaClass.simpleName}") }
        }
        BluetoothAdapter.STATE_TURNING_OFF, BluetoothAdapter.STATE_OFF -> {
          if (running) log("ble: bluetooth off")
          close()
        }
      }
    }
  }

  override fun start(onLink: (Link) -> Unit) {
    this.onLink = onLink
    if (!receiverRegistered) {
      val filter = IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED)
      if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        context.registerReceiver(stateReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
      } else {
        context.registerReceiver(stateReceiver, filter)
      }
      receiverRegistered = true
    }
    open()
  }

  @Synchronized
  private fun open() {
    if (running) return
    val onLink = onLink ?: return
    val adapter = manager?.adapter
    if (adapter == null || !adapter.isEnabled) {
      log("ble: bluetooth is off")
      return
    }
    val socket = adapter.listenUsingInsecureL2capChannel()
    running = true
    serverSocket = socket
    val psm = socket.psm
    val audio = runCatching { adapter.listenUsingInsecureL2capChannel() }.getOrNull()
    audioSocket = audio
    log("ble: l2cap psm=$psm audio=${audio?.psm ?: "none"}")
    openGatt(psm, audio?.psm)
    updateAdvertising()
    thread(name = "ble-accept", isDaemon = true) {
      while (running && serverSocket === socket) {
        val client = runCatching { socket.accept() }.getOrNull() ?: break
        log("ble: link accepted")
        thread(name = "ble-link", isDaemon = true) { onLink(BleLink(client)) }
      }
    }
    if (audio != null) {
      thread(name = "ble-audio-accept", isDaemon = true) {
        while (running && audioSocket === audio) {
          val client = runCatching { audio.accept() }.getOrNull() ?: break
          log("ble: audio channel accepted")
          thread(name = "ble-audio", isDaemon = true) { onAudioLink?.invoke(BleLink(client)) ?: runCatching { client.close() } }
        }
      }
    }
  }

  /** Advertises while the server runs; with the test switch off, only while no central is connected. */
  @Synchronized
  private fun updateAdvertising() {
    val advertiser = manager?.adapter?.bluetoothLeAdvertiser ?: return
    val wanted = running && advertisesAtAll && (advertisesWhileConnected || connected.isEmpty())
    if (wanted == advertising) return
    advertising = wanted
    if (!wanted) {
      runCatching { advertiser.stopAdvertising(advertiseCallback) }
      log("ble: advertising paused")
      return
    }
    runCatching {
      advertiser.startAdvertising(
        AdvertiseSettings.Builder()
          .setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_BALANCED)
          .setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_MEDIUM)
          .setConnectable(true)
          .build(),
        AdvertiseData.Builder()
          .addServiceUuid(ParcelUuid(UUID.fromString(BridgeUuids.SERVICE)))
          .setIncludeDeviceName(false)
          .build(),
        advertiseCallback,
      )
    }.onFailure { advertising = false; log("ble: advertise failed ${it.javaClass.simpleName}") }
  }

  private fun openGatt(psm: Int, audioPsm: Int?) {
    val psmValue = ByteBuffer.allocate(2).putShort(psm.toShort()).array()
    val audioPsmValue = audioPsm?.let { ByteBuffer.allocate(2).putShort(it.toShort()).array() }
    val service = BluetoothGattService(UUID.fromString(BridgeUuids.SERVICE), BluetoothGattService.SERVICE_TYPE_PRIMARY)
    service.addCharacteristic(readOnly(BridgeUuids.PSM))
    service.addCharacteristic(readOnly(BridgeUuids.GATEWAY_ID))
    if (audioPsmValue != null) service.addCharacteristic(readOnly(BridgeUuids.AUDIO_PSM))
    val wake = BluetoothGattCharacteristic(
      UUID.fromString(BridgeUuids.WAKE),
      BluetoothGattCharacteristic.PROPERTY_NOTIFY,
      0,
    )
    wake.addDescriptor(BluetoothGattDescriptor(
      UUID.fromString(BridgeUuids.CCCD),
      BluetoothGattDescriptor.PERMISSION_READ or BluetoothGattDescriptor.PERMISSION_WRITE,
    ))
    service.addCharacteristic(wake)
    wakeCharacteristic = wake
    gattServer = manager.openGattServer(context, object : BluetoothGattServerCallback() {
      override fun onConnectionStateChange(device: BluetoothDevice, status: Int, newState: Int) {
        if (newState == android.bluetooth.BluetoothProfile.STATE_DISCONNECTED) {
          val signal = signalAtLoss(device.address)
          if (connected.remove(device.address)) log("ble: central disconnected$signal")
          linkState.remove(device.address)
          wakeSubscribers.remove(device)
          linkClients.remove(device.address)?.let { runCatching { it.close() } }
          updateAdvertising()
        } else if (newState == android.bluetooth.BluetoothProfile.STATE_CONNECTED) {
          if (connected.add(device.address)) log("ble: central connected")
          lastCentral = device
          updateAdvertising()
          if (logsSignal || (requestsLinkParameters && advertisesAtAll)) openLinkClient(device)
        }
      }

      // iOS moves the link to the 2M PHY within a second and refuses every request to go back
      // to 1M (measured on iOS 27 with a Note 10+), so the gateway only records the PHY.
      override fun onPhyUpdate(device: BluetoothDevice, txPhy: Int, rxPhy: Int, status: Int) {
        noteLinkState(device, "phy", "ble: link PHY tx=$txPhy rx=$rxPhy")
      }

      /**
       * Not in the public SDK: the framework calls this method by signature when the link's
       * interval or supervision timeout changes (BluetoothGattServerCallback.onConnectionUpdated).
       */
      @Suppress("unused")
      fun onConnectionUpdated(device: BluetoothDevice, interval: Int, latency: Int, timeout: Int, status: Int) {
        noteLinkParameters(device, interval, latency, timeout, status)
      }

      override fun onDescriptorWriteRequest(
        device: BluetoothDevice,
        requestId: Int,
        descriptor: BluetoothGattDescriptor,
        preparedWrite: Boolean,
        responseNeeded: Boolean,
        offset: Int,
        value: ByteArray?,
      ) {
        if (descriptor.uuid.toString().equals(BridgeUuids.CCCD, ignoreCase = true)) {
          if (value != null && value.isNotEmpty() && value[0].toInt() != 0) wakeSubscribers.add(device)
          else wakeSubscribers.remove(device)
          log("ble: wake ${if (device in wakeSubscribers) "subscribed" else "unsubscribed"}")
        }
        if (responseNeeded) gattServer?.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, value)
      }

      override fun onDescriptorReadRequest(device: BluetoothDevice, requestId: Int, offset: Int, descriptor: BluetoothGattDescriptor) {
        val on = if (device in wakeSubscribers) BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
          else BluetoothGattDescriptor.DISABLE_NOTIFICATION_VALUE
        gattServer?.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, 0, on)
      }

      override fun onCharacteristicReadRequest(
        device: BluetoothDevice,
        requestId: Int,
        offset: Int,
        characteristic: BluetoothGattCharacteristic,
      ) {
        val value = when (characteristic.uuid.toString().uppercase()) {
          BridgeUuids.PSM -> psmValue
          BridgeUuids.GATEWAY_ID -> gatewayId
          BridgeUuids.AUDIO_PSM -> audioPsmValue
          else -> null
        }
        val server = gattServer ?: return
        if (value == null || offset > value.size) {
          server.sendResponse(device, requestId, BluetoothGatt.GATT_FAILURE, offset, null)
        } else {
          server.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, value.copyOfRange(offset, value.size))
        }
      }
    })?.also { it.addService(service) }
  }

  private fun readOnly(uuid: String) = BluetoothGattCharacteristic(
    UUID.fromString(uuid),
    BluetoothGattCharacteristic.PROPERTY_READ,
    BluetoothGattCharacteristic.PERMISSION_READ,
  )

  /** Last PHY and parameter lines logged per central, so each change is logged once. */
  private val linkState = java.util.concurrent.ConcurrentHashMap<String, MutableMap<String, String>>()

  private fun noteLinkState(device: BluetoothDevice, key: String, line: String) {
    val seen = linkState.getOrPut(device.address) { java.util.concurrent.ConcurrentHashMap() }
    if (seen.put(key, line) != line) log(line)
  }

  /** [interval] is in units of 1.25 ms and [timeout] in units of 10 ms. */
  private fun noteLinkParameters(device: BluetoothDevice, interval: Int, latency: Int, timeout: Int, status: Int) {
    val now = "interval ${interval * 5 / 4} ms, latency $latency, timeout ${timeout * 10} ms"
    // Status 59 is the first answer to every request from this phone: iOS refuses the link-layer
    // procedure, and accepts the same values a few seconds later over L2CAP signalling.
    noteLinkState(device, "parameters", if (status == 0) "ble: link $now" else "ble: link parameters refused (status $status), still $now")
  }

  /**
   * GATT client handles opened on top of a central's link. The GATT server API can neither
   * ask for link parameters nor read the signal strength; a client handle on the same link
   * can do both.
   */
  private val linkClients = java.util.concurrent.ConcurrentHashMap<String, BluetoothGatt>()

  /**
   * Opens the client handle for [device], and asks for link parameters if that switch is on.
   * iOS connects with a short supervision timeout; BALANCED asks for a 30-50 ms interval and
   * a 5 s supervision timeout, inside Apple's accessory guidelines.
   */
  private fun openLinkClient(device: BluetoothDevice) {
    if (linkClients.containsKey(device.address)) return
    signalTimer.postDelayed({
      // Attach only to a link that is still up: on a dead one, Android would dial the iPhone.
      if (device.address !in connected || linkClients.containsKey(device.address)) return@postDelayed
      val gatt = runCatching {
        device.connectGatt(context, false, object : android.bluetooth.BluetoothGattCallback() {
          override fun onConnectionStateChange(gatt: BluetoothGatt, status: Int, newState: Int) {
            if (newState == android.bluetooth.BluetoothProfile.STATE_CONNECTED && status == BluetoothGatt.GATT_SUCCESS) {
              if (requestsLinkParameters && advertisesAtAll) {
                val choice = linkParameterChoice
                val ok = requestParameters(gatt, choice)
                log("ble: asked for link parameters $choice (${if (ok) "sent" else "refused"})")
              }
            } else {
              // The link is gone, or the handle never attached. Close it, so that it cannot
              // start a connection of its own.
              linkClients.remove(gatt.device.address, gatt)
              runCatching { gatt.close() }
            }
          }

          override fun onReadRemoteRssi(gatt: BluetoothGatt, rssi: Int, status: Int) {
            if (status == BluetoothGatt.GATT_SUCCESS) noteSignal(gatt.device, rssi)
            else noteLinkState(gatt.device, "signal", "ble: signal read failed (status $status)")
          }

          /** Not in the public SDK; see the same method on the server callback. */
          @Suppress("unused")
          fun onConnectionUpdated(gatt: BluetoothGatt, interval: Int, latency: Int, timeout: Int, status: Int) {
            noteLinkParameters(gatt.device, interval, latency, timeout, status)
          }
        }, BluetoothDevice.TRANSPORT_LE)
      }.onFailure { log("ble: link client failed ${it.javaClass.simpleName}") }.getOrNull()
      if (gatt != null) linkClients[device.address] = gatt
    }, 1500)
  }

  private fun connectedDevices(): List<BluetoothDevice> =
    runCatching { manager.getConnectedDevices(android.bluetooth.BluetoothProfile.GATT_SERVER) }
      .getOrDefault(emptyList()).filter { it.address in connected }

  private val signalTimer = android.os.Handler(android.os.Looper.getMainLooper())
  private var signalTicking = false
  private val signalTick = object : Runnable {
    override fun run() {
      if (!logsSignal || !running) { signalTicking = false; return }
      linkClients.values.forEach { runCatching { it.readRemoteRssi() } }
      signalTimer.postDelayed(this, SIGNAL_INTERVAL_MS)
    }
  }

  /** Signal strength reads of one central's link, newest last. */
  private class SignalTrace {
    val recent = ArrayDeque<Pair<Long, Int>>()
    val sinceSummary = ArrayList<Int>()
  }
  private val signals = java.util.concurrent.ConcurrentHashMap<String, SignalTrace>()

  private fun noteSignal(device: BluetoothDevice, rssi: Int) {
    val trace = signals.getOrPut(device.address) { SignalTrace() }
    synchronized(trace) {
      trace.recent.addLast(android.os.SystemClock.elapsedRealtime() to rssi)
      while (trace.recent.size > SIGNAL_READS) trace.recent.removeFirst()
      trace.sinceSummary.add(rssi)
      if (trace.sinceSummary.size < SIGNAL_READS) return
      val sorted = trace.sinceSummary.sorted()
      log("ble: signal ${sorted.first()} to ${sorted.last()} dBm, median ${sorted[sorted.size / 2]}")
      trace.sinceSummary.clear()
    }
  }

  /** For the disconnect line: the last read and the lowest of the recent ones. */
  private fun signalAtLoss(address: String): String {
    val trace = signals.remove(address) ?: return ""
    synchronized(trace) {
      val last = trace.recent.lastOrNull() ?: return ""
      val tenths = (android.os.SystemClock.elapsedRealtime() - last.first) / 100
      return " (signal ${last.second} dBm ${tenths / 10}.${tenths % 10} s before, lowest ${trace.recent.minOf { it.second }} in the last ${trace.recent.size} reads)"
    }
  }

  /**
   * Test only: ends every central's link so that it reconnects under the current switches.
   * A GATT server can end a link only if it holds it, so it takes the link first and then
   * lets it go; Android drops the link a few seconds after the L2CAP channels close.
   */
  fun dropCentrals() {
    val server = gattServer ?: return
    val devices = runCatching { manager.getConnectedDevices(android.bluetooth.BluetoothProfile.GATT_SERVER) }
      .getOrDefault(emptyList()).filter { it.address in connected }
    log("ble: dropping ${devices.size} central(s)")
    for (device in devices) {
      runCatching { server.connect(device, false) }
      android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
        linkClients.remove(device.address)?.let { runCatching { it.disconnect(); it.close() } }
        runCatching { server.cancelConnection(device) }
      }, 300)
    }
  }

  private fun requestParameters(gatt: BluetoothGatt, choice: String): Boolean {
    val priority = when (choice) {
      "high" -> BluetoothGatt.CONNECTION_PRIORITY_HIGH
      "low" -> BluetoothGatt.CONNECTION_PRIORITY_LOW_POWER
      else -> BluetoothGatt.CONNECTION_PRIORITY_BALANCED
    }
    return gatt.requestConnectionPriority(priority)
  }

  /** Wakes every subscribed iPhone; called after urgent data is queued on the L2CAP channel. */
  @Suppress("DEPRECATION")
  fun wake() {
    val server = gattServer ?: return
    val characteristic = wakeCharacteristic ?: return
    wakeCounter = (wakeCounter + 1) and 0xFF
    for (device in wakeSubscribers) {
      runCatching {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
          server.notifyCharacteristicChanged(device, characteristic, false, byteArrayOf(wakeCounter.toByte()))
        } else {
          characteristic.value = byteArrayOf(wakeCounter.toByte())
          server.notifyCharacteristicChanged(device, characteristic, false)
        }
      }.onFailure { log("ble: wake failed ${it.javaClass.simpleName}") }
    }
  }

  override fun stop() {
    if (receiverRegistered) {
      runCatching { context.unregisterReceiver(stateReceiver) }
      receiverRegistered = false
    }
    close()
  }

  @Synchronized
  private fun close() {
    running = false
    runCatching { manager?.adapter?.bluetoothLeAdvertiser?.stopAdvertising(advertiseCallback) }
    advertising = false
    connected.clear()
    linkState.clear()
    runCatching { serverSocket?.close() }
    runCatching { audioSocket?.close() }
    runCatching { gattServer?.close() }
    serverSocket = null
    audioSocket = null
    gattServer = null
    wakeCharacteristic = null
    wakeSubscribers.clear()
    linkClients.values.forEach { runCatching { it.close() } }
    linkClients.clear()
    signals.clear()
  }

  private class BleLink(private val socket: BluetoothSocket) : Link {
    override val input = socket.inputStream
    override val output = socket.outputStream
    override val kind = "ble"
    override fun close() = runCatching { socket.close() }.let { }
  }

  companion object {
    @Suppress("unused") private const val TAG = "PhoneBridgeBle"
    private const val SIGNAL_INTERVAL_MS = 1000L
    private const val SIGNAL_READS = 10
  }
}
