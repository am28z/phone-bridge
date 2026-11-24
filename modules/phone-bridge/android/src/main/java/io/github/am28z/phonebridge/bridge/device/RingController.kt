package io.github.am28z.phonebridge.bridge.device

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.media.RingtoneManager
import android.os.Handler
import android.os.Looper

/** "Find my phone": plays the alarm sound at full alarm volume, even in silent mode, for up to 30 s. */
class RingController(private val context: Context) {
  private var player: MediaPlayer? = null
  private var savedVolume: Int? = null
  private val handler = Handler(Looper.getMainLooper())

  fun start() {
    stop()
    val audio = context.getSystemService(AudioManager::class.java)
    savedVolume = audio.getStreamVolume(AudioManager.STREAM_ALARM)
    audio.setStreamVolume(AudioManager.STREAM_ALARM, audio.getStreamMaxVolume(AudioManager.STREAM_ALARM), 0)
    val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
      ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
    player = MediaPlayer().apply {
      setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build())
      setDataSource(context, uri)
      isLooping = true
      prepare()
      start()
    }
    handler.postDelayed({ stop() }, MAX_RING_MS)
  }

  fun stop() {
    handler.removeCallbacksAndMessages(null)
    player?.runCatching { stop(); release() }
    player = null
    savedVolume?.let {
      context.getSystemService(AudioManager::class.java).setStreamVolume(AudioManager.STREAM_ALARM, it, 0)
    }
    savedVolume = null
  }

  companion object {
    private const val MAX_RING_MS = 30_000L
  }
}
