package io.github.am28z.phonebridge.bridge

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat

/** Foreground service that keeps the BLE link and telephony listeners alive, including in Doze. */
class GatewayService : Service() {
  override fun onBind(intent: Intent?): IBinder? = null

  override fun onCreate() {
    super.onCreate()
    ensureChannel(this)
    ServiceCompat.startForeground(
      this,
      NOTIFICATION_ID,
      buildNotification(this, GatewayCore.get(this).statusLine()),
      ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE,
    )
    GatewayCore.get(this).startLink()
  }

  override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int = START_STICKY

  override fun onDestroy() {
    GatewayCore.get(this).stopLink()
    super.onDestroy()
  }

  companion object {
    const val NOTIFICATION_ID = 4711
    private const val CHANNEL_ID = "gateway"

    fun start(context: Context) {
      ContextCompat.startForegroundService(context, Intent(context, GatewayService::class.java))
    }

    fun stop(context: Context) {
      context.stopService(Intent(context, GatewayService::class.java))
    }

    fun updateNotification(context: Context, text: String) {
      context.getSystemService(NotificationManager::class.java)
        .notify(NOTIFICATION_ID, buildNotification(context, text))
    }

    private fun ensureChannel(context: Context) {
      val fa = context.resources.configuration.locales[0].language == "fa"
      val channel = NotificationChannel(
        CHANNEL_ID,
        if (fa) "اتصال به آیفون" else "iPhone connection",
        NotificationManager.IMPORTANCE_LOW,
      )
      context.getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
    }

    private fun buildNotification(context: Context, text: String): Notification {
      val launch = context.packageManager.getLaunchIntentForPackage(context.packageName)
      val pending = launch?.let {
        PendingIntent.getActivity(context, 0, it, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
      }
      return NotificationCompat.Builder(context, CHANNEL_ID)
        .setSmallIcon(android.R.drawable.stat_sys_data_bluetooth)
        .setContentTitle("Phone Bridge")
        .setContentText(text)
        .setOngoing(true)
        .setCategory(NotificationCompat.CATEGORY_SERVICE)
        .setContentIntent(pending)
        .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
        .build()
    }
  }
}
