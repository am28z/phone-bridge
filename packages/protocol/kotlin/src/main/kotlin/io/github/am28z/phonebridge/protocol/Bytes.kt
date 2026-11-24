package io.github.am28z.phonebridge.protocol

import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction
import java.nio.charset.StandardCharsets
import java.security.MessageDigest

internal fun concat(vararg parts: ByteArray): ByteArray {
    var size = 0
    for (part in parts) size += part.size
    val out = ByteArray(size)
    var offset = 0
    for (part in parts) {
        part.copyInto(out, offset)
        offset += part.size
    }
    return out
}

/** Constant-time comparison for macs. */
internal fun constantTimeEquals(a: ByteArray, b: ByteArray): Boolean = MessageDigest.isEqual(a, b)

internal fun ByteArray.isAllZero(): Boolean {
    var acc = 0
    for (b in this) acc = acc or b.toInt()
    return acc == 0
}

internal fun writeU32(out: ByteArray, offset: Int, value: Long) {
    out[offset] = (value ushr 24).toByte()
    out[offset + 1] = (value ushr 16).toByte()
    out[offset + 2] = (value ushr 8).toByte()
    out[offset + 3] = value.toByte()
}

internal fun readU32(data: ByteArray, offset: Int): Long =
    ((data[offset].toLong() and 0xff) shl 24) or
        ((data[offset + 1].toLong() and 0xff) shl 16) or
        ((data[offset + 2].toLong() and 0xff) shl 8) or
        (data[offset + 3].toLong() and 0xff)

internal fun writeU64(out: ByteArray, offset: Int, value: Long) {
    for (i in 0 until 8) out[offset + i] = (value ushr (56 - 8 * i)).toByte()
}

internal fun readU64(data: ByteArray, offset: Int): Long {
    var value = 0L
    for (i in 0 until 8) value = (value shl 8) or (data[offset + i].toLong() and 0xff)
    return value
}

/** Strict UTF-8 decoding: returns null on malformed input instead of substituting U+FFFD. */
internal fun decodeUtf8Strict(data: ByteArray, offset: Int = 0, length: Int = data.size - offset): String? {
    val decoder = StandardCharsets.UTF_8.newDecoder()
        .onMalformedInput(CodingErrorAction.REPORT)
        .onUnmappableCharacter(CodingErrorAction.REPORT)
    return try {
        decoder.decode(ByteBuffer.wrap(data, offset, length)).toString()
    } catch (e: CharacterCodingException) {
        null
    }
}

/** Strict UTF-8 encoding: returns null for strings with unpaired surrogates. */
internal fun encodeUtf8Strict(value: String): ByteArray? {
    val encoder = StandardCharsets.UTF_8.newEncoder()
        .onMalformedInput(CodingErrorAction.REPORT)
        .onUnmappableCharacter(CodingErrorAction.REPORT)
    return try {
        val buffer = encoder.encode(java.nio.CharBuffer.wrap(value))
        ByteArray(buffer.remaining()).also { buffer.get(it) }
    } catch (e: CharacterCodingException) {
        null
    }
}
