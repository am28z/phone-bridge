package io.github.am28z.phonebridge.bridge.device

import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter

/**
 * Personal hotspot. Android gives third-party apps no API to start tethering (it needs the
 * privileged TETHER_PRIVILEGED permission). Phase 1 opens the system tethering screen from a
 * notification; Phase 2 starts it through the shell helper (`cmd wifi start-softap` /
 * `svc wifi`). The current state is read from the WIFI_AP_STATE_CHANGED broadcast.
 */
class HotspotController(private val context: Context, private val onChange: (Boolean) -> Unit) {
  @Volatile var enabled: Boolean = false
    private set

  private val receiver = object : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
      val state = intent.getIntExtra("wifi_state", 0)
      val on = state == WIFI_AP_STATE_ENABLED
      if (on != enabled) {
        enabled = on
        onChange(on)
      }
    }
  }

  fun start() {
    context.registerReceiver(receiver, IntentFilter(ACTION_WIFI_AP_STATE_CHANGED))
  }

  fun stop() {
    runCatching { context.unregisterReceiver(receiver) }
  }

  /** Intent for the system tethering screen; vendors move it, so try the known components. */
  fun settingsIntent(): Intent {
    val candidates = listOf(
      ComponentName("com.android.settings", "com.android.settings.TetherSettings"),
      ComponentName("com.android.settings", "com.android.settings.Settings\$TetherSettingsActivity"),
    )
    val pm = context.packageManager
    val component = candidates.firstOrNull { c ->
      runCatching { pm.getActivityInfo(c, 0) }.isSuccess
    }
    return (if (component != null) Intent().setComponent(component) else Intent(android.provider.Settings.ACTION_WIRELESS_SETTINGS))
      .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
  }

  companion object {
    private const val ACTION_WIFI_AP_STATE_CHANGED = "android.net.wifi.WIFI_AP_STATE_CHANGED"
    private const val WIFI_AP_STATE_ENABLED = 13
  }
}
