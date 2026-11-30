package com.audiencekit.android

import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.security.keystore.StrongBoxUnavailableException
import com.audiencekit.LoyaltyException
import com.audiencekit.LoyaltyHolderKeys
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.Signature
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec

/**
 * The keys that tie a regular's visits and passes to this phone, made in the Android Keystore, which never gives up
 * the private half: in StrongBox where the phone has one, otherwise in the Keystore's own hardware. Each key signs
 * and does nothing else, and is filed under [aliasPrefix] and its name.
 */
public class KeystoreLoyaltyHolderKeys(
    context: Context,
    public val aliasPrefix: String = "com.audiencekit.loyalty.holder.",
) : LoyaltyHolderKeys {
    private val strongBox = Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
        context.applicationContext.packageManager.hasSystemFeature(PackageManager.FEATURE_STRONGBOX_KEYSTORE)

    @Synchronized
    override fun makeKey(name: String): ByteArray {
        val public = try {
            generate(name, strongBox)
        } catch (error: Exception) {
            // StrongBox can be present and still refuse (it is small and slow): the Keystore's own hardware will do.
            if (!strongBox || !refusedByStrongBox(error)) throw error
            generate(name, false)
        }
        return LoyaltyHolderKeys.point(public)
    }

    @Synchronized
    override fun sign(message: ByteArray, keyName: String): ByteArray {
        val key = store().getKey(aliasPrefix + keyName, null) as? PrivateKey
            ?: throw LoyaltyException(LoyaltyException.Problem.NO_HOLDER_KEYS)
        return Signature.getInstance("SHA256withECDSA").apply { initSign(key); update(message) }.sign()
    }

    @Synchronized
    override fun removeKey(name: String) {
        runCatching { store().deleteEntry(aliasPrefix + name) }
    }

    private fun generate(name: String, inStrongBox: Boolean): ECPublicKey {
        val spec = KeyGenParameterSpec.Builder(aliasPrefix + name, KeyProperties.PURPOSE_SIGN)
            .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
            .setDigests(KeyProperties.DIGEST_SHA256)
        if (inStrongBox && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) spec.setIsStrongBoxBacked(true)
        val generator = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, ANDROID_KEYSTORE)
        generator.initialize(spec.build())
        return generator.generateKeyPair().public as ECPublicKey
    }

    private fun refusedByStrongBox(error: Exception): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
            (error is StrongBoxUnavailableException || error.cause is StrongBoxUnavailableException)

    private fun store(): KeyStore = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }

    private companion object {
        const val ANDROID_KEYSTORE = "AndroidKeyStore"
    }
}
