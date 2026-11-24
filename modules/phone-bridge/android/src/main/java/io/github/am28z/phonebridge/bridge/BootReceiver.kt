package io.github.am28z.phonebridge.bridge

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** Restarts the gateway after a reboot or an app update, if it was enabled. */
class BootReceiver : BroadcastReceiver() {
  override fun onReceive(context: Context, intent: Intent) {
    if (GatewayCore.get(context).isEnabled()) GatewayService.start(context)
  }
}
