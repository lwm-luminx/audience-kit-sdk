package com.audiencekit

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** The general app's demo room (The Review Room) and the point the app reports to be in it. */
@Serializable
public data class GuestDemo(
    val venueId: String,
    val latitude: Double,
    val longitude: Double,
)

/** What a scanned QR code names, and where to open it ([AudienceKitClient.scannedCode]). */
@Serializable
public data class ScannedCode(
    /** `venue`, `event` or `help` (a safety poster). */
    val kind: String,
    val venueId: String? = null,
    val eventId: String? = null,
    /** A safety poster's code: open the venue's Need help with it. */
    val helpCode: String? = null,
    val opensIn: Destination,
    /** Whether the general app lists the venue, so "Continue here" can be offered beside [audience]. */
    val listedInTonight: Boolean = false,
    val webUrl: String,
    val audience: AudienceApp? = null,
) {
    @Serializable
    public enum class Destination {
        /** Open it here: the venue is in the general app. */
        @SerialName("tonight") TONIGHT,

        /** Send them to the venue's own audience app ([audience]). */
        @SerialName("audience_app") AUDIENCE_APP,

        /** Open [webUrl] in the browser. */
        @SerialName("web") WEB,
    }

    /** The audience app a venue belongs to, with its store pages. */
    @Serializable
    public data class AudienceApp(
        val name: String,
        val subdomain: String,
        val iosBundleId: String? = null,
        val appStoreUrl: String? = null,
        val androidPackage: String? = null,
        val playStoreUrl: String? = null,
    )
}

/** Where a reported position is ([AudienceKitClient.reportLocation]): the venue it's in, if any. */
@Serializable
public data class WhereYouAre(val venue: VenueRef? = null) {
    /** A venue by its ID and name: enough to open its page. */
    @Serializable
    public data class VenueRef(val id: String, val name: String)
}

@Serializable
internal data class ReportLocationResponse(val reportLocation: WhereYouAre)
