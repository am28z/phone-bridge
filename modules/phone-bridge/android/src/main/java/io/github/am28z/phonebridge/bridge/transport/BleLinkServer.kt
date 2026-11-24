package io.github.am28z.phonebridge.bridge.transport

import android.annotation.SuppressLint
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattServer
import android.bluetooth.BluetoothGattServerCallback
import android.bluetooth.BluetoothGattService
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothServerSocket
import android.bluetooth.BluetoothSocket
import android.bluetooth.le.AdvertiseCallback
import android.bluetooth.le.AdvertiseData
import android.bluetooth.le.AdvertiseSettings
import android.content.Context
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
  private var gattServer: BluetoothGattServer? = null
  @Volatile private var running = false

  private val advertiseCallback = object : AdvertiseCallback() {
    override fun onStartSuccess(settingsInEffect: AdvertiseSettings) = log("ble: advertising")
    override fun onStartFailure(errorCode: Int) = log("ble: advertise failed code=$errorCode")
  }

  override fun start(onLink: (Link) -> Unit) {
    val adapter = manager?.adapter
    if (adapter == null || !adapter.isEnabled) {
      log("ble: bluetooth is off")
      return
    }
    running = true
    val socket = adapter.listenUsingInsecureL2capChannel()
    serverSocket = socket
    val psm = socket.psm
    log("ble: l2cap psm=$psm")
    openGatt(psm)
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
      while (running) {
        val client = runCatching { socket.accept() }.getOrNull() ?: break
        log("ble: link accepted")
        thread(name = "ble-link", isDaemon = true) { onLink(BleLink(client)) }
      }
    }
  }

  private fun openGatt(psm: Int) {
    val psmValue = ByteBuffer.allocate(2).putShort(psm.toShort()).array()
    val service = BluetoothGattService(UUID.fromString(BridgeUuids.SERVICE), BluetoothGattService.SERVICE_TYPE_PRIMARY)
    service.addCharacteristic(readOnly(BridgeUuids.PSM))
    service.addCharacteristic(readOnly(BridgeUuids.GATEWAY_ID))
    gattServer = manager.openGattServer(context, object : BluetoothGattServerCallback() {
      override fun onCharacteristicReadRequest(
        device: BluetoothDevice,
        requestId: Int,
        offset: Int,
        characteristic: BluetoothGattCharacteristic,
      ) {
        val value = when (characteristic.uuid.toString().uppercase()) {
          BridgeUuids.PSM -> psmValue
          BridgeUuids.GATEWAY_ID -> gatewayId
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

  override fun stop() {
    running = false
    runCatching { manager?.adapter?.bluetoothLeAdvertiser?.stopAdvertising(advertiseCallback) }
    runCatching { serverSocket?.close() }
    runCatching { gattServer?.close() }
    serverSocket = null
    gattServer = null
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
