package io.github.am28z.phonebridge.bridge

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import androidx.core.content.ContextCompat
import expo.modules.kotlin.modules.Module
import expo.modules.kotlin.modules.ModuleDefinition

/** Android gateway module. The UI sends commands and receives state; all telephony stays native. */
class PhoneBridgeModule : Module() {
  private val context get() = requireNotNull(appContext.reactContext) { "React context unavailable" }
  private val core get() = GatewayCore.get(context)

  override fun definition() = ModuleDefinition {
    Name("PhoneBridge")

    Events("onState", "onLog")

    // The update or boot receiver can be skipped (for example by Samsung's sleeping-apps list).
    // Opening the app is always allowed to start the service, so resume it here if it was on.
    OnCreate {
      runCatching { if (core.isEnabled()) GatewayService.start(context) }
    }

    OnStartObserving {
      core.listener = { event, payload ->
        sendEvent(if (event == "state") "onState" else "onLog", payload)
      }
    }

    OnStopObserving {
      core.listener = null
    }

    Function("role") { "gateway" }

    AsyncFunction("getState") { core.stateMap() }

    AsyncFunction("getLogs") { core.logs() }

    AsyncFunction("start") {
      core.setEnabled(true)
      GatewayService.start(context)
    }

    Function("stop") {
      core.setEnabled(false)
      GatewayService.stop(context)
    }

    AsyncFunction("beginPairing") {
      val (uri, png) = core.beginPairing()
      mapOf("uri" to uri, "qrPng" to png)
    }

    Function("endPairing") { core.endPairing() }

    Function("unpair") { core.unpair() }

    AsyncFunction("missingPermissions") {
      REQUIRED.filter { ContextCompat.checkSelfPermission(context, it) != PackageManager.PERMISSION_GRANTED }
    }

    Function("openBatterySettings") {
      val intent = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
      runCatching { context.startActivity(intent) }.onFailure {
        context.startActivity(
          Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${context.packageName}"))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
      }
    }

    Function("isIgnoringBatteryOptimizations") {
      context.getSystemService(android.os.PowerManager::class.java).isIgnoringBatteryOptimizations(context.packageName)
    }
  }

  companion object {
    val REQUIRED = listOf(
      Manifest.permission.BLUETOOTH_ADVERTISE,
      Manifest.permission.BLUETOOTH_CONNECT,
      Manifest.permission.RECEIVE_SMS,
      Manifest.permission.READ_SMS,
      Manifest.permission.SEND_SMS,
      Manifest.permission.READ_CONTACTS,
      Manifest.permission.READ_CALL_LOG,
      Manifest.permission.READ_PHONE_STATE,
      Manifest.permission.READ_PHONE_NUMBERS,
      Manifest.permission.ANSWER_PHONE_CALLS,
      Manifest.permission.CALL_PHONE,
    )
  }
}
