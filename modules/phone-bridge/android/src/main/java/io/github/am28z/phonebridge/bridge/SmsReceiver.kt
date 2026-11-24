package io.github.am28z.phonebridge.bridge

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.provider.Telephony

/** Forwards incoming SMS to the gateway core. Message content never goes to logs. */
class SmsReceiver : BroadcastReceiver() {
  override fun onReceive(context: Context, intent: Intent) {
    if (intent.action != Telephony.Sms.Intents.SMS_RECEIVED_ACTION) return
    val parts = Telephony.Sms.Intents.getMessagesFromIntent(intent) ?: return
    if (parts.isEmpty()) return
    val address = parts[0].originatingAddress.orEmpty()
    val body = parts.joinToString("") { it.messageBody.orEmpty() }
    val timestamp = parts[0].timestampMillis
    val subscriptionId = intent.getIntExtra("subscription", -1).takeIf { it >= 0 }
    GatewayCore.get(context).onSmsReceived(address, body, timestamp, subscriptionId)
  }
}
