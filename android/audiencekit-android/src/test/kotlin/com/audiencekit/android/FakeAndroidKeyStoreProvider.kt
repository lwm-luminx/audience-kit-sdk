package com.audiencekit.android

import android.security.keystore.KeyGenParameterSpec
import java.io.InputStream
import java.io.OutputStream
import java.security.Key
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.KeyPairGeneratorSpi
import java.security.KeyStoreSpi
import java.security.Provider
import java.security.SecureRandom
import java.security.Security
import java.security.cert.Certificate
import java.security.spec.AlgorithmParameterSpec
import java.security.spec.ECGenParameterSpec
import java.util.Collections
import java.util.Date
import java.util.Enumeration
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import javax.crypto.KeyGenerator
import javax.crypto.KeyGeneratorSpi
import javax.crypto.SecretKey

@Suppress("DEPRECATION")
public class FakeAndroidKeyStoreProvider : Provider(NAME, 1.0, "In-memory AndroidKeyStore JCA provider for unit tests") {
    init {
        put("KeyStore.$NAME", StoreSpi::class.java.name)
        put("KeyGenerator.AES", AesGeneratorSpi::class.java.name)
        put("KeyPairGenerator.EC", EcPairGeneratorSpi::class.java.name)
    }

    public class Entry(
        public val key: Key,
        public val createdAt: Date = Date(),
    )

    public class StoreSpi : KeyStoreSpi() {
        override fun engineGetKey(alias: String?, password: CharArray?): Key? =
            alias?.let { entries[it]?.key }

        override fun engineGetCertificateChain(alias: String?): Array<Certificate>? = null

        override fun engineGetCertificate(alias: String?): Certificate? = null

        override fun engineGetCreationDate(alias: String?): Date? =
            alias?.let { entries[it]?.createdAt }

        override fun engineSetKeyEntry(
            alias: String?,
            key: Key?,
            password: CharArray?,
            chain: Array<out Certificate>?,
        ) {
            if (alias != null && key != null) {
                entries[alias] = Entry(key)
            }
        }

        override fun engineSetKeyEntry(alias: String?, key: ByteArray?, chain: Array<out Certificate>?) {
            throw UnsupportedOperationException()
        }

        override fun engineSetCertificateEntry(alias: String?, cert: Certificate?) {
            throw UnsupportedOperationException()
        }

        override fun engineDeleteEntry(alias: String?) {
            if (alias != null) {
                entries.remove(alias)
            }
        }

        override fun engineAliases(): Enumeration<String> = entries.keys()

        override fun engineContainsAlias(alias: String?): Boolean =
            alias != null && entries.containsKey(alias)

        override fun engineSize(): Int = entries.size

        override fun engineIsKeyEntry(alias: String?): Boolean = engineContainsAlias(alias)

        override fun engineIsCertificateEntry(alias: String?): Boolean = false

        override fun engineGetCertificateAlias(cert: Certificate?): String? = null

        override fun engineStore(stream: OutputStream?, password: CharArray?) {}

        override fun engineLoad(stream: InputStream?, password: CharArray?) {}
    }

    public class AesGeneratorSpi : KeyGeneratorSpi() {
        private var spec: KeyGenParameterSpec? = null

        override fun engineInit(random: SecureRandom?) {}

        override fun engineInit(keysize: Int, random: SecureRandom?) {}

        override fun engineInit(params: AlgorithmParameterSpec?, random: SecureRandom?) {
            spec = params as KeyGenParameterSpec
        }

        override fun engineGenerateKey(): SecretKey {
            val current = checkNotNull(spec) { "KeyGenParameterSpec not initialized" }
            recordedAesSpecs.add(current)
            val delegate = Security.getProviders().first {
                it.name != NAME && it.getService("KeyGenerator", "AES") != null
            }
            val secretKey = KeyGenerator.getInstance("AES", delegate).apply {
                init(current.keySize)
            }.generateKey()
            entries[current.keystoreAlias] = Entry(secretKey)
            return secretKey
        }
    }

    public class EcPairGeneratorSpi : KeyPairGeneratorSpi() {
        private var spec: KeyGenParameterSpec? = null

        override fun initialize(keysize: Int, random: SecureRandom?) {}

        override fun initialize(params: AlgorithmParameterSpec?, random: SecureRandom?) {
            val current = params as KeyGenParameterSpec
            recordedEcSpecs.add(current)
            onEcInitialize?.invoke(current)
            spec = current
        }

        override fun generateKeyPair(): KeyPair {
            val current = checkNotNull(spec) { "KeyGenParameterSpec not initialized" }
            onEcGenerate?.invoke(current)
            val delegate = Security.getProviders().first {
                it.name != NAME && it.getService("KeyPairGenerator", "EC") != null
            }
            val ecSpec = (current.algorithmParameterSpec as? ECGenParameterSpec) ?: ECGenParameterSpec("secp256r1")
            val pair = KeyPairGenerator.getInstance("EC", delegate).apply {
                initialize(ecSpec)
            }.generateKeyPair()
            entries[current.keystoreAlias] = Entry(pair.private)
            return pair
        }
    }

    public companion object {
        public const val NAME: String = "AndroidKeyStore"

        public val entries: ConcurrentHashMap<String, Entry> = ConcurrentHashMap()
        public val recordedAesSpecs: CopyOnWriteArrayList<KeyGenParameterSpec> = CopyOnWriteArrayList()
        public val recordedEcSpecs: CopyOnWriteArrayList<KeyGenParameterSpec> = CopyOnWriteArrayList()

        @Volatile
        public var onEcInitialize: ((KeyGenParameterSpec) -> Unit)? = null

        @Volatile
        public var onEcGenerate: ((KeyGenParameterSpec) -> Unit)? = null

        public fun install() {
            reset()
            if (Security.getProvider(NAME) == null) {
                Security.addProvider(FakeAndroidKeyStoreProvider())
            }
        }

        public fun uninstall() {
            reset()
            Security.removeProvider(NAME)
        }

        public fun reset() {
            entries.clear()
            recordedAesSpecs.clear()
            recordedEcSpecs.clear()
            onEcInitialize = null
            onEcGenerate = null
        }
    }
}
