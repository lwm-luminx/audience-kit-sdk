package com.audiencekit.android

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.content.ContextWrapper
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.provider.ContactsContract
import android.telephony.TelephonyManager
import androidx.test.core.app.ApplicationProvider
import com.audiencekit.ContactHashBatch
import com.audiencekit.ContactMatch
import com.audiencekit.ContactMatchStatus
import com.audiencekit.DeviceContact
import com.audiencekit.Profile
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowContentResolver
import java.io.File
import java.util.Locale

@RunWith(RobolectricTestRunner::class)
public class DeviceContactsTest {
    private lateinit var context: Context
    private lateinit var savedLocale: Locale

    @Before
    public fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        savedLocale = Locale.getDefault()
    }

    @After
    public fun tearDown() {
        Locale.setDefault(savedLocale)
    }

    @Test
    public fun readMergesFullestStructuredNameAndAssociatesPhoneNumbers() {
        val provider = FakeContactsProvider(
            nameCursor = MatrixCursor(
                arrayOf(
                    ContactsContract.Data.CONTACT_ID,
                    ContactsContract.CommonDataKinds.StructuredName.GIVEN_NAME,
                    ContactsContract.CommonDataKinds.StructuredName.FAMILY_NAME,
                ),
            ).apply {
                // Contact 10: partial row first, fuller row second -> upgrades to ("Jordan", "Park").
                addRow(arrayOf<Any?>(10L, "Jordan", ""))
                addRow(arrayOf<Any?>(10L, "Jordan", "Park"))
                // Contact 20: full row first, partial row second -> keeps ("Alex", "Rivera").
                addRow(arrayOf<Any?>(20L, "Alex", "Rivera"))
                addRow(arrayOf<Any?>(20L, "Alex", ""))
                // Contact 30: null columns -> empty strings, no phone numbers.
                addRow(arrayOf<Any?>(30L, null, null))
            },
            phoneCursor = MatrixCursor(
                arrayOf(
                    ContactsContract.CommonDataKinds.Phone.CONTACT_ID,
                    ContactsContract.CommonDataKinds.Phone.NUMBER,
                ),
            ).apply {
                addRow(arrayOf<Any?>(10L, "+14155550101"))
                addRow(arrayOf<Any?>(10L, "(415) 555-0102"))
                // Null phone number row is skipped.
                addRow(arrayOf<Any?>(10L, null))
                addRow(arrayOf<Any?>(20L, "+12125550199"))
            },
        )
        ShadowContentResolver.registerProviderInternal(ContactsContract.AUTHORITY, provider)

        val contacts = DeviceContacts.read(context).sortedBy { it.firstName }
        assertEquals(
            listOf(
                DeviceContact("", "", emptyList()),
                DeviceContact("Alex", "Rivera", listOf("+12125550199")),
                DeviceContact("Jordan", "Park", listOf("+14155550101", "(415) 555-0102")),
            ),
            contacts,
        )
    }

    @Test
    public fun readReturnsEmptyListWhenContentProviderReturnsNullCursors() {
        ShadowContentResolver.registerProviderInternal(
            ContactsContract.AUTHORITY,
            FakeContactsProvider(nameCursor = null, phoneCursor = null),
        )
        assertEquals(emptyList<DeviceContact>(), DeviceContacts.read(context))
    }

    @Test
    public fun regionCascadesSimThenNetworkThenLocaleAndUppercases() {
        val telephony = context.getSystemService(Context.TELEPHONY_SERVICE) as TelephonyManager
        val shadowTelephony = shadowOf(telephony)

        Locale.setDefault(Locale.FRANCE)
        shadowTelephony.setSimCountryIso("ca")
        shadowTelephony.setNetworkCountryIso("gb")
        assertEquals("CA", DeviceContacts.region(context))

        shadowTelephony.setSimCountryIso("")
        shadowTelephony.setNetworkCountryIso("mx")
        assertEquals("MX", DeviceContacts.region(context))

        shadowTelephony.setSimCountryIso("   ")
        shadowTelephony.setNetworkCountryIso("")
        assertEquals("FR", DeviceContacts.region(context))

        Locale.setDefault(Locale.ROOT)
        assertNull(DeviceContacts.region(context))

        // Context without TelephonyManager falls back to default Locale.
        Locale.setDefault(Locale.JAPAN)
        val noTelephonyContext = object : ContextWrapper(context) {
            override fun getSystemService(name: String): Any? =
                if (name == Context.TELEPHONY_SERVICE) null else super.getSystemService(name)
        }
        assertEquals("JP", DeviceContacts.region(noTelephonyContext))
    }

    @Test
    public fun contactMatchNamesPersistsUnderNoBackupFilesDir() {
        val store = contactMatchNames(context, "aud-match-1")
        val targetFile = File(context.noBackupFilesDir, "audiencekit-contact-match-names-aud-match-1.json")

        val batch = ContactHashBatch(
            hashes = listOf("hash-jordan"),
            contactCount = 1,
            names = mapOf("hash-jordan" to "Jordan Park"),
        )
        val matches = listOf(
            ContactMatch(
                user = Profile(id = "user-jordan", name = "Jordan P."),
                status = ContactMatchStatus.NONE,
                contactHash = "hash-jordan",
            ),
        )
        store.record(matches, batch)
        assertTrue(targetFile.exists())
        assertEquals("Jordan Park", contactMatchNames(context, "aud-match-1").name("user-jordan"))

        store.removeAll()
        assertFalse(targetFile.exists())
        assertNull(store.name("user-jordan"))
    }

    private class FakeContactsProvider(
        private val nameCursor: Cursor?,
        private val phoneCursor: Cursor?,
    ) : ContentProvider() {
        override fun onCreate(): Boolean = true

        override fun query(
            uri: Uri,
            projection: Array<out String>?,
            selection: String?,
            selectionArgs: Array<out String>?,
            sortOrder: String?,
        ): Cursor? = when (uri) {
            ContactsContract.Data.CONTENT_URI -> nameCursor
            ContactsContract.CommonDataKinds.Phone.CONTENT_URI -> phoneCursor
            else -> null
        }

        override fun getType(uri: Uri): String? = null
        override fun insert(uri: Uri, values: ContentValues?): Uri? = null
        override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0
        override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?): Int = 0
    }
}
