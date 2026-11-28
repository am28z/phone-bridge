package io.github.am28z.phonebridge.bridge.telephony

import android.annotation.SuppressLint
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.telephony.TelephonyManager
import java.util.UUID

/**
 * Tracks the phone's call state. The number comes from the PHONE_STATE broadcast, which carries
 * EXTRA_INCOMING_NUMBER only for apps holding READ_CALL_LOG and READ_PHONE_STATE.
 */
class CallMonitor(private val context: Context, private val listener: Listener) {
  interface Listener {
    fun onRinging(callId: String, number: String)
    fun onOffHook(callId: String)
    fun onIdle(callId: String)
  }

  private var currentCallId: String? = null
  /** Call ID promised to the iPhone for a call it dialed; used when that call goes off-hook. */
  @Volatile var pendingOutgoingId: String? = null
  private var lastState: String = TelephonyManager.EXTRA_STATE_IDLE
  private var ringingNumber: String? = null
  private var endedCallId: String? = null
  private var endedAt = 0L

  /** Where the phone's call stands right now, for a client that just (re)connected. */
  sealed interface Snapshot {
    data class Ringing(val callId: String, val number: String) : Snapshot
    data class Active(val callId: String) : Snapshot
    /** A call that ended a moment ago; a client that missed the end still shows it. */
    data class Ended(val callId: String) : Snapshot
  }

  @Synchronized
  fun snapshot(): Snapshot? {
    val id = currentCallId
    if (id != null) {
      val number = ringingNumber
      return if (lastState == TelephonyManager.EXTRA_STATE_RINGING && number != null) Snapshot.Ringing(id, number) else Snapshot.Active(id)
    }
    val ended = endedCallId
    return if (ended != null && android.os.SystemClock.elapsedRealtime() - endedAt < RECENT_END_MS) Snapshot.Ended(ended) else null
  }

  private val receiver = object : BroadcastReceiver() {
    @SuppressLint("UnsafeIntentLaunch")
    override fun onReceive(ctx: Context, intent: Intent) {
      val state = intent.getStringExtra(TelephonyManager.EXTRA_STATE) ?: return
      @Suppress("DEPRECATION")
      val number = intent.getStringExtra(TelephonyManager.EXTRA_INCOMING_NUMBER)
      when (state) {
        TelephonyManager.EXTRA_STATE_RINGING -> {
          // The broadcast fires twice (with and without the number); report once, with the number.
          if (number.isNullOrEmpty()) return
          if (lastState == TelephonyManager.EXTRA_STATE_RINGING && currentCallId != null) return
          val id = UUID.randomUUID().toString()
          synchronized(this@CallMonitor) {
            currentCallId = id
            ringingNumber = number
            lastState = state
          }
          listener.onRinging(id, number)
        }
        TelephonyManager.EXTRA_STATE_OFFHOOK -> {
          val id = currentCallId
            ?: (pendingOutgoingId ?: UUID.randomUUID().toString()).also { currentCallId = it; pendingOutgoingId = null }
          if (lastState != TelephonyManager.EXTRA_STATE_OFFHOOK) listener.onOffHook(id)
        }
        TelephonyManager.EXTRA_STATE_IDLE -> {
          val ended = currentCallId
          synchronized(this@CallMonitor) {
            endedCallId = ended ?: endedCallId
            if (ended != null) endedAt = android.os.SystemClock.elapsedRealtime()
            currentCallId = null
            ringingNumber = null
            lastState = state
          }
          ended?.let(listener::onIdle)
        }
      }
      synchronized(this@CallMonitor) { lastState = state }
    }
  }

  fun start() {
    context.registerReceiver(receiver, IntentFilter(TelephonyManager.ACTION_PHONE_STATE_CHANGED))
  }

  fun stop() {
    runCatching { context.unregisterReceiver(receiver) }
  }

  fun activeCallId(): String? = currentCallId

  private companion object {
    const val RECENT_END_MS = 30_000L
  }
}
