package com.audiencekit.android

import android.content.Context
import android.content.pm.PackageManager
import android.security.keystore.StrongBoxUnavailableException
import androidx.test.core.app.ApplicationProvider
import com.audiencekit.LoyaltyException
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import java.math.BigInteger
import java.security.AlgorithmParameters
import java.security.KeyFactory
import java.security.ProviderException
import java.security.Signature
import java.security.spec.ECGenParameterSpec
import java.security.spec.ECParameterSpec
import java.security.spec.ECPoint
import java.security.spec.ECPublicKeySpec

@RunWith(RobolectricTestRunner::class)
public class KeystoreLoyaltyHolderKeysTest {
    private lateinit var context: Context

    @Before
    public fun setUp() {
        FakeAndroidKeyStoreProvider.install()
        context = ApplicationProvider.getApplicationContext()
    }

    @After
    public fun tearDown() {
        FakeAndroidKeyStoreProvider.uninstall()
    }

    @Test
    public fun generatesP256KeySignsVerifiesAndRemovesKeyWithoutStrongBox() {
        shadowOf(context.packageManager).setSystemFeature(PackageManager.FEATURE_STRONGBOX_KEYSTORE, false)
        val keys = KeystoreLoyaltyHolderKeys(context)
        assertEquals("com.audiencekit.loyalty.holder.", keys.aliasPrefix)

        val publicPoint = keys.makeKey("visit-1")
        assertEquals(65, publicPoint.size)
        assertEquals(0x04.toByte(), publicPoint[0])
        assertFalse(FakeAndroidKeyStoreProvider.recordedEcSpecs.single().isStrongBoxBacked)

        val message = "trade-visit-payload".encodeToByteArray()
        val signature = keys.sign(message, "visit-1")
        assertTrue(verifyP256Signature(publicPoint, message, signature))

        keys.removeKey("visit-1")
        val missing = assertThrows(LoyaltyException::class.java) {
            keys.sign(message, "visit-1")
        }
        assertEquals(LoyaltyException.Problem.NO_HOLDER_KEYS, missing.problem)

        // Removing a non-existent key is safe.
        keys.removeKey("does-not-exist")
    }

    @Test
    public fun usesStrongBoxWhenAvailableAndFallsBackOnStrongBoxUnavailableException() {
        shadowOf(context.packageManager).setSystemFeature(PackageManager.FEATURE_STRONGBOX_KEYSTORE, true)
        val keys = KeystoreLoyaltyHolderKeys(context, aliasPrefix = "custom.holder.")

        // 1. StrongBox succeeds directly.
        val strongBoxPoint = keys.makeKey("sb-ok")
        assertEquals(65, strongBoxPoint.size)
        assertTrue(FakeAndroidKeyStoreProvider.recordedEcSpecs.last().isStrongBoxBacked)

        // 2. Direct StrongBoxUnavailableException falls back to non-StrongBox Keystore hardware.
        FakeAndroidKeyStoreProvider.recordedEcSpecs.clear()
        FakeAndroidKeyStoreProvider.onEcGenerate = { spec ->
            if (spec.isStrongBoxBacked) {
                throw StrongBoxUnavailableException("StrongBox full")
            }
        }
        val fallbackPoint = keys.makeKey("sb-direct-fallback")
        assertEquals(2, FakeAndroidKeyStoreProvider.recordedEcSpecs.size)
        assertTrue(FakeAndroidKeyStoreProvider.recordedEcSpecs[0].isStrongBoxBacked)
        assertFalse(FakeAndroidKeyStoreProvider.recordedEcSpecs[1].isStrongBoxBacked)
        val message = "fallback-check".encodeToByteArray()
        assertTrue(verifyP256Signature(fallbackPoint, message, keys.sign(message, "sb-direct-fallback")))

        // 3. Wrapped StrongBoxUnavailableException (error.cause) also falls back cleanly.
        FakeAndroidKeyStoreProvider.recordedEcSpecs.clear()
        FakeAndroidKeyStoreProvider.onEcGenerate = { spec ->
            if (spec.isStrongBoxBacked) {
                throw ProviderException("Keystore error", StrongBoxUnavailableException("Wrapped StrongBox failure"))
            }
        }
        val wrappedFallbackPoint = keys.makeKey("sb-wrapped-fallback")
        assertEquals(65, wrappedFallbackPoint.size)
        assertEquals(2, FakeAndroidKeyStoreProvider.recordedEcSpecs.size)
        assertFalse(FakeAndroidKeyStoreProvider.recordedEcSpecs[1].isStrongBoxBacked)

        // 4. Non-StrongBox exception is rethrown even when StrongBox feature is present.
        FakeAndroidKeyStoreProvider.onEcGenerate = {
            throw ProviderException("Unrelated keystore failure")
        }
        assertThrows(ProviderException::class.java) {
            keys.makeKey("sb-unrelated-error")
        }
    }

    @Test
    public fun rethrowsKeyGenerationExceptionWhenStrongBoxIsNotPresent() {
        shadowOf(context.packageManager).setSystemFeature(PackageManager.FEATURE_STRONGBOX_KEYSTORE, false)
        val keys = KeystoreLoyaltyHolderKeys(context)
        FakeAndroidKeyStoreProvider.onEcGenerate = {
            throw StrongBoxUnavailableException("Unexpected")
        }
        assertThrows(StrongBoxUnavailableException::class.java) {
            keys.makeKey("no-sb")
        }
    }

    private fun verifyP256Signature(uncompressedPoint: ByteArray, message: ByteArray, signature: ByteArray): Boolean {
        val x = BigInteger(1, uncompressedPoint.copyOfRange(1, 33))
        val y = BigInteger(1, uncompressedPoint.copyOfRange(33, 65))
        val params = AlgorithmParameters.getInstance("EC").apply {
            init(ECGenParameterSpec("secp256r1"))
        }.getParameterSpec(ECParameterSpec::class.java)
        val publicKey = KeyFactory.getInstance("EC").generatePublic(ECPublicKeySpec(ECPoint(x, y), params))
        return Signature.getInstance("SHA256withECDSA").run {
            initVerify(publicKey)
            update(message)
            verify(signature)
        }
    }
}
