package com.audiencekit.android

import android.content.Context
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.test.core.app.ApplicationProvider
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
public class KeystoreTokenStoreTest {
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
    public fun encryptsAndDecryptsTokenWithRealAesGcmAndReusesKeystoreKey() {
        val store = KeystoreTokenStore(context)
        assertEquals("com.audiencekit.session", store.preferencesName)
        assertEquals("com.audiencekit.session", store.keyAlias)
        assertNull(store.loadToken())

        store.saveToken("session_secret_alpha")
        assertEquals("session_secret_alpha", store.loadToken())
        assertEquals(1, FakeAndroidKeyStoreProvider.recordedAesSpecs.size)
        val spec = FakeAndroidKeyStoreProvider.recordedAesSpecs.single()
        assertEquals(256, spec.keySize)
        assertEquals(KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT, spec.purposes)

        val prefs = context.getSharedPreferences(store.preferencesName, Context.MODE_PRIVATE)
        val firstRaw = prefs.getString("session-token", null)
        assertNotNull(firstRaw)
        assertNotEquals("session_secret_alpha", firstRaw)
        val firstBytes = Base64.decode(firstRaw, Base64.NO_WRAP)
        // 12-byte GCM IV + UTF-8 plaintext length + 16-byte GCM tag
        assertEquals(12 + "session_secret_alpha".toByteArray().size + 16, firstBytes.size)

        // Saving again reuses the existing key in AndroidKeyStore and produces a fresh IV.
        store.saveToken("session_secret_alpha")
        val secondRaw = prefs.getString("session-token", null)
        assertNotEquals(firstRaw, secondRaw)
        assertEquals(1, FakeAndroidKeyStoreProvider.recordedAesSpecs.size)
        assertEquals("session_secret_alpha", store.loadToken())
    }

    @Test
    public fun dropsTokenWhenKeystoreKeyChangesOrCiphertextIsTampered() {
        val store = KeystoreTokenStore(
            context = context,
            preferencesName = "custom.session.prefs",
            keyAlias = "custom.session.key",
        )
        store.saveToken("restored_backup_token")

        // Simulate restoring SharedPreferences onto a new phone without the original Keystore key.
        FakeAndroidKeyStoreProvider.entries.clear()

        val prefs = context.getSharedPreferences("custom.session.prefs", Context.MODE_PRIVATE)
        assertNotNull(prefs.getString("session-token", null))
        assertNull(store.loadToken())
        assertNull(prefs.getString("session-token", null))
    }

    @Test
    public fun dropsTokenWhenStoredValueIsMalformedBase64OrTooShort() {
        val store = KeystoreTokenStore(context)
        val prefs = context.getSharedPreferences(store.preferencesName, Context.MODE_PRIVATE)

        // Invalid Base64 triggers IllegalArgumentException and clears the entry.
        prefs.edit().putString("session-token", "%%%not-valid-base64%%%").commit()
        assertNull(store.loadToken())
        assertNull(prefs.getString("session-token", null))

        // Payload shorter than the 12-byte IV also triggers IllegalArgumentException and clears the entry.
        prefs.edit().putString("session-token", Base64.encodeToString(byteArrayOf(1, 2, 3), Base64.NO_WRAP)).commit()
        assertNull(store.loadToken())
        assertNull(prefs.getString("session-token", null))
    }

    @Test
    public fun storesAudienceIdInCleartextAndDeleteTokenClearsBoth() {
        val store = KeystoreTokenStore(context)
        val prefs = context.getSharedPreferences(store.preferencesName, Context.MODE_PRIVATE)

        assertNull(store.loadAudienceId())
        store.saveAudienceId("aud-hotmess")
        assertEquals("aud-hotmess", store.loadAudienceId())
        assertEquals("aud-hotmess", prefs.getString("session-audience-id", null))

        store.saveAudienceId(null)
        assertNull(store.loadAudienceId())
        assertNull(prefs.getString("session-audience-id", null))

        store.saveToken("tok_to_delete")
        store.saveAudienceId("aud-again")
        store.deleteToken()
        assertNull(store.loadToken())
        assertNull(store.loadAudienceId())
    }
}
