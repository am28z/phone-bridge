package io.github.am28z.phonebridge.bridge.transport

import android.annotation.SuppressLint
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothProfile
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import java.util.UUID

/**
 * Diagnostic: this phone connects to the iPhone as the Bluetooth LE central, the reverse of
 * the normal link, and logs how long the link lasts and why it ends. It carries no app data;
 * a one-byte write every two seconds keeps some traffic on the link. The iPhone side is
 * LinkProbe.swift. Started over adb, see GatewayCore.linkTestReceiver.
 */
@SuppressLint("MissingPermission")
class LinkProbe(private val context: Context, private val log: (String) -> Unit) {
  private val main = Handler(Looper.getMainLooper())
  private var gatt: BluetoothGatt? = null
  private var device: BluetoothDevice? = null
  @Volatile private var running = false
  private var connectedAt = 0L
  private var writes = 0
  private var priority: Int? = null
  private var keep1m = false
  private var phyRequests = 0

  val isRunning: Boolean get() = running

  /**
   * [priority] is a BluetoothGatt.CONNECTION_PRIORITY_* value, or null for Android's default.
   * With [keep1m] the central keeps the link on the 1M PHY: it asks again whenever the iPhone
   * moves it to 2M.
   */
  fun start(device: BluetoothDevice, priority: Int?, keep1m: Boolean) {
    stop()
    this.device = device
    this.priority = priority
    this.keep1m = keep1m
    running = true
    connect()
  }

  fun stop() {
    if (running) log("probe: stopped")
    running = false
    main.removeCallbacksAndMessages(null)
    gatt?.let { runCatching { it.disconnect(); it.close() } }
    gatt = null
  }

  private fun connect() {
    val target = device ?: return
    log("probe: connecting to the iPhone as central")
    gatt = runCatching { target.connectGatt(context, false, callback, BluetoothDevice.TRANSPORT_LE, BluetoothDevice.PHY_LE_1M_MASK) }
      .onFailure { log("probe: connect failed (${it.javaClass.simpleName})") }.getOrNull()
  }

  private val callback = object : BluetoothGattCallback() {
    override fun onConnectionStateChange(g: BluetoothGatt, status: Int, newState: Int) {
      if (newState == BluetoothProfile.STATE_CONNECTED) {
        connectedAt = SystemClock.elapsedRealtime()
        writes = 0
        phyRequests = 0
        log("probe: connected")
        if (keep1m) g.setPreferredPhy(BluetoothDevice.PHY_LE_1M_MASK, BluetoothDevice.PHY_LE_1M_MASK, BluetoothDevice.PHY_OPTION_NO_PREFERRED)
        priority?.let { g.requestConnectionPriority(it) }
        g.discoverServices()
      } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
        // Status 8 is a supervision timeout, 19 means the iPhone ended the link, 133 a failed attempt.
        val seconds = if (connectedAt > 0) (SystemClock.elapsedRealtime() - connectedAt) / 1000 else -1
        log(if (seconds >= 0) "probe: disconnected (status $status) after $seconds s, $writes writes" else "probe: connect attempt failed (status $status)")
        connectedAt = 0
        runCatching { g.close() }
        if (gatt === g) gatt = null
        if (running) main.postDelayed({ if (running) connect() }, 1000)
      }
    }

    override fun onServicesDiscovered(g: BluetoothGatt, status: Int) {
      val echo = g.getService(SERVICE)?.getCharacteristic(ECHO)
      if (echo == null) {
        log("probe: the iPhone does not offer the probe service (${g.services.size} services, status $status)")
        return
      }
      g.setCharacteristicNotification(echo, true)
      val cccd = echo.getDescriptor(CCCD)
      if (cccd == null) { log("probe: no subscription descriptor"); scheduleWrite(g); return }
      @Suppress("DEPRECATION")
      run {
        cccd.value = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
        g.writeDescriptor(cccd)
      }
    }

    override fun onDescriptorWrite(g: BluetoothGatt, descriptor: BluetoothGattDescriptor, status: Int) {
      log("probe: subscribed (status $status)")
      scheduleWrite(g)
    }

    override fun onPhyUpdate(g: BluetoothGatt, txPhy: Int, rxPhy: Int, status: Int) {
      log("probe: PHY tx=$txPhy rx=$rxPhy (status $status)")
      val on1m = txPhy == BluetoothDevice.PHY_LE_1M && rxPhy == BluetoothDevice.PHY_LE_1M
      if (keep1m && !on1m && phyRequests++ < 5) {
        g.setPreferredPhy(BluetoothDevice.PHY_LE_1M_MASK, BluetoothDevice.PHY_LE_1M_MASK, BluetoothDevice.PHY_OPTION_NO_PREFERRED)
      }
    }

    /** Not in the public SDK; the framework calls it by signature when the parameters change. */
    @Suppress("unused")
    fun onConnectionUpdated(g: BluetoothGatt, interval: Int, latency: Int, timeout: Int, status: Int) {
      log("probe: link interval ${interval * 5 / 4} ms, latency $latency, timeout ${timeout * 10} ms (status $status)")
    }
  }

  private fun scheduleWrite(g: BluetoothGatt) {
    main.postDelayed({
      if (!running || gatt !== g) return@postDelayed
      val echo = g.getService(SERVICE)?.getCharacteristic(ECHO) ?: return@postDelayed
      @Suppress("DEPRECATION")
      run {
        echo.writeType = BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE
        echo.value = byteArrayOf((writes and 0xff).toByte())
        if (g.writeCharacteristic(echo)) writes++
      }
      scheduleWrite(g)
    }, 2000)
  }

  companion object {
    private val SERVICE = UUID.fromString("6B9E00F0-5F3A-4D8C-9E21-7A4C2F1B3D50")
    private val ECHO = UUID.fromString("6B9E00F1-5F3A-4D8C-9E21-7A4C2F1B3D50")
    private val CCCD = UUID.fromString(BridgeUuids.CCCD)
  }
}
