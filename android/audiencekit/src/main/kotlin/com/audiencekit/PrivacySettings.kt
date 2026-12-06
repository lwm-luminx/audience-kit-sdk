package com.audiencekit

import kotlinx.serialization.Serializable

// Privacy settings: what a person shows other people, account-wide (the API's doc/PRIVACY_SETTINGS.md). Four explicit
// settings, one level that sets them all, private by default for new accounts, and nudges that invite someone to share
// a little more only when it gets them something. Not the same as PrivacyChoices, which are about data per audience.
// The API enforces every setting; the apps only show them. The same as the Swift SDK's PrivacySettings.swift.

/** How much someone shows, as one choice that sets all four settings. New accounts start at [ONLY_ME]. */
public enum class PrivacyLevel {
    ONLY_ME, FRIENDS, COMMUNITY,

    /** Any other mix. Never chosen directly. */
    CUSTOM;

    public companion object {
        /** The three a person picks from, most private first. */
        public val CHOICES: List<PrivacyLevel> = listOf(ONLY_ME, FRIENDS, COMMUNITY)
    }
}

/** Who sees someone by name on an event's going list. The event's staff always do; the count always includes them. */
public enum class RSVPVisibility { ONLY_ME, FRIENDS, COMMUNITY }

/** How people who aren't their friends see their name. Friends, staff and they themself always see it in full. */
public enum class NameDisplay { FIRST_NAME, FIRST_NAME_AND_INITIAL }

/** An invitation to share a little more. Show one at a time, where it fits, with "Not now" as easy as yes. */
public enum class PrivacyNudge {
    /** Never chose their settings: show the levels. Me tab or the Now screen. */
    REVIEW,

    /** Hidden at venues, has friends. Where friends out would show. */
    SHOW_AT_VENUES,

    /** Going to an event soon, named to nobody, has friends. On the event, after an RSVP. */
    RSVP_FRIENDS,

    /** Has a photo, chat shows initials. In chat. */
    CHAT_PHOTO,
}

private inline fun <reified T : Enum<T>> enumOrNull(name: String?): T? = enumValues<T>().firstOrNull { it.name == name }

/** What the signed-in person shows other people, and the nudges to offer them. */
public data class PrivacySettings(
    val level: PrivacyLevel = PrivacyLevel.ONLY_ME,
    /** "Show me at venues": friends see where they are out and rooms see them in chat. Off, they see nobody either. */
    val showAtVenues: Boolean = false,
    val rsvpVisibility: RSVPVisibility = RSVPVisibility.ONLY_ME,
    val nameDisplay: NameDisplay = NameDisplay.FIRST_NAME,
    /** A small photo in chat; false shows initials. */
    val chatPhoto: Boolean = false,
    /** ISO 8601: when they last chose; null when they never have. */
    val reviewedAt: String? = null,
    /** Most useful first. Unknown nudges from a newer API are left out. */
    val nudges: List<PrivacyNudge> = emptyList(),
) {
    /** The first nudge of [allowed], for a place that shows only some (an event screen shows [PrivacyNudge.RSVP_FRIENDS]). */
    public fun nudge(allowed: Set<PrivacyNudge>): PrivacyNudge? = nudges.firstOrNull { it in allowed }

    public companion object {
        /** Before the API answers: everything private, nothing to nudge. */
        public val PRIVATE: PrivacySettings = PrivacySettings()

        internal fun from(wire: PrivacySettingsWire): PrivacySettings = PrivacySettings(
            level = enumOrNull<PrivacyLevel>(wire.level) ?: PrivacyLevel.CUSTOM,
            showAtVenues = wire.showAtVenues,
            rsvpVisibility = enumOrNull<RSVPVisibility>(wire.rsvpVisibility) ?: RSVPVisibility.ONLY_ME,
            nameDisplay = enumOrNull<NameDisplay>(wire.nameDisplay) ?: NameDisplay.FIRST_NAME,
            chatPhoto = wire.chatPhoto,
            reviewedAt = wire.reviewedAt,
            nudges = wire.nudges.mapNotNull { enumOrNull<PrivacyNudge>(it) },
        )
    }
}

/** The words every app shows for its privacy settings (`PrivacySettingsCopy` in Swift too). */
public object PrivacySettingsCopy {
    public const val TITLE: String = "What people see"

    public fun intro(appName: String): String =
        "You choose how much $appName shows other people. Everything starts private. Turning something on or off " +
            "takes effect right away, and nobody is told when you change it."

    public fun levelLabel(level: PrivacyLevel): String = when (level) {
        PrivacyLevel.ONLY_ME -> "Only me"
        PrivacyLevel.FRIENDS -> "Friends"
        PrivacyLevel.COMMUNITY -> "Community"
        PrivacyLevel.CUSTOM -> "Your own mix"
    }

    public fun levelDetail(level: PrivacyLevel): String = when (level) {
        PrivacyLevel.ONLY_ME ->
            "Nobody sees where you are or which events you're going to. Strangers see your first name, and " +
                "initials in chat."
        PrivacyLevel.FRIENDS ->
            "Friends see where you're out and which events you're going to, and you see where they are. Strangers " +
                "still see only your first name."
        PrivacyLevel.COMMUNITY ->
            "Everyone signed in sees you're going, your first name and last initial, and a small photo in chat. " +
                "Friends see where you're out."
        PrivacyLevel.CUSTOM -> "You picked each setting below yourself."
    }

    public const val SHOW_AT_VENUES: String = "Show me at venues"
    public const val SHOW_AT_VENUES_DETAIL: String =
        "Friends see which venue you're at, and the room sees you in chat. While it's off, you don't see anyone else " +
            "either."
    public const val RSVP_VISIBILITY: String = "Who sees I'm going"
    public const val RSVP_VISIBILITY_DETAIL: String =
        "Venues always see who's coming, and you're always counted. This is who sees your name on the list."
    public const val NAME_DISPLAY: String = "My name to strangers"
    public const val NAME_DISPLAY_DETAIL: String = "Friends always see your full name."
    public const val CHAT_PHOTO: String = "Small photo in chat"
    public const val CHAT_PHOTO_DETAIL: String = "Off shows your initials instead. Friends see your photo either way."

    public fun rsvpLabel(visibility: RSVPVisibility): String = when (visibility) {
        RSVPVisibility.ONLY_ME -> "Only me"
        RSVPVisibility.FRIENDS -> "Friends"
        RSVPVisibility.COMMUNITY -> "Community"
    }

    public fun nameLabel(display: NameDisplay, example: String = "Aurora B."): String = when (display) {
        NameDisplay.FIRST_NAME -> example.split(" ").firstOrNull() ?: example
        NameDisplay.FIRST_NAME_AND_INITIAL -> example
    }

    public fun nudgeTitle(nudge: PrivacyNudge): String = when (nudge) {
        PrivacyNudge.REVIEW -> "Choose what people see"
        PrivacyNudge.SHOW_AT_VENUES -> "See which friends are out"
        PrivacyNudge.RSVP_FRIENDS -> "Let friends know you're going"
        PrivacyNudge.CHAT_PHOTO -> "Help the room recognize you"
    }

    public fun nudgeBody(nudge: PrivacyNudge, appName: String): String = when (nudge) {
        PrivacyNudge.REVIEW ->
            "$appName keeps you private unless you say otherwise. Take a look at what you can share, and what it gets " +
                "you."
        PrivacyNudge.SHOW_AT_VENUES ->
            "Turn on Show me at venues to see where your friends are tonight. Only friends see where you are, and you " +
                "can turn it off any time."
        PrivacyNudge.RSVP_FRIENDS ->
            "Friends who can see you're going are more likely to come too. Only your friends will see it."
        PrivacyNudge.CHAT_PHOTO ->
            "Show a small copy of your photo next to your messages. Strangers never get the full photo."
    }

    public fun nudgeAction(nudge: PrivacyNudge): String = when (nudge) {
        PrivacyNudge.REVIEW -> "Take a look"
        PrivacyNudge.SHOW_AT_VENUES -> "Show me to friends"
        PrivacyNudge.RSVP_FRIENDS -> "Show friends"
        PrivacyNudge.CHAT_PHOTO -> "Show my photo"
    }

    public const val NOT_NOW: String = "Not now"
}

/** The API didn't answer with privacy settings (an older API, or signed out). */
public class PrivacySettingsUnavailableException : Exception("Privacy settings aren't available.")

/** What the signed-in person shows other people, and the nudges to offer. */
public suspend fun AudienceKitClient.privacySettings(): PrivacySettings {
    val response = graphQL(PrivacySettingsQueries.READ, PrivacySettingsResponse.serializer(), null, "PrivacySettings")
    return response.me?.privacySettings?.let(PrivacySettings::from) ?: throw PrivacySettingsUnavailableException()
}

/** Changes what's given; null leaves a setting as it is. A level sets all four, and a setting given with it wins. */
public suspend fun AudienceKitClient.updatePrivacySettings(
    level: PrivacyLevel? = null,
    showAtVenues: Boolean? = null,
    rsvpVisibility: RSVPVisibility? = null,
    nameDisplay: NameDisplay? = null,
    chatPhoto: Boolean? = null,
): PrivacySettings {
    require(level != PrivacyLevel.CUSTOM) { "CUSTOM is not a level to choose" }
    val response = graphQL(
        PrivacySettingsQueries.UPDATE,
        UpdatePrivacySettingsResponse.serializer(),
        graphQLVariables(
            "level" to level?.name, "showAtVenues" to showAtVenues, "rsvpVisibility" to rsvpVisibility?.name,
            "nameDisplay" to nameDisplay?.name, "chatPhoto" to chatPhoto,
        ),
        "UpdatePrivacySettings",
    )
    return response.updatePrivacySettings?.privacySettings?.let(PrivacySettings::from)
        ?: throw PrivacySettingsUnavailableException()
}

/** "Not now": hides the nudge for 30 days, and for good after the third time. Returns the settings left. */
public suspend fun AudienceKitClient.dismissPrivacyNudge(nudge: PrivacyNudge): PrivacySettings {
    val response = graphQL(
        PrivacySettingsQueries.DISMISS,
        UpdatePrivacySettingsResponse.serializer(),
        graphQLVariables("nudge" to nudge.name),
        "DismissPrivacyNudge",
    )
    return response.dismissPrivacyNudge?.privacySettings?.let(PrivacySettings::from)
        ?: throw PrivacySettingsUnavailableException()
}

/** What turning a nudge on does: one call, the smallest step that gets them what the nudge offers. */
public suspend fun AudienceKitClient.acceptPrivacyNudge(nudge: PrivacyNudge): PrivacySettings = when (nudge) {
    PrivacyNudge.REVIEW -> privacySettings()
    PrivacyNudge.SHOW_AT_VENUES -> updatePrivacySettings(showAtVenues = true)
    PrivacyNudge.RSVP_FRIENDS -> updatePrivacySettings(rsvpVisibility = RSVPVisibility.FRIENDS)
    PrivacyNudge.CHAT_PHOTO -> updatePrivacySettings(chatPhoto = true)
}

internal object PrivacySettingsQueries {
    private const val FIELDS: String = "level showAtVenues rsvpVisibility nameDisplay chatPhoto reviewedAt nudges"

    const val READ: String = "query PrivacySettings { me { privacySettings { $FIELDS } } }"

    const val UPDATE: String = """
        mutation UpdatePrivacySettings(${'$'}level: PrivacyLevel, ${'$'}showAtVenues: Boolean, ${'$'}rsvpVisibility: RSVPVisibility, ${'$'}nameDisplay: NameDisplay, ${'$'}chatPhoto: Boolean) {
          updatePrivacySettings(input: { level: ${'$'}level, showAtVenues: ${'$'}showAtVenues, rsvpVisibility: ${'$'}rsvpVisibility, nameDisplay: ${'$'}nameDisplay, chatPhoto: ${'$'}chatPhoto }) {
            privacySettings { $FIELDS }
          }
        }
    """

    const val DISMISS: String = """
        mutation DismissPrivacyNudge(${'$'}nudge: PrivacyNudge!) {
          dismissPrivacyNudge(input: { nudge: ${'$'}nudge }) { privacySettings { $FIELDS } }
        }
    """
}

@Serializable
internal data class PrivacySettingsWire(
    val level: String? = null,
    val showAtVenues: Boolean = false,
    val rsvpVisibility: String? = null,
    val nameDisplay: String? = null,
    val chatPhoto: Boolean = false,
    val reviewedAt: String? = null,
    val nudges: List<String> = emptyList(),
)

@Serializable
internal data class PrivacySettingsResponse(val me: Me? = null) {
    @Serializable
    data class Me(val privacySettings: PrivacySettingsWire? = null)
}

@Serializable
internal data class UpdatePrivacySettingsResponse(
    val updatePrivacySettings: Payload? = null,
    val dismissPrivacyNudge: Payload? = null,
) {
    @Serializable
    data class Payload(val privacySettings: PrivacySettingsWire? = null)
}
