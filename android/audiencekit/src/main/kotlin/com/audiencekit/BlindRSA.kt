package com.audiencekit

import java.math.BigInteger
import java.security.KeyFactory
import java.security.MessageDigest
import java.security.SecureRandom
import java.security.interfaces.RSAPublicKey
import java.security.spec.X509EncodedKeySpec
import java.util.Base64

/**
 * RSA blind signatures: RFC 9474's RSABSSA-SHA384-PSS-Deterministic, the Privacy Pass scheme, which loyalty tokens use
 * ([LoyaltyWallet]). The phone blinds a message, the server signs the blinded value without being able to read it, and
 * the phone unblinds the answer into an ordinary RSA-PSS signature. What the server signed and the signature it later
 * sees can't be matched, even by the server.
 *
 * Only the public operations are here; a phone never holds a signing key. The same as the Swift SDK's BlindRSA.swift.
 */
public object BlindRSA {
    internal const val SALT_LENGTH: Int = 48
    private const val HASH_SIZE = 48
    private val random = SecureRandom()

    /** The key isn't a DER SubjectPublicKeyInfo holding an RSA key of 2048 bits or more. */
    public class BadKeyException : Exception("That isn't an RSA public key.")

    /** The signer's answer was the wrong size or didn't verify: nothing usable came back. */
    public class BadSignatureException : Exception("The signature didn't verify.")

    /** An RSA public key. */
    public class PublicKey internal constructor(internal val modulus: BigInteger, internal val exponent: BigInteger) {
        /** Bytes in the modulus, and so in every blinded message and signature: 256 for RSA-2048. */
        public val size: Int get() = (modulus.bitLength() + 7) / 8

        override fun equals(other: Any?): Boolean =
            other is PublicKey && other.modulus == modulus && other.exponent == exponent

        override fun hashCode(): Int = modulus.hashCode() * 31 + exponent.hashCode()

        public companion object {
            /** From the DER SubjectPublicKeyInfo. */
            public fun fromSpki(spki: ByteArray): PublicKey {
                val key = try {
                    KeyFactory.getInstance("RSA").generatePublic(X509EncodedKeySpec(spki)) as RSAPublicKey
                } catch (_: Exception) {
                    throw BadKeyException()
                }
                if (key.modulus.bitLength() < 2048 || !key.modulus.testBit(0) || key.publicExponent.bitLength() <= 1) {
                    throw BadKeyException()
                }
                return PublicKey(key.modulus, key.publicExponent)
            }

            /** From the Base64 the API serves ([LoyaltyKey.publicKey]). */
            public fun fromBase64(spki: String): PublicKey = try {
                fromSpki(Base64.getDecoder().decode(spki))
            } catch (_: IllegalArgumentException) {
                throw BadKeyException()
            }
        }
    }

    /**
     * A message on its way to being signed: [blinded] goes to the signer, and the rest stays on the phone until
     * [finalize].
     */
    public class Pending internal constructor(
        public val key: PublicKey,
        public val message: ByteArray,
        /** What the signer signs: one modulus-sized number that tells it nothing about [message]. */
        public val blinded: ByteArray,
        internal val inverse: BigInteger,
    )

    /** Blinds [message] for [key]'s holder to sign. */
    public fun blind(message: ByteArray, key: PublicKey): Pending {
        while (true) {
            val salt = randomBytes(SALT_LENGTH)
            val r = BigInteger(1, randomBytes(key.size)).mod(key.modulus)
            blind(message, key, r, salt)?.let { return it }
        }
    }

    /** Blinding with the randomness given, for test vectors. Null when [r] has no inverse (never, in practice). */
    internal fun blind(message: ByteArray, key: PublicKey, r: BigInteger, salt: ByteArray): Pending? {
        if (r <= BigInteger.ONE || r.gcd(key.modulus) != BigInteger.ONE) return null
        val inverse = r.modInverse(key.modulus)
        val encoded = BigInteger(1, emsaPssEncode(message, key.modulus.bitLength() - 1, salt))
        val blinded = encoded.multiply(r.modPow(key.exponent, key.modulus)).mod(key.modulus)
        return Pending(key, message, bytes(blinded, key.size) ?: return null, inverse)
    }

    /** Unblinds the signer's answer into the signature of the pending message, and checks it is one. */
    public fun finalize(pending: Pending, blindSignature: ByteArray): ByteArray {
        val key = pending.key
        if (blindSignature.size != key.size) throw BadSignatureException()
        val unblinded = BigInteger(1, blindSignature).multiply(pending.inverse).mod(key.modulus)
        val signature = bytes(unblinded, key.size)
        if (signature == null || !verify(signature, pending.message, key)) throw BadSignatureException()
        return signature
    }

    /** Whether [signature] is [key]'s RSASSA-PSS signature (SHA-384, MGF1-SHA-384, 48-byte salt) of [message]. */
    public fun verify(signature: ByteArray, message: ByteArray, key: PublicKey): Boolean {
        if (signature.size != key.size) return false
        val value = BigInteger(1, signature)
        if (value >= key.modulus) return false
        val bits = key.modulus.bitLength() - 1
        val encoded = bytes(value.modPow(key.exponent, key.modulus), (bits + 7) / 8) ?: return false
        return emsaPssVerify(message, encoded, bits)
    }

    // EMSA-PSS (RFC 8017 9.1)

    internal fun emsaPssEncode(message: ByteArray, bits: Int, salt: ByteArray): ByteArray {
        val length = (bits + 7) / 8
        val hashed = sha384(ByteArray(8) + sha384(message) + salt)
        val data = ByteArray(length - salt.size - hashed.size - 2) + byteArrayOf(0x01) + salt
        val masked = xor(data, mgf1(hashed, data.size))
        masked[0] = (masked[0].toInt() and (0xff shr (8 * length - bits))).toByte()
        return masked + hashed + byteArrayOf(0xbc.toByte())
    }

    internal fun emsaPssVerify(message: ByteArray, encoded: ByteArray, bits: Int): Boolean {
        val length = (bits + 7) / 8
        if (encoded.size != length || length < HASH_SIZE + SALT_LENGTH + 2 || encoded.last() != 0xbc.toByte()) {
            return false
        }
        val maskedData = encoded.copyOfRange(0, length - HASH_SIZE - 1)
        val hashed = encoded.copyOfRange(length - HASH_SIZE - 1, length - 1)
        val topMask = 0xff shr (8 * length - bits)
        if (encoded[0].toInt() and 0xff and topMask.inv() != 0) return false
        val data = xor(maskedData, mgf1(hashed, maskedData.size))
        data[0] = (data[0].toInt() and topMask).toByte()
        val padding = data.size - SALT_LENGTH - 1
        if ((0 until padding).any { data[it] != 0.toByte() } || data[padding] != 0x01.toByte()) return false
        val salt = data.copyOfRange(padding + 1, data.size)
        return MessageDigest.isEqual(sha384(ByteArray(8) + sha384(message) + salt), hashed)
    }

    internal fun mgf1(seed: ByteArray, length: Int): ByteArray {
        var out = ByteArray(0)
        var counter = 0
        while (out.size < length) {
            val suffix = byteArrayOf(
                (counter ushr 24).toByte(), (counter ushr 16).toByte(), (counter ushr 8).toByte(), counter.toByte(),
            )
            out += sha384(seed + suffix)
            counter += 1
        }
        return out.copyOf(length)
    }

    internal fun sha384(data: ByteArray): ByteArray = MessageDigest.getInstance("SHA-384").digest(data)

    internal fun randomBytes(count: Int): ByteArray = ByteArray(count).also { random.nextBytes(it) }

    /** [value] as exactly [count] big-endian bytes; null when it doesn't fit. */
    internal fun bytes(value: BigInteger, count: Int): ByteArray? {
        val raw = value.toByteArray().dropWhile { it == 0.toByte() }.toByteArray()
        if (raw.size > count) return null
        return ByteArray(count - raw.size) + raw
    }

    private fun xor(left: ByteArray, right: ByteArray): ByteArray =
        ByteArray(left.size) { (left[it].toInt() xor right[it].toInt()).toByte() }
}
