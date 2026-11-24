package io.github.am28z.phonebridge.protocol

/** Length-prefixed frames on the L2CAP byte stream: `u32 length || payload`. */
object Framing {
    /** Returns `u32 length || payload`. Throws [FrameException] for an empty or oversized payload. */
    fun encode(payload: ByteArray): ByteArray {
        checkLength(payload.size.toLong())
        val out = ByteArray(4 + payload.size)
        writeU32(out, 0, payload.size.toLong())
        payload.copyInto(out, 4)
        return out
    }

    internal fun checkLength(length: Long) {
        if (length == 0L) {
            throw FrameException(FrameException.Kind.emptyPayload, "frame payload is empty")
        }
        if (length > ProtocolConstants.MAX_FRAME_PAYLOAD) {
            throw FrameException(
                FrameException.Kind.payloadTooLarge,
                "frame payload of $length bytes exceeds ${ProtocolConstants.MAX_FRAME_PAYLOAD}",
            )
        }
    }
}

/**
 * Incremental frame reader. Feed it chunks of any size; each call returns the frames that became
 * complete, in order. After a [FrameException] the reader stays failed and rethrows that error.
 * Not thread-safe: use it from the single thread that reads the stream.
 */
class FrameReader {
    private var buffer = ByteArray(4096)
    private var start = 0
    private var end = 0
    private var failure: FrameException? = null

    /** Number of bytes buffered while waiting for the rest of a frame. */
    val bufferedByteCount: Int get() = end - start

    fun feed(chunk: ByteArray, offset: Int = 0, length: Int = chunk.size - offset): List<ByteArray> {
        failure?.let { throw it }
        require(offset >= 0 && length >= 0 && offset <= chunk.size - length) { "invalid chunk range" }
        append(chunk, offset, length)

        val frames = ArrayList<ByteArray>()
        while (end - start >= 4) {
            val payloadLength = readU32(buffer, start)
            try {
                Framing.checkLength(payloadLength)
            } catch (e: FrameException) {
                failure = e
                start = 0
                end = 0
                throw e
            }
            val total = 4 + payloadLength.toInt()
            if (end - start < total) break
            frames.add(buffer.copyOfRange(start + 4, start + total))
            start += total
        }
        if (start == end) {
            start = 0
            end = 0
        }
        return frames
    }

    private fun append(chunk: ByteArray, offset: Int, length: Int) {
        if (length == 0) return
        if (buffer.size - end < length) {
            val live = end - start
            val needed = live + length
            val target = if (needed <= buffer.size) buffer else ByteArray(maxOf(needed, buffer.size * 2))
            buffer.copyInto(target, 0, start, end)
            buffer = target
            start = 0
            end = live
        }
        chunk.copyInto(buffer, end, offset, offset + length)
        end += length
    }
}
