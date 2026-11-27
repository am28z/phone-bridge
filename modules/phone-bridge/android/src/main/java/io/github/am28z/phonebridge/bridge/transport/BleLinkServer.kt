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
    adapter.bluetoothLeAdvertiser?.startAdvertising(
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
          phyRequests.remove(device.address)
          wakeSubscribers.remove(device)
          paramClients.remove(device.address)?.let { runCatching { it.close() } }
        } else if (newState == android.bluetooth.BluetoothProfile.STATE_CONNECTED) {
          // 1M PHY reaches about 3 dB further than 2M; call audio needs only ~30 kbit/s.
          runCatching {
            gattServer?.setPreferredPhy(device, BluetoothDevice.PHY_LE_1M_MASK, BluetoothDevice.PHY_LE_1M_MASK, BluetoothDevice.PHY_OPTION_NO_PREFERRED)
          }
          requestLenientParameters(device)
        }
      }

      // iOS moves the link to the 2M PHY right after connecting. 1M reaches about 3 dB
      // further, and the link has dropped mid-call; ask again until it stays on 1M.
      override fun onPhyUpdate(device: BluetoothDevice, txPhy: Int, rxPhy: Int, status: Int) {
        if (txPhy == BluetoothDevice.PHY_LE_1M && rxPhy == BluetoothDevice.PHY_LE_1M) return
        val tries = phyRequests.merge(device.address, 1, Int::plus) ?: 1
        if (tries > 3) {
          if (tries == 4) log("ble: link stays on PHY tx=$txPhy rx=$rxPhy")
          return
        }
        runCatching {
          gattServer?.setPreferredPhy(device, BluetoothDevice.PHY_LE_1M_MASK, BluetoothDevice.PHY_LE_1M_MASK, BluetoothDevice.PHY_OPTION_NO_PREFERRED)
        }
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

  /** How many times each central was asked to return to the 1M PHY. */
  private val phyRequests = java.util.concurrent.ConcurrentHashMap<String, Int>()

  /** GATT client handles opened on top of a central's link, only to request parameters. */
  private val paramClients = java.util.concurrent.ConcurrentHashMap<String, android.bluetooth.BluetoothGatt>()

  /**
   * iOS connects with a short supervision timeout, so a two- or three-second radio gap (the
   * Note's modem sets up a VoLTE call) drops the link mid-call. The GATT server API cannot ask
   * for other parameters, but a client handle on the same link can: BALANCED asks for a
   * 30-50 ms interval and a 5 s supervision timeout, inside Apple's accessory guidelines.
   */
  private fun requestLenientParameters(device: BluetoothDevice) {
    if (paramClients.containsKey(device.address)) return
    android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
      val gatt = runCatching {
        device.connectGatt(context, false, object : android.bluetooth.BluetoothGattCallback() {
          override fun onConnectionStateChange(gatt: android.bluetooth.BluetoothGatt, status: Int, newState: Int) {
            if (newState == android.bluetooth.BluetoothProfile.STATE_CONNECTED) {
              val ok = gatt.requestConnectionPriority(android.bluetooth.BluetoothGatt.CONNECTION_PRIORITY_BALANCED)
              log("ble: asked for a longer link timeout (${if (ok) "sent" else "refused"})")
            }
          }
        }, android.bluetooth.BluetoothDevice.TRANSPORT_LE)
      }.onFailure { log("ble: parameter request failed ${it.javaClass.simpleName}") }.getOrNull()
      if (gatt != null) paramClients[device.address] = gatt
    }, 1500)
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
    runCatching { serverSocket?.close() }
    runCatching { audioSocket?.close() }
    runCatching { gattServer?.close() }
    serverSocket = null
    audioSocket = null
    gattServer = null
    wakeCharacteristic = null
    wakeSubscribers.clear()
    paramClients.values.forEach { runCatching { it.close() } }
    paramClients.clear()
  }

  private class BleLink(private val socket: BluetoothSocket) : Link {
    override val input = socket.inputStream
    override val output = socket.outputStream
    override val kind = "ble"
    override fun close() = runCatching { socket.close() }.let { }
  }

  companion object {
    @Suppress("unused") private const val TAG = "PhoneBridgeBle"
  }
}
