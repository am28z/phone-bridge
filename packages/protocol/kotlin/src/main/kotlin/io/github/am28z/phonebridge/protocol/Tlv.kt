package io.github.am28z.phonebridge.protocol

import java.io.ByteArrayOutputStream

/** Unsigned LEB128 varints, 1 to 10 bytes, minimal encoding only. */
internal object Varint {
    fun encode(value: Long): ByteArray {
        val out = ByteArrayOutputStream(10)
        write(out, value)
        return out.toByteArray()
    }

    fun write(out: ByteArrayOutputStream, value: Long) {
        var v = value
        while (v and 0x7fL.inv() != 0L) {
            out.write(((v and 0x7f) or 0x80).toInt())
            v = v ushr 7
        }
        out.write(v.toInt())
    }

    /**
     * Reads one varint from `data[position until limit]`. Returns the value (as unsigned bits) and
     * the position after it. Throws [CodecException] (`truncated` or `invalidVarint`).
     */
    fun read(data: ByteArray, position: Int, limit: Int, tag: Int? = null): Pair<Long, Int> {
        var result = 0L
        var shift = 0
        var i = position
        while (true) {
            if (i >= limit) throw CodecException(CodecException.Kind.truncated, tag, "input ends inside a varint")
            val b = data[i].toInt() and 0xff
            val index = i - position
            if (index == 9 && b > 1) throw CodecException(CodecException.Kind.invalidVarint, tag, "varint overflows 64 bits")
            result = result or ((b and 0x7f).toLong() shl shift)
            i++
            if (b and 0x80 == 0) {
                if (b == 0 && index > 0) throw CodecException(CodecException.Kind.invalidVarint, tag, "non-minimal varint")
                return result to i
            }
            shift += 7
        }
    }
}

/** Writes a TLV body. Callers write fields in ascending tag order. */
internal class TlvWriter {
    private val out = ByteArrayOutputStream()

    fun int32(tag: Int, value: Int) = int64(tag, value.toLong())

    fun int64(tag: Int, value: Long) = bytes(tag, Varint.encode(value))

    fun bool(tag: Int, value: Boolean) = bytes(tag, byteArrayOf(if (value) 1 else 0))

    fun string(tag: Int, value: String) = bytes(tag, value.toByteArray(Charsets.UTF_8))

    fun bytes(tag: Int, value: ByteArray) {
        out.write(tag)
        Varint.write(out, value.size.toLong())
        out.write(value, 0, value.size)
    }

    fun message(tag: Int, body: TlvWriter.() -> Unit) = bytes(tag, TlvWriter().apply(body).toByteArray())

    fun int32OrSkip(tag: Int, value: Int?) { if (value != null) int32(tag, value) }
    fun stringOrSkip(tag: Int, value: String?) { if (value != null) string(tag, value) }
    fun bytesOrSkip(tag: Int, value: ByteArray?) { if (value != null) bytes(tag, value) }

    fun toByteArray(): ByteArray = out.toByteArray()
}

/**
 * A parsed TLV body. [parse] checks the framing of every field up front, so a truncated body
 * fails before any field is read. Accessors then read fields by tag; tags nobody asks for are skipped.
 */
internal class TlvReader private constructor(private val data: ByteArray, private val fields: List<Field>) {
    private class Field(val tag: Int, val offset: Int, val length: Int)

    companion object {
        fun parse(data: ByteArray, offset: Int, length: Int): TlvReader {
            val fields = ArrayList<Field>()
            val end = offset + length
            var i = offset
            while (i < end) {
                val tag = data[i].toInt() and 0xff
                i++
                val (fieldLength, next) = Varint.read(data, i, end, tag)
                i = next
                if (fieldLength < 0 || fieldLength > (end - i).toLong()) {
                    throw CodecException(CodecException.Kind.truncated, tag, "field $tag runs past the end of the body")
                }
                fields.add(Field(tag, i, fieldLength.toInt()))
                i += fieldLength.toInt()
            }
            return TlvReader(data, fields)
        }
    }

    private fun single(tag: Int): Field? {
        var found: Field? = null
        for (field in fields) {
            if (field.tag != tag) continue
            if (found != null) throw CodecException(CodecException.Kind.duplicateField, tag, "field $tag appears twice")
            found = field
        }
        return found
    }

    private fun required(tag: Int): Field =
        single(tag) ?: throw CodecException(CodecException.Kind.missingField, tag, "required field $tag is missing")

    private fun all(tag: Int): List<Field> = fields.filter { it.tag == tag }

    private fun decodeInt64(field: Field): Long {
        if (field.length == 0) throw CodecException(CodecException.Kind.invalidVarint, field.tag, "empty integer value")
        val (value, next) = Varint.read(data, field.offset, field.offset + field.length, field.tag)
        if (next != field.offset + field.length) {
            throw CodecException(CodecException.Kind.invalidVarint, field.tag, "trailing bytes after integer")
        }
        return value
    }

    private fun decodeInt32(field: Field): Int {
        val value = decodeInt64(field)
        if (value < Int.MIN_VALUE || value > Int.MAX_VALUE) {
            throw CodecException(CodecException.Kind.valueOutOfRange, field.tag, "value of field ${field.tag} does not fit in int32")
        }
        return value.toInt()
    }

    private fun decodeBool(field: Field): Boolean {
        if (field.length == 1) {
            when (data[field.offset].toInt()) {
                0 -> return false
                1 -> return true
            }
        }
        throw CodecException(CodecException.Kind.invalidBool, field.tag, "field ${field.tag} is not a bool")
    }

    private fun decodeString(field: Field): String =
        decodeUtf8Strict(data, field.offset, field.length)
            ?: throw CodecException(CodecException.Kind.invalidUtf8, field.tag, "field ${field.tag} is not valid UTF-8")

    private fun decodeBytes(field: Field): ByteArray = data.copyOfRange(field.offset, field.offset + field.length)

    private fun nested(field: Field): TlvReader = parse(data, field.offset, field.length)

    fun int32(tag: Int): Int = decodeInt32(required(tag))
    fun int32OrNull(tag: Int): Int? = single(tag)?.let(::decodeInt32)
    fun int64(tag: Int): Long = decodeInt64(required(tag))
    fun bool(tag: Int): Boolean = decodeBool(required(tag))
    fun string(tag: Int): String = decodeString(required(tag))
    fun stringOrNull(tag: Int): String? = single(tag)?.let(::decodeString)
    fun bytesOrNull(tag: Int): ByteArray? = single(tag)?.let(::decodeBytes)

    fun <E> enum(tag: Int, fromWire: (Int) -> E?): E {
        val field = required(tag)
        val value = decodeInt32(field)
        return fromWire(value)
            ?: throw CodecException(CodecException.Kind.invalidEnumValue, tag, "unknown value $value in field $tag")
    }

    fun <E> enumOrNull(tag: Int, fromWire: (Int) -> E?): E? {
        val field = single(tag) ?: return null
        val value = decodeInt32(field)
        return fromWire(value)
            ?: throw CodecException(CodecException.Kind.invalidEnumValue, tag, "unknown value $value in field $tag")
    }

    fun <T> message(tag: Int, decode: (TlvReader) -> T): T = decode(nested(required(tag)))
    fun <T> messageOrNull(tag: Int, decode: (TlvReader) -> T): T? = single(tag)?.let { decode(nested(it)) }
    fun <T> repeated(tag: Int, decode: (TlvReader) -> T): List<T> = all(tag).map { decode(nested(it)) }
}
