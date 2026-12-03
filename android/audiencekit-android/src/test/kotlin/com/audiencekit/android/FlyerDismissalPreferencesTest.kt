package com.audiencekit.android

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
public class FlyerDismissalPreferencesTest {
    private lateinit var context: Context

    @Before
    public fun setUp() {
        context = ApplicationProvider.getApplicationContext()
    }

    @Test
    public fun preservesExactDismissalOrderAcrossInstancesAndHandlesEmptyList() {
        val store = FlyerDismissalPreferences(context)
        assertEquals("com.audiencekit.flyers", store.preferencesName)
        assertEquals(emptyList<String>(), store.load("dismissed"))

        val ordered = listOf("third-flyer", "first-flyer", "second-flyer")
        store.save("dismissed", ordered)
        assertEquals(ordered, store.load("dismissed"))
        assertEquals(ordered, FlyerDismissalPreferences(context).load("dismissed"))

        // Saving empty list round-trips back as emptyList without blank elements.
        store.save("dismissed", emptyList())
        assertEquals(emptyList<String>(), store.load("dismissed"))

        val custom = FlyerDismissalPreferences(context, preferencesName = "custom.flyers")
        custom.save("lines", listOf("l1", "l2"))
        assertEquals(listOf("l1", "l2"), custom.load("lines"))
    }
}
