package com.audiencekit

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.serializer
import java.io.IOException
import java.net.URI
import java.net.URISyntaxException
import java.net.URLEncoder
import kotlin.time.TimeSource

/** A change to the client's session. */
public enum class SessionEvent {
    /** [AudienceKitClient.signIn] stored a new session. */
    SIGNED_IN,

    /** [AudienceKitClient.signOut] was called. */
    SIGNED_OUT,

    /**
     * The API rejected the stored session (HTTP 401, or [AudienceKitClient.sessionRejected] for a socket or stream),
     * e.g. after the person removed the app from Facebook or the token was issued for another endpoint. The token has
     * been forgotten; show sign-in again. Emitted once per session, however many calls were refused.
     */
    SESSION_ENDED,
}

/**
 * What a successful sign-in returns: the token JSON of `POST /v1/token`, which says everything the app needs about
 * the session so it never decodes the JWT.
 */
@Serializable
public data class SignInResult(
    /** The session JWT, already saved to the client's [TokenStore]. */
    val token: String,
    /** The signed-in person's id. */
    val userId: String,
    /** The audience the session was signed in on; null for a platform sign-in. */
    val audienceId: String? = null,
    /** The person's role at [audienceId]: `member`, `listing`, `admin` or `venue_device`. */
    val role: String,
    /** The absolute URL of the GraphQL endpoint the token is for (the audience's graphql, or another endpoint for a package built on the SDK). */
    val endpoint: String,
    /** The venue device grant a device session was redeemed from; null for a person's session. */
    val venueDeviceId: String? = null,
    /** When the token expires, ISO 8601; null while sessions don't expire. */
    val expiresAt: String? = null,
    /** Whether this is the general app's signed-out guest ([AudienceKitClient.signInAsGuest]), which only reads. */
    val guest: Boolean = false,
    /** A guest sign-in's demo room, and where to pretend the guest is when they're at no venue; null otherwise. */
    val demo: GuestDemo? = null,
)

/**
 * An HTTP request to one of the API's REST endpoints, for calls the GraphQL schema doesn't cover yet.
 */
public class APIRequest(
    public val method: String = "GET",
    /** The path under the base URL, e.g. `/v1/branding`. */
    public val path: String,
    public val queryItems: List<Pair<String, String?>> = emptyList(),
    /** A JSON body. */
    public val body: ByteArray? = null,
    /** Whether to send the session token. A 401 on an authenticated request ends the session. */
    public val authenticated: Boolean = true,
    /** Extra headers, sent alongside the client's own. */
    public val headers: Map<String, String> = emptyMap(),
)

/**
 * Talks to the AudienceKit API on behalf of one audience and one signed-in person.
 *
 * The app owns Facebook Login; hand the resulting access token to [signIn]. After that, every call
 * carries the session token as `Authorization: Bearer <token>`. When the API rejects it, the call throws
 * [AudienceKitException.Unauthorized] and [sessionEvents] emits [SessionEvent.SESSION_ENDED].
 *
 * Every call is a `suspend` function that is safe to call from the main thread. A [monitor], when given, is told
 * about each GraphQL operation.
 */
public class AudienceKitClient(
    public val configuration: AudienceKitConfiguration,
    private val tokenStore: TokenStore = InMemoryTokenStore(),
    private val transport: HttpTransport = UrlConnectionTransport(),
    public val monitor: GraphQLMonitor? = null,
    /**
     * Proves each sign-in comes from the genuine app on a genuine device ([DeviceAttestation]). On Android pass
     * `PlayIntegrityAttestor(context)` from `audiencekit-android`; null sends none.
     */
    public val deviceAttestor: DeviceAttestor? = null,
    /** Where the last good answer to each query is kept ([GraphQLCache]); null keeps none. */
    public val cache: GraphQLCache? = null,
    /**
     * The policy for calls that don't pass one. [GraphQLCachePolicy.NetworkOnly] unless the app sets another, so with a
     * [cache] every query falls back to its last good answer when the API fails.
     */
    defaultCachePolicy: GraphQLCachePolicy = GraphQLCachePolicy.NetworkOnly,
    /**
     * Paces this client's requests and backs off when the API answers 429 ([RequestPacer]), so no timer or
     * retry loop in the app can flood the API.
     */
    public val pacer: RequestPacer = RequestPacer(),
) {
    public val defaultCachePolicy: GraphQLCachePolicy =
        if (cache == null) GraphQLCachePolicy.NetworkOnly else defaultCachePolicy

    init {
        defaultCachePolicy.maxAgeMillis?.let { maxAge ->
            cache?.removeEntriesStoredBefore(System.currentTimeMillis() - maxAge)
        }
    }

    private val sessionChannel = Channel<SessionEvent>(Channel.UNLIMITED)

    /** Session changes, for the app to route between sign-in and content. Collect it from one place. */
    public val sessionEvents: Flow<SessionEvent> = sessionChannel.receiveAsFlow()

    @Volatile private var resolvedAudienceId: String? = null

    /** The fields each type has in an audience's schema, by "audience|endpoint|type" ([schemaFields]). */
    private val schemaFieldCache = java.util.concurrent.ConcurrentHashMap<String, Set<String>>()

    /** Makes ending a refused session check-and-forget, so concurrent 401s end it once. */
    private val sessionLock = Any()

    // region Session

    /** Whether a session token is stored. It may still be rejected by the API. */
    public val isSignedIn: Boolean get() = storedToken() != null

    /**
     * The stored session token, for the rare connection the SDK doesn't make itself (e.g. the
     * Action Cable websocket). Never log it. When the API refuses it there, hand it to [sessionRejected].
     */
    public fun sessionToken(): String? = tokenStore.loadToken()

    /**
     * Exchanges a Facebook user access token for an AudienceKit session and stores it.
     *
     * Sends [AudienceKitConfiguration.host] and [AudienceKitConfiguration.facebookAppId] so the API
     * checks the token against the right Facebook app and binds the session to the audience.
     */
    public suspend fun signIn(facebookAccessToken: String, device: DeviceDescription): SignInResult =
        signIn(
            SignInRequest(
                facebookToken = facebookAccessToken,
                host = configuration.host,
                facebookAppId = configuration.facebookAppId,
                device = device,
            ),
        )

    /**
     * Exchanges the code from Facebook's OAuth dialog for an AudienceKit session and stores it.
     *
     * Use this with Facebook Login for Business, whose dialog takes the audience's
     * [Branding.facebookLoginConfigId] as `config_id` and which the Facebook Android SDK can't open.
     * The API trades the code for a token with the app secret, so [redirectUri] must be exactly the
     * one the dialog was opened with, and [facebookAppId] the app it was opened for (by default
     * [AudienceKitConfiguration.facebookAppId]; pass [Branding.facebookAppId] when the dialog used
     * the audience's app).
     */
    public suspend fun signIn(
        facebookCode: String,
        redirectUri: String,
        device: DeviceDescription,
        facebookAppId: String? = configuration.facebookAppId,
    ): SignInResult = signIn(
        SignInRequest(
            code = facebookCode,
            redirectUri = redirectUri,
            host = configuration.host,
            facebookAppId = facebookAppId,
            device = device,
        ),
    )

    /**
     * Exchanges a Google ID token for an AudienceKit session and stores it.
     *
     * The ID token only carries the Google account's primary email. Pass [accessToken], an OAuth access token for
     * the `https://www.googleapis.com/auth/user.emails.read` scope, and the API can also match an existing account by
     * the Google account's other verified emails. Without it, sign-in works the same, matching by the primary one.
     */
    public suspend fun signInWithGoogle(
        idToken: String,
        device: DeviceDescription,
        name: String? = null,
        accessToken: String? = null,
    ): SignInResult = signIn(
        GoogleSignInRequest(
            idToken = idToken,
            accessToken = accessToken,
            host = configuration.host,
            device = device,
            name = name,
        ),
    )

    /**
     * Signs in with a token your own app issued, for an app that already has accounts: your backend signs a
     * short-lived JWT for the signed-in person, and this trades it for an AudienceKit session and stores it
     * (`POST /v1/token/exchange`). Nobody signs in twice.
     *
     * The audience must trust your issuer first (the console's Settings, App sign-in). The token carries the `iss` and
     * `aud` set there, your stable ID for the person as `sub`, an `exp` a few minutes away and, unless the audience
     * turned one-time tokens off, a fresh `jti`: mint a new token for every call. The account belongs to this audience
     * alone and is found by your issuer and `sub`, never by email.
     *
     * A token the API refuses (expired, wrong `aud`, already used, an issuer it doesn't trust) throws
     * [AudienceKitException.SignInRejected].
     */
    public suspend fun signInWithAppToken(appToken: String, device: DeviceDescription): SignInResult =
        exchange(
            "/v1/token/exchange",
            encodeJson.encodeToString(
                AppTokenSignInRequest.serializer(),
                AppTokenSignInRequest(subjectToken = appToken, host = configuration.host, device = device),
            ).toByteArray(),
        )

    /**
     * Connects a Google account to the signed-in account, so Google signs in to it from then on, and stores the session
     * the API answers with (for the account that now has Google; when the Google account already had its own account,
     * the two became one). Use it when someone who signed in with Facebook or Apple wants Google too, whatever email
     * either account has.
     *
     * Refusals throw [AudienceKitException.SignInFailed] with the API's reason (such as a Google account that already
     * signs in to another account) and keep the current session.
     */
    public suspend fun connectGoogle(idToken: String, device: DeviceDescription): SignInResult {
        val token = storedToken() ?: throw AudienceKitException.NotSignedIn()
        return signIn(
            GoogleSignInRequest(idToken = idToken, host = configuration.host, device = device, connect = true),
            token,
        )
    }

    /**
     * Connects the Discord account in [result] (from [DiscordConnection.result]) to the signed-in account and stores the
     * session the API returns (`POST /v1/token/discord` with `connect`). When the Discord bridge had already made an
     * account for that Discord user, the two become one, so the session can name a different user ID.
     *
     * Returns null when they cancelled. Refusals (the account already has another Discord, say) and failures on
     * Discord's page throw [AudienceKitException.SignInFailed] and keep the current session.
     */
    public suspend fun connectDiscord(
        result: DiscordConnection.Result,
        connection: DiscordConnection,
        device: DeviceDescription,
    ): SignInResult? = when (result) {
        is DiscordConnection.Result.Ticket -> connectDiscord(result.ticket, connection.verifier, device)
        DiscordConnection.Result.Cancelled -> null
        is DiscordConnection.Result.Failed -> throw AudienceKitException.SignInFailed(result.reason)
    }

    /** Connects Discord with a ticket from the API's hand-back and the verifier that started it. */
    public suspend fun connectDiscord(ticket: String, verifier: String, device: DeviceDescription): SignInResult {
        val token = storedToken() ?: throw AudienceKitException.NotSignedIn()
        val body = DiscordConnectRequest(ticket = ticket, verifier = verifier, host = configuration.host, device = device)
        return exchange(
            "/v1/token/discord",
            encodeJson.encodeToString(DiscordConnectRequest.serializer(), body).toByteArray(),
            token,
        )
    }

    /**
     * The Discord account connected to the signed-in one (`me { self { signedInWithDiscord discordUsername } }`): null
     * when there's none, and when the API is older than the field.
     */
    public suspend fun connectedDiscord(): ConnectedDiscord? {
        val response = try {
            graphQL(Queries.connectedDiscord, ConnectedDiscordResponse.serializer(), operationName = "ConnectedDiscord")
        } catch (e: AudienceKitException.GraphQL) {
            return null
        }
        val user = response.me?.self ?: return null
        return if (user.signedInWithDiscord == true) ConnectedDiscord(user.discordUsername) else null
    }

    private suspend fun signIn(body: SignInRequest): SignInResult {
        val response = postSignIn("/v1/token", encodeJson.encodeToString(SignInRequest.serializer(), body).toByteArray())
        when (response.status) {
            in 200..299 -> Unit
            401 -> throw AudienceKitException.SignInRejected()
            400 -> {
                val error = runCatching { decodeJson.decodeFromString(ErrorEnvelope.serializer(), response.text) }
                throw AudienceKitException.SignInFailed(error.getOrNull()?.message)
            }
            else -> throw errorForStatus(response.status)
        }

        val result = decode(SignInResult.serializer(), response.text, decodeJson)
        try {
            tokenStore.saveToken(result.token)
            tokenStore.saveAudienceId(result.audienceId)
        } catch (e: Exception) {
            throw AudienceKitException.TokenStorage(e.toString())
        }
        resolvedAudienceId = result.audienceId
        sessionChannel.trySend(SessionEvent.SIGNED_IN)
        return result
    }

    /**
     * Exchanges a Sign in with Apple identity token for an AudienceKit session and stores it (`POST /v1/token/apple`).
     *
     * On Android the credential comes from Apple's web sign-in ([AppleWebSignIn]): pass its [AppleWebSignIn.Result.Credential]
     * and the [AppleWebSignIn] that started it, whose nonce binds the token to this app and whose return URL Apple needs
     * again to exchange the authorization code (which lets the API revoke the sign-in when the account is deleted).
     * Apple sends the name only the first time someone signs in to the app; the credential carries it then.
     */
    public suspend fun signInWithApple(
        credential: AppleWebSignIn.Result.Credential,
        signIn: AppleWebSignIn,
        device: DeviceDescription,
    ): SignInResult = signInWithApple(
        AppleSignInRequest(
            identityToken = credential.identityToken,
            authorizationCode = credential.authorizationCode,
            redirectUri = signIn.redirectUri,
            nonce = signIn.nonce,
            firstName = credential.firstName,
            lastName = credential.lastName,
            host = configuration.host,
            device = device,
        ),
    )

    /**
     * Signs in with an App Review code (`POST /v1/token/review`) and stores the session: the code from a store's review
     * notes signs in the reviewer account. It works only while the audience is in App Review (`GET /v1/token/review`,
     * or `review_code` in the audience's sign-in methods); a wrong or expired code throws
     * [AudienceKitException.SignInRejected] with the API's reason.
     */
    public suspend fun signInWithReviewCode(code: String, device: DeviceDescription): SignInResult =
        exchange(
            "/v1/token/review",
            encodeJson.encodeToString(
                ReviewSignInRequest.serializer(),
                ReviewSignInRequest(code = code.trim(), host = configuration.host, device = device),
            ).toByteArray(),
        )

    /**
     * Signs in as the general app's (Tonight's) shared guest, with no account, and stores the session
     * (`POST /v1/token/guest`). Only the general app's host takes guests. A guest reads like a member at the venue
     * they're at and changes nothing: every mutation but `reportLocation` throws an error whose
     * [AudienceKitException.GraphQL.isSignInRequired] is true, so offer sign-in then. Outside every venue, report
     * [SignInResult.demo]'s point to show the demo room. Signing in for real replaces the guest session.
     */
    public suspend fun signInAsGuest(device: DeviceDescription): SignInResult =
        exchange(
            "/v1/token/guest",
            encodeJson.encodeToString(
                GuestSignInRequest.serializer(),
                GuestSignInRequest(host = configuration.host, device = device),
            ).toByteArray(),
        )

    /**
     * What a scanned QR code names and where to open it (`GET /v1/public/codes?url=`). Needs no session. Throws
     * [AudienceKitException.NotFound] when the text isn't a link to a venue, event or safety poster.
     */
    public suspend fun scannedCode(text: String): ScannedCode {
        val response = perform(APIRequest(path = "/v1/public/codes", queryItems = listOf("url" to text), authenticated = false))
        if (response.status !in 200..299) throw errorForStatus(response.status)

        return decode(ScannedCode.serializer(), response.text, decodeJson)
    }

    private suspend fun signInWithApple(body: AppleSignInRequest): SignInResult =
        exchange("/v1/token/apple", encodeJson.encodeToString(AppleSignInRequest.serializer(), body).toByteArray())

    /** [token] is the session being connected (for `connect`); a refusal never ends it. */
    private suspend fun signIn(body: GoogleSignInRequest, token: String? = null): SignInResult =
        exchange("/v1/token/google", encodeJson.encodeToString(GoogleSignInRequest.serializer(), body).toByteArray(), token)

    /**
     * Posts a sign-in to [path] and stores the session it answers with. [token] is a session being connected, sent as
     * Authorization; a refusal never ends it.
     */
    private suspend fun exchange(path: String, body: ByteArray, token: String? = null): SignInResult {
        val response = postSignIn(path, body, token)
        when (response.status) {
            in 200..299 -> Unit
            401 -> {
                val error = runCatching { decodeJson.decodeFromString(ErrorEnvelope.serializer(), response.text) }
                throw AudienceKitException.SignInRejected(error.getOrNull()?.message ?: "Sign-in was refused. Google didn't vouch for that account.")
            }
            400 -> {
                val error = runCatching { decodeJson.decodeFromString(ErrorEnvelope.serializer(), response.text) }
                throw AudienceKitException.SignInFailed(error.getOrNull()?.message)
            }
            else -> throw errorForStatus(response.status)
        }

        val result = decode(SignInResult.serializer(), response.text, decodeJson)
        try {
            tokenStore.saveToken(result.token)
            tokenStore.saveAudienceId(result.audienceId)
        } catch (e: Exception) {
            throw AudienceKitException.TokenStorage(e.toString())
        }
        resolvedAudienceId = result.audienceId
        sessionChannel.trySend(SessionEvent.SIGNED_IN)
        return result
    }

    /**
     * Posts a sign-in with device attestation ([deviceAttestor]) when the client has an attestor. When the API doesn't
     * know the attestor's key, it forgets it and tries once more. A device the audience refuses throws
     * [AudienceKitException.DeviceNotTrusted].
     */
    private suspend fun postSignIn(path: String, body: ByteArray, token: String? = null): HttpResponse {
        suspend fun post() = perform(APIRequest(method = "POST", path = path, body = attested(body), authenticated = false), token)

        var response = post()
        val attestor = deviceAttestor
        if (response.status == 403 && refusalReason(response) == ATTESTATION_KEY_UNKNOWN && attestor != null) {
            attestor.forgetKey()
            response = post()
        }
        if (response.status == 403 && refusalReason(response) in DEVICE_REFUSALS) {
            val error = runCatching { decodeJson.decodeFromString(ErrorEnvelope.serializer(), response.text) }
            throw AudienceKitException.DeviceNotTrusted(error.getOrNull()?.message)
        }
        return response
    }

    private fun refusalReason(response: HttpResponse): String? =
        runCatching { decodeJson.decodeFromString(ErrorEnvelope.serializer(), response.text).reason }.getOrNull()

    /** Adds `attestation` to a sign-in body. Never fails the sign-in: when anything goes wrong it sends why. */
    private suspend fun attested(body: ByteArray): ByteArray {
        val attestor = deviceAttestor ?: return body
        val fields = runCatching { decodeJson.parseToJsonElement(body.toString(Charsets.UTF_8)).jsonObject }
            .getOrNull() ?: return body
        val proof = attestor.unsupportedReason()?.let { DeviceAttestation.unsupported(ATTESTATION_PLATFORM, it) }
            ?: try {
                val challenge = attestationChallenge() ?: return body
                if (challenge.mode == "off") return body
                attestor.attest(challenge.challenge)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                val reason = runCatching { attestor.failureReason(e) }.getOrNull()?.takeIf { it.isNotBlank() }
                DeviceAttestation.unsupported(ATTESTATION_PLATFORM, reason ?: "attest_failed")
            }
        val attestation = encodeJson.encodeToJsonElement(DeviceAttestation.serializer(), proof)
        return JsonObject(fields + ("attestation" to attestation)).toString().toByteArray()
    }

    /** A fresh challenge for the audience's host; null when the API doesn't offer attestation (an older API). */
    private suspend fun attestationChallenge(): AttestationChallenge? {
        val body = buildJsonObject { configuration.host?.let { put("host", it) } }.toString().toByteArray()
        val response = perform(APIRequest(method = "POST", path = "/v1/token/attestation", body = body, authenticated = false))
        if (response.status !in 200..299) return null
        return decode(AttestationChallenge.serializer(), response.text, decodeJson)
    }

    /**
     * Enrolls this device with the trusted-device code an audience admin issued, so this member can sign in where Play
     * Integrity fails (a rooted phone): a fresh Keystore key, a CSR over it, and the certificate the audience's CA
     * issues, which [deviceAttestor] then signs every sign-in with. Needs [deviceAttestor] to be a
     * [TrustedDeviceAttestor], as `AudienceKitClient(context, …)` makes by default. A wrong or used code throws
     * [AudienceKitException.SignInFailed] with the API's message.
     */
    public suspend fun enrollTrustedDevice(code: String): TrustedDeviceEnrollment {
        val attestor = deviceAttestor as? TrustedDeviceAttestor
            ?: throw AudienceKitException.SignInFailed("This app doesn't support trusted devices")
        val body = buildJsonObject {
            put("code", code)
            configuration.host?.let { put("host", it) }
            put("csr", attestor.certificateSigningRequest())
        }.toString().toByteArray()
        val response = perform(APIRequest(method = "POST", path = "/v1/token/trust", body = body, authenticated = false))
        if (response.status !in 200..299) {
            val error = runCatching { decodeJson.decodeFromString(ErrorEnvelope.serializer(), response.text) }
            throw AudienceKitException.SignInFailed(error.getOrNull()?.message)
        }
        val enrollment = decode(TrustedDeviceEnrollment.serializer(), response.text, decodeJson)
        val certificate = enrollment.certificate?.let { java.util.Base64.getDecoder().decode(it) }
            ?: throw AudienceKitException.SignInFailed("The trusted-device answer had no certificate")
        attestor.saveCertificate(certificate)
        return enrollment
    }

    /**
     * Re-issues the session token at `POST /v1/token/refresh` (the same session, signed with the API's current key)
     * and stores it. Sessions don't expire yet; call this after a long time away, or when the API says the token's
     * key was retired. A 401 means the session ended, like any other call.
     */
    public suspend fun refreshSession(): SignInResult {
        val text = data(APIRequest(method = "POST", path = "/v1/token/refresh")).toString(Charsets.UTF_8)
        val result = decode(SignInResult.serializer(), text, decodeJson)
        try {
            tokenStore.saveToken(result.token)
            tokenStore.saveAudienceId(result.audienceId)
        } catch (e: Exception) {
            throw AudienceKitException.TokenStorage(e.toString())
        }
        resolvedAudienceId = result.audienceId
        return result
    }

    /** Forgets the session on this device. (The Facebook session belongs to the app; log out of it too.) */
    public fun signOut() {
        runCatching { tokenStore.deleteToken() }
        resolvedAudienceId = null
        schemaFieldCache.clear()
        cache?.removeAll()
        sessionChannel.trySend(SessionEvent.SIGNED_OUT)
    }

    /**
     * Deletes the signed-in person's account for good (Google Play's account deletion rule, App Store 5.1.1(v)):
     * `deleteAccount(input: { confirm: true })`. The API erases their data and signs them out everywhere, so this
     * forgets the session on this device too and sends [SessionEvent.SIGNED_OUT]. It can't be undone: ask first, with
     * [DeleteAccountCopy]. Returns whether the account is gone; when it isn't, or the call fails, they stay signed in.
     */
    public suspend fun deleteAccount(): Boolean {
        val deleted = graphQL(
            "mutation DeleteAccount(\$confirm: Boolean!) { deleteAccount(input: { confirm: \$confirm }) { deleted } }",
            DeleteAccountResponse.serializer(),
            graphQLVariables("confirm" to true),
            "DeleteAccount",
        ).deleteAccount?.deleted == true
        if (deleted) signOut()
        return deleted
    }

    // endregion

    // region Branding

    /** The audience's public branding for [AudienceKitConfiguration.host] (or [host]). No sign-in needed. */
    public suspend fun branding(host: String? = null): Branding {
        val brandingHost = host ?: configuration.host
            ?: throw AudienceKitException.MissingConfiguration("branding needs a host")

        val request = APIRequest(path = "/v1/branding", queryItems = listOf("host" to brandingHost), authenticated = false)
        val response = perform(request)
        if (response.status !in 200..299) throw errorForStatus(response.status)

        return decode(Branding.serializer(), response.text, decodeJson)
    }

    /**
     * The warning to show on the login screen when this device can't attest, or null when it can or the audience
     * doesn't check. Call it when the login screen appears and show [DeviceAttestationNotice.message]; when
     * [DeviceAttestationNotice.blocksSignIn] is true the sign-in will be refused, so say so instead of letting it fail.
     *
     * The device's side comes from [deviceAttestor] (none at all counts as unable); the audience's from
     * `GET /v1/token/methods`. When the API can't be reached or is too old to say, a device that can't attest still
     * gets a notice that doesn't claim sign-in is blocked.
     */
    public suspend fun deviceAttestationNotice(host: String? = null): DeviceAttestationNotice? {
        val attestor = deviceAttestor
        val reason = (if (attestor == null) "no_attestor" else attestor.unsupportedReason()) ?: return null

        val noticeHost = host ?: configuration.host
        val request = APIRequest(
            path = "/v1/token/methods",
            queryItems = if (noticeHost != null) listOf("host" to noticeHost) else emptyList(),
            authenticated = false,
        )
        val policy = runCatching {
            val response = perform(request)
            if (response.status !in 200..299) null
            else decodeJson.decodeFromString(DeviceAttestationPolicyEnvelope.serializer(), response.text).deviceAttestation
        }.getOrNull() ?: return DeviceAttestationNotice.of(reason, blocksSignIn = false)

        if (policy.mode == "off") return null
        return DeviceAttestationNotice.of(reason, policy.required ?: (policy.mode == "enforce"), policy.warning)
    }

    /**
     * A city's whole community resource directory, `GET /v1/audience/<id>/community_resources?locale_id=<id>`, sent
     * without the session token so it says nothing about who asked. Fetch it whenever the city is known, whether or
     * not anyone opens it, and keep it: needs and resource pages then work from it without another request.
     */
    public suspend fun communityDirectory(localeId: String): CommunityDirectory {
        val request = APIRequest(
            path = "/v1/audience/${audienceId()}/community_resources",
            queryItems = listOf("locale_id" to localeId),
            authenticated = false,
        )
        val response = perform(request)
        if (response.status !in 200..299) throw errorForStatus(response.status)

        return decode(CommunityDirectory.serializer(), response.text, decodeJson)
    }

    // endregion

    // region Audience

    /**
     * The audience this client queries: the configured ID, the audience the sign-in named (`audienceId` in the
     * token JSON, kept in the [TokenStore]), or the audience that owns the configured host.
     */
    public suspend fun audienceId(): String {
        (configuration.audienceId ?: resolvedAudienceId)?.let { return it }

        runCatching { tokenStore.loadAudienceId() }.getOrNull()?.let {
            resolvedAudienceId = it
            return it
        }

        if (configuration.host == null) {
            throw AudienceKitException.MissingConfiguration("set an audienceId or a host")
        }

        return branding().audience.id.also { resolvedAudienceId = it }
    }

    // endregion

    // region GraphQL

    /**
     * Runs a GraphQL operation against the audience's endpoint and decodes its `data` with [deserializer].
     *
     * Throws [AudienceKitException.GraphQL] when the response carries errors, even alongside data.
     * Pass a [json] to decode into the app's own models with its own settings. [endpoint] is the consumer view;
     * a package built on the SDK passes its own.
     *
     * With a [cache], [cachePolicy] (the client's [defaultCachePolicy] when null) decides whether a failure is
     * answered with the last good response instead; [graphQLResult] says which you got. [cacheKey] keeps the answer
     * under a name of your own instead of the document and its variables: for a variable that changes on every call
     * (a position), and to keep a mutation's answer (only mutations with a key are kept).
     */
    public suspend fun <T> graphQL(
        query: String,
        deserializer: KSerializer<T>,
        variables: Map<String, JsonElement>? = null,
        operationName: String? = null,
        json: Json = decodeJson,
        endpoint: GraphQLEndpoint = GraphQLEndpoint.CONSUMER,
        cachePolicy: GraphQLCachePolicy? = null,
        cacheKey: String? = null,
    ): T = graphQLResult(query, deserializer, variables, operationName, json, endpoint, cachePolicy, cacheKey).value

    /** [graphQL], saying whether the answer came from the API or the cache, when, and why the API failed. */
    public suspend fun <T> graphQLResult(
        query: String,
        deserializer: KSerializer<T>,
        variables: Map<String, JsonElement>? = null,
        operationName: String? = null,
        json: Json = decodeJson,
        endpoint: GraphQLEndpoint = GraphQLEndpoint.CONSUMER,
        cachePolicy: GraphQLCachePolicy? = null,
        cacheKey: String? = null,
    ): GraphQLResult<T> {
        val (type, name) = GraphQLOperationEvent.describe(query, operationName)
        val policy = if (cache == null) GraphQLCachePolicy.NetworkOnly else cachePolicy ?: defaultCachePolicy
        val keep = policy != GraphQLCachePolicy.NetworkOnly && (type == "query" || cacheKey != null)
        val key = if (keep) runCatching { cacheKeyFor(query, variables, endpoint, cacheKey) }.getOrNull() else null

        if (key != null && policy is GraphQLCachePolicy.CacheFirst) {
            keptAnswer(key, policy.freshForMillis, deserializer, json)?.let { return it }
        }

        val audienceId = if (endpoint.audienceless) null else audienceId()
        val body = encodeJson.encodeToString(
            GraphQLRequest.serializer(),
            GraphQLRequest(query = query, variables = variables, operationName = operationName),
        )
        val request = APIRequest(
            method = "POST",
            path = endpoint.path(audienceId),
            body = body.toByteArray(),
            headers = buildMap {
                put("X-APOLLO-OPERATION-TYPE", type)
                name?.let { put("X-APOLLO-OPERATION-NAME", it) }
            },
        )

        val started = TimeSource.Monotonic.markNow()
        val result = runCatching {
            val text = data(request).toString(Charsets.UTF_8)
            text to decodeResponse(text, deserializer, json)
        }
        monitor?.record(
            GraphQLOperationEvent(
                name = name,
                type = type,
                endpoint = endpoint,
                duration = started.elapsedNow(),
                error = result.exceptionOrNull()?.let { it.message ?: it.toString() },
            ),
        )
        result.getOrNull()?.let { (text, value) ->
            val now = System.currentTimeMillis()
            key?.let { cache?.store(GraphQLCacheEntry(it, text, now)) }
            return GraphQLResult(value, GraphQLResultSource.NETWORK, now)
        }
        val failure = result.exceptionOrNull()!!
        val maxAge = policy.maxAgeMillis
        if (key != null && maxAge != null && failure is AudienceKitException && failure.allowsCachedAnswer) {
            keptAnswer(key, maxAge, deserializer, json, failure)?.let { return it }
        }
        throw failure
    }

    /**
     * The last good answer kept for this operation, without asking the API: for a screen to show something at once
     * while it refreshes. Null without a [cache], or when nothing younger than [maxAgeMillis] is kept.
     */
    public suspend fun <T> cachedGraphQL(
        query: String,
        deserializer: KSerializer<T>,
        variables: Map<String, JsonElement>? = null,
        json: Json = decodeJson,
        endpoint: GraphQLEndpoint = GraphQLEndpoint.CONSUMER,
        maxAgeMillis: Long = GraphQLCachePolicy.DEFAULT_MAX_AGE_MILLIS,
        cacheKey: String? = null,
    ): GraphQLResult<T>? {
        cache ?: return null
        val key = runCatching { cacheKeyFor(query, variables, endpoint, cacheKey) }.getOrNull() ?: return null
        return keptAnswer(key, maxAgeMillis, deserializer, json)
    }

    private suspend fun cacheKeyFor(
        query: String,
        variables: Map<String, JsonElement>?,
        endpoint: GraphQLEndpoint,
        cacheKey: String?,
    ): String {
        val audienceId = if (endpoint.audienceless) null else audienceId()
        return GraphQLCacheKey.make(
            apiBase = configuration.baseUrl,
            audienceId = audienceId,
            person = GraphQLCacheKey.person(runCatching { tokenStore.loadToken() }.getOrNull()),
            endpointPath = endpoint.path(audienceId),
            query = query,
            variables = variables,
            cacheKey = cacheKey,
        )
    }

    private fun <T> keptAnswer(
        key: String,
        maxAgeMillis: Long,
        deserializer: KSerializer<T>,
        json: Json,
        error: AudienceKitException? = null,
    ): GraphQLResult<T>? {
        val entry = cache?.entry(key) ?: return null
        if (System.currentTimeMillis() - entry.storedAtMillis > maxAgeMillis) return null
        val value = runCatching { decodeResponse(entry.body, deserializer, json) }.getOrNull() ?: return null
        return GraphQLResult(value, GraphQLResultSource.CACHE, entry.storedAtMillis, error)
    }

    private fun <T> decodeResponse(text: String, deserializer: KSerializer<T>, json: Json): T {
        // Errors first: a refused mutation comes back as `{"errors":[…],"data":{"field":null}}`, which the
        // caller's types usually can't hold, so decoding `data` first would hide the refusal.
        val envelope = decode(GraphQLResponse.serializer(JsonElement.serializer()), text, json)
        if (!envelope.errors.isNullOrEmpty()) throw AudienceKitException.GraphQL(envelope.errors)
        val data = envelope.data?.takeUnless { it is JsonNull }
            ?: throw AudienceKitException.Decoding("The response had no data.")
        return decode(deserializer, data, json)
    }

    /**
     * The fields each of [types] has in the audience's schema (GraphQL introspection, `__type(name:) { fields }`), by
     * type name; a type the schema doesn't have is left out. The API leaves a module's fields out of an audience that
     * hasn't installed it, and asking for one fails the whole operation, so the SDK builds its documents from what
     * this returns. Cached until sign-out, so each type is asked about once.
     */
    public suspend fun schemaFields(
        types: List<String>,
        endpoint: GraphQLEndpoint = GraphQLEndpoint.CONSUMER,
    ): Map<String, Set<String>> {
        val prefix = "${if (endpoint.audienceless) "-" else audienceId()}|${endpoint.segment}|"
        val missing = types.filter { schemaFieldCache[prefix + it] == null }.distinct().sorted()
        if (missing.isNotEmpty()) {
            val selections = missing.mapIndexed { index, name ->
                "t$index: __type(name: \"$name\") { fields(includeDeprecated: true) { name } }"
            }
            val result = graphQL(
                "query SchemaFields { ${selections.joinToString(" ")} }",
                kotlinx.serialization.json.JsonObject.serializer(),
                operationName = "SchemaFields",
                endpoint = endpoint,
            )
            missing.forEachIndexed { index, name ->
                val fields = (result["t$index"] as? kotlinx.serialization.json.JsonObject)?.get("fields")
                    as? kotlinx.serialization.json.JsonArray
                schemaFieldCache[prefix + name] = fields.orEmpty().mapNotNull {
                    ((it as? kotlinx.serialization.json.JsonObject)?.get("name") as? kotlinx.serialization.json.JsonPrimitive)?.content
                }.toSet()
            }
        }
        return types.mapNotNull { type -> schemaFieldCache[prefix + type]?.takeIf { it.isNotEmpty() }?.let { type to it } }
            .toMap()
    }

    /** [schemaFields]' answer when the client already has it for every one of [types]; null otherwise. */
    private fun cachedSchemaFields(types: List<String>, endpoint: GraphQLEndpoint): Map<String, Set<String>>? {
        val audienceId = if (endpoint.audienceless) "-" else configuration.audienceId ?: resolvedAudienceId
            ?: runCatching { tokenStore.loadAudienceId() }.getOrNull() ?: return null
        val prefix = "$audienceId|${endpoint.segment}|"
        if (types.any { schemaFieldCache[prefix + it] == null }) return null
        return types.mapNotNull { type -> schemaFieldCache[prefix + type]?.takeIf { it.isNotEmpty() }?.let { type to it } }
            .toMap()
    }

    /**
     * Runs the operation [document] builds, first for an audience with every module; when the API refuses a field
     * (`undefinedField`), it asks the schema which fields [types] have and runs it again with only those. The answer
     * is cached, so later operations go straight to the right document.
     */
    internal suspend fun <T> graphQL(
        types: List<String>,
        deserializer: KSerializer<T>,
        variables: Map<String, JsonElement>? = null,
        operationName: String,
        document: (SchemaShape) -> String,
    ): T = graphQL(types, deserializer, variables, operationName, cacheKey = null, document = document)

    /** The shape-aware [graphQL] above, keeping its answer under [cacheKey] (see the public [graphQL]). */
    internal suspend fun <T> graphQL(
        types: List<String>,
        deserializer: KSerializer<T>,
        variables: Map<String, JsonElement>?,
        operationName: String,
        cacheKey: String?,
        document: (SchemaShape) -> String,
    ): T {
        cachedSchemaFields(types, GraphQLEndpoint.CONSUMER)?.let { known ->
            return graphQL(document(SchemaShape(known)), deserializer, variables, operationName, cacheKey = cacheKey)
        }
        return try {
            graphQL(document(SchemaShape.EVERYTHING), deserializer, variables, operationName, cacheKey = cacheKey)
        } catch (error: AudienceKitException.GraphQL) {
            if (!error.isUndefinedField) throw error
            graphQL(document(SchemaShape(schemaFields(types))), deserializer, variables, operationName,
                cacheKey = cacheKey)
        }
    }

    /** [graphQL] for a `@Serializable` type, e.g. `client.graphQL<MyResponse>(query)`. */
    public suspend inline fun <reified T> graphQL(
        query: String,
        variables: Map<String, JsonElement>? = null,
        operationName: String? = null,
        json: Json = AudienceKitClient.json,
        endpoint: GraphQLEndpoint = GraphQLEndpoint.CONSUMER,
        cachePolicy: GraphQLCachePolicy? = null,
        cacheKey: String? = null,
    ): T = graphQL(query, json.serializersModule.serializer<T>(), variables, operationName, json, endpoint, cachePolicy,
        cacheKey)

    /** The audience, with its theme. */
    public suspend fun audience(): Audience =
        graphQL(Queries.audience, Audience.serializer(), operationName = "Audience")

    /**
     * The audience's venues; without their Facebook Pages or Google place IDs in an audience without those modules.
     * Kept under [VENUES_CACHE_KEY] whatever the audience's modules, so [cachedVenues] finds it after a relaunch.
     */
    public suspend fun venues(): List<Venue> =
        graphQL(Queries.LISTING_TYPES, VenuesResponse.serializer(), null, "Venues", cacheKey = VENUES_CACHE_KEY,
            document = { Queries.venues(it) })
            .venues?.list?.nodes.orEmpty()

    /**
     * The venues [venues] last fetched, without asking the API: for the Venues screen to draw at once and refresh
     * behind them. Null without a [cache], or when nothing younger than [maxAgeMillis] (a week) is kept.
     */
    public suspend fun cachedVenues(maxAgeMillis: Long = GraphQLCachePolicy.DEFAULT_MAX_AGE_MILLIS): List<Venue>? =
        cachedGraphQL(Queries.venues(SchemaShape.EVERYTHING), VenuesResponse.serializer(), maxAgeMillis = maxAgeMillis,
            cacheKey = VENUES_CACHE_KEY)?.value?.venues?.list?.nodes

    /** The people the audience follows. */
    public suspend fun people(): List<Person> =
        graphQL(Queries.LISTING_TYPES, PeopleResponse.serializer(), operationName = "People", document = { Queries.people(it) })
            .people?.list?.nodes.orEmpty()

    /** The audience's locales; without their Google place IDs for an audience without Listings or Google Places. */
    public suspend fun locales(): List<AudienceLocale> =
        graphQL(Queries.LISTING_TYPES, LocalesResponse.serializer(), operationName = "Locales", document = { Queries.locales(it) })
            .locales

    /** The signed-in user, or `null` when the API has no current user. */
    public suspend fun me(): SelfUser? = graphQL(Queries.me, MeResponse.serializer(), operationName = "Me").me?.self

    /** Any record by its `id` (its UUID), or `null` when it doesn't exist or belongs to another audience. */
    public suspend fun node(id: String): Node? =
        graphQL(Queries.node, NodeResponse.serializer(), graphQLVariables("id" to id), "Node").node

    /** The audience's locale nearest a position, or `null` when it has none. */
    public suspend fun closestLocale(near: Coordinates): AudienceLocale? =
        graphQL(
            Queries.LISTING_TYPES,
            ClosestLocaleResponse.serializer(),
            mapOf("near" to near.toGraphQLValue()),
            "ClosestLocale",
            { Queries.closestLocale(it) },
        ).closestLocale

    /**
     * Records where the device is and answers the venue it's in, if any (`reportLocation`). The general app's guest may
     * call it too: outside every venue it reports [GuestDemo]'s point to be in the demo room.
     */
    public suspend fun reportLocation(position: Coordinates): WhereYouAre =
        graphQL(
            Queries.reportLocation("venue { id name }"),
            ReportLocationResponse.serializer(),
            mapOf("position" to position.toGraphQLValue()),
            "ReportLocation",
        ).reportLocation

    /**
     * Sets the signed-in user's RSVP to an event in AudienceKit (it isn't sent to Facebook). Returns their answer
     * afterwards: still [RSVPState.ATTENDING] for someone holding a ticket, whatever they said.
     */
    public suspend fun setRSVP(state: RSVPState, eventId: String): RSVPState =
        rsvp(eventId, state).mine

    /** Sets the signed-in user's RSVP, as [setRSVP], and returns the event's RSVPs afterwards (without attendees). */
    public suspend fun rsvp(eventId: String, state: RSVPState = RSVPState.ATTENDING): EventRSVP =
        graphQL(
            Queries.rsvpEvent,
            RSVPEventResponse.serializer(),
            graphQLVariables("eventId" to eventId, "state" to state),
            "RSVPEvent",
        ).rsvpEvent.event.rsvp.toEventRSVP()

    /**
     * Takes back the signed-in user's RSVP, as if they'd never answered. Someone holding a ticket stays going. Returns
     * the event's RSVPs afterwards (without attendees).
     */
    public suspend fun cancelRSVP(eventId: String): EventRSVP =
        graphQL(
            Queries.cancelRsvp,
            CancelRSVPResponse.serializer(),
            graphQLVariables("eventId" to eventId),
            "CancelRSVP",
        ).cancelRsvp.event.rsvp.toEventRSVP()

    /** Who's going to an event and the first [first] of them by name, or `null` when there's no such event. */
    public suspend fun eventRSVP(eventId: String, first: Int = 50): EventRSVP? =
        graphQL(
            Queries.eventRsvp,
            EventRSVPResponse.serializer(),
            graphQLVariables("id" to eventId, "first" to first),
            "EventRSVP",
        ).events.event?.rsvp?.toEventRSVP()

    /** The tribes people can identify with here, and the signed-in user's own (empty when signed out). */
    public suspend fun tribes(): Tribes {
        val data = graphQL(Queries.tribes, TribesResponse.serializer(), operationName = "Tribes")
        return Tribes(available = data.tribes, mine = data.me?.self?.tribes.orEmpty())
    }

    /**
     * Identifies the signed-in user with a tribe, privately unless [isPrivate] is false, or changes that. Returns
     * their tribes here afterwards.
     */
    public suspend fun identifyWithTribe(tagId: String, isPrivate: Boolean = true): List<TribeIdentification> =
        graphQL(
            Queries.identifyWithTribe,
            IdentifyWithTribeResponse.serializer(),
            graphQLVariables("tagId" to tagId, "isPrivate" to isPrivate),
            "IdentifyWithTribe",
        ).identifyWithTribe.tribes

    /** Takes the signed-in user out of a tribe; nothing is kept. Returns their tribes here afterwards. */
    public suspend fun leaveTribe(tagId: String): List<TribeIdentification> =
        graphQL(Queries.leaveTribe, LeaveTribeResponse.serializer(), graphQLVariables("tagId" to tagId), "LeaveTribe")
            .leaveTribe.tribes

    /** Stores the push notification (FCM) token for the device this session signed in on. */
    public suspend fun registerDevice(notificationToken: String) {
        graphQL(
            Queries.registerDevice,
            RegisterDeviceResponse.serializer(),
            graphQLVariables("notificationToken" to notificationToken),
            "RegisterDevice",
        )
    }

    // endregion

    // region Cover charge

    /** A venue's cover tonight and the signed-in user's pass for it, or `null` when the venue doesn't exist. */
    public suspend fun venueCover(venueId: String): VenueCover? =
        graphQL(VENUE_TICKET_TYPES, VenueCoverResponse.serializer(), graphQLVariables("id" to venueId), "VenueCover") {
            Queries.venueCover(it)
        }.venues.venue

    /**
     * Starts paying tonight's cover at a venue. For a Stripe venue, finish the payment with Stripe's payment
     * sheet, set up with [CoverPurchase.publishableKey] on the venue's account [CoverPurchase.stripeAccountId],
     * then call [confirmCover]. For a Square venue ([CoverPurchase.isSquare]), make a payment token with Square's
     * In-App Payments SDK and call [payCover]. Asking again the same night returns the same pass.
     *
     * On a sliding scale ([CoverCharge.scale]) [amountCents] is what the buyer chose, from its min to its max; `null`
     * pays the suggested (or fixed) amount.
     */
    public suspend fun buyCover(venueId: String, amountCents: Int? = null): CoverPurchase =
        graphQL(
            Queries.buyCover,
            BuyCoverResponse.serializer(),
            graphQLVariables(
                "venueId" to venueId,
                "amount" to amountCents?.let { mapOf("cents" to it, "currency" to "usd") },
            ),
            "BuyCover",
        ).buyCover

    /**
     * Starts paying tonight's coat check at a venue for [quantity] coats, the same way as [buyCover]: Stripe's payment
     * sheet then [confirmCover], or Square's token then [payCover]. The pass's [Admission.kind] is
     * [AdmissionKind.COAT_CHECK]. Asking again the same night returns the same pass.
     */
    public suspend fun buyCoatCheck(venueId: String, quantity: Int = 1): CoverPurchase =
        graphQL(
            Queries.buyCoatCheck,
            BuyCoatCheckResponse.serializer(),
            graphQLVariables("venueId" to venueId, "quantity" to quantity),
            "BuyCoatCheck",
        ).buyCoatCheck

    /**
     * Pays a Square venue's cover with a payment token (nonce) from Square's In-App Payments SDK: a card, Google
     * Pay or Apple Pay. The returned pass is paid when Square took the payment.
     */
    public suspend fun payCover(admissionId: String, sourceId: String, verificationToken: String? = null): Admission =
        graphQL(
            Queries.payCover,
            PayCoverResponse.serializer(),
            graphQLVariables("admissionId" to admissionId, "sourceId" to sourceId, "verificationToken" to verificationToken),
            "PayCover",
        ).payCover.admission

    /** Checks a cover payment with its provider after the app finishes paying, so the pass works straight away. */
    public suspend fun confirmCover(admissionId: String): Admission =
        graphQL(
            Queries.confirmCover,
            ConfirmCoverResponse.serializer(),
            graphQLVariables("admissionId" to admissionId),
            "ConfirmCover",
        ).confirmCover.admission

    /** Refunds a cover. Buyers can refund their own until it's scanned in or the night is over. */
    public suspend fun refundAdmission(admissionId: String): Admission =
        graphQL(
            Queries.refundAdmission,
            RefundAdmissionResponse.serializer(),
            graphQLVariables("admissionId" to admissionId),
            "RefundAdmission",
        ).refundAdmission.admission

    /** The signed-in user's cover passes, newest first. */
    public suspend fun admissions(): List<Admission> =
        graphQL(Queries.admissions, AdmissionsResponse.serializer(), operationName = "Admissions")
            .me?.cover?.admissions?.nodes.orEmpty()

    // endregion

    // region REST

    /** Sends a request to a REST endpoint and returns the body of a successful response. */
    public suspend fun data(request: APIRequest): ByteArray {
        val token = if (request.authenticated) storedToken() ?: throw AudienceKitException.NotSignedIn() else null

        val response = perform(request, token)
        return when {
            response.status in 200..299 -> response.body
            response.status == 401 && token != null -> {
                sessionRejected(token)
                throw AudienceKitException.Unauthorized()
            }
            else -> throw errorForStatus(response.status)
        }
    }

    /**
     * Ends the session because the API refused [token], for connections the SDK doesn't make itself: an Action Cable
     * socket the server closed with `"reason": "unauthorized"`, or a Server-Sent Events stream answered with HTTP 401.
     * (A 403 or a rejected channel subscription is a refusal of that one thing, not of the session; don't call this.)
     *
     * Forgets the token and emits [SessionEvent.SESSION_ENDED], once: when the store no longer holds [token] (the
     * session already ended, or the person has signed in again since) it does nothing and returns false.
     */
    public fun sessionRejected(token: String): Boolean {
        synchronized(sessionLock) {
            if (storedToken() != token) return false
            runCatching { tokenStore.deleteToken() }
            resolvedAudienceId = null
        }
        sessionChannel.trySend(SessionEvent.SESSION_ENDED)
        return true
    }

    /** Resolves a URL the API sent (absolute, or a path relative to the base URL). */
    public fun url(string: String?): String? {
        if (string.isNullOrEmpty()) return null
        return try {
            URI(configuration.baseUrl).resolve(string).toString()
        } catch (_: URISyntaxException) {
            null
        } catch (_: IllegalArgumentException) {
            null
        }
    }

    // endregion

    private fun storedToken(): String? = runCatching { tokenStore.loadToken() }.getOrNull()

    private suspend fun perform(
        request: APIRequest,
        token: String? = if (request.authenticated) storedToken() else null,
    ): HttpResponse {
        val httpRequest = makeHttpRequest(request, token)
        pacer.acquire()
        val response = try {
            transport.execute(httpRequest)
        } catch (e: IOException) {
            throw AudienceKitException.Network(e)
        }
        pacer.observe(response.status, response.header("Retry-After"))
        return response
    }

    private fun makeHttpRequest(request: APIRequest, token: String?): HttpRequest {
        val base = configuration.baseUrl.trimEnd('/')
        val path = if (request.path.startsWith("/")) request.path else "/${request.path}"
        val query = request.queryItems.joinToString("&") { (name, value) ->
            if (value == null) encode(name) else "${encode(name)}=${encode(value)}"
        }
        val url = base + path + if (query.isEmpty()) "" else "?$query"

        val headers = buildMap {
            put("Accept", "application/json")
            put("X-AudienceKit-Client", "AudienceKit-Kotlin/${AudienceKitSDK.VERSION}")
            put("X-AudienceKit-API-Version", AudienceKitSDK.API_VERSION)
            if (configuration.environment != AudienceKitEnvironment.PRODUCTION) {
                put(AudienceKitEnvironment.HEADER, configuration.environment.value)
            }
            if (request.body != null) put("Content-Type", "application/json")
            token?.let { put("Authorization", "Bearer $it") }
            putAll(request.headers)
        }

        return HttpRequest(method = request.method, url = url, headers = headers, body = request.body)
    }

    private fun encode(value: String) = URLEncoder.encode(value, Charsets.UTF_8.name()).replace("+", "%20")

    public companion object {
        /** The JSON settings the client decodes with: unknown keys are ignored, so new API fields don't break apps. */
        public val json: Json = Json {
            ignoreUnknownKeys = true
            explicitNulls = false
            coerceInputValues = true
        }

        private val decodeJson get() = json

        /** The name [venues] keeps its answer under in the cache, which [cachedVenues] reads. */
        public const val VENUES_CACHE_KEY: String = "Venues"

        /** The Kotlin SDK attests with Play Integrity; the Swift SDK sends `ios`. */
        private const val ATTESTATION_PLATFORM = "android"
        private const val ATTESTATION_KEY_UNKNOWN = "attestation_key_unknown"
        private val DEVICE_REFUSALS = setOf("device_not_trusted", ATTESTATION_KEY_UNKNOWN)

        // Defaults are sent (the device `type`); nulls are left out, as the API expects.
        private val encodeJson = Json {
            encodeDefaults = true
            explicitNulls = false
        }

        private fun errorForStatus(status: Int): AudienceKitException = when (status) {
            401 -> AudienceKitException.Unauthorized()
            403 -> AudienceKitException.Forbidden()
            404 -> AudienceKitException.NotFound()
            else -> AudienceKitException.Http(status)
        }

        private fun <T> decode(deserializer: KSerializer<T>, text: String, json: Json): T = try {
            json.decodeFromString(deserializer, text)
        } catch (e: SerializationException) {
            throw AudienceKitException.Decoding(e.message ?: e.toString())
        } catch (e: IllegalArgumentException) {
            throw AudienceKitException.Decoding(e.message ?: e.toString())
        }

        private fun <T> decode(deserializer: KSerializer<T>, element: JsonElement, json: Json): T = try {
            json.decodeFromJsonElement(deserializer, element)
        } catch (e: SerializationException) {
            throw AudienceKitException.Decoding(e.message ?: e.toString())
        } catch (e: IllegalArgumentException) {
            throw AudienceKitException.Decoding(e.message ?: e.toString())
        }
    }
}

private val HttpResponse.text: String get() = body.toString(Charsets.UTF_8)

// Wire types

@Serializable
internal data class SignInRequest(
    @SerialName("facebook_token") val facebookToken: String? = null,
    val code: String? = null,
    @SerialName("redirect_uri") val redirectUri: String? = null,
    val host: String? = null,
    @SerialName("facebook_app_id") val facebookAppId: String? = null,
    val device: DeviceDescription,
)

@Serializable
internal data class AppleSignInRequest(
    @SerialName("identity_token") val identityToken: String,
    @SerialName("authorization_code") val authorizationCode: String? = null,
    @SerialName("redirect_uri") val redirectUri: String? = null,
    val nonce: String? = null,
    @SerialName("first_name") val firstName: String? = null,
    @SerialName("last_name") val lastName: String? = null,
    val host: String? = null,
    val device: DeviceDescription,
)

@Serializable
internal data class GuestSignInRequest(
    val host: String? = null,
    val device: DeviceDescription,
)

@Serializable
internal data class ReviewSignInRequest(
    val code: String,
    val host: String? = null,
    val device: DeviceDescription,
)

@Serializable
internal data class AppTokenSignInRequest(
    @SerialName("subject_token") val subjectToken: String,
    val host: String? = null,
    val device: DeviceDescription,
)

@Serializable
internal data class GoogleSignInRequest(
    @SerialName("id_token") val idToken: String,
    @SerialName("access_token") val accessToken: String? = null,
    val host: String? = null,
    val device: DeviceDescription,
    val name: String? = null,
    val connect: Boolean? = null,
)

@Serializable
internal data class DiscordConnectRequest(
    val ticket: String,
    val verifier: String,
    val host: String? = null,
    val device: DeviceDescription,
    val connect: Boolean = true,
)

/** A REST error: `{ "error": "<code>", "message": "..." }` (the API's doc/TOKENS.md, "Error codes"). */
@Serializable
internal data class ErrorEnvelope(
    val error: String? = null,
    val message: String? = null,
    /** A 403's machine-readable word (`banned`, `device_not_trusted`…). */
    val reason: String? = null,
)

@Serializable
internal data class GraphQLRequest(
    val query: String,
    val variables: Map<String, JsonElement>? = null,
    val operationName: String? = null,
)

@Serializable
internal data class GraphQLResponse<T>(
    val data: T? = null,
    val errors: List<GraphQLError>? = null,
)

@Serializable
private data class DeleteAccountResponse(val deleteAccount: Payload? = null) {
    @Serializable
    data class Payload(val deleted: Boolean = false)
}

/** The words around account deletion, the same as the Swift SDK's, so both apps say the same thing. */
public object DeleteAccountCopy {
    public const val TITLE: String = "Delete your account?"
    public const val WARNING: String = "This deletes your account in this app, along with any staff or admin " +
        "role you have here, and your messages and RSVPs in it. You're signed out of this app on every device. " +
        "Accounts you have in other apps built on AudienceKit aren't affected. It can't be undone."
    public const val NOT_DELETED: String = "Your account is still here. Try again, or email hello@audiencekit.com."
}
