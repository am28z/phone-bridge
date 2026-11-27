package io.github.am28z.phonebridge.bridge.audio

import android.media.MediaCodec
import android.media.MediaFormat

/**
 * Opus VOIP encoder for 16 kHz mono speech, 20 ms frames, through the platform codec
 * (c2.android.opus.encoder, Android 10 and later). Not thread-safe: call from one thread.
 */
class OpusEncoder(bitrate: Int = 24_000) {
  private val codec: MediaCodec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_OPUS)
  private val info = MediaCodec.BufferInfo()
  private var ptsUs = 0L

  init {
    val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_OPUS, HelperProtocol.SAMPLE_RATE, 1).apply {
      setInteger(MediaFormat.KEY_BIT_RATE, bitrate)
      setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, HelperProtocol.FRAME_BYTES * 4)
    }
    codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
    codec.start()
  }

  val name: String get() = codec.name

  /** Feeds one PCM frame (16-bit little-endian) and emits every Opus packet that is ready. */
  fun encode(pcm: ByteArray, emit: (ByteArray) -> Unit) {
    val index = codec.dequeueInputBuffer(20_000)
    if (index >= 0) {
      val buffer = codec.getInputBuffer(index) ?: return
      buffer.clear()
      buffer.put(pcm)
      codec.queueInputBuffer(index, 0, pcm.size, ptsUs, 0)
      ptsUs += pcm.size / 2 * 1_000_000L / HelperProtocol.SAMPLE_RATE
    }
    while (true) {
      val out = codec.dequeueOutputBuffer(info, 0)
      if (out < 0) break
      val isConfig = info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0
      if (!isConfig && info.size > 0) {
        val buffer = codec.getOutputBuffer(out)
        if (buffer != null) {
          buffer.position(info.offset)
          buffer.limit(info.offset + info.size)
          emit(ByteArray(info.size).also { buffer.get(it) })
        }
      }
      codec.releaseOutputBuffer(out, false)
    }
  }

  fun release() {
    runCatching { codec.stop() }
    codec.release()
  }
}
