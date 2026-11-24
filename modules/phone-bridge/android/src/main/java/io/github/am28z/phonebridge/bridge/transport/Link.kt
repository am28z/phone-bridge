package io.github.am28z.phonebridge.bridge.transport

import java.io.Closeable
import java.io.InputStream
import java.io.OutputStream

/** A connected byte stream to the iPhone: a BLE L2CAP channel, or TCP in development. */
interface Link : Closeable {
  val input: InputStream
  val output: OutputStream
  val kind: String
}

/** Accepts links and hands each one to [onLink] on its own thread. */
interface LinkServer {
  fun start(onLink: (Link) -> Unit)
  fun stop()
}

object BridgeUuids {
  /** Advertised service. The iPhone scans for it, also in the background. */
  const val SERVICE = "6B9E0001-5F3A-4D8C-9E21-7A4C2F1B3D50"
  /** Read: u16 big-endian PSM of the control L2CAP channel. */
  const val PSM = "6B9E0002-5F3A-4D8C-9E21-7A4C2F1B3D50"
  /** Read: 8-byte gateway ID, so the iPhone connects only to the gateway it paired with. */
  const val GATEWAY_ID = "6B9E0003-5F3A-4D8C-9E21-7A4C2F1B3D50"
}
