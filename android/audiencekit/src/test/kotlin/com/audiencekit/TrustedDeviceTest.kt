package com.audiencekit

import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.Signature
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec
import java.util.Base64
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNull
import kotlin.test.assertTrue

private const val TOKEN_JSON =
    """{"token":"jwt-1","userId":"u-1","audienceId":"a-1","role":"member","endpoint":"https://api.audiencekit.test/v1/audiences/a-1/graphql"}"""

/** A software P-256 key standing in for the Keystore one, so signatures can be checked for real. */
private class SoftwareKey : TrustedDeviceKey {
    private var pair = generate()
    var deletes = 0

    private fun generate() = KeyPairGenerator.getInstance("EC").apply { initialize(ECGenParameterSpec("secp256r1")) }.generateKeyPair()

    val javaPublicKey get() = pair.public

    override fun publicKey(): ByteArray {
        val key = pair.public as ECPublicKey
        fun fixed(v: java.math.BigInteger) = v.toByteArray().dropWhile { it == 0.toByte() }.toByteArray().let { ByteArray(32 - it.size) + it }
        return byteArrayOf(4) + fixed(key.w.affineX) + fixed(key.w.affineY)
    }

    override fun sign(data: ByteArray): ByteArray = Signature.getInstance("SHA256withECDSA").run {
        initSign(pair.private)
        update(data)
        sign()
    }

    override fun delete() {
        deletes += 1
        pair = generate()
    }
}

/** Play Integrity stand-in that this (rooted) device fails. */
private class NoIntegrity : DeviceAttestor {
    override suspend fun unsupportedReason(): String = "unsupported"
    override suspend fun attest(challenge: String): DeviceAttestation = DeviceAttestation.unsupported("android", "unsupported")
}

private val device = DeviceDescription(identifier = "rooted-1")
private val certificate = byteArrayOf(0x30, 0x03, 0x02, 0x01, 0x01)

class TrustedDeviceTest {
    private fun client(stub: StubTransport, attestor: DeviceAttestor) = AudienceKitClient(
        AudienceKitConfiguration(baseUrl = StubTransport.BASE_URL, host = "hotmess.social", audienceId = "a-1"),
        InMemoryTokenStore(null),
        stub,
        deviceAttestor = attestor,
    )

    @Test
    fun enrollsAKeystoreCertificateAndSignsSignInsWithIt() = runTest {
        val cert64 = Base64.getEncoder().encodeToString(certificate)
        val stub = StubTransport { request ->
            when (request.path) {
                "/v1/token/attestation" -> StubTransport.json(200, """{"challenge":"chal-1","mode":"enforce"}""")
                "/v1/token/trust" -> StubTransport.json(200, """{"kind":"certificate","label":"Sam's Pixel","certificate":"$cert64","caCertificate":"AA=="}""")
                else -> StubTransport.json(200, TOKEN_JSON)
            }
        }
        val key = SoftwareKey()
        val store = InMemoryTrustedDeviceStore()
        val attestor = TrustedDeviceAttestor(NoIntegrity(), key, store)
        val client = client(stub, attestor)
        assertEquals("unsupported", attestor.unsupportedReason())

        val enrollment = client.enrollTrustedDevice("ABCD-EFGH-JKLM-NPQR")

        assertEquals("certificate", enrollment.kind)
        assertContentEquals(certificate, store.loadCertificate())
        val body = stub.requests.first { it.path == "/v1/token/trust" }.jsonBody()
        assertEquals("ABCD-EFGH-JKLM-NPQR", body["code"]?.jsonPrimitive?.content)
        assertEquals("hotmess.social", body["host"]?.jsonPrimitive?.content)
        val csr = Base64.getDecoder().decode(body["csr"]!!.jsonPrimitive.content)
        assertEquals(0x30, csr[0].toInt())
        assertNull(attestor.unsupportedReason())

        client.signInWithGoogle(idToken = "google", device = device)

        val proof = stub.requests.first { it.path == "/v1/token/google" }.jsonBody()["attestation"]!!.jsonObject
        assertEquals("certificate", proof["platform"]?.jsonPrimitive?.content)
        assertEquals("chal-1", proof["challenge"]?.jsonPrimitive?.content)
        assertEquals(cert64, proof["certificate"]?.jsonPrimitive?.content)
        val signature = Base64.getDecoder().decode(proof["signature"]!!.jsonPrimitive.content)
        val verified = Signature.getInstance("SHA256withECDSA").run {
            initVerify(key.javaPublicKey)
            update("chal-1".toByteArray())
            verify(signature)
        }
        assertTrue(verified)
    }

    @Test
    fun writesACsrSignedByTheDeviceKey() {
        val key = SoftwareKey()
        val csr = CertificateSigningRequest.der(key.publicKey(), "AudienceKit trusted device", key::sign)
        // SEQUENCE { info, SEQUENCE { ecdsa-with-SHA256 }, BIT STRING { 0, signature } }: re-verify the signature
        // over info with the key, as the API's CA does.
        val algorithm = byteArrayOf(0x30, 0x0A, 0x06, 0x08, 0x2A, 0x86.toByte(), 0x48, 0xCE.toByte(), 0x3D, 0x04, 0x03, 0x02)
        val at = (0..csr.size - algorithm.size).first { csr.copyOfRange(it, it + algorithm.size).contentEquals(algorithm) }
        val outerHeader = if (csr[1].toInt() and 0x80 != 0) 2 + (csr[1].toInt() and 0x7F) else 2
        val info = csr.copyOfRange(outerHeader, at)
        val signature = csr.copyOfRange(at + algorithm.size + 3, csr.size)
        val verified = Signature.getInstance("SHA256withECDSA").run {
            initVerify(KeyFactory.getInstance("EC").generatePublic(java.security.spec.X509EncodedKeySpec(key.javaPublicKey.encoded)))
            update(info)
            verify(signature)
        }
        assertTrue(verified)
        assertContentEquals(byteArrayOf(0x06, 0x07, 0x2A, 0x86.toByte(), 0x48, 0xCE.toByte(), 0x3D, 0x02, 0x01), Der.oid(1, 2, 840, 10045, 2, 1))
    }

    @Test
    fun fallsBackUntilEnrolledAndAfterForgetting() = runTest {
        val store = InMemoryTrustedDeviceStore(certificate)
        val key = SoftwareKey()
        val attestor = TrustedDeviceAttestor(NoIntegrity(), key, store)
        assertEquals("certificate", attestor.attest("c").platform)
        attestor.forgetKey()
        assertTrue(attestor.isEnrolled)

        attestor.forgetTrustedDevice()

        assertNull(store.loadCertificate())
        assertEquals(1, key.deletes)
        assertEquals(true, attestor.attest("c").unsupported)
    }

    @Test
    fun reportsAWrongCode() = runTest {
        val stub = StubTransport { StubTransport.json(422, """{"error":"INVALID","message":"That code isn't valid here any more.","reason":"trust_code_invalid"}""") }
        val error = assertFailsWith<AudienceKitException.SignInFailed> {
            client(stub, TrustedDeviceAttestor(null, SoftwareKey())).enrollTrustedDevice("WRONG")
        }
        assertEquals("That code isn't valid here any more.", error.faultMessage)
    }
}
