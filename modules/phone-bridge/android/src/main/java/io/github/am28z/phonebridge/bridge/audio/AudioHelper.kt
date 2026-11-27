package io.github.am28z.phonebridge.bridge.audio

import android.annotation.SuppressLint
import android.app.Application
import android.content.AttributionSource
import android.content.Context
import android.content.ContextWrapper
import android.content.pm.ApplicationInfo
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Looper
import android.os.Process
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.net.InetAddress
import java.net.Socket
import kotlin.concurrent.thread

/**
 * The call-audio helper. Runs outside the app as the `shell` user, which holds
 * CAPTURE_AUDIO_OUTPUT, so it can record the call downlink without root:
 *
 *   CLASSPATH=<app apk> app_process /system/bin io.github.am28z.phonebridge.bridge.audio.AudioHelper [token]
 *
 * It connects to the gateway app on loopback, proves the shared token, then records only
 * while the app asks it to. It reconnects if the app restarts, and exits when told to quit.
 * Phase 2 starts it through Wireless debugging from inside the app; until then it is started
 * over USB with adb.
 */
object AudioHelper {
  private const val PACKAGE = "io.github.am28z.phonebridge"

  @JvmStatic
  fun main(args: Array<String>) {
    Looper.prepareMainLooper()
    ShellAppState.install()
    val token = args.firstOrNull() ?: readToken()
    if (token == null) {
      println("helper: no token; open Phone Bridge on this phone once, then start the helper again")
      kotlin.system.exitProcess(2)
    }
    println("helper: started as uid ${Process.myUid()}")
    while (true) {
      runCatching { serve(token) }.onFailure { println("helper: ${it.javaClass.simpleName}: ${it.message}") }
      Thread.sleep(2000)
    }
  }

  private fun readToken(): String? {
    val file = File("/sdcard/Android/data/$PACKAGE/files/${HelperProtocol.TOKEN_FILE}")
    return runCatching { file.readText().trim() }.getOrNull()?.takeIf { it.isNotEmpty() }
  }

  private fun serve(token: String) {
    Socket(InetAddress.getLoopbackAddress(), HelperProtocol.PORT).use { socket ->
      socket.tcpNoDelay = true
      val input = DataInputStream(BufferedInputStream(socket.getInputStream()))
      val output = DataOutputStream(BufferedOutputStream(socket.getOutputStream()))
      HelperProtocol.helperHandshake(input, output, token)
      println("helper: connected to the app")
      var capture: Capture? = null
      try {
        while (true) {
          val cmd = input.read()
          if (cmd == -1) return
          println("helper: command ${cmd.toChar()} (capturing ${capture != null})")
          when (cmd) {
            HelperProtocol.CMD_START_DOWNLINK -> if (capture == null) capture = Capture(output).also { it.start() }
            HelperProtocol.CMD_STOP -> { capture?.stop(); capture = null }
          }
        }
      } finally {
        capture?.stop()
      }
    }
  }

  /** Records the call downlink and writes 20 ms PCM frames until stopped. */
  private class Capture(private val output: DataOutputStream) {
    @Volatile private var running = true
    @Volatile private var record: AudioRecord? = null
    private var worker: Thread? = null

    @SuppressLint("MissingPermission")
    fun start() {
      worker = thread(name = "capture", isDaemon = true) {
        println("helper: opening capture")
        val record = open(MediaRecorder.AudioSource.VOICE_DOWNLINK, "downlink")
          ?: open(MediaRecorder.AudioSource.VOICE_CALL, "call")
        if (record == null) {
          println("helper: no call capture source opened")
          return@thread
        }
        this.record = record
        if (!running) { record.release(); return@thread }
        val frame = ByteArray(HelperProtocol.FRAME_BYTES)
        var frames = 0L
        try {
          record.startRecording()
          while (running) {
            var filled = 0
            while (filled < frame.size && running) {
              val n = record.read(frame, filled, frame.size - filled)
              if (n < 0) throw IllegalStateException("read failed $n")
              filled += n
            }
            if (!running) break
            synchronized(output) {
              output.writeShort(frame.size)
              output.write(frame)
              output.flush()
            }
            if (++frames % 500 == 0L) println("helper: ${frames / 50} s captured")
          }
        } catch (e: Exception) {
          println("helper: capture ended: ${e.message}")
        } finally {
          runCatching { record.stop() }
          record.release()
        }
      }
    }

    /** Stops recording; stopping the AudioRecord also unblocks a read waiting for data. */
    fun stop() {
      running = false
      runCatching { record?.stop() }
      worker?.join(1000)
      if (worker?.isAlive == true) println("helper: capture thread still busy after stop")
    }

    @SuppressLint("MissingPermission")
    private fun open(source: Int, name: String): AudioRecord? {
      val min = AudioRecord.getMinBufferSize(HelperProtocol.SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
      val record = runCatching {
        AudioRecord.Builder()
          .setContext(ShellAppState.context)
          .setAudioSource(source)
          .setAudioFormat(
            AudioFormat.Builder()
              .setSampleRate(HelperProtocol.SAMPLE_RATE)
              .setChannelMask(AudioFormat.CHANNEL_IN_MONO)
              .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
              .build(),
          )
          .setBufferSizeInBytes(maxOf(min, HelperProtocol.FRAME_BYTES * 8))
          .build()
      }.getOrNull() ?: return null
      if (record.state != AudioRecord.STATE_INITIALIZED) {
        record.release()
        return null
      }
      println("helper: capturing $name")
      return record
    }
  }
}

/**
 * The app state the audio stack expects in a bare app_process (the same approach as scrcpy):
 * a current ActivityThread with the shell package's ApplicationInfo, and a context whose
 * attribution source names com.android.shell. Without it audio policy refuses to record.
 */
object ShellAppState {
  private const val SHELL = "com.android.shell"

  val context: Context = object : ContextWrapper(null) {
    override fun getPackageName() = SHELL
    override fun getOpPackageName() = SHELL
    override fun getAttributionSource(): AttributionSource =
      AttributionSource.Builder(Process.SHELL_UID).setPackageName(SHELL).build()
    override fun getApplicationContext(): Context = this
  }

  fun install() {
    runCatching {
      val at = Class.forName("android.app.ActivityThread")
      val thread = at.getDeclaredConstructor().apply { isAccessible = true }.newInstance()
      at.getDeclaredField("sCurrentActivityThread").apply { isAccessible = true }.set(null, thread)
      at.getDeclaredField("mSystemThread").apply { isAccessible = true }.setBoolean(thread, true)

      val bindClass = Class.forName("android.app.ActivityThread\$AppBindData")
      val bind = bindClass.getDeclaredConstructor().apply { isAccessible = true }.newInstance()
      val info = ApplicationInfo().apply { packageName = SHELL }
      bindClass.getDeclaredField("appInfo").apply { isAccessible = true }.set(bind, info)
      at.getDeclaredField("mBoundApplication").apply { isAccessible = true }.set(thread, bind)

      val app = Application()
      ContextWrapper::class.java.getDeclaredMethod("attachBaseContext", Context::class.java)
        .apply { isAccessible = true }.invoke(app, context)
      at.getDeclaredField("mInitialApplication").apply { isAccessible = true }.set(thread, app)
    }.onFailure { println("helper: app state setup failed: $it") }
  }
}
