package io.github.am28z.phonebridge.bridge.telephony

import android.annotation.SuppressLint
import android.content.Context
import android.net.Uri
import android.os.Bundle
import android.telecom.PhoneAccountHandle
import android.telecom.TelecomManager

/**
 * Answers, rejects, ends and places calls. Uses the public Telecom APIs that work for a
 * non-default dialer holding ANSWER_PHONE_CALLS and CALL_PHONE. A companion InCallService,
 * when bound, takes over through [CompanionCalls].
 */
class CallController(private val context: Context) {
  private val telecom = context.getSystemService(TelecomManager::class.java)

  @SuppressLint("MissingPermission")
  fun answer(): Boolean {
    CompanionCalls.answer()?.let { return it }
    @Suppress("DEPRECATION")
    return runCatching { telecom.acceptRingingCall(); true }.getOrDefault(false)
  }

  @SuppressLint("MissingPermission")
  fun end(): Boolean {
    CompanionCalls.disconnect()?.let { return it }
    @Suppress("DEPRECATION")
    return runCatching { telecom.endCall() }.getOrDefault(false)
  }

  fun reject(): Boolean {
    CompanionCalls.reject()?.let { return it }
    return end()
  }

  fun dtmf(digits: String): Boolean = CompanionCalls.dtmf(digits) ?: false

  /** Places a call through Telecom. [subscriptionSlot] picks the SIM on dual-SIM phones. */
  @SuppressLint("MissingPermission")
  fun dial(number: String, subscriptionSlot: Int?): Boolean = runCatching {
    val extras = Bundle()
    accountForSlot(subscriptionSlot)?.let { extras.putParcelable(TelecomManager.EXTRA_PHONE_ACCOUNT_HANDLE, it) }
    telecom.placeCall(Uri.fromParts("tel", number, null), extras)
    true
  }.getOrDefault(false)

  @SuppressLint("MissingPermission")
  private fun accountForSlot(slot: Int?): PhoneAccountHandle? {
    if (slot == null) return null
    val accounts = runCatching { telecom.callCapablePhoneAccounts }.getOrNull() ?: return null
    return accounts.getOrNull(slot)
  }
}
