package com.audiencekit.android

import android.content.Context
import android.content.ContextWrapper
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import androidx.test.core.app.ApplicationProvider
import com.audiencekit.AudienceKitConfiguration
import com.audiencekit.DeviceDescription
import com.audiencekit.GraphQLCacheEntry
import com.audiencekit.GraphQLCachePolicy
import com.audiencekit.HttpResponse
import com.audiencekit.HttpTransport
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.util.ReflectionHelpers
import java.io.File

@RunWith(RobolectricTestRunner::class)
public class AndroidDeviceTest {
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
    public fun installationIdentifierPrefersAndroidIdAndFallsBackToPersistedUuid() {
        Settings.Secure.putString(context.contentResolver, Settings.Secure.ANDROID_ID, "android_id_fixed_42")
        assertEquals("android_id_fixed_42", installationIdentifier(context))

        // Blank ANDROID_ID falls back to generated UUID persisted in com.audiencekit.device preferences.
        Settings.Secure.putString(context.contentResolver, Settings.Secure.ANDROID_ID, "   ")
        val generated = installationIdentifier(context)
        assertTrue(generated.isNotBlank())
        assertEquals(generated, installationIdentifier(context))

        val prefs = context.getSharedPreferences("com.audiencekit.device", Context.MODE_PRIVATE)
        assertEquals(generated, prefs.getString("identifier", null))
    }

    @Test
    @Config(sdk = [Build.VERSION_CODES.UPSIDE_DOWN_CAKE])
    public fun deviceDescriptionDeduplicatesManufacturerPrefixAndReadsTiramisuPackageInfo() {
        val pm = shadowOf(context.packageManager)
        pm.installPackage(
            PackageInfo().apply {
                packageName = context.packageName
                versionName = "3.2.1"
                longVersionCode = 30201L
            },
        )

        ReflectionHelpers.setStaticField(Build::class.java, "MANUFACTURER", "google")
        ReflectionHelpers.setStaticField(Build::class.java, "MODEL", "Pixel 9 Pro")
        val prefixed = DeviceDescription.current(context, identifier = "install-1")
        assertEquals("install-1", prefixed.identifier)
        assertEquals("android", prefixed.type)
        assertEquals("Google Pixel 9 Pro", prefixed.model)
        assertEquals("3.2.1", prefixed.version)
        assertEquals("30201", prefixed.build)

        // Model already starting with manufacturer (case-insensitive) is not duplicated.
        ReflectionHelpers.setStaticField(Build::class.java, "MANUFACTURER", "samsung")
        ReflectionHelpers.setStaticField(Build::class.java, "MODEL", "Samsung SM-S928U")
        val deduplicated = DeviceDescription.current(context)
        assertEquals("Samsung SM-S928U", deduplicated.model)
    }

    @Test
    @Config(sdk = [Build.VERSION_CODES.O])
    @Suppress("DEPRECATION")
    public fun deviceDescriptionSupportsApi26PackageInfoAndMissingPackageGracefully() {
        val pm = shadowOf(context.packageManager)
        pm.installPackage(
            PackageInfo().apply {
                packageName = context.packageName
                versionName = "1.0.0"
                versionCode = 100
            },
        )
        val desc = DeviceDescription.current(context, identifier = "api26-id")
        assertEquals("1.0.0", desc.version)
        assertEquals("100", desc.build)

        val unknownPkgContext = object : ContextWrapper(context) {
            override fun getPackageName(): String = "com.missing.uninstalled.app"
        }
        val missing = DeviceDescription.current(unknownPkgContext, identifier = "missing-id")
        assertNull(missing.version)
        assertNull(missing.build)
    }

    @Test
    public fun clientFactoryGraphQLCacheAndVisitedLocalesUseAppDirectories() {
        val cache = graphQLCache(context)
        assertEquals(File(context.cacheDir, "audiencekit-graphql"), cache.directory)
        val entry = GraphQLCacheEntry(
            key = "query:branding",
            body = """{"data":{"branding":null}}""",
            storedAtMillis = 1_700_000_000_000L,
        )
        cache.store(entry)
        assertEquals(entry, cache.entry("query:branding"))
        cache.removeAll()

        val locales = visitedLocales(context, "aud-55")
        locales.record("nyc", "New York", atMillis = 1_700_000_000_000L)
        val localeFile = File(context.noBackupFilesDir, "audiencekit-visited-locales-aud-55.json")
        assertTrue(localeFile.exists())
        assertEquals("nyc", locales.recent(nowMillis = 1_700_000_001_000L).single().id)
        locales.removeAll()

        val config = AudienceKitConfiguration(host = "hotmess.social")
        val defaultClient = AudienceKitClient(context, config)
        assertNotNull(defaultClient)

        val customTransport = HttpTransport { HttpResponse(200, "{}".encodeToByteArray()) }
        val customClient = AudienceKitClient(
            context = context,
            configuration = config,
            transport = customTransport,
            deviceAttestor = null,
            monitor = null,
            cache = cache,
            defaultCachePolicy = GraphQLCachePolicy.CacheFirst(freshForMillis = 60_000L),
        )
        assertNotNull(customClient)
    }
}
