package io.github.am28z.phonebridge.bridge.audio

import io.github.am28z.phonebridge.bridge.transport.Link
import io.github.am28z.phonebridge.protocol.AudioChannelCrypto
import io.github.am28z.phonebridge.protocol.AudioFrameKind
import io.github.am28z.phonebridge.protocol.FrameReader
import io.github.am28z.phonebridge.protocol.Framing
import io.github.am28z.phonebridge.protocol.SecureSession
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

/**
 * Moves call audio from the helper to the iPhone. The iPhone opens a second L2CAP channel,
 * proves it belongs to a live control session with an encrypted HELLO, and sends START when
 * CallKit hands it the audio session. While a call is active and the iPhone wants audio,
 * the helper records the downlink; each 20 ms PCM frame is Opus-encoded, sealed with the
 * session's audio key, and written on the audio channel.
 */
class AudioRelay(
  private val helper: HelperServer,
  private val sessions: () -> List<SecureSession>,
  private val log: (String) -> Unit,
) {
  private class Channel(val link: Link, val crypto: AudioChannelCrypto) {
    @Volatile var wantsAudio = false
    /** Keeps the newest ~200 ms; older frames are dropped when the radio falls behind. */
    val writer = ThreadPoolExecutor(1, 1, 0, TimeUnit.SECONDS, ArrayBlockingQueue(10), ThreadPoolExecutor.DiscardOldestPolicy())
    var sent = 0L
  }

  @Volatile private var channel: Channel? = null
  @Volatile private var callActive = false
  @Volatile private var capturing = false
  private var encoder: OpusEncoder? = null
  // Gain control: the call downlink often peaks at a few percent of full scale, which is too
  // quiet for the iPhone earpiece. Fast attack, slow release, never above 8x.
  private var gain = 4f
  private var statFrames = 0
  private var statPeak = 0
  private var statBytes = 0L

  init {
    helper.onPcm = ::onPcm
    helper.onConnectionChanged = { connected ->
      capturing = false
      if (connected) update()
    }
  }

  val helperConnected: Boolean get() = helper.isConnected

  fun setCallActive(active: Boolean) {
    callActive = active
    update()
  }

  /** Runs on the link's own thread until the audio channel closes. */
  fun serve(link: Link) {
    val reader = FrameReader()
    val buffer = ByteArray(4096)
    var bound: Channel? = null
    try {
      while (true) {
        val n = link.input.read(buffer)
        if (n < 0) break
        for (frame in reader.feed(buffer.copyOf(n))) {
          val ch = bound
          if (ch == null) {
            bound = bind(link, frame) ?: run {
              log("audio: channel rejected")
              return
            }
            continue
          }
          val f = runCatching { ch.crypto.open(frame) }.getOrNull() ?: continue
          when (f.kind) {
            AudioFrameKind.START -> { ch.wantsAudio = true; log("audio: iPhone ready to play"); update() }
            AudioFrameKind.STOP -> { ch.wantsAudio = false; log("audio: iPhone stopped playing"); update() }
            else -> Unit
          }
        }
      }
    } catch (_: Exception) {
    } finally {
      runCatching { link.close() }
      val ch = bound
      if (ch != null && channel === ch) {
        channel = null
        ch.writer.shutdownNow()
        log("audio: channel closed (sent ${ch.sent} frames)")
        update()
      }
    }
  }

  private fun bind(link: Link, hello: ByteArray): Channel? {
    for (session in sessions()) {
      val crypto = AudioChannelCrypto(session)
      val frame = runCatching { crypto.open(hello) }.getOrNull() ?: continue
      if (frame.kind != AudioFrameKind.HELLO) continue
      channel?.let { old -> runCatching { old.link.close() } }
      return Channel(link, crypto).also {
        channel = it
        log("audio: channel open")
      }
    }
    return null
  }

  private val timer = java.util.Timer("audio-relay", true)
  private var pendingStop: java.util.TimerTask? = null

  @Synchronized
  private fun update() {
    val want = callActive && channel?.wantsAudio == true
    if (want || !callActive) {
      pendingStop?.cancel()
      pendingStop = null
    }
    if (want == capturing) return
    if (want && !helper.isConnected) {
      log("audio: helper not running; start it over USB (see docs/research/call-audio.md)")
      return
    }
    if (!want && callActive && channel == null) {
      // The link dropped mid-call. It is usually back within two seconds, and restarting the
      // recorder costs more than that, so keep recording for a moment.
      if (pendingStop == null) {
        pendingStop = object : java.util.TimerTask() { override fun run() = stopIfStillUnwanted() }
        timer.schedule(pendingStop, CHANNEL_GRACE_MS)
      }
      return
    }
    capturing = want
    if (want) helper.startCapture() else helper.stopCapture()
    log(if (want) "audio: capturing call downlink" else "audio: capture stopped")
  }

  @Synchronized
  private fun stopIfStillUnwanted() {
    pendingStop = null
    if (!capturing || (callActive && channel?.wantsAudio == true)) return
    capturing = false
    helper.stopCapture()
    log("audio: capture stopped (the audio channel did not come back)")
  }

  /** Helper thread: one 20 ms PCM frame. */
  private fun onPcm(pcm: ByteArray) {
    val ch = channel ?: return
    if (!ch.wantsAudio) return
    val enc = encoder ?: runCatching { OpusEncoder() }
      .onSuccess { log("audio: encoder ${it.name}") }
      .onFailure { log("audio: no Opus encoder (${it.javaClass.simpleName})") }
      .getOrNull()?.also { encoder = it } ?: return
    applyGain(pcm)
    enc.encode(pcm) { packet ->
      statBytes += packet.size
      val sealed = runCatching { ch.crypto.seal(AudioFrameKind.OPUS, packet) }.getOrNull() ?: return@encode
      ch.writer.execute {
        runCatching {
          ch.link.output.write(Framing.encode(sealed))
          ch.link.output.flush()
          ch.sent++
        }
      }
    }
  }

  private fun applyGain(pcm: ByteArray) {
    var peak = 0
    var i = 0
    while (i + 1 < pcm.size) {
      val s = (pcm[i].toInt() and 0xff) or (pcm[i + 1].toInt() shl 8)
      val v = kotlin.math.abs(s.toShort().toInt())
      if (v > peak) peak = v
      i += 2
    }
    if (peak > statPeak) statPeak = peak
    if (peak > 300) {
      val wanted = (16_000f / peak).coerceIn(1f, 8f)
      gain = if (wanted < gain) wanted else gain + (wanted - gain) * 0.02f
    }
    i = 0
    while (i + 1 < pcm.size) {
      val s = ((pcm[i].toInt() and 0xff) or (pcm[i + 1].toInt() shl 8)).toShort().toInt()
      val v = (s * gain).toInt().coerceIn(-32767, 32767)
      pcm[i] = (v and 0xff).toByte()
      pcm[i + 1] = (v shr 8).toByte()
      i += 2
    }
    if (++statFrames == 250) {
      log("audio: 5 s sent, input peak $statPeak, gain ${"%.1f".format(gain)}, avg packet ${statBytes / 250} bytes")
      statFrames = 0; statPeak = 0; statBytes = 0
    }
  }

  private companion object {
    const val CHANNEL_GRACE_MS = 3000L
  }

  fun stop() {
    channel?.let { runCatching { it.link.close() } }
    channel = null
    encoder?.release()
    encoder = null
  }
}
