package io.github.am28z.phonebridge.bridge.audio

import java.io.DataInputStream
import java.io.DataOutputStream
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

/**
 * Wire format between the gateway app and the audio helper (a `shell` process started with
 * app_process). They talk over loopback TCP, which any app can reach, so both sides prove
 * they hold a per-install token before any call audio moves:
 *
 * 1. helper -> app: "PBH1", helper nonce (16 bytes)
 * 2. app -> helper: app nonce (16), HMAC(token, "app" | helperNonce | appNonce)
 * 3. helper -> app: HMAC(token, "helper" | appNonce | helperNonce)
 *
 * After that the app sends one-byte commands and the helper sends PCM frames, each as a
 * u16 big-endian length and 16 kHz mono 16-bit little-endian samples (20 ms = 640 bytes).
 */
object HelperProtocol {
  const val PORT = 47810
  const val SAMPLE_RATE = 16_000
  const val FRAME_BYTES = 640
  const val TOKEN_FILE = "audio-token"

  const val CMD_START_DOWNLINK: Int = 'S'.code
  const val CMD_STOP: Int = 'X'.code

  private val MAGIC = "PBH1".toByteArray()

  fun newToken(): String = ByteArray(16).also { SecureRandom().nextBytes(it) }.joinToString("") { "%02x".format(it) }

  private fun hmac(token: String, label: String, a: ByteArray, b: ByteArray): ByteArray {
    val mac = Mac.getInstance("HmacSHA256")
    mac.init(SecretKeySpec(token.toByteArray(), "HmacSHA256"))
    mac.update(label.toByteArray())
    mac.update(a)
    mac.update(b)
    return mac.doFinal()
  }

  /** Helper side. Throws if the app does not prove the token. */
  fun helperHandshake(input: DataInputStream, output: DataOutputStream, token: String) {
    val helperNonce = ByteArray(16).also { SecureRandom().nextBytes(it) }
    output.write(MAGIC)
    output.write(helperNonce)
    output.flush()
    val appNonce = ByteArray(16).also { input.readFully(it) }
    val appProof = ByteArray(32).also { input.readFully(it) }
    check(MessageDigest.isEqual(appProof, hmac(token, "app", helperNonce, appNonce))) { "app proof mismatch" }
    output.write(hmac(token, "helper", appNonce, helperNonce))
    output.flush()
  }

  /** App side. Throws if the peer is not a helper holding the token. */
  fun appHandshake(input: DataInputStream, output: DataOutputStream, token: String) {
    val magic = ByteArray(4).also { input.readFully(it) }
    check(magic.contentEquals(MAGIC)) { "not a helper" }
    val helperNonce = ByteArray(16).also { input.readFully(it) }
    val appNonce = ByteArray(16).also { SecureRandom().nextBytes(it) }
    output.write(appNonce)
    output.write(hmac(token, "app", helperNonce, appNonce))
    output.flush()
    val helperProof = ByteArray(32).also { input.readFully(it) }
    check(MessageDigest.isEqual(helperProof, hmac(token, "helper", appNonce, helperNonce))) { "helper proof mismatch" }
  }
}
