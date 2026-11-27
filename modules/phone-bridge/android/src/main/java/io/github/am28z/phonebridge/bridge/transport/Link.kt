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
  /**
   * Notify: one counter byte, sent when urgent data (a call, an SMS) is queued on the L2CAP
   * channel. iOS wakes a suspended app for GATT notifications but not for L2CAP data.
   */
  const val WAKE = "6B9E0004-5F3A-4D8C-9E21-7A4C2F1B3D50"
  /** Read: u16 big-endian PSM of the audio L2CAP channel (Phase 2 call audio). */
  const val AUDIO_PSM = "6B9E0005-5F3A-4D8C-9E21-7A4C2F1B3D50"
  /** Client Characteristic Configuration descriptor (Bluetooth SIG). */
  const val CCCD = "00002902-0000-1000-8000-00805F9B34FB"
}
