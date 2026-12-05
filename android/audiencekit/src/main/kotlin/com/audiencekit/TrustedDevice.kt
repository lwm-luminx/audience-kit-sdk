package com.audiencekit

import kotlinx.serialization.Serializable
import java.io.ByteArrayOutputStream
import java.util.Base64

/*
 * Trusted devices (the API's doc/DEVICE_ATTESTATION.md, "Trusted devices"): an audience admin vouches for one member so
 * they can sign in from a phone Play Integrity won't pass, such as a rooted Android. The admin gives them a one-time
 * code; the app spends it once ([AudienceKitClient.enrollTrustedDevice]) for a certificate from the audience's CA over a
 * P-256 key made in the Android Keystore, which never leaves the phone, and then signs each sign-in's challenge with
 * that key in place of Play Integrity.
 */

/**
 * A P-256 key that never leaves the device (the Android Keystore, StrongBox where there is one), which a trusted-device
 * certificate is issued over. `KeystoreTrustedDeviceKey` in `audiencekit-android` is the real one.
 */
public interface TrustedDeviceKey {
    /** The public key as an uncompressed X9.63 point (`04 ‖ X ‖ Y`, 65 bytes), making the key first if there's none. */
    public fun publicKey(): ByteArray

    /** An ECDSA P-256 SHA-256 signature over [data], DER encoded (`SHA256withECDSA`). */
    public fun sign(data: ByteArray): ByteArray

    /** Deletes the key, so the next [publicKey] makes a new one. */
    public fun delete()
}

/** Where [TrustedDeviceAttestor] keeps the certificate (DER) the audience issued. It isn't secret without the key. */
public interface TrustedDeviceStore {
    public fun loadCertificate(): ByteArray?
    public fun saveCertificate(certificate: ByteArray?)
}

/** Keeps the certificate in memory, for tests and apps that bring their own storage. */
public class InMemoryTrustedDeviceStore(private var certificate: ByteArray? = null) : TrustedDeviceStore {
    override fun loadCertificate(): ByteArray? = certificate
    override fun saveCertificate(certificate: ByteArray?) {
        this.certificate = certificate
    }
}

/** `POST /v1/token/trust`'s answer. */
@Serializable
public data class TrustedDeviceEnrollment(
    /** `certificate` (or `webauthn`, from a security key). */
    val kind: String,
    /** What the admin called it. */
    val label: String? = null,
    /** When the credential stops counting. */
    val expiresAt: String? = null,
    /** The certificate, Base64 DER. */
    val certificate: String? = null,
)

/**
 * Device attestation that signs with a trusted-device certificate when this device has enrolled one, and otherwise
 * asks [fallback] (Play Integrity). `AudienceKitClient(context, …)` in `audiencekit-android` uses one wrapping Play
 * Integrity by default, so an app only has to offer a place to enter the code.
 */
public class TrustedDeviceAttestor(
    private val fallback: DeviceAttestor?,
    private val key: TrustedDeviceKey,
    private val store: TrustedDeviceStore = InMemoryTrustedDeviceStore(),
) : DeviceAttestor {
    /** Whether this device has enrolled a certificate. */
    public val isEnrolled: Boolean get() = store.loadCertificate() != null

    override suspend fun unsupportedReason(): String? = when {
        isEnrolled -> null
        fallback == null -> "no_attestor"
        else -> fallback.unsupportedReason()
    }

    override suspend fun attest(challenge: String): DeviceAttestation {
        val certificate = store.loadCertificate()
            ?: return fallback?.attest(challenge) ?: DeviceAttestation.unsupported("android", "no_attestor")
        val encoder = Base64.getEncoder()
        return DeviceAttestation(
            platform = "certificate",
            challenge = challenge,
            certificate = encoder.encodeToString(certificate),
            signature = encoder.encodeToString(key.sign(challenge.toByteArray(Charsets.UTF_8))),
        )
    }

    /** Forgets Play Integrity's state; the trusted-device certificate stays until [forgetTrustedDevice]. */
    override suspend fun forgetKey() {
        fallback?.forgetKey()
    }

    override fun failureReason(error: Throwable): String = fallback?.failureReason(error) ?: "attest_failed"

    /** Drops the certificate and the Keystore key, so sign-ins use Play Integrity again. */
    public fun forgetTrustedDevice() {
        store.saveCertificate(null)
        key.delete()
    }

    /** A CSR over a fresh device key, Base64 DER. */
    internal fun certificateSigningRequest(): String {
        key.delete()
        val request = CertificateSigningRequest.der(key.publicKey(), "AudienceKit trusted device", key::sign)
        return Base64.getEncoder().encodeToString(request)
    }

    internal fun saveCertificate(certificate: ByteArray) {
        store.saveCertificate(certificate)
    }
}

/** A PKCS #10 certificate signing request for a P-256 key, DER, built by hand so it works with a Keystore key. */
internal object CertificateSigningRequest {
    fun der(publicKey: ByteArray, commonName: String, sign: (ByteArray) -> ByteArray): ByteArray {
        val info = Der.sequence(
            Der.integer(0),
            Der.sequence(Der.set(Der.sequence(Der.oid(2, 5, 4, 3), Der.utf8(commonName)))),
            Der.sequence(
                Der.sequence(Der.oid(1, 2, 840, 10045, 2, 1), Der.oid(1, 2, 840, 10045, 3, 1, 7)),
                Der.bitString(publicKey),
            ),
            Der.element(0xA0, ByteArray(0)),
        )
        return Der.sequence(info, Der.sequence(Der.oid(1, 2, 840, 10045, 4, 3, 2)), Der.bitString(sign(info)))
    }
}

/** Just enough DER to write a CSR. */
internal object Der {
    fun sequence(vararg items: ByteArray): ByteArray = element(0x30, concat(items))
    fun set(vararg items: ByteArray): ByteArray = element(0x31, concat(items))
    fun integer(value: Int): ByteArray = element(0x02, byteArrayOf(value.toByte()))
    fun utf8(text: String): ByteArray = element(0x0C, text.toByteArray(Charsets.UTF_8))
    fun bitString(bytes: ByteArray): ByteArray = element(0x03, byteArrayOf(0) + bytes)

    fun oid(vararg arcs: Long): ByteArray {
        val body = ByteArrayOutputStream()
        body.write((arcs[0] * 40 + arcs[1]).toInt())
        for (arc in arcs.drop(2)) {
            val chunk = ArrayDeque<Int>()
            var rest = arc
            chunk.addFirst((rest and 0x7F).toInt())
            rest = rest shr 7
            while (rest > 0) {
                chunk.addFirst(((rest and 0x7F) or 0x80).toInt())
                rest = rest shr 7
            }
            chunk.forEach(body::write)
        }
        return element(0x06, body.toByteArray())
    }

    fun element(tag: Int, body: ByteArray): ByteArray {
        val out = ByteArrayOutputStream()
        out.write(tag)
        if (body.size < 0x80) {
            out.write(body.size)
        } else {
            val length = ArrayDeque<Int>()
            var rest = body.size
            while (rest > 0) {
                length.addFirst(rest and 0xFF)
                rest = rest shr 8
            }
            out.write(0x80 or length.size)
            length.forEach(out::write)
        }
        out.write(body)
        return out.toByteArray()
    }

    private fun concat(items: Array<out ByteArray>): ByteArray = items.fold(ByteArray(0)) { acc, item -> acc + item }
}
