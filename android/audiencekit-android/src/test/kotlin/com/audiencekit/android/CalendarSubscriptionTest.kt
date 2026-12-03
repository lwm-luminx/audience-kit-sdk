package com.audiencekit.android

import android.content.ActivityNotFoundException
import android.content.ClipboardManager
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import androidx.test.core.app.ApplicationProvider
import com.audiencekit.CalendarLinks
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
public class CalendarSubscriptionTest {
    private lateinit var appContext: Context
    private val links = CalendarLinks(
        url = "https://api.audiencekit.com/v1/calendars/venue-1.ics",
        webcalUrl = "webcal://api.audiencekit.com/v1/calendars/venue-1.ics",
        googleUrl = "https://calendar.google.com/calendar/r?cid=webcal%3A%2F%2Fapi.audiencekit.com%2Fv1%2Fcalendars%2Fvenue-1.ics",
    )

    @Before
    public fun setUp() {
        appContext = ApplicationProvider.getApplicationContext()
    }

    @Test
    public fun subscribeToCalendarOpensWebcalFirst() {
        val launched = mutableListOf<Intent>()
        val context = interceptingContext(launched) { true }

        assertTrue(context.subscribeToCalendar(links))
        assertEquals(1, launched.size)
        assertEquals(Intent.ACTION_VIEW, launched[0].action)
        assertEquals(links.webcalUrl, launched[0].dataString)
        assertTrue((launched[0].flags and Intent.FLAG_ACTIVITY_NEW_TASK) != 0)
    }

    @Test
    public fun subscribeToCalendarFallsBackToGoogleUrlWhenWebcalMissing() {
        val launched = mutableListOf<Intent>()
        val context = interceptingContext(launched) { intent ->
            intent.data?.scheme != "webcal"
        }

        assertTrue(context.subscribeToCalendar(links))
        assertEquals(listOf(links.webcalUrl, links.googleUrl), launched.map { it.dataString })
    }

    @Test
    public fun subscribeAndAddToGoogleCalendarReturnFalseWhenNoBrowserExists() {
        val launched = mutableListOf<Intent>()
        val context = interceptingContext(launched) { false }

        assertFalse(context.subscribeToCalendar(links))
        assertEquals(listOf(links.webcalUrl, links.googleUrl), launched.map { it.dataString })

        launched.clear()
        assertFalse(context.addToGoogleCalendar(links))
        assertEquals(listOf(links.googleUrl), launched.map { it.dataString })

        val workingBrowser = interceptingContext(launched) { true }
        assertTrue(workingBrowser.addToGoogleCalendar(links))
    }

    @Test
    public fun copyCalendarLinkWritesClipDataAndHandlesMissingClipboardService() {
        appContext.copyCalendarLink(links)
        val clipboard = appContext.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        assertEquals("Calendar link", clipboard.primaryClip?.description?.label)
        assertEquals(links.url, clipboard.primaryClip?.getItemAt(0)?.text?.toString())

        appContext.copyCalendarLink(links, label = "Venue schedule")
        assertEquals("Venue schedule", clipboard.primaryClip?.description?.label)

        val noClipboardContext = object : ContextWrapper(appContext) {
            override fun getSystemService(name: String): Any? =
                if (name == Context.CLIPBOARD_SERVICE) null else super.getSystemService(name)
        }
        noClipboardContext.copyCalendarLink(links)
    }

    private fun interceptingContext(
        recorded: MutableList<Intent>,
        canHandle: (Intent) -> Boolean,
    ): Context = object : ContextWrapper(appContext) {
        override fun startActivity(intent: Intent) {
            recorded.add(intent)
            if (!canHandle(intent)) {
                throw ActivityNotFoundException("No handler for ${intent.dataString}")
            }
        }
    }
}
