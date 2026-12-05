package com.audiencekit.android

import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.security.keystore.StrongBoxUnavailableException
import android.util.Base64
import com.audiencekit.TrustedDeviceKey
import com.audiencekit.TrustedDeviceStore
import java.math.BigInteger
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.Signature
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec

/**
 * A P-256 key in the Android Keystore for a trusted-device certificate ([TrustedDeviceKey]): made in StrongBox where
 * the phone has one, otherwise in the TEE, and never exportable, so the certificate issued over it only works on this
 * phone, rooted or not.
 */
public class KeystoreTrustedDeviceKey(
    context: Context,
    private val alias: String = "com.audiencekit.trustedDeviceKey",
) : TrustedDeviceKey {
    private val hasStrongBox = Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
        context.packageManager.hasSystemFeature(PackageManager.FEATURE_STRONGBOX_KEYSTORE)

    private fun keyStore(): KeyStore = KeyStore.getInstance(KEYSTORE).apply { load(null) }

    override fun publicKey(): ByteArray {
        val store = keyStore()
        if (!store.containsAlias(alias)) generate()
        val key = keyStore().getCertificate(alias).publicKey as ECPublicKey
        return byteArrayOf(4) + fixed(key.w.affineX) + fixed(key.w.affineY)
    }

    override fun sign(data: ByteArray): ByteArray {
        val key = keyStore().getKey(alias, null) as? PrivateKey ?: error("No trusted-device key")
        return Signature.getInstance("SHA256withECDSA").run {
            initSign(key)
            update(data)
            sign()
        }
    }

    override fun delete() {
        runCatching { keyStore().deleteEntry(alias) }
    }

    private fun generate() {
        try {
            generate(strongBox = hasStrongBox)
        } catch (e: StrongBoxUnavailableException) {
            generate(strongBox = false)
        }
    }

    private fun generate(strongBox: Boolean) {
        val spec = KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN)
            .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
            .setDigests(KeyProperties.DIGEST_SHA256)
            .apply { if (strongBox && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) setIsStrongBoxBacked(true) }
            .build()
        KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, KEYSTORE).run {
            initialize(spec)
            generateKeyPair()
        }
    }

    /** A coordinate as exactly 32 big-endian bytes. */
    private fun fixed(value: BigInteger): ByteArray {
        val bytes = value.toByteArray().dropWhile { it == 0.toByte() }.toByteArray()
        return ByteArray(32 - bytes.size) + bytes
    }

    private companion object {
        const val KEYSTORE = "AndroidKeyStore"
    }
}

/**
 * Keeps the trusted-device certificate in the app's preferences. A restored backup carries it to another phone, where
 * the Keystore key isn't: the API refuses it there and the member asks for a new code.
 */
public class SharedPreferencesTrustedDeviceStore(context: Context) : TrustedDeviceStore {
    private val preferences = context.applicationContext.getSharedPreferences("com.audiencekit.trust", Context.MODE_PRIVATE)

    override fun loadCertificate(): ByteArray? =
        preferences.getString("certificate", null)?.let { Base64.decode(it, Base64.NO_WRAP) }

    override fun saveCertificate(certificate: ByteArray?) {
        preferences.edit().apply {
            if (certificate == null) remove("certificate") else putString("certificate", Base64.encodeToString(certificate, Base64.NO_WRAP))
        }.apply()
    }
}
