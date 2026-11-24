package io.github.am28z.phonebridge.bridge.telephony

import android.telecom.Call
import android.telecom.InCallService
import android.telecom.VideoProfile
import android.util.Log

/**
 * Non-UI InCallService. Telecom binds it when the app holds the MANAGE_ONGOING_CALLS app-op
 * (granted by the companion-device watch role on Android 12+, or once through the shell helper).
 * When bound it gives full call control: answer, reject, disconnect, hold and DTMF.
 */
class CompanionInCallService : InCallService() {
  override fun onCallAdded(call: Call) {
    CompanionCalls.calls += call
    Log.i(TAG, "companion bound, calls=${CompanionCalls.calls.size}")
  }

  override fun onCallRemoved(call: Call) {
    CompanionCalls.calls -= call
  }

  override fun onCreate() {
    super.onCreate()
    CompanionCalls.bound = true
  }

  override fun onDestroy() {
    CompanionCalls.bound = false
    CompanionCalls.calls.clear()
    super.onDestroy()
  }

  companion object {
    private const val TAG = "PhoneBridgeCompanion"
  }
}

/** Shared state between the InCallService and [CallController]. `null` means "not bound, fall back". */
object CompanionCalls {
  @Volatile var bound = false
  val calls = mutableListOf<Call>()

  private fun ringing() = calls.firstOrNull { it.details.state == Call.STATE_RINGING }
  private fun active() = calls.firstOrNull { it.details.state != Call.STATE_DISCONNECTED }

  fun answer(): Boolean? = if (!bound) null else ringing()?.let { it.answer(VideoProfile.STATE_AUDIO_ONLY); true } ?: false
  fun reject(): Boolean? = if (!bound) null else ringing()?.let { it.reject(false, null); true } ?: false
  fun disconnect(): Boolean? = if (!bound) null else active()?.let { it.disconnect(); true } ?: false

  fun dtmf(digits: String): Boolean? {
    if (!bound) return null
    val call = active() ?: return false
    for (d in digits) {
      call.playDtmfTone(d)
      call.stopDtmfTone()
    }
    return true
  }
}
