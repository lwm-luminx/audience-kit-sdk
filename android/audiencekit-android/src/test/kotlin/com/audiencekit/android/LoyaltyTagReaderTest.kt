package com.audiencekit.android

import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.nfc.NdefMessage
import android.nfc.NdefRecord
import android.nfc.NfcAdapter
import android.nfc.Tag
import android.nfc.tech.Ndef
import android.os.Bundle
import android.os.RemoteException
import androidx.test.core.app.ApplicationProvider
import com.audiencekit.LoyaltyTap
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowNfcAdapter
import java.lang.reflect.Proxy

@RunWith(RobolectricTestRunner::class)
public class LoyaltyTagReaderTest {
    private lateinit var activity: Activity

    @Before
    public fun setUp() {
        val appContext = ApplicationProvider.getApplicationContext<Context>()
        shadowOf(appContext.packageManager).setSystemFeature(PackageManager.FEATURE_NFC, true)
        ShadowNfcAdapter.setNfcHardwareExists(true)
        activity = Robolectric.buildActivity(Activity::class.java).setup().get()
    }

    @After
    public fun tearDown() {
        ShadowNfcAdapter.reset()
    }

    @Test
    public fun unavailableWhenNfcHardwareMissingOrDisabled() {
        ShadowNfcAdapter.setNfcHardwareExists(false)
        val noHardwareActivity = Robolectric.buildActivity(Activity::class.java).setup().get()
        val noNfcReader = LoyaltyTagReader(noHardwareActivity)
        assertFalse(noNfcReader.isAvailable)
        assertFalse(noNfcReader.start { })
        noNfcReader.stop()

        ShadowNfcAdapter.setNfcHardwareExists(true)
        val adapter = NfcAdapter.getDefaultAdapter(activity)
        shadowOf(adapter).setEnabled(false)
        val disabledReader = LoyaltyTagReader(activity)
        assertFalse(disabledReader.isAvailable)
        assertFalse(disabledReader.start { })
        disabledReader.stop()
    }

    @Test
    public fun enablesReaderModeParsesLoyaltyTapHandlesNonMatchingAndErrorTagsAndStops() {
        val adapter = NfcAdapter.getDefaultAdapter(activity)
        val shadowAdapter = shadowOf(adapter)
        shadowAdapter.setEnabled(true)

        val reader = LoyaltyTagReader(activity)
        assertTrue(reader.isAvailable)

        val received = mutableListOf<LoyaltyTap?>()
        assertTrue(reader.start { received.add(it) })
        assertTrue(shadowAdapter.isInReaderMode)

        // 1. Valid NTAG 424 DNA loyalty tap link after a non-matching record in the same NdefMessage.
        val picc = "0123456789ABCDEF0123456789ABCDEF"
        val cmac = "FEDCBA9876543210"
        var validRead = false
        val validTag = createNdefTag(
            message = NdefMessage(
                arrayOf(
                    NdefRecord.createMime("text/plain", "hello".toByteArray()),
                    NdefRecord.createUri("https://example.com/unrelated"),
                    NdefRecord.createUri("https://audiencekit.com/t?p=$picc&c=$cmac"),
                ),
            ),
            onRead = { validRead = true },
        )
        shadowAdapter.dispatchTagDiscovered(validTag)
        assertTrue(validRead)
        assertEquals(1, received.size)
        assertNotNull(received[0])
        assertEquals(picc.lowercase(), received[0]?.picc)
        assertEquals(cmac.lowercase(), received[0]?.cmac)

        // 2. Tag without NDEF technology -> Ndef.get(tag) is null -> delivers null.
        shadowAdapter.dispatchTagDiscovered(ShadowNfcAdapter.createMockTag())
        assertEquals(2, received.size)
        assertNull(received[1])

        // 3. NDEF tag whose read throws RemoteException -> closes cleanly in finally and delivers null.
        var errorReadAttempted = false
        val failingReadTag = createNdefTag(
            message = null,
            failRead = true,
            onRead = { errorReadAttempted = true },
        )
        shadowAdapter.dispatchTagDiscovered(failingReadTag)
        assertTrue(errorReadAttempted)
        assertEquals(3, received.size)
        assertNull(received[2])

        // 4. stop() disables reader mode.
        reader.stop()
        assertFalse(shadowAdapter.isInReaderMode)
    }

    private fun createNdefTag(
        message: NdefMessage?,
        failRead: Boolean = false,
        onRead: () -> Unit = {},
    ): Tag {
        val tagTechClass = Class.forName("android.nfc.tech.TagTechnology")
        val ndefTechCode = tagTechClass.getDeclaredField("NDEF").apply { isAccessible = true }.getInt(null)

        val extraMsg = Ndef::class.java.getDeclaredField("EXTRA_NDEF_MSG").apply { isAccessible = true }.get(null) as String
        val extraMaxLen = Ndef::class.java.getDeclaredField("EXTRA_NDEF_MAXLENGTH").apply { isAccessible = true }.get(null) as String
        val extraCardState = Ndef::class.java.getDeclaredField("EXTRA_NDEF_CARDSTATE").apply { isAccessible = true }.get(null) as String
        val extraType = Ndef::class.java.getDeclaredField("EXTRA_NDEF_TYPE").apply { isAccessible = true }.get(null) as String

        val extras = Bundle().apply {
            if (message != null) {
                putParcelable(extraMsg, message)
            }
            putInt(extraMaxLen, 256)
            putInt(extraCardState, 1) // NDEF_MODE_READ_ONLY
            putInt(extraType, 4) // TYPE_4 (NTAG 424 DNA)
        }

        val iNfcTagClass = Class.forName("android.nfc.INfcTag")
        val serviceProxy = Proxy.newProxyInstance(
            iNfcTagClass.classLoader,
            arrayOf(iNfcTagClass),
        ) { _, method, _ ->
            when (method.name) {
                "connect" -> 0
                "isNdef", "isPresent", "isTagUpToDate" -> true
                "ndefRead" -> {
                    onRead()
                    if (failRead) throw RemoteException("Tag lost") else message
                }
                else -> when (method.returnType) {
                    Int::class.javaPrimitiveType -> 0
                    Boolean::class.javaPrimitiveType -> false
                    else -> null
                }
            }
        }

        val ctor = Tag::class.java.declaredConstructors.first {
            it.parameterTypes.lastOrNull() == iNfcTagClass
        }.apply { isAccessible = true }

        val args = ctor.parameterTypes.map { paramType ->
            when (paramType) {
                ByteArray::class.java -> byteArrayOf(0x04, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66)
                IntArray::class.java -> intArrayOf(ndefTechCode)
                Array<Bundle>::class.java -> arrayOf(extras)
                Int::class.javaPrimitiveType -> 1
                Long::class.javaPrimitiveType -> 1L
                iNfcTagClass -> serviceProxy
                else -> null
            }
        }.toTypedArray()

        val tag = ctor.newInstance(*args) as Tag
        Tag::class.java.getDeclaredMethod("setConnectedTechnology", Int::class.javaPrimitiveType).apply {
            isAccessible = true
            invoke(tag, ndefTechCode)
        }
        return tag
    }
}
