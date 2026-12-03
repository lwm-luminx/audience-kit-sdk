package com.audiencekit.android

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import com.audiencekit.CardCategory
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
public class CardPreferencesTest {
    private lateinit var context: Context

    @Before
    public fun setUp() {
        context = ApplicationProvider.getApplicationContext()
    }

    @Test
    public fun tracksPersistsResetsAndBuildsCardFilter() {
        val prefs = CardPreferences(context)
        assertEquals("com.audiencekit.cards", prefs.preferencesName)
        assertEquals("hiddenCategories", CardPreferences.KEY)
        assertEquals(emptySet<String>(), prefs.hidden.value)
        assertFalse(prefs.isHidden("health"))

        prefs.setHidden("health", true)
        prefs.setHidden("charity", true)
        assertTrue(prefs.isHidden("health"))
        assertEquals(setOf("health", "charity"), prefs.hidden.value)

        // Fresh instance reads persisted string set immediately.
        val reloaded = CardPreferences(context)
        assertEquals(setOf("health", "charity"), reloaded.hidden.value)

        // Filter honors hideable vs non-hideable categories.
        val categories = listOf(
            CardCategory(key = "health", label = "Health", hideable = true),
            CardCategory(key = "charity", label = "Charity", hideable = false),
        )
        val filterBeforeLoad = prefs.filter(null)
        assertFalse(filterBeforeLoad.allows("health"))
        assertFalse(filterBeforeLoad.allows("charity"))

        val filterWithCategories = prefs.filter(categories)
        assertFalse(filterWithCategories.allows("health"))
        assertTrue(filterWithCategories.allows("charity"))

        // Unhiding single category removes only that category.
        prefs.setHidden("health", false)
        assertFalse(prefs.isHidden("health"))
        assertTrue(prefs.isHidden("charity"))

        // Reset restores all categories.
        prefs.reset()
        assertEquals(emptySet<String>(), prefs.hidden.value)
        assertEquals(emptySet<String>(), CardPreferences(context).hidden.value)
    }
}
