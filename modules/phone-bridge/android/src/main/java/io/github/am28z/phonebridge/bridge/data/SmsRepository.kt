package io.github.am28z.phonebridge.bridge.data

import android.content.Context
import android.provider.Telephony

/** Reads SMS from the system provider. Requires READ_SMS. */
class SmsRepository(private val context: Context) {
  data class SmsRow(
    val id: Long,
    val threadId: Long,
    val address: String,
    val body: String,
    val timestampMillis: Long,
    val outgoing: Boolean,
    val read: Boolean,
    val subscriptionId: Int?,
  )

  fun query(sinceMillis: Long, limit: Int = MAX_ROWS): List<SmsRow> {
    val projection = arrayOf(
      Telephony.Sms._ID,
      Telephony.Sms.THREAD_ID,
      Telephony.Sms.ADDRESS,
      Telephony.Sms.BODY,
      Telephony.Sms.DATE,
      Telephony.Sms.TYPE,
      Telephony.Sms.READ,
      Telephony.Sms.SUBSCRIPTION_ID,
    )
    val rows = ArrayList<SmsRow>()
    context.contentResolver.query(
      Telephony.Sms.CONTENT_URI,
      projection,
      "${Telephony.Sms.DATE} > ?",
      arrayOf(sinceMillis.toString()),
      "${Telephony.Sms.DATE} DESC",
    )?.use { c ->
      while (c.moveToNext() && rows.size < limit) {
        val type = c.getInt(5)
        if (type != Telephony.Sms.MESSAGE_TYPE_INBOX && type != Telephony.Sms.MESSAGE_TYPE_SENT) continue
        rows += SmsRow(
          id = c.getLong(0),
          threadId = c.getLong(1),
          address = c.getString(2).orEmpty(),
          body = c.getString(3).orEmpty(),
          timestampMillis = c.getLong(4),
          outgoing = type == Telephony.Sms.MESSAGE_TYPE_SENT,
          read = c.getInt(6) != 0,
          subscriptionId = c.getInt(7).takeIf { it >= 0 },
        )
      }
    }
    return rows
  }

  /** Thread ID the provider uses for an address, so new outgoing messages join the right thread. */
  fun threadIdFor(address: String): Long =
    runCatching { Telephony.Threads.getOrCreateThreadId(context, address) }.getOrDefault(0L)

  companion object {
    const val MAX_ROWS = 5000
  }
}
