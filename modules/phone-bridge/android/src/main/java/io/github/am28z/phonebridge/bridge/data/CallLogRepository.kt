package io.github.am28z.phonebridge.bridge.data

import android.content.Context
import android.provider.CallLog

/** Reads the call log. Requires READ_CALL_LOG. */
class CallLogRepository(private val context: Context) {
  enum class Kind { INCOMING, OUTGOING, MISSED, REJECTED, BLOCKED }

  data class CallRow(
    val id: Long,
    val number: String,
    val cachedName: String?,
    val timestampMillis: Long,
    val durationSec: Long,
    val kind: Kind,
    val phoneAccountId: String?,
  )

  fun query(sinceMillis: Long, limit: Int = MAX_ROWS): List<CallRow> {
    val rows = ArrayList<CallRow>()
    context.contentResolver.query(
      CallLog.Calls.CONTENT_URI,
      arrayOf(
        CallLog.Calls._ID,
        CallLog.Calls.NUMBER,
        CallLog.Calls.CACHED_NAME,
        CallLog.Calls.DATE,
        CallLog.Calls.DURATION,
        CallLog.Calls.TYPE,
        CallLog.Calls.PHONE_ACCOUNT_ID,
      ),
      "${CallLog.Calls.DATE} > ?",
      arrayOf(sinceMillis.toString()),
      "${CallLog.Calls.DATE} DESC",
    )?.use { c ->
      while (c.moveToNext() && rows.size < limit) {
        val kind = when (c.getInt(5)) {
          CallLog.Calls.INCOMING_TYPE, CallLog.Calls.ANSWERED_EXTERNALLY_TYPE -> Kind.INCOMING
          CallLog.Calls.OUTGOING_TYPE -> Kind.OUTGOING
          CallLog.Calls.MISSED_TYPE -> Kind.MISSED
          CallLog.Calls.REJECTED_TYPE -> Kind.REJECTED
          CallLog.Calls.BLOCKED_TYPE -> Kind.BLOCKED
          else -> continue
        }
        rows += CallRow(
          id = c.getLong(0),
          number = c.getString(1).orEmpty(),
          cachedName = c.getString(2),
          timestampMillis = c.getLong(3),
          durationSec = c.getLong(4),
          kind = kind,
          phoneAccountId = c.getString(6),
        )
      }
    }
    return rows
  }

  companion object {
    const val MAX_ROWS = 2000
  }
}
