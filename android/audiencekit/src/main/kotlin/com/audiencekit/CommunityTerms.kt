package com.audiencekit

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull

/**
 * The words an app shows before someone's first chat message: the community terms they agree to (API `termsAccept`,
 * which the server's TermsGate requires before anyone posts). The same words on iOS (`CommunityTermsCopy` there).
 */
public object CommunityTermsCopy {
    public const val TITLE: String = "Community terms"

    /** The summary shown above the agree button, naming the app ("Tonight"). */
    public fun body(appName: String): String =
        "Before you chat in $appName, agree to the community terms. There's no room here for harassment, hate, " +
            "threats, sexual content involving minors, or anything illegal. Venue staff and automatic moderation " +
            "remove posts that break the terms, and remove people who keep breaking them. You can report a message " +
            "or block someone at any time."

    /** The full terms of use. */
    public const val TERMS_URL: String = "https://audiencekit.com/terms/"
    public const val READ_TERMS: String = "Read the full terms"
    public const val ACCEPT: String = "I agree"
    public const val DECLINE: String = "Not now"
}

@Serializable
internal data class TermsStateResponse(val me: Me? = null) {
    @Serializable
    internal data class Me(val termsAcceptedAt: String? = null)
}

@Serializable
internal data class TermsAcceptResponse(val termsAccept: Payload) {
    @Serializable
    internal data class Payload(val termsAcceptedAt: String)
}

/** Whether the signed-in user has agreed to the community terms. False for a guest or nobody signed in. */
public suspend fun AudienceKitClient.termsAccepted(): Boolean =
    graphQL(
        "query TermsState { me { termsAcceptedAt } }",
        TermsStateResponse.serializer(),
        operationName = "TermsState",
    ).me?.termsAcceptedAt != null

/** Records that the signed-in user agreed to the community terms ([CommunityTermsCopy]). Safe to call again. */
public suspend fun AudienceKitClient.acceptTerms() {
    graphQL(
        "mutation TermsAccept { termsAccept(input: {}) { termsAcceptedAt } }",
        TermsAcceptResponse.serializer(),
        operationName = "TermsAccept",
    )
}

/**
 * Whether the API refused a post because the user hasn't agreed to the community terms yet (FORBIDDEN,
 * `terms_not_accepted`). Show [CommunityTermsCopy], call [acceptTerms], then retry.
 */
public val AudienceKitException.GraphQL.isTermsRequired: Boolean
    get() = errors.any {
        it.code == "FORBIDDEN" && (it.extensions?.get("reason") as? JsonPrimitive)?.contentOrNull == "terms_not_accepted"
    }
