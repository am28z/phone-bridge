package io.github.am28z.phonebridge.bridge.audio

import android.content.Context
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import kotlin.concurrent.thread

/**
 * App side of the helper link: a loopback server the audio helper connects to. The token is
 * created once per install and kept in the app's external files folder, where adb's shell
 * can read it (to start the helper over USB) and other apps cannot.
 */
class HelperServer(private val context: Context, private val log: (String) -> Unit) {
  var onPcm: ((ByteArray) -> Unit)? = null
  var onConnectionChanged: ((Boolean) -> Unit)? = null

  @Volatile private var server: ServerSocket? = null
  @Volatile private var client: Socket? = null
  @Volatile private var output: DataOutputStream? = null
  @Volatile var isConnected = false
    private set

  val token: String by lazy {
    val dir = context.getExternalFilesDir(null) ?: context.filesDir
    val file = File(dir, HelperProtocol.TOKEN_FILE)
    file.takeIf { it.exists() }?.readText()?.trim()?.takeIf { it.isNotEmpty() }
      ?: HelperProtocol.newToken().also { file.writeText(it) }
  }

  fun start() {
    if (server != null) return
    val socket = runCatching { ServerSocket(HelperProtocol.PORT, 1, InetAddress.getLoopbackAddress()) }
      .onFailure { log("audio: helper port busy (${it.javaClass.simpleName})") }
      .getOrNull() ?: return
    server = socket
    token // create the token file now, so the helper can be started right away
    thread(name = "helper-accept", isDaemon = true) {
      while (server === socket) {
        val peer = runCatching { socket.accept() }.getOrNull() ?: break
        handle(peer)
      }
    }
  }

  fun stop() {
    runCatching { server?.close() }
    server = null
    runCatching { client?.close() }
  }

  fun startCapture() = command(HelperProtocol.CMD_START_DOWNLINK)
  fun stopCapture() = command(HelperProtocol.CMD_STOP)

  /** Socket writes must stay off the main thread, where call-state callbacks run. */
  private val commands = java.util.concurrent.Executors.newSingleThreadExecutor()

  private fun command(code: Int) {
    commands.execute {
      val out = output ?: run { log("audio: helper command ${code.toChar()} dropped, no helper"); return@execute }
      runCatching { synchronized(out) { out.write(code); out.flush() } }
        .onFailure { log("audio: helper command ${code.toChar()} failed (${it.javaClass.simpleName})") }
    }
  }

  private fun handle(peer: Socket) {
    thread(name = "helper-link", isDaemon = true) {
      try {
        peer.tcpNoDelay = true
        peer.soTimeout = 5000
        val input = DataInputStream(BufferedInputStream(peer.getInputStream()))
        val out = DataOutputStream(BufferedOutputStream(peer.getOutputStream()))
        HelperProtocol.appHandshake(input, out, token)
        peer.soTimeout = 0
        runCatching { client?.close() }
        client = peer
        output = out
        isConnected = true
        log("audio: helper connected")
        onConnectionChanged?.invoke(true)
        val frame = ByteArray(HelperProtocol.FRAME_BYTES * 4)
        while (true) {
          val length = input.readUnsignedShort()
          if (length > frame.size) throw IllegalStateException("frame too large")
          input.readFully(frame, 0, length)
          onPcm?.invoke(frame.copyOf(length))
        }
      } catch (e: Exception) {
        if (client === peer) log("audio: helper link closed (${e.javaClass.simpleName})")
        else log("audio: helper rejected (${e.message})")
      } finally {
        runCatching { peer.close() }
        if (client === peer) {
          client = null
          output = null
          isConnected = false
          onConnectionChanged?.invoke(false)
        }
      }
    }
  }
}
