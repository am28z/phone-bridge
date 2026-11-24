package io.github.am28z.phonebridge.protocol

import java.security.SecureRandom
import java.util.Base64

/**
 * The pairing payload the gateway shows as a QR code:
 * `phonebridge://pair?v=1&id=<gatewayId>&n=<name>&k=<publicKey>&s=<secret>`.
 *
 * The constructor validates every field and throws [PairingException] with
 * [PairingException.Kind.invalidParameter] when one breaks the rules in PROTOCOL.md.
 */
data class PairingPayload(
    val gatewayId: String,
    val gatewayName: String,
    val gatewayStaticPublicKey: ByteArray,
    val pairingSecret: ByteArray,
) {
    init {
        if (!isValidGatewayId(gatewayId)) throw invalid("id", "gateway ID must be 16 lowercase hex characters")
        val nameBytes = encodeUtf8Strict(gatewayName) ?: throw invalid("n", "gateway name is not valid Unicode")
        if (nameBytes.isEmpty() || nameBytes.size > MAX_NAME_BYTES) {
            throw invalid("n", "gateway name must be 1 to $MAX_NAME_BYTES UTF-8 bytes")
        }
        if (gatewayStaticPublicKey.size != X25519KeyPair.KEY_LENGTH) throw invalid("k", "public key must be 32 bytes")
        if (pairingSecret.size != SECRET_LENGTH) throw invalid("s", "pairing secret must be $SECRET_LENGTH bytes")
    }

    /** The canonical pairing URI, with parameters in the order v, id, n, k, s. */
    fun uri(): String = buildString {
        append(URI_PREFIX)
        append("v=1")
        append("&id=").append(gatewayId)
        append("&n=").append(percentEncode(encodeUtf8Strict(gatewayName)!!))
        append("&k=").append(base64UrlEncode(gatewayStaticPublicKey))
        append("&s=").append(base64UrlEncode(pairingSecret))
    }

    override fun equals(other: Any?): Boolean =
        other is PairingPayload &&
            gatewayId == other.gatewayId &&
            gatewayName == other.gatewayName &&
            gatewayStaticPublicKey.contentEquals(other.gatewayStaticPublicKey) &&
            pairingSecret.contentEquals(other.pairingSecret)

    override fun hashCode(): Int =
        ((gatewayId.hashCode() * 31 + gatewayName.hashCode()) * 31 +
            gatewayStaticPublicKey.contentHashCode()) * 31 + pairingSecret.contentHashCode()

    /** Leaves out the secret so it does not end up in logs. */
    override fun toString(): String = "PairingPayload(gatewayId=$gatewayId, gatewayName=$gatewayName)"

    companion object {
        const val URI_PREFIX: String = "phonebridge://pair?"
        const val GATEWAY_ID_LENGTH: Int = 16
        const val SECRET_LENGTH: Int = 16
        const val MAX_NAME_BYTES: Int = 128
        private const val KEY_CHARS = 43
        private const val SECRET_CHARS = 22
        private val KNOWN_KEYS = setOf("v", "id", "n", "k", "s")
        private const val HEX_UPPER = "0123456789ABCDEF"

        /** Returns 16 fresh random bytes for a new pairing secret. */
        fun generateSecret(): ByteArray = ByteArray(SECRET_LENGTH).also { SecureRandom().nextBytes(it) }

        /** Parses and validates a pairing URI. Throws [PairingException]. */
        fun parse(uri: String): PairingPayload {
            if (!uri.startsWith(URI_PREFIX)) throw PairingException(PairingException.Kind.invalidUri, null, "not a phonebridge://pair? URI")
            if (uri.indexOf('#') >= 0) throw PairingException(PairingException.Kind.invalidUri, null, "URI has a fragment")

            val raw = HashMap<String, String>()
            for (part in uri.substring(URI_PREFIX.length).split('&')) {
                val eq = part.indexOf('=')
                if (eq <= 0) throw PairingException(PairingException.Kind.invalidUri, null, "query part without key=value")
                val key = part.substring(0, eq)
                if (key !in KNOWN_KEYS) continue
                if (raw.containsKey(key)) {
                    throw PairingException(PairingException.Kind.duplicateParameter, key, "parameter $key appears twice")
                }
                raw[key] = part.substring(eq + 1)
            }

            val version = raw["v"] ?: throw missing("v")
            if (version != "1") throw PairingException(PairingException.Kind.unsupportedVersion, "v", "unsupported pairing URI version $version")

            val id = raw["id"] ?: throw missing("id")
            if (!isValidGatewayId(id)) throw invalid("id", "gateway ID must be 16 lowercase hex characters")

            val rawName = raw["n"] ?: throw missing("n")
            val nameBytes = percentDecode(rawName) ?: throw invalid("n", "malformed percent-encoding")
            val name = decodeUtf8Strict(nameBytes) ?: throw invalid("n", "name is not valid UTF-8")
            if (nameBytes.isEmpty() || nameBytes.size > MAX_NAME_BYTES) {
                throw invalid("n", "gateway name must be 1 to $MAX_NAME_BYTES UTF-8 bytes")
            }

            val key = base64UrlDecode(raw["k"] ?: throw missing("k"), KEY_CHARS)
                ?: throw invalid("k", "public key must be 43 canonical base64url characters")
            val secret = base64UrlDecode(raw["s"] ?: throw missing("s"), SECRET_CHARS)
                ?: throw invalid("s", "secret must be 22 canonical base64url characters")

            return PairingPayload(id, name, key, secret)
        }

        private fun isValidGatewayId(id: String): Boolean =
            id.length == GATEWAY_ID_LENGTH && id.all { it in '0'..'9' || it in 'a'..'f' }

        private fun isUnreserved(b: Int): Boolean =
            b in 'A'.code..'Z'.code || b in 'a'.code..'z'.code || b in '0'.code..'9'.code ||
                b == '-'.code || b == '.'.code || b == '_'.code || b == '~'.code

        private fun percentEncode(bytes: ByteArray): String = buildString {
            for (byte in bytes) {
                val b = byte.toInt() and 0xff
                if (isUnreserved(b)) {
                    append(b.toChar())
                } else {
                    append('%').append(HEX_UPPER[b ushr 4]).append(HEX_UPPER[b and 0x0f])
                }
            }
        }

        private fun hexValue(c: Char): Int = when (c) {
            in '0'..'9' -> c - '0'
            in 'a'..'f' -> c - 'a' + 10
            in 'A'..'F' -> c - 'A' + 10
            else -> -1
        }

        /** `%XX` becomes one byte; every other character contributes its UTF-8 bytes. Null on a bad escape. */
        private fun percentDecode(value: String): ByteArray? {
            val out = java.io.ByteArrayOutputStream()
            var i = 0
            while (i < value.length) {
                val c = value[i]
                if (c == '%') {
                    if (i + 2 >= value.length) return null
                    val hi = hexValue(value[i + 1])
                    val lo = hexValue(value[i + 2])
                    if (hi < 0 || lo < 0) return null
                    out.write((hi shl 4) or lo)
                    i += 3
                } else {
                    val codePoint = value.codePointAt(i)
                    val count = Character.charCount(codePoint)
                    val bytes = encodeUtf8Strict(value.substring(i, i + count)) ?: return null
                    out.write(bytes, 0, bytes.size)
                    i += count
                }
            }
            return out.toByteArray()
        }

        private fun base64UrlEncode(bytes: ByteArray): String =
            Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)

        /** Decodes exactly [chars] canonical base64url characters without padding. Null otherwise. */
        private fun base64UrlDecode(value: String, chars: Int): ByteArray? {
            if (value.length != chars) return null
            if (!value.all { it in 'A'..'Z' || it in 'a'..'z' || it in '0'..'9' || it == '-' || it == '_' }) return null
            val bytes = try {
                Base64.getUrlDecoder().decode(value)
            } catch (e: IllegalArgumentException) {
                return null
            }
            return if (base64UrlEncode(bytes) == value) bytes else null
        }

        private fun missing(key: String) =
            PairingException(PairingException.Kind.missingParameter, key, "parameter $key is missing")

        private fun invalid(key: String, message: String) =
            PairingException(PairingException.Kind.invalidParameter, key, message)
    }
}
