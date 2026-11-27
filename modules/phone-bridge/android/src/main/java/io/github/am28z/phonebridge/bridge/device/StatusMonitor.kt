package io.github.am28z.phonebridge.bridge.device

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import android.os.Build
import android.provider.Settings
import android.telephony.SubscriptionManager
import android.telephony.TelephonyManager

/** Snapshot of battery, SIMs and signal for the GatewayStatus message. */
class StatusMonitor(private val context: Context) {
  data class Sim(val slot: Int, val subscriptionId: Int, val carrierName: String, val signalLevel: Int, val networkType: String)
  data class Status(val batteryPercent: Int, val charging: Boolean, val sims: List<Sim>, val deviceName: String)

  fun snapshot(): Status {
    val battery = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
    val level = battery?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
    val scale = battery?.getIntExtra(BatteryManager.EXTRA_SCALE, 100) ?: 100
    val plugged = (battery?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0) != 0
    val percent = if (level >= 0 && scale > 0) level * 100 / scale else 0
    return Status(percent, plugged, sims(), deviceName())
  }

  fun subscriptionSlot(subscriptionId: Int?): Int? =
    subscriptionId?.let { slotsBySubscription()[it] }

  /**
   * Subscription ID to SIM slot. One binder call, no signal or network lookups, so callers
   * that map thousands of rows (the SMS sync) call this once and reuse the map.
   */
  @SuppressLint("MissingPermission")
  fun slotsBySubscription(): Map<Int, Int> {
    val subs = context.getSystemService(SubscriptionManager::class.java)
    val infos = runCatching { subs.activeSubscriptionInfoList }.getOrNull().orEmpty()
    return infos.associate { it.subscriptionId to it.simSlotIndex }
  }

  @SuppressLint("MissingPermission")
  private fun sims(): List<Sim> {
    val subs = context.getSystemService(SubscriptionManager::class.java)
    val telephony = context.getSystemService(TelephonyManager::class.java)
    val infos = runCatching { subs.activeSubscriptionInfoList }.getOrNull().orEmpty()
    return infos.map { info ->
      val tm = telephony.createForSubscriptionId(info.subscriptionId)
      Sim(
        slot = info.simSlotIndex,
        subscriptionId = info.subscriptionId,
        carrierName = info.carrierName?.toString().orEmpty(),
        signalLevel = runCatching { tm.signalStrength?.level ?: 0 }.getOrDefault(0),
        networkType = runCatching { networkLabel(tm.dataNetworkType) }.getOrDefault(""),
      )
    }
  }

  private fun deviceName(): String =
    Settings.Global.getString(context.contentResolver, Settings.Global.DEVICE_NAME) ?: Build.MODEL

  private fun networkLabel(type: Int): String = when (type) {
    TelephonyManager.NETWORK_TYPE_NR -> "5G"
    TelephonyManager.NETWORK_TYPE_LTE, TelephonyManager.NETWORK_TYPE_IWLAN -> "4G"
    TelephonyManager.NETWORK_TYPE_HSPAP, TelephonyManager.NETWORK_TYPE_HSPA,
    TelephonyManager.NETWORK_TYPE_UMTS, TelephonyManager.NETWORK_TYPE_HSDPA,
    TelephonyManager.NETWORK_TYPE_HSUPA -> "3G"
    TelephonyManager.NETWORK_TYPE_EDGE, TelephonyManager.NETWORK_TYPE_GPRS -> "2G"
    else -> ""
  }
}
