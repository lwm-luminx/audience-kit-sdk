package com.audiencekit

import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

private fun settingsClient(stub: StubTransport): AudienceKitClient = AudienceKitClient(
    AudienceKitConfiguration(baseUrl = StubTransport.BASE_URL, audienceId = "b0f8b66a-e636-495d-9475-0f5317ea08e5"),
    InMemoryTokenStore("session-token"),
    stub,
)

private fun RecordedRequest.operation(): String? = (jsonBody()["operationName"] as? JsonPrimitive)?.content
private fun RecordedRequest.variable(name: String) = jsonBody()["variables"]?.jsonObject?.get(name)

private const val SETTINGS = """{"level":"ONLY_ME","showAtVenues":false,"rsvpVisibility":"ONLY_ME","nameDisplay":"FIRST_NAME","chatPhoto":false,"reviewedAt":null,"nudges":["REVIEW","SOMETHING_NEW","SHOW_AT_VENUES"]}"""

class PrivacySettingsTest {
    @Test
    fun readsPrivacySettingsAndSkipsUnknownNudges() = runTest {
        val stub = StubTransport { StubTransport.json(200, """{"data":{"me":{"privacySettings":$SETTINGS}}}""") }

        val settings = settingsClient(stub).privacySettings()

        assertEquals(PrivacyLevel.ONLY_ME, settings.level)
        assertFalse(settings.showAtVenues)
        assertEquals(listOf(PrivacyNudge.REVIEW, PrivacyNudge.SHOW_AT_VENUES), settings.nudges)
        assertEquals(PrivacyNudge.SHOW_AT_VENUES, settings.nudge(setOf(PrivacyNudge.SHOW_AT_VENUES)))
        assertNull(settings.nudge(setOf(PrivacyNudge.CHAT_PHOTO)))
    }

    @Test
    fun anUnknownLevelReadsAsCustom() = runTest {
        val stub = StubTransport {
            StubTransport.json(200, """{"data":{"me":{"privacySettings":{"level":"NEW","showAtVenues":true,"rsvpVisibility":"FRIENDS","nameDisplay":"FIRST_NAME","chatPhoto":false,"nudges":[]}}}}""")
        }

        val settings = settingsClient(stub).privacySettings()

        assertEquals(PrivacyLevel.CUSTOM, settings.level)
        assertEquals(RSVPVisibility.FRIENDS, settings.rsvpVisibility)
    }

    @Test
    fun choosingALevelSendsOnlyTheLevel() = runTest {
        val stub = StubTransport {
            StubTransport.json(200, """{"data":{"updatePrivacySettings":{"privacySettings":$SETTINGS}}}""")
        }

        settingsClient(stub).updatePrivacySettings(level = PrivacyLevel.FRIENDS)

        val request = stub.requests.single()
        assertEquals("UpdatePrivacySettings", request.operation())
        assertEquals(JsonPrimitive("FRIENDS"), request.variable("level"))
        assertTrue(request.variable("showAtVenues") == null || request.variable("showAtVenues") == JsonNull)
    }

    @Test
    fun acceptingANudgeTurnsOnOnlyWhatItOffers() = runTest {
        val stub = StubTransport {
            StubTransport.json(200, """{"data":{"updatePrivacySettings":{"privacySettings":$SETTINGS}}}""")
        }

        settingsClient(stub).acceptPrivacyNudge(PrivacyNudge.RSVP_FRIENDS)

        val request = stub.requests.single()
        assertEquals(JsonPrimitive("FRIENDS"), request.variable("rsvpVisibility"))
        assertTrue(request.variable("level") == null || request.variable("level") == JsonNull)
    }

    @Test
    fun dismissingANudgeSendsIt() = runTest {
        val stub = StubTransport {
            StubTransport.json(200, """{"data":{"dismissPrivacyNudge":{"privacySettings":$SETTINGS}}}""")
        }

        settingsClient(stub).dismissPrivacyNudge(PrivacyNudge.SHOW_AT_VENUES)

        assertEquals("DismissPrivacyNudge", stub.requests.single().operation())
        assertEquals(JsonPrimitive("SHOW_AT_VENUES"), stub.requests.single().variable("nudge"))
    }

    @Test
    fun anOlderApiWithoutSettingsThrows() = runTest {
        val stub = StubTransport { StubTransport.json(200, """{"data":{"me":null}}""") }
        assertFailsWith<PrivacySettingsUnavailableException> { settingsClient(stub).privacySettings() }
    }

    @Test
    fun choosingCustomIsRefused() = runTest {
        val stub = StubTransport { StubTransport.json(200, "{}") }
        assertFailsWith<IllegalArgumentException> { settingsClient(stub).updatePrivacySettings(level = PrivacyLevel.CUSTOM) }
    }

    @Test
    fun copyNeverReportsWhatOthersAreDoing() {
        PrivacyNudge.entries.forEach { nudge ->
            assertFalse(PrivacySettingsCopy.nudgeBody(nudge, "Hot Mess").any(Char::isDigit))
        }
        assertEquals("Aurora", PrivacySettingsCopy.nameLabel(NameDisplay.FIRST_NAME, "Aurora B."))
    }
}
