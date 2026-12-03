package com.audiencekit.android

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
public class PublisherAdsAcknowledgementTest {
    private lateinit var context: Context

    @Before
    public fun setUp() {
        context = ApplicationProvider.getApplicationContext()
    }

    @Test
    public fun normalizesUserIdsPersistsPerUserAndResets() {
        val ack = PublisherAdsAcknowledgement(context)
        assertEquals("com.audiencekit.soapbox", ack.preferencesName)
        assertEquals("publisherAdsAcknowledged", PublisherAdsAcknowledgement.KEY)

        assertFalse(ack.isAcknowledged(null))
        assertFalse(ack.isAcknowledged(""))
        assertFalse(ack.isAcknowledged("   "))
        assertFalse(ack.isAcknowledged("user-1"))

        // Null and blank acknowledgements are ignored.
        ack.acknowledge(null)
        ack.acknowledge("   ")
        assertFalse(ack.isAcknowledged("user-1"))

        // Mixed-case & padded user IDs normalize consistently.
        ack.acknowledge("  User-Alpha ")
        ack.acknowledge("user-beta")
        assertTrue(ack.isAcknowledged("user-alpha"))
        assertTrue(ack.isAcknowledged("USER-ALPHA"))
        assertTrue(ack.isAcknowledged("user-beta"))
        assertFalse(ack.isAcknowledged("user-gamma"))

        // Persisted across instances.
        assertTrue(PublisherAdsAcknowledgement(context).isAcknowledged("user-alpha"))

        // Reset clears all stored user IDs.
        ack.reset()
        assertFalse(ack.isAcknowledged("user-alpha"))
        assertFalse(ack.isAcknowledged("user-beta"))
    }
}
