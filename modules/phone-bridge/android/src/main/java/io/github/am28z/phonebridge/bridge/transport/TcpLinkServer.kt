package io.github.am28z.phonebridge.bridge.transport

import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import kotlin.concurrent.thread

/**
 * Development transport: the same framed, encrypted stream over TCP on localhost. With
 * `adb forward tcp:47800 tcp:47800` the iOS simulator (which has no Bluetooth) reaches the
 * gateway. Debug builds only.
 */
class TcpLinkServer(private val port: Int, private val log: (String) -> Unit) : LinkServer {
  private var server: ServerSocket? = null
  @Volatile private var running = false

  override fun start(onLink: (Link) -> Unit) {
    running = true
    val socket = ServerSocket(port, 4, InetAddress.getLoopbackAddress())
    server = socket
    log("tcp: listening on 127.0.0.1:$port")
    thread(name = "tcp-accept", isDaemon = true) {
      while (running) {
        val client = runCatching { socket.accept() }.getOrNull() ?: break
        client.tcpNoDelay = true
        log("tcp: link accepted")
        thread(name = "tcp-link", isDaemon = true) { onLink(TcpLink(client)) }
      }
    }
  }

  override fun stop() {
    running = false
    runCatching { server?.close() }
    server = null
  }

  private class TcpLink(private val socket: Socket) : Link {
    override val input = socket.getInputStream()
    override val output = socket.getOutputStream()
    override val kind = "tcp"
    override fun close() = runCatching { socket.close() }.let { }
  }

  companion object {
    const val DEFAULT_PORT = 47800
  }
}
