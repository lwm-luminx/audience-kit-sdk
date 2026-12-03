package com.audiencekit.android

import android.content.Context
import android.content.pm.PackageInfo
import androidx.test.core.app.ApplicationProvider
import com.audiencekit.StaffApp
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf

@RunWith(RobolectricTestRunner::class)
public class StaffAppsTest {
    private lateinit var context: Context

    @Before
    public fun setUp() {
        context = ApplicationProvider.getApplicationContext()
    }

    @Test
    public fun detectsProductionAndNextStaffAppPackages() {
        assertEquals(emptySet<StaffApp>(), StaffApps.installed(context))
        for (app in StaffApp.entries) {
            assertFalse(StaffApps.isInstalled(context, app))
        }

        val pm = shadowOf(context.packageManager)
        pm.installPackage(PackageInfo().apply { packageName = "com.audiencekit.Focus" })
        assertTrue(StaffApps.isInstalled(context, StaffApp.FOCUS))
        assertFalse(StaffApps.isInstalled(context, StaffApp.VELVET))
        assertEquals(setOf(StaffApp.FOCUS), StaffApps.installed(context))

        // Next builds (.next suffix) also count as installed.
        pm.installPackage(PackageInfo().apply { packageName = "com.audiencekit.Velvet.next" })
        assertTrue(StaffApps.isInstalled(context, StaffApp.VELVET))
        assertEquals(setOf(StaffApp.FOCUS, StaffApp.VELVET), StaffApps.installed(context))
    }
}
