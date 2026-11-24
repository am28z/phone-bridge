package io.github.am28z.phonebridge.protocol

/** Minimal JSON model, parser, and pretty printer for the test vectors. Test-only; no dependencies. */
sealed class Json {
    class Obj(val fields: LinkedHashMap<String, Json> = LinkedHashMap()) : Json() {
        operator fun get(key: String): Json? = fields[key]
        fun has(key: String): Boolean = fields[key] != null && fields[key] !is Null
    }

    class Arr(val items: List<Json>) : Json()
    class Str(val value: String) : Json()
    class Num(val raw: String) : Json()
    class Bool(val value: Boolean) : Json()
    object Null : Json()

    companion object {
        fun parse(text: String): Json = Parser(text).parseDocument()

        /** Converts Kotlin values: null, Json, String, Int, Long, Boolean, ByteArray (hex), List. */
        fun of(value: Any?): Json = when (value) {
            null -> Null
            is Json -> value
            is String -> Str(value)
            is Int -> Num(value.toString())
            is Long -> Num(value.toString())
            is Boolean -> Bool(value)
            is ByteArray -> Str(value.toHex())
            is List<*> -> Arr(value.map { of(it) })
            else -> error("cannot convert ${value::class} to JSON")
        }

        fun obj(vararg pairs: Pair<String, Any?>): Obj {
            val map = LinkedHashMap<String, Json>()
            for ((k, v) in pairs) map[k] = of(v)
            return Obj(map)
        }
    }

    fun write(): String = StringBuilder().also { writeTo(it, 0) }.toString()

    private fun writeTo(sb: StringBuilder, indent: Int) {
        when (this) {
            is Obj -> {
                if (fields.isEmpty()) { sb.append("{}"); return }
                sb.append("{\n")
                var first = true
                for ((k, v) in fields) {
                    if (!first) sb.append(",\n")
                    first = false
                    sb.append("  ".repeat(indent + 1))
                    writeString(sb, k)
                    sb.append(": ")
                    v.writeTo(sb, indent + 1)
                }
                sb.append("\n").append("  ".repeat(indent)).append("}")
            }
            is Arr -> {
                if (items.isEmpty()) { sb.append("[]"); return }
                if (items.all { it is Num || it is Bool }) {
                    sb.append("[")
                    items.forEachIndexed { i, item -> if (i > 0) sb.append(", "); item.writeTo(sb, indent) }
                    sb.append("]")
                    return
                }
                sb.append("[\n")
                items.forEachIndexed { i, item ->
                    if (i > 0) sb.append(",\n")
                    sb.append("  ".repeat(indent + 1))
                    item.writeTo(sb, indent + 1)
                }
                sb.append("\n").append("  ".repeat(indent)).append("]")
            }
            is Str -> writeString(sb, value)
            is Num -> sb.append(raw)
            is Bool -> sb.append(value)
            Null -> sb.append("null")
        }
    }

    private fun writeString(sb: StringBuilder, s: String) {
        sb.append('"')
        for (c in s) {
            when {
                c == '"' -> sb.append("\\\"")
                c == '\\' -> sb.append("\\\\")
                c == '\n' -> sb.append("\\n")
                c.code < 0x20 -> sb.append("\\u%04x".format(c.code))
                else -> sb.append(c)
            }
        }
        sb.append('"')
    }

    private class Parser(private val s: String) {
        private var i = 0

        fun parseDocument(): Json {
            val v = value()
            ws()
            require(i == s.length) { "trailing JSON at $i" }
            return v
        }

        private fun ws() { while (i < s.length && s[i] in " \t\r\n") i++ }

        private fun value(): Json {
            ws()
            require(i < s.length) { "unexpected end of JSON" }
            return when (val c = s[i]) {
                '{' -> obj()
                '[' -> arr()
                '"' -> Str(string())
                't' -> literal("true", Bool(true))
                'f' -> literal("false", Bool(false))
                'n' -> literal("null", Null)
                else -> if (c == '-' || c.isDigit()) number() else error("unexpected '$c' at $i")
            }
        }

        private fun literal(word: String, v: Json): Json {
            require(s.startsWith(word, i)) { "bad literal at $i" }
            i += word.length
            return v
        }

        private fun number(): Json {
            val start = i
            while (i < s.length && (s[i].isDigit() || s[i] in "+-.eE")) i++
            return Num(s.substring(start, i))
        }

        private fun string(): String {
            i++ // opening quote
            val sb = StringBuilder()
            while (true) {
                val c = s[i++]
                when (c) {
                    '"' -> return sb.toString()
                    '\\' -> when (val e = s[i++]) {
                        '"' -> sb.append('"')
                        '\\' -> sb.append('\\')
                        '/' -> sb.append('/')
                        'b' -> sb.append('\b')
                        'f' -> sb.append('\u000c')
                        'n' -> sb.append('\n')
                        'r' -> sb.append('\r')
                        't' -> sb.append('\t')
                        'u' -> { sb.append(s.substring(i, i + 4).toInt(16).toChar()); i += 4 }
                        else -> error("bad escape \\$e")
                    }
                    else -> sb.append(c)
                }
            }
        }

        private fun obj(): Obj {
            i++
            val map = LinkedHashMap<String, Json>()
            ws()
            if (s[i] == '}') { i++; return Obj(map) }
            while (true) {
                ws()
                val key = string()
                ws()
                require(s[i++] == ':') { "expected ':' at $i" }
                map[key] = value()
                ws()
                when (s[i++]) {
                    ',' -> continue
                    '}' -> return Obj(map)
                    else -> error("expected ',' or '}' at $i")
                }
            }
        }

        private fun arr(): Arr {
            i++
            val items = ArrayList<Json>()
            ws()
            if (s[i] == ']') { i++; return Arr(items) }
            while (true) {
                items.add(value())
                ws()
                when (s[i++]) {
                    ',' -> continue
                    ']' -> return Arr(items)
                    else -> error("expected ',' or ']' at $i")
                }
            }
        }
    }
}

// Typed accessors. They fail loudly on a missing or mistyped key.

fun Json.obj(): Json.Obj = this as? Json.Obj ?: error("expected object")
fun Json.Obj.req(key: String): Json = fields[key] ?: error("missing key '$key'")
fun Json.Obj.str(key: String): String = (req(key) as? Json.Str ?: error("'$key' is not a string")).value
fun Json.Obj.int(key: String): Int = (req(key) as? Json.Num ?: error("'$key' is not a number")).raw.toInt()
fun Json.Obj.bool(key: String): Boolean = (req(key) as? Json.Bool ?: error("'$key' is not a bool")).value
fun Json.Obj.hex(key: String): ByteArray = str(key).hexToBytes()
fun Json.Obj.objAt(key: String): Json.Obj = req(key).obj()
fun Json.Obj.arr(key: String): List<Json> = (req(key) as? Json.Arr ?: error("'$key' is not an array")).items
fun Json.Obj.objs(key: String): List<Json.Obj> = arr(key).map { it.obj() }

/** A signed 64-bit value written as a JSON number or a decimal string. */
fun Json.Obj.long(key: String): Long = when (val v = req(key)) {
    is Json.Num -> v.raw.toLong()
    is Json.Str -> v.value.toLong()
    else -> error("'$key' is not an integer")
}

/** An unsigned 64-bit value written as a decimal string. */
fun Json.Obj.u64(key: String): Long = java.lang.Long.parseUnsignedLong(str(key))

fun Json.Obj.optStr(key: String): String? = if (has(key)) str(key) else null
fun Json.Obj.optInt(key: String): Int? = if (has(key)) int(key) else null
fun Json.Obj.optHex(key: String): ByteArray? = if (has(key)) hex(key) else null
fun Json.Obj.optObj(key: String): Json.Obj? = if (has(key)) objAt(key) else null
fun Json.Obj.optObjs(key: String): List<Json.Obj> = if (has(key)) objs(key) else emptyList()

private const val HEX = "0123456789abcdef"

fun ByteArray.toHex(): String = buildString(size * 2) {
    for (b in this@toHex) {
        val v = b.toInt() and 0xff
        append(HEX[v ushr 4]).append(HEX[v and 0x0f])
    }
}

fun String.hexToBytes(): ByteArray {
    require(length % 2 == 0) { "odd hex length" }
    return ByteArray(length / 2) { i -> substring(2 * i, 2 * i + 2).toInt(16).toByte() }
}
