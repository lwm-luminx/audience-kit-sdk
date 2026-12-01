import Foundation

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A change to the client's session.
public enum SessionEvent: Sendable, Equatable {
    /// ``AudienceSession/signIn(facebookAccessToken:device:)`` (or another sign-in, ``AudienceSession/adopt(credential:)``
    /// or ``AudienceSession/switchAudience(to:)``) stored a new credential.
    case signedIn
    /// ``AudienceSession/signOut()`` was called, or ``AudienceSession/deleteAccount()`` deleted the account.
    case signedOut
    /// The API rejected the stored session (HTTP 401, or ``AudienceSession/sessionRejected(token:)`` for a socket or
    /// stream), e.g. after the person removed the app from Facebook or the token was issued for another endpoint. The
    /// credential has been forgotten; show sign-in again. Yielded once per session, however many calls were refused.
    case sessionEnded
}

/// What a successful sign-in returns: the session's ``Credential``, already saved to the client's
/// ``CredentialStore``. The sign-in response has no profile; read `me { self }` for the person's name and photo.
public struct SignInResult: Sendable, Hashable {
    public let credential: Credential

    public init(credential: Credential) {
        self.credential = credential
    }

    /// The signed-in user's ID.
    public var userId: String { credential.userId }
}

/// An HTTP request to one of the API's REST endpoints, for calls the GraphQL schema doesn't cover yet
/// (sign-in and branding, for example).
public struct APIRequest: Sendable, Hashable {
    public var method: String
    /// The path under the base URL, e.g. `/v1/branding`.
    public var path: String
    public var queryItems: [URLQueryItem]
    /// A JSON body.
    public var body: Data?
    /// Whether to send the session token. A 401 on an authenticated request ends the session.
    public var authenticated: Bool
    /// Headers beyond the ones every call carries.
    public var headers: [String: String]

    public init(
        method: String = "GET",
        path: String,
        queryItems: [URLQueryItem] = [],
        body: Data? = nil,
        authenticated: Bool = true,
        headers: [String: String] = [:]
    ) {
        self.method = method
        self.path = path
        self.queryItems = queryItems
        self.body = body
        self.authenticated = authenticated
        self.headers = headers
    }
}

/// Talks to the AudienceKit API on behalf of one audience and one signed-in person.
///
/// The app owns Facebook Login; hand the resulting access token to
/// ``signIn(facebookAccessToken:device:)``. After that, every call carries the session token as
/// `Authorization: Bearer <token>` and the API contract version as `X-AudienceKit-API-Version`. When the API
/// rejects the token, the call throws ``AudienceKitError/unauthorized`` and ``sessionEvents`` yields
/// ``SessionEvent/sessionEnded``.
public actor AudienceSession {
    public nonisolated let configuration: AudienceKitConfiguration

    private nonisolated let events = SessionEventBroadcaster()
    private nonisolated let credentialStore: any CredentialStore
    private let session: URLSession
    /// The URL session every call goes through, for requests to other hosts (Google's token endpoint).
    var urlSession: URLSession { session }
    private var resolvedAudienceID: String?
    /// The fields each type has in an audience's schema, by audience ID, endpoint and type (``schemaFields(of:endpoint:)``).
    private var schemaFieldCache: [String: Set<String>] = [:]
    /// The app's monitoring, told about every GraphQL operation (``GraphQLMonitor``).
    public nonisolated let monitor: (any GraphQLMonitor)?
    /// Proves each sign-in comes from the genuine app on a genuine device (``DeviceAttestation``): App Attest on iOS
    /// by default (``AppAttestAttestor/platformDefault``); nil sends none.
    public nonisolated let deviceAttestor: (any DeviceAttestor)?
    /// Where the last good answer to each query is kept (``GraphQLCache``); nil keeps none.
    public nonisolated let cache: (any GraphQLCache)?
    /// The policy for calls that don't pass one. ``GraphQLCachePolicy/networkOnly`` unless the app sets another, so
    /// with a `cache` every query falls back to its last good answer when the API fails.
    public nonisolated let defaultCachePolicy: GraphQLCachePolicy
    /// Paces this session's requests and backs off when the API answers 429 (``RequestPacer``), so no timer
    /// or retry loop in the app can flood the API.
    private var pacer: RequestPacer

    public init(
        configuration: AudienceKitConfiguration,
        credentialStore: any CredentialStore = InMemoryCredentialStore(),
        session: URLSession = .shared,
        monitor: (any GraphQLMonitor)? = nil,
        deviceAttestor: (any DeviceAttestor)? = AppAttestAttestor.platformDefault,
        cache: (any GraphQLCache)? = nil,
        defaultCachePolicy: GraphQLCachePolicy = .networkOnly,
        pacer: RequestPacer = RequestPacer()
    ) {
        self.configuration = configuration
        self.pacer = pacer
        self.credentialStore = credentialStore
        self.session = session
        self.monitor = monitor
        self.deviceAttestor = deviceAttestor
        self.cache = cache
        self.defaultCachePolicy = cache == nil ? .networkOnly : defaultCachePolicy
        if let cache, let maxAge = self.defaultCachePolicy.maxAge {
            cache.removeEntries(storedBefore: Date().addingTimeInterval(-maxAge))
        }
    }

    deinit {
        events.finish()
    }

    // MARK: - Session

    /// Session changes, for the app to route between sign-in and content. Each access is a new subscription that
    /// sees the events from then on, so any number of places can watch; it ends when the session is deallocated.
    public nonisolated var sessionEvents: AsyncStream<SessionEvent> {
        events.stream()
    }

    /// Whether a credential is stored. It may still be rejected by the API.
    public var isSignedIn: Bool {
        (try? credentialStore.load()) != nil
    }

    /// The stored credential: who is signed in, to which audience, and the token for the rare connection the SDK
    /// doesn't make itself (e.g. the Action Cable websocket). Never log the token. When the API refuses it there,
    /// hand it to ``sessionRejected(token:)``.
    public func credential() throws -> Credential? {
        try credentialStore.load()
    }

    /// The stored session token: ``credential()``'s.
    public func sessionToken() throws -> String? {
        try credentialStore.load()?.token
    }

    /// Exchanges a Facebook user access token for an AudienceKit session and stores it.
    ///
    /// Sends ``AudienceKitConfiguration/host`` and ``AudienceKitConfiguration/facebookAppID`` so the
    /// API checks the token against the right Facebook app and binds the session to the audience.
    @discardableResult
    public func signIn(facebookAccessToken: String, device: DeviceDescription) async throws -> SignInResult {
        try await signIn(SignInRequest(facebookToken: facebookAccessToken, host: configuration.host,
                                       facebookAppID: configuration.facebookAppID, device: device))
    }

    /// Exchanges the code from Facebook's OAuth dialog for an AudienceKit session and stores it.
    ///
    /// Use this with Facebook Login for Business, whose dialog takes the audience's
    /// ``Branding/facebookLoginConfigID`` as `config_id` and which the Facebook iOS SDK can't open. The API
    /// trades the code for a token with the app secret, so `redirectURI` must be exactly the one the dialog
    /// was opened with.
    @discardableResult
    public func signIn(facebookCode: String, redirectURI: String, device: DeviceDescription) async throws
        -> SignInResult
    {
        try await signIn(SignInRequest(code: facebookCode, redirectURI: redirectURI, host: configuration.host,
                                       facebookAppID: configuration.facebookAppID, device: device))
    }

    /// Exchanges a Sign in with Apple identity token for an AudienceKit session and stores it.
    ///
    /// Apple gives the person's name only the first time they sign in to the app; pass it then so the account
    /// has one. The account has no Facebook profile until ``connectFacebook(code:redirectURI:device:)``.
    @discardableResult
    public func signIn(appleIdentityToken: String, firstName: String? = nil, lastName: String? = nil,
                       device: DeviceDescription) async throws -> SignInResult
    {
        let body = AppleSignInRequest(identityToken: appleIdentityToken, firstName: firstName, lastName: lastName,
                                      host: configuration.host, device: device)
        return try await signIn(path: "/v1/token/apple", body: try JSONEncoder().encode(body), authenticated: false)
    }

    /// Connects Facebook to the signed-in account (one that signed in with Apple), with the code from Facebook's
    /// OAuth dialog, and stores the new session the API returns. When the Facebook profile already had an account,
    /// that account takes over the Apple sign-in, so the session can belong to a different user ID.
    @discardableResult
    public func connectFacebook(code: String, redirectURI: String, device: DeviceDescription) async throws
        -> SignInResult
    {
        var body = SignInRequest(code: code, redirectURI: redirectURI, host: configuration.host,
                                 facebookAppID: configuration.facebookAppID, device: device)
        body.connect = true
        return try await signIn(path: "/v1/token", body: try JSONEncoder().encode(body), authenticated: true)
    }

    private func signIn(_ body: SignInRequest) async throws -> SignInResult {
        try await signIn(path: "/v1/token", body: try JSONEncoder().encode(body), authenticated: false)
    }

    /// Posts a sign-in, with device attestation (``DeviceAttestor``) when the session has an attestor. When the API
    /// doesn't know the App Attest key (a restored backup), the attestor makes a new one and the sign-in is tried once
    /// more. A refused device throws ``AudienceKitError/Code/deviceNotTrusted``.
    func signIn(path: String, body: Data, authenticated: Bool) async throws -> SignInResult {
        var (data, response) = try await postSignIn(path: path, body: body, authenticated: authenticated)
        if response.statusCode == 403, RESTErrorBody.decode(data)?.reason == RESTErrorBody.attestationKeyUnknown,
           let attestor = deviceAttestor
        {
            await attestor.forgetKey()
            (data, response) = try await postSignIn(path: path, body: body, authenticated: authenticated)
        }

        switch response.statusCode {
        case 200 ..< 300:
            break
        case 403 where RESTErrorBody.deviceRefusals.contains(RESTErrorBody.decode(data)?.reason ?? ""):
            throw AudienceKitError.deviceNotTrusted(message: RESTErrorBody.decode(data)?.message)
        case 401:
            throw AudienceKitError.signInRejected
        case 400 where RESTErrorBody.decode(data)?.error != RESTErrorBody.unsupportedAPIVersion:
            let fault = RESTErrorBody.decode(data)
            throw AudienceKitError.signInFailed(message: fault?.message ?? fault?.fault?.message)
        default:
            throw Self.error(forStatus: response.statusCode, data: data)
        }

        let credential = try Self.decode(Credential.self, from: data)
        try store(credential)
        return SignInResult(credential: credential)
    }

    private func postSignIn(path: String, body: Data, authenticated: Bool) async throws -> (Data, HTTPURLResponse) {
        let request = APIRequest(method: "POST", path: path, body: await attested(body), authenticated: authenticated)
        return try await perform(request)
    }

    /// Makes `credential` the session: one minted outside the SDK, such as a venue device's, one the platform
    /// console handed over, or one the app refreshed itself. From now on GraphQL goes to the API instance the
    /// credential's `endpoint` names, for its `audienceId`. Yields ``SessionEvent/signedIn``.
    public func adopt(credential: Credential) throws {
        try store(credential)
    }

    /// Moves the session to another audience and returns its credential, which is stored and in use when this
    /// returns: `POST /v1/admin/choices { "audience_id": … }`, which swaps the session for one bound to that audience.
    /// The API allows it for sessions signed in on the platform console (no ``AudienceKitConfiguration/host``, the
    /// platform Facebook app); anyone else gets ``AudienceKitError/forbidden``. GraphQL then goes to the endpoint
    /// the new credential names.
    @discardableResult
    public func switchAudience(to audienceID: String) async throws -> Credential {
        let body = try JSONEncoder().encode(["audience_id": audienceID])
        let data = try await data(for: APIRequest(method: "POST", path: "/v1/admin/choices", body: body))
        let credential = try Self.decode(Credential.self, from: data)
        try store(credential)
        return credential
    }

    // MARK: - Refresh

    static let refreshPath = "/v1/token/refresh"
    /// Refresh once the token has this long left, or has run out (the API still trades an expired one for 30 days).
    /// Shorter than the shortest session the API issues (30 days for staff, 90 for members): at 30 days a staff
    /// token was due the moment it was issued, so every session refreshed on its first call and then hourly, about
    /// 46 refreshes a minute across the apps in November 2026.
    static let refreshWindow: TimeInterval = 7 * 24 * 60 * 60
    /// How long to wait after a refresh that didn't work (offline, say) before trying again.
    static let refreshRetryInterval: TimeInterval = 60 * 60
    private var refreshAttemptedAt: Date?

    /// Trades the session token for a new one with a later ``Credential/expiresAt`` (`POST /v1/token/refresh`) and
    /// stores it. The session and the person stay the same, so no ``SessionEvent`` is sent. The SDK does this by
    /// itself before a call when the token is within 7 days of expiring, so apps rarely need to. A 401 means the
    /// session ended, like any other call.
    @discardableResult
    public func refreshSession() async throws -> Credential {
        guard let current = try? credentialStore.load() else { throw AudienceKitError.notSignedIn }
        let data = try await data(for: APIRequest(method: "POST", path: Self.refreshPath),
                                  baseURL: configuration.apiBase(for: current))
        let credential = try Self.decode(Credential.self, from: data)
        do {
            try credentialStore.save(credential)
        } catch {
            throw AudienceKitError.storage(String(describing: error))
        }
        return credential
    }

    /// Whether `credential` should be refreshed before it is used: it expires (older servers' sessions don't), it
    /// isn't a venue device's (those end with their grant), it is inside the refresh window, and a refresh hasn't
    /// just been tried.
    private func refreshIsDue(for credential: Credential, now: Date = Date()) -> Bool {
        guard let expiresAt = credential.expiresAt, credential.venueDeviceId == nil else { return false }
        guard expiresAt.timeIntervalSince(now) < Self.refreshWindow else { return false }
        if let attempted = refreshAttemptedAt, now.timeIntervalSince(attempted) < Self.refreshRetryInterval {
            return false
        }
        return true
    }

    /// Saves a credential as the session and announces it.
    private func store(_ credential: Credential) throws {
        do {
            try credentialStore.save(credential)
        } catch {
            throw AudienceKitError.storage(String(describing: error))
        }
        resolvedAudienceID = nil
        schemaFieldCache = [:]
        events.yield(.signedIn)
    }

    /// Ends the session: forgets the credential on this device, yields ``SessionEvent/signedOut``, then revokes the
    /// token with `DELETE /v1/token` so it stops working everywhere. The device is signed out even when that call
    /// fails; the error says the token may still be alive on the server (offline, say), and a 401 or 404 (the
    /// session was already gone) is not an error. (The Facebook session belongs to the app; log out of it too.)
    public func signOut() async throws {
        let credential = try? credentialStore.load()
        try? credentialStore.delete()
        resolvedAudienceID = nil
        schemaFieldCache = [:]
        cache?.removeAll()
        events.yield(.signedOut)

        guard let credential else { return }
        let (data, response) = try await perform(APIRequest(method: "DELETE", path: "/v1/token"),
                                                 token: credential.token)
        switch response.statusCode {
        case 200 ..< 300, 401, 404:
            return
        default:
            throw Self.error(forStatus: response.statusCode, data: data)
        }
    }

    /// Deletes the signed-in person's account for good (App Store guideline 5.1.1(v), Google Play's account deletion
    /// rule): `deleteAccount(input: { confirm: true })`. The API erases their data and signs them out everywhere, so
    /// this forgets the credential on this device too and yields ``SessionEvent/signedOut``. It can't be undone: ask
    /// first (`AudienceKitUI`'s `DeleteAccountButton` does). Returns whether the account is gone; when the API says
    /// it isn't, or the call fails, the person stays signed in. (The Facebook session belongs to the app.)
    @discardableResult
    public func deleteAccount() async throws -> Bool {
        struct Response: Decodable, Sendable {
            struct Payload: Decodable, Sendable { let deleted: Bool }
            let deleteAccount: Payload?
        }
        let response = try await graphQL(
            "mutation DeleteAccount($confirm: Boolean!) { deleteAccount(input: { confirm: $confirm }) { deleted } }",
            variables: ["confirm": .bool(true)], operationName: "DeleteAccount", as: Response.self)
        guard response.deleteAccount?.deleted == true else { return false }

        try? credentialStore.delete()
        resolvedAudienceID = nil
        schemaFieldCache = [:]
        cache?.removeAll()
        events.yield(.signedOut)
        return true
    }

    // MARK: - Branding

    /// The audience's public branding for ``AudienceKitConfiguration/host`` (or `host`). No sign-in needed.
    ///
    /// Pass `app` (a bundle ID) to have it carry that app's release config too, as ``Branding/appRelease``.
    public func branding(host: String? = nil, app: String? = nil) async throws -> Branding {
        guard let host = host ?? configuration.host else {
            throw AudienceKitError.missingConfiguration("branding needs a host")
        }

        var queryItems = [URLQueryItem(name: "host", value: host)]
        if let app, !app.isEmpty { queryItems.append(URLQueryItem(name: "app", value: app)) }
        let request = APIRequest(path: "/v1/branding", queryItems: queryItems, authenticated: false)
        let (data, response) = try await perform(request)
        guard (200 ..< 300).contains(response.statusCode) else {
            throw Self.error(forStatus: response.statusCode, data: data)
        }

        return try Self.decode(Branding.self, from: data)
    }

    // MARK: - Guest (the general app)

    /// Signs in as the general app's (Tonight's) shared guest, with no account, and stores the session:
    /// `POST /v1/token/guest`. Only the general app's ``AudienceKitConfiguration/host`` takes guests; any other
    /// throws ``AudienceKitError/forbidden``.
    ///
    /// A guest reads like a member at the venue they're at (lineup, posts, chat) and changes nothing: every mutation
    /// but `reportLocation` throws an error whose ``AudienceKitError/isSignInRequired`` is true, so offer sign-in
    /// then. Outside every venue, report ``GuestSignIn/demo``'s point to show the demo room. Signing in for real
    /// replaces the guest session.
    @discardableResult
    public func signInAsGuest(device: DeviceDescription) async throws -> GuestSignIn {
        let body = try JSONEncoder().encode(GuestSignInRequest(host: configuration.host, device: device))
        let (data, response) = try await perform(APIRequest(method: "POST", path: "/v1/token/guest", body: body,
                                                            authenticated: false))
        guard (200 ..< 300).contains(response.statusCode) else {
            throw Self.error(forStatus: response.statusCode, data: data)
        }

        let credential = try Self.decode(Credential.self, from: data)
        try store(credential)
        let reply = try Self.decode(GuestSignInReply.self, from: data)
        return GuestSignIn(credential: credential, demo: reply.demo)
    }

    /// What a scanned QR code names and where to open it: `GET /v1/public/codes?url=`. Needs no session. Throws
    /// ``AudienceKitError/notFound`` when the text isn't a link to a venue, event or safety poster.
    public func scannedCode(_ text: String) async throws -> ScannedCode {
        let request = APIRequest(path: "/v1/public/codes", queryItems: [URLQueryItem(name: "url", value: text)],
                                 authenticated: false)
        let (data, response) = try await perform(request)
        guard (200 ..< 300).contains(response.statusCode) else {
            throw Self.error(forStatus: response.statusCode, data: data)
        }

        return try Self.decode(ScannedCode.self, from: data)
    }

    // MARK: - Device attestation notice

    /// The warning to show on the login screen when this device can't attest, or nil when it can or the audience
    /// doesn't check. Call it when the login screen appears, before anyone taps a sign-in button, and show
    /// ``DeviceAttestationNotice/message``; when ``DeviceAttestationNotice/blocksSignIn`` is true the sign-in will be
    /// refused, so say so instead of letting it fail.
    ///
    /// The device's side comes from the session's ``deviceAttestor`` (none at all counts as unable); the audience's
    /// from `GET /v1/token/methods`. When the API can't be reached or is too old to say, a device that can't attest
    /// still gets a notice that doesn't claim sign-in is blocked.
    public func deviceAttestationNotice(host: String? = nil) async -> DeviceAttestationNotice? {
        let reason: String?
        if let deviceAttestor { reason = await deviceAttestor.unsupportedReason() } else { reason = "no_attestor" }
        guard let reason else { return nil }

        var queryItems: [URLQueryItem] = []
        if let host = host ?? configuration.host { queryItems.append(URLQueryItem(name: "host", value: host)) }
        let request = APIRequest(path: "/v1/token/methods", queryItems: queryItems, authenticated: false)
        guard let (data, response) = try? await perform(request), (200 ..< 300).contains(response.statusCode),
              let policy = try? Self.decode(DeviceAttestationPolicy.self, from: data).deviceAttestation
        else { return DeviceAttestationNotice(reason: reason, blocksSignIn: false) }

        guard policy.mode != "off" else { return nil }
        return DeviceAttestationNotice(reason: reason, blocksSignIn: policy.required ?? (policy.mode == "enforce"),
                                       message: policy.warning)
    }

    // MARK: - Audience

    /// The audience this client queries: the stored credential's `audienceId`, else the configured ID, else the
    /// audience that owns the configured host.
    public func audienceID() async throws -> String {
        if let id = (try? credentialStore.load())?.audienceId { return id }
        if let id = configuration.audienceID ?? resolvedAudienceID { return id }

        guard configuration.host != nil else {
            throw AudienceKitError.missingConfiguration("set an audienceID or a host")
        }

        let id = try await branding().audience.id
        resolvedAudienceID = id
        return id
    }

    // MARK: - GraphQL

    /// Runs a GraphQL operation against the audience's endpoint and decodes its `data`.
    ///
    /// The request goes to the API instance the stored credential's `endpoint` names (the configured base URL
    /// before sign-in), at the audience's endpoint path: `endpoint` is the consumer view the apps use
    /// (packages for other views, such as StaffKit, pass their own). Throws ``AudienceKitError/graphQL(_:)`` when the
    /// response carries errors, even alongside data. Pass a `decoder` to decode into the app's own models with its
    /// own strategies; the default, ``Foundation/JSONDecoder/audienceKit``, reads ISO 8601 dates.
    ///
    /// With a ``cache``, `cachePolicy` (the session's ``defaultCachePolicy`` when nil) decides whether a failure is
    /// answered with the last good response instead; ``graphQLResult(_:variables:operationName:endpoint:as:decoder:cachePolicy:cacheKey:)``
    /// says which one you got. `cacheKey` keeps the answer under a name of your own instead of the document and its
    /// variables: use it when a variable changes on every call (a position) but the last answer is still a fair
    /// stand-in, and to keep a mutation's answer (only mutations with a `cacheKey` are kept).
    public func graphQL<Response: Decodable & Sendable>(
        _ query: String,
        variables: [String: GraphQLValue]? = nil,
        operationName: String? = nil,
        endpoint: GraphQLEndpoint = .consumer,
        as type: Response.Type = Response.self,
        decoder: JSONDecoder = .audienceKit,
        cachePolicy: GraphQLCachePolicy? = nil,
        cacheKey: String? = nil
    ) async throws -> Response {
        try await graphQLResult(query, variables: variables, operationName: operationName, endpoint: endpoint,
                                as: type, decoder: decoder, cachePolicy: cachePolicy, cacheKey: cacheKey).value
    }

    /// ``graphQL(_:variables:operationName:endpoint:as:decoder:cachePolicy:cacheKey:)``, saying whether the answer
    /// came from the API or the cache, when it was fetched, and why the API couldn't answer when it didn't.
    public func graphQLResult<Response: Decodable & Sendable>(
        _ query: String,
        variables: [String: GraphQLValue]? = nil,
        operationName: String? = nil,
        endpoint: GraphQLEndpoint = .consumer,
        as type: Response.Type = Response.self,
        decoder: JSONDecoder = .audienceKit,
        cachePolicy: GraphQLCachePolicy? = nil,
        cacheKey: String? = nil
    ) async throws -> GraphQLResult<Response> {
        let operation = GraphQLOperationEvent.describe(query: query, operationName: operationName)
        let policy = cache == nil ? .networkOnly : (cachePolicy ?? defaultCachePolicy)
        let keep = policy != .networkOnly && (operation.type == "query" || cacheKey != nil)
        var key: String?
        if keep {
            key = try? await self.cacheKey(for: query, variables: variables, endpoint: endpoint, cacheKey: cacheKey)
        }

        if let key, case let .cacheFirst(freshFor, _) = policy,
           let kept: GraphQLResult<Response> = keptAnswer(for: key, maxAge: freshFor, decoder: decoder) {
            return kept
        }

        let started = ContinuousClock.now
        do {
            let (result, body): (Response, Data) = try await performGraphQL(
                query, variables: variables, operationName: operationName, operation: operation, endpoint: endpoint,
                decoder: decoder)
            record(operation, endpoint: endpoint, since: started)
            let now = Date()
            if let key { cache?.store(GraphQLCacheEntry(key: key, body: body, storedAt: now)) }
            return GraphQLResult(value: result, source: .network, fetchedAt: now)
        } catch {
            record(operation, endpoint: endpoint, since: started, error: error)
            if let key, let maxAge = policy.maxAge, let failure = error as? AudienceKitError,
               failure.allowsCachedAnswer,
               let kept: GraphQLResult<Response> = keptAnswer(for: key, maxAge: maxAge, decoder: decoder,
                                                               error: failure) {
                return kept
            }
            throw error
        }
    }

    /// The last good answer kept for this operation, without asking the API: for a screen to show something at once
    /// while it refreshes. Nil without a ``cache``, or when nothing younger than `maxAge` is kept.
    public func cachedGraphQL<Response: Decodable & Sendable>(
        _ query: String,
        variables: [String: GraphQLValue]? = nil,
        endpoint: GraphQLEndpoint = .consumer,
        as type: Response.Type = Response.self,
        decoder: JSONDecoder = .audienceKit,
        maxAge: TimeInterval = GraphQLCachePolicy.defaultMaxAge,
        cacheKey: String? = nil
    ) async -> GraphQLResult<Response>? {
        guard cache != nil,
              let key = try? await self.cacheKey(for: query, variables: variables, endpoint: endpoint,
                                                 cacheKey: cacheKey)
        else { return nil }
        return keptAnswer(for: key, maxAge: maxAge, decoder: decoder)
    }

    private func cacheKey(for query: String, variables: [String: GraphQLValue]?, endpoint: GraphQLEndpoint,
                          cacheKey: String?) async throws -> String {
        let credential = try? credentialStore.load()
        let audienceID = endpoint.isAudienceless ? nil : try await audienceID()
        return GraphQLCacheKey.make(apiBase: configuration.apiBase(for: credential), audienceID: audienceID,
                                    userID: credential?.userId, endpointPath: endpoint.path(audienceID: audienceID),
                                    query: query, variables: variables, cacheKey: cacheKey)
    }

    private func keptAnswer<Response: Decodable & Sendable>(
        for key: String, maxAge: TimeInterval, decoder: JSONDecoder, error: AudienceKitError? = nil
    ) -> GraphQLResult<Response>? {
        guard let entry = cache?.entry(for: key), Date().timeIntervalSince(entry.storedAt) <= maxAge,
              let envelope = try? decoder.decode(GraphQLResponse<Response>.self, from: entry.body),
              let value = envelope.data
        else { return nil }
        return GraphQLResult(value: value, source: .cache, fetchedAt: entry.storedAt, error: error)
    }

    private func performGraphQL<Response: Decodable & Sendable>(
        _ query: String, variables: [String: GraphQLValue]?, operationName: String?,
        operation: (type: String, name: String?), endpoint: GraphQLEndpoint, decoder: JSONDecoder
    ) async throws -> (Response, Data) {
        let credential = try? credentialStore.load()
        let audienceID = endpoint.isAudienceless ? nil : try await audienceID()
        let body = try JSONEncoder().encode(
            GraphQLRequest(query: query, variables: variables, operationName: operationName)
        )
        // Apollo's operation headers, which New Relic's mobile agents record with each network request.
        var headers = ["X-APOLLO-OPERATION-TYPE": operation.type]
        if let name = operation.name { headers["X-APOLLO-OPERATION-NAME"] = name }
        let request = APIRequest(method: "POST", path: endpoint.path(audienceID: audienceID), body: body,
                                 headers: headers)

        let data = try await data(for: request, baseURL: configuration.apiBase(for: credential))
        // Errors first: a refused mutation comes back as `{"errors":[…],"data":{"field":null}}`, which the caller's
        // types usually can't hold, so decoding `data` first would hide the refusal.
        let errors = try Self.decode(GraphQLErrors.self, from: data, decoder: decoder).errors
        if let errors, !errors.isEmpty { throw AudienceKitError.graphQL(errors) }
        let envelope = try Self.decode(GraphQLResponse<Response>.self, from: data, decoder: decoder)
        guard let result = envelope.data else { throw AudienceKitError.decoding("The response had no data.") }
        return (result, data)
    }

    private func record(_ operation: (type: String, name: String?), endpoint: GraphQLEndpoint,
                        since started: ContinuousClock.Instant, error: (any Error)? = nil) {
        monitor?.record(GraphQLOperationEvent(kind: .completed, name: operation.name, type: operation.type,
                                              transport: .http, endpoint: endpoint,
                                              duration: ContinuousClock.now - started,
                                              error: error.map { String(describing: $0) }))
    }

    // MARK: - Schema

    /// The fields each of `types` has in the audience's schema (GraphQL introspection, `__type(name:) { fields }`),
    /// by type name; a type the schema doesn't have is left out. The API leaves a module's fields out of an audience
    /// that hasn't installed it, and asking for one fails the whole operation, so the SDK builds its documents from
    /// what this returns. Cached for the session (until sign-in or sign-out), so each type is asked about once.
    public func schemaFields(of types: [String], endpoint: GraphQLEndpoint = .consumer) async throws
        -> [String: Set<String>]
    {
        let prefix = "\(endpoint.isAudienceless ? "-" : try await audienceID())|\(endpoint.rawValue)|"
        let missing = Array(Set(types.filter { schemaFieldCache[prefix + $0] == nil })).sorted()
        if !missing.isEmpty {
            let selections = missing.enumerated().map { index, name in
                "t\(index): __type(name: \"\(name)\") { fields(includeDeprecated: true) { name } }"
            }
            let result = try await graphQL("query SchemaFields { \(selections.joined(separator: " ")) }",
                                           operationName: "SchemaFields", endpoint: endpoint,
                                           as: [String: SchemaTypeFields?].self)
            for (index, name) in missing.enumerated() {
                schemaFieldCache[prefix + name] = Set((result["t\(index)"] ?? nil)?.fields?.map(\.name) ?? [])
            }
        }
        return Dictionary(uniqueKeysWithValues: types.compactMap { type in
            schemaFieldCache[prefix + type].flatMap { $0.isEmpty ? nil : (type, $0) }
        })
    }

    /// ``schemaFields(of:endpoint:)``'s answer when the session already has it for every one of `types`, without
    /// asking the API; nil otherwise.
    public func cachedSchemaFields(of types: [String], endpoint: GraphQLEndpoint = .consumer) async
        -> [String: Set<String>]?
    {
        let scope = endpoint.isAudienceless ? "-" : try? await audienceID()
        guard let scope else { return nil }
        let prefix = "\(scope)|\(endpoint.rawValue)|"
        guard types.allSatisfy({ schemaFieldCache[prefix + $0] != nil }) else { return nil }
        return Dictionary(uniqueKeysWithValues: types.compactMap { type in
            schemaFieldCache[prefix + type].flatMap { $0.isEmpty ? nil : (type, $0) }
        })
    }

    // MARK: - Realtime

    /// A cable for this session's GraphQL subscriptions (``AudienceCable``): keep one for the app. Its socket opens
    /// on the API instance the stored credential names (the configured base URL before sign-in, or `url` when
    /// given), signed with the credential's token and the same headers as every call, and read again whenever it
    /// reconnects, so a new sign-in is picked up. A connection the server refuses as `unauthorized` ends the
    /// session the way an HTTP 401 does (``sessionRejected(token:)``). `endpoint` is the view its operations run in.
    public nonisolated func makeCable(endpoint: GraphQLEndpoint = .consumer, url: URL? = nil,
                                      session: URLSession = .shared, silenceLimit: Duration = .seconds(12))
        -> AudienceCable
    {
        let store = credentialStore
        return AudienceCable(configuration: configuration, endpoint: endpoint, url: url, session: session,
                             silenceLimit: silenceLimit, monitor: monitor, credential: { try? store.load() },
                             unauthorized: { [weak self] token in
                                 Task { await self?.sessionRejected(token: token) }
                             })
    }

    // MARK: - REST

    /// Sends a request to a REST endpoint and returns the body of a successful response.
    public func data(for request: APIRequest) async throws -> Data {
        try await data(for: request, baseURL: configuration.baseURL)
    }

    private func data(for request: APIRequest, baseURL: URL) async throws -> Data {
        var token: String?
        if request.authenticated {
            guard var stored = try? credentialStore.load() else { throw AudienceKitError.notSignedIn }
            if request.path != Self.refreshPath, refreshIsDue(for: stored) {
                refreshAttemptedAt = Date()
                if let fresh = try? await refreshSession() { stored = fresh }
            }
            token = stored.token
        }

        let (data, response) = try await perform(request, token: token, baseURL: baseURL)

        switch response.statusCode {
        case 200 ..< 300:
            return data
        case 401 where token != nil:
            sessionRejected(token: token)
            throw AudienceKitError.unauthorized
        default:
            throw Self.error(forStatus: response.statusCode, data: data)
        }
    }

    /// Resolves a URL the API sent (absolute, or a path relative to the base URL).
    public nonisolated func url(for string: String?) -> URL? {
        guard let string, !string.isEmpty else { return nil }
        return URL(string: string, relativeTo: configuration.baseURL)?.absoluteURL
    }

    /// Ends the session because the API refused `token`, for connections the SDK doesn't make itself: an Action Cable
    /// socket the server closed with `"reason": "unauthorized"`, or a Server-Sent Events stream answered with HTTP 401.
    /// (A 403 or a rejected channel subscription refuses that one thing, not the session; don't call this for them.)
    ///
    /// Forgets the credential and yields ``SessionEvent/sessionEnded``, once: when the store no longer holds `token`
    /// (the session already ended, or the person has signed in again since) it does nothing and returns false.
    @discardableResult
    public func sessionRejected(token: String?) -> Bool {
        guard let token, let stored = try? credentialStore.load(), stored.token == token else { return false }
        try? credentialStore.delete()
        resolvedAudienceID = nil
        events.yield(.sessionEnded)
        return true
    }

    // MARK: - Private

    /// Sends `request` to `baseURL` (the configured one by default), with `token` when it's authenticated (by
    /// default the stored one).
    func perform(_ request: APIRequest, token: String? = nil, baseURL: URL? = nil) async throws
        -> (Data, HTTPURLResponse)
    {
        let urlRequest = try makeURLRequest(request, token: token, baseURL: baseURL ?? configuration.baseURL)
        try await waitForPacer()

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.audienceKitData(for: urlRequest)
        } catch let error as URLError {
            throw AudienceKitError.network(error)
        }

        guard let http = response as? HTTPURLResponse else {
            throw AudienceKitError.decoding("The response wasn't HTTP.")
        }
        pacer.observe(status: http.statusCode, retryAfter: http.value(forHTTPHeaderField: "Retry-After"))
        return (data, http)
    }

    /// Waits for the pacer to let a request out, or fails it at once while the API has asked this session to wait.
    private func waitForPacer() async throws {
        while true {
            switch pacer.admit() {
            case .send:
                return
            case .wait(let seconds):
                try await Task.sleep(nanoseconds: UInt64(max(seconds, 0.01) * 1_000_000_000))
            case .paused(let retryAfter):
                let seconds = Int(retryAfter.rounded(.up))
                throw AudienceKitError.http(status: 429, code: AudienceKitError.Code.rateLimited,
                                            message: "The server asked this app to slow down. Trying again in \(seconds)s.")
            }
        }
    }

    /// When the API has asked this session to wait until, if it still has (a 429, or a 503 with a `Retry-After`).
    public func pausedUntil() -> Date? {
        pacer.pausedUntil()
    }

    private func makeURLRequest(_ request: APIRequest, token: String?, baseURL: URL) throws -> URLRequest {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw AudienceKitError.missingConfiguration("the base URL is invalid")
        }

        let basePath = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        components.path = basePath + (request.path.hasPrefix("/") ? request.path : "/" + request.path)
        components.queryItems = request.queryItems.isEmpty ? nil : request.queryItems

        guard let url = components.url else {
            throw AudienceKitError.missingConfiguration("couldn't build a URL for \(request.path)")
        }

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = request.method
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        let bearer = request.authenticated ? token ?? (try? credentialStore.load())?.token : nil
        urlRequest.setAudienceKitHeaders(environment: configuration.environment, token: bearer)
        for (name, value) in request.headers { urlRequest.setValue(value, forHTTPHeaderField: name) }

        if let body = request.body {
            urlRequest.httpBody = body
            urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        return urlRequest
    }

    /// The error for an unsuccessful REST status, reading the API's `{ "error": "<code>", "message": "…" }` body
    /// when it sent one.
    private static func error(forStatus status: Int, data: Data = Data()) -> AudienceKitError {
        let body = RESTErrorBody.decode(data)
        let message = body?.message ?? body?.fault?.message

        switch status {
        case 401:
            return .unauthorized
        case 403:
            guard let message else { return .forbidden }
            return AudienceKitError(code: AudienceKitError.Code.forbidden, message: message, status: 403)
        case 404:
            guard let message else { return .notFound }
            return AudienceKitError(code: AudienceKitError.Code.notFound, message: message, status: 404)
        case 400 where body?.error == RESTErrorBody.unsupportedAPIVersion:
            // The API no longer speaks this SDK's contract version; `supported` lists the ones it does.
            var text = message ?? "This version of the app is out of date. Update it to keep going."
            if let supported = body?.supported, !supported.isEmpty {
                text += " (API versions served: \(supported.joined(separator: ", ")).)"
            }
            return AudienceKitError(code: AudienceKitError.Code.unsupportedAPIVersion, message: text, status: 400)
        case 426:
            // Upgrade Required: the API no longer serves this SDK version.
            return .updateRequired(minimumSDKVersion: body?.minimumSDKVersion ?? "", message: message)
        default:
            let codes: [Int: String] = [
                400: AudienceKitError.Code.invalid, 409: AudienceKitError.Code.conflict,
                422: AudienceKitError.Code.invalid, 429: AudienceKitError.Code.rateLimited,
            ]
            var code = body?.error?.uppercased() ?? codes[status]
            if code == nil, status >= 500 { code = AudienceKitError.Code.internalError }
            return .http(status: status, code: code, message: message)
        }
    }

    private static func decode<T: Decodable>(
        _ type: T.Type,
        from data: Data,
        decoder: JSONDecoder = .audienceKit
    ) throws -> T {
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw AudienceKitError.decoding(String(describing: error))
        }
    }
}

// MARK: - Session events

/// Fans ``SessionEvent``s out to every subscriber: each ``stream()`` is its own `AsyncStream`, fed from its
/// subscription on until it is cancelled or the broadcaster finishes.
final class SessionEventBroadcaster: @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [UUID: AsyncStream<SessionEvent>.Continuation] = [:]
    private var finished = false

    func stream() -> AsyncStream<SessionEvent> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<SessionEvent>.makeStream()

        let alreadyFinished = lock.withLock { () -> Bool in
            if finished { return true }
            continuations[id] = continuation
            return false
        }
        if alreadyFinished {
            continuation.finish()
            return stream
        }

        continuation.onTermination = { [weak self] _ in
            self?.remove(id)
        }
        return stream
    }

    func yield(_ event: SessionEvent) {
        let subscribers = lock.withLock { Array(continuations.values) }
        for continuation in subscribers {
            continuation.yield(event)
        }
    }

    func finish() {
        let subscribers = lock.withLock { () -> [AsyncStream<SessionEvent>.Continuation] in
            finished = true
            let all = Array(continuations.values)
            continuations.removeAll()
            return all
        }
        for continuation in subscribers {
            continuation.finish()
        }
    }

    private func remove(_ id: UUID) {
        lock.withLock { _ = continuations.removeValue(forKey: id) }
    }
}

// MARK: - Wire types

struct SignInRequest: Encodable {
    var facebookToken: String?
    var code: String?
    var redirectURI: String?
    var host: String?
    var facebookAppID: String?
    var device: DeviceDescription
    /// Connect Facebook to the signed-in account rather than sign in as the Facebook profile's.
    var connect: Bool?

    init(facebookToken: String? = nil, code: String? = nil, redirectURI: String? = nil, host: String?,
         facebookAppID: String?, device: DeviceDescription)
    {
        self.facebookToken = facebookToken
        self.code = code
        self.redirectURI = redirectURI
        self.host = host
        self.facebookAppID = facebookAppID
        self.device = device
    }

    enum CodingKeys: String, CodingKey {
        case facebookToken = "facebook_token"
        case code
        case redirectURI = "redirect_uri"
        case host
        case facebookAppID = "facebook_app_id"
        case device
        case connect
    }
}

struct GuestSignInRequest: Encodable {
    var host: String?
    var device: DeviceDescription
}

struct GuestSignInReply: Decodable {
    var demo: GuestDemo?
}

struct AppleSignInRequest: Encodable {
    var identityToken: String
    var firstName: String?
    var lastName: String?
    var host: String?
    var device: DeviceDescription

    enum CodingKeys: String, CodingKey {
        case identityToken = "identity_token"
        case firstName = "first_name"
        case lastName = "last_name"
        case host
        case device
    }
}

/// The body of an unsuccessful REST response: `{ "error": "<code>", "message": "…" }`, plus what some carry: a
/// 400's `supported` API versions, a 426's `minimum_sdk_version`, and the sign-in fault envelope
/// `{ "fault": { "message": "…" } }`.
struct RESTErrorBody: Decodable {
    static let unsupportedAPIVersion = "unsupported_api_version"
    /// A 403's `reason` when the audience enforces device attestation and this sign-in didn't pass it.
    static let deviceNotTrusted = "device_not_trusted"
    /// A 403's `reason` when the API doesn't know the App Attest key: make a new one and try again.
    static let attestationKeyUnknown = "attestation_key_unknown"
    static let deviceRefusals: Set<String> = [deviceNotTrusted, attestationKeyUnknown]

    struct Fault: Decodable {
        var message: String?
    }

    var error: String?
    var message: String?
    /// A 403's machine-readable word (`banned`, `device_not_trusted`…).
    var reason: String?
    var fault: Fault?
    var supported: [String]?
    var minimumSDKVersion: String?

    enum CodingKeys: String, CodingKey {
        case error, message, reason, fault, supported
        case minimumSDKVersion = "minimum_sdk_version"
    }

    static func decode(_ data: Data) -> RESTErrorBody? {
        try? JSONDecoder().decode(RESTErrorBody.self, from: data)
    }
}

struct GraphQLRequest: Encodable {
    var query: String
    var variables: [String: GraphQLValue]?
    var operationName: String?
}

struct GraphQLResponse<Payload: Decodable>: Decodable {
    var data: Payload?
    var errors: [GraphQLError]?
}

/// A GraphQL response's `errors` alone, read before its `data`.
struct GraphQLErrors: Decodable {
    var errors: [GraphQLError]?
}

extension URLRequest {
    /// Dresses a request the way every call to the API is dressed, the cable's handshake included: which SDK is
    /// calling (`X-AudienceKit-Client`), the contract version it speaks (`X-AudienceKit-API-Version`), the build's
    /// environment when it isn't production (`X-AudienceKit-Environment`), and the session as
    /// `Authorization: Bearer <token>` when there is one. For a connection the SDK doesn't make itself (a
    /// Server-Sent Events stream, say), pass ``AudienceSession/sessionToken()``.
    public mutating func setAudienceKitHeaders(environment: AudienceKitEnvironment = .production, token: String?) {
        setValue("AudienceKit-Swift/\(AudienceKitSDK.version)", forHTTPHeaderField: "X-AudienceKit-Client")
        setValue(AudienceKitSDK.apiVersion, forHTTPHeaderField: AudienceKitSDK.apiVersionHeaderName)
        if environment != .production {
            setValue(environment.rawValue, forHTTPHeaderField: AudienceKitEnvironment.headerName)
        }
        if let token {
            setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
    }
}

extension URLSession {
    /// `data(for:)` via a data task, so the same code runs on Linux's Foundation.
    func audienceKitData(for request: URLRequest) async throws -> (Data, URLResponse) {
        let box = TaskBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = dataTask(with: request) { data, response, error in
                    if let error {
                        continuation.resume(throwing: error as? URLError ?? URLError(.unknown))
                    } else if let response {
                        continuation.resume(returning: (data ?? Data(), response))
                    } else {
                        continuation.resume(throwing: URLError(.badServerResponse))
                    }
                }
                box.set(task)
                task.resume()
            }
        } onCancel: {
            box.cancel()
        }
    }
}

private final class TaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionDataTask?
    private var cancelled = false

    func set(_ task: URLSessionDataTask) {
        let cancelNow = lock.withLock {
            self.task = task
            return cancelled
        }
        if cancelNow { task.cancel() }
    }

    func cancel() {
        let task = lock.withLock {
            cancelled = true
            return self.task
        }
        task?.cancel()
    }
}

/// One type's fields, as `__type(name:) { fields { name } }` answers (``AudienceSession/schemaFields(of:endpoint:)``).
struct SchemaTypeFields: Decodable, Sendable {
    struct Field: Decodable, Sendable { var name: String }
    var fields: [Field]?
}
