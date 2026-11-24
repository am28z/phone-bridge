package io.github.am28z.phonebridge.protocol

import org.bouncycastle.math.ec.rfc7748.X25519
import java.security.GeneralSecurityException
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * An X25519 key pair (RFC 7748). Both keys are 32 bytes.
 *
 * The public constructor checks that [publicKey] belongs to [privateKey]. Use [fromPrivateKey]
 * to load a stored private key, or [generate] for a new pair.
 */
class X25519KeyPair(privateKey: ByteArray, publicKey: ByteArray) {
    private val priv: ByteArray = privateKey.copyOf()
    private val pub: ByteArray = publicKey.copyOf()

    init {
        require(priv.size == KEY_LENGTH) { "X25519 private key must be $KEY_LENGTH bytes" }
        require(pub.size == KEY_LENGTH) { "X25519 public key must be $KEY_LENGTH bytes" }
        require(constantTimeEquals(pub, derivePublic(priv))) { "public key does not match private key" }
    }

    /** A copy of the 32-byte private key. */
    val privateKey: ByteArray get() = priv.copyOf()

    /** A copy of the 32-byte public key. */
    val publicKey: ByteArray get() = pub.copyOf()

    internal fun privateKeyRef(): ByteArray = priv
    internal fun publicKeyRef(): ByteArray = pub

    override fun toString(): String = "X25519KeyPair(publicKey=${pub.size} bytes)"

    companion object {
        const val KEY_LENGTH: Int = 32

        /** Generates a new random key pair. */
        fun generate(): X25519KeyPair {
            val priv = ByteArray(KEY_LENGTH)
            X25519.generatePrivateKey(SecureRandom(), priv)
            return fromPrivateKey(priv)
        }

        /** Rebuilds a key pair from its 32-byte private key. */
        fun fromPrivateKey(privateKey: ByteArray): X25519KeyPair {
            require(privateKey.size == KEY_LENGTH) { "X25519 private key must be $KEY_LENGTH bytes" }
            return X25519KeyPair(privateKey, derivePublic(privateKey))
        }

        private fun derivePublic(privateKey: ByteArray): ByteArray {
            val pub = ByteArray(KEY_LENGTH)
            X25519.generatePublicKey(privateKey, 0, pub, 0)
            return pub
        }
    }
}

/** Primitives from PROTOCOL.md "Keys and primitives". */
internal object Crypto {
    private const val HASH_LENGTH = 32

    /** X25519. Returns null when the output is all zeros (low-order peer key). */
    fun x25519(privateKey: ByteArray, publicKey: ByteArray): ByteArray? {
        require(privateKey.size == 32 && publicKey.size == 32)
        val out = ByteArray(32)
        val ok = X25519.calculateAgreement(privateKey, 0, publicKey, 0, out, 0)
        // Check the output ourselves as well; the protocol requires it regardless of the library.
        return if (!ok || out.isAllZero()) null else out
    }

    fun sha256(vararg parts: ByteArray): ByteArray {
        val digest = MessageDigest.getInstance("SHA-256")
        for (part in parts) digest.update(part)
        return digest.digest()
    }

    fun hmacSha256(key: ByteArray, vararg parts: ByteArray): ByteArray {
        val mac = Mac.getInstance("HmacSHA256")
        // SecretKeySpec rejects an empty key. HMAC zero-pads short keys, so 32 zero bytes is the same key.
        mac.init(SecretKeySpec(if (key.isEmpty()) ByteArray(HASH_LENGTH) else key, "HmacSHA256"))
        for (part in parts) mac.update(part)
        return mac.doFinal()
    }

    /** HKDF-SHA256 (RFC 5869). An empty salt means 32 zero bytes. */
    fun hkdf(ikm: ByteArray, salt: ByteArray, info: ByteArray, length: Int): ByteArray {
        require(length in 0..255 * HASH_LENGTH) { "HKDF length out of range" }
        val prk = hmacSha256(if (salt.isEmpty()) ByteArray(HASH_LENGTH) else salt, ikm)
        val out = ByteArray(length)
        var previous = ByteArray(0)
        var offset = 0
        var counter = 1
        while (offset < length) {
            previous = hmacSha256(prk, previous, info, byteArrayOf(counter.toByte()))
            val n = minOf(previous.size, length - offset)
            previous.copyInto(out, offset, 0, n)
            offset += n
            counter++
        }
        return out
    }

    /** AES-256-GCM seal. Returns ciphertext || 16-byte tag. */
    fun aesGcmSeal(key: ByteArray, nonce: ByteArray, aad: ByteArray, plaintext: ByteArray): ByteArray {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, nonce))
        cipher.updateAAD(aad)
        return cipher.doFinal(plaintext)
    }

    /** AES-256-GCM open of ciphertext || tag. Returns null when the tag does not verify. */
    fun aesGcmOpen(key: ByteArray, nonce: ByteArray, aad: ByteArray, data: ByteArray, offset: Int, length: Int): ByteArray? {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, nonce))
        cipher.updateAAD(aad)
        return try {
            cipher.doFinal(data, offset, length)
        } catch (e: GeneralSecurityException) {
            null
        }
    }
}
