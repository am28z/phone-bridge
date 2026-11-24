package io.github.am28z.phonebridge.bridge

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat

/** Asks the user, on the Android phone, to switch the hotspot on or off from system settings. */
object HotspotPrompt {
  private const val CHANNEL = "hotspot"
  private const val ID = 4712

  fun show(context: Context, settings: Intent) {
    val fa = context.resources.configuration.locales[0].language == "fa"
    val nm = context.getSystemService(NotificationManager::class.java)
    nm.createNotificationChannel(
      NotificationChannel(CHANNEL, if (fa) "هات‌اسپات" else "Hotspot", NotificationManager.IMPORTANCE_HIGH),
    )
    val pending = PendingIntent.getActivity(context, 0, settings, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    nm.notify(ID, NotificationCompat.Builder(context, CHANNEL)
      .setSmallIcon(android.R.drawable.stat_sys_data_bluetooth)
      .setContentTitle(if (fa) "هات‌اسپات را روشن کنید" else "Turn on hotspot")
      .setContentText(if (fa) "آیفون شما درخواست اینترنت دارد. بزنید تا تنظیمات باز شود." else "Your iPhone asked for mobile data. Tap to open settings.")
      .setContentIntent(pending)
      .setAutoCancel(true)
      .setPriority(NotificationCompat.PRIORITY_HIGH)
      .build())
  }
}
