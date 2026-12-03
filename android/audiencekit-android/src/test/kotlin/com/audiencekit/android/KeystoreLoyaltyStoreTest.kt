package com.audiencekit.android

import android.content.Context
import android.util.Base64
import androidx.test.core.app.ApplicationProvider
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
public class KeystoreLoyaltyStoreTest {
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
    public fun storesOverwritesAndDeletesEncryptedSecrets() {
        val store = KeystoreLoyaltyStore(context)
        assertEquals("com.audiencekit.loyalty", store.preferencesName)
        assertEquals("com.audiencekit.loyalty", store.keyAlias)
        assertNull(store.data("missing"))

        val initial = byteArrayOf(0x00, 0x11, 0x22, 0x7f, -0x80, -0x01)
        store.set("pseudonym", initial)
        assertArrayEquals(initial, store.data("pseudonym"))

        val updated = "loyalty-card-secret".encodeToByteArray()
        store.set("pseudonym", updated)
        assertArrayEquals(updated, store.data("pseudonym"))
        assertEquals(1, FakeAndroidKeyStoreProvider.recordedAesSpecs.size)

        // Empty byte array is valid data and round-trips cleanly.
        store.set("empty", ByteArray(0))
        assertArrayEquals(ByteArray(0), store.data("empty"))

        // Setting null deletes the stored entry.
        store.set("pseudonym", null)
        assertNull(store.data("pseudonym"))
    }

    @Test
    public fun dropsUndecryptableAndCorruptPayloads() {
        val store = KeystoreLoyaltyStore(
            context = context,
            preferencesName = "custom.loyalty.prefs",
            keyAlias = "custom.loyalty.key",
        )
        val prefs = context.getSharedPreferences("custom.loyalty.prefs", Context.MODE_PRIVATE)

        store.set("card", byteArrayOf(9, 8, 7, 6))
        FakeAndroidKeyStoreProvider.entries.clear()

        assertNotNull(prefs.getString("card", null))
        assertNull(store.data("card"))
        assertNull(prefs.getString("card", null))

        // Invalid Base64 triggers IllegalArgumentException and drops the entry.
        prefs.edit().putString("corrupt-b64", "***bad-base64***").commit()
        assertNull(store.data("corrupt-b64"))
        assertNull(prefs.getString("corrupt-b64", null))

        // Too-short payload (< 12 bytes IV) triggers IllegalArgumentException and drops the entry.
        prefs.edit().putString("short", Base64.encodeToString(byteArrayOf(1, 2), Base64.NO_WRAP)).commit()
        assertNull(store.data("short"))
        assertNull(prefs.getString("short", null))
    }
}
