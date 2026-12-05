import Foundation
import AudienceCore
import StaffKitCore

/// One of a listing's social accounts on a network AudienceKit can post to (Facebook, Instagram, Bluesky, Mastodon, Threads): a social
/// link on the listing, with whether a token that may post as it is connected. Talent and venue managers link their
/// Facebook Page, and the Instagram professional account linked to that Page, from the apps (see the API's
/// doc/SOCIAL_PUBLISHING.md); the tokens never come back.
public struct LinkedSocialAccount: Decodable, Sendable, Identifiable, Hashable {
    public let id: String
    /// facebook, instagram, bluesky, mastodon or threads.
    public let provider: String
    /// The username, Bluesky handle or Mastodon name@server, without the leading @.
    public let handle: String
    /// The display name, as it was when connected.
    public let name: String?
    public let profileUrl: String?
    /// Whether it can be posted as.
    public let connected: Bool
    public let connectedAt: String?
    public let connectedByName: String?
    /// The network's reason the last post failed, such as a revoked token.
    public let lastError: String?

    public init(id: String, provider: String, handle: String, name: String? = nil, profileUrl: String? = nil,
                connected: Bool, connectedAt: String? = nil, connectedByName: String? = nil, lastError: String? = nil) {
        self.id = id
        self.provider = provider
        self.handle = handle
        self.name = name
        self.profileUrl = profileUrl
        self.connected = connected
        self.connectedAt = connectedAt
        self.connectedByName = connectedByName
        self.lastError = lastError
    }

    /// Whether posting as it should work now: connected, and its last post wasn't refused (a revoked or expired token
    /// shows as ``lastError``). The apps post through the API instead of opening the network's app while it is.
    public var isPostable: Bool { connected && (lastError ?? "").isEmpty }

    /// "@handle", or the name when there's no handle (a Facebook Page without a username shows its ID as handle).
    public var displayName: String {
        if provider == "facebook", let name, !name.isEmpty, handle.allSatisfy(\.isNumber) { return name }
        return handle.isEmpty ? (name ?? provider) : "@" + handle
    }
}

/// The networks a listing links for posting, and what each one's linked state is.
public struct LinkedSocialAccounts: Sendable, Hashable {
    public let accounts: [LinkedSocialAccount]
    public init(_ accounts: [LinkedSocialAccount]) { self.accounts = accounts }

    /// The connected account on a network, else the first one listed there.
    public func account(_ provider: String) -> LinkedSocialAccount? {
        let on = accounts.filter { $0.provider == provider }
        return on.first(where: \.connected) ?? on.first
    }
    public var facebook: LinkedSocialAccount? { account("facebook") }
    public var instagram: LinkedSocialAccount? { account("instagram") }
    public var bluesky: LinkedSocialAccount? { account("bluesky") }
    public var mastodon: LinkedSocialAccount? { account("mastodon") }
    public var threads: LinkedSocialAccount? { account("threads") }
    /// Whether any account is connected for posting: what Automatic posting needs before it can be bought.
    public var hasConnected: Bool { accounts.contains(where: \.connected) }
    public func isLinked(_ provider: String) -> Bool { account(provider)?.connected == true }
    /// The account on a network the apps can post as right now (``LinkedSocialAccount/isPostable``), if any.
    public func postable(_ provider: String) -> LinkedSocialAccount? {
        accounts.first { $0.provider == provider && $0.isPostable }
    }

    /// After linking Facebook: why Instagram didn't come with it, when it didn't. Through Facebook, Instagram connects
    /// only as the professional account linked to the Page; without a Page, link Instagram on its own
    /// (``SocialAccountsClient/linkInstagram(_:ticket:verifier:)``).
    public var instagramHint: String? {
        guard isLinked("facebook"), !isLinked("instagram") else { return nil }
        return "Your Facebook Page has no Instagram linked to it. Use Link Instagram to sign in to your Instagram professional (Business or Creator) account directly."
    }
}

/// A post sent to some of a listing's connected accounts (`createSocialPost`), and where it went: one delivery per
/// account, each scheduled, publishing, published (with its live address) or failed (with the network's reason).
public struct SocialPost: Decodable, Sendable, Identifiable, Hashable {
    public struct Delivery: Decodable, Sendable, Identifiable, Hashable {
        public let id: String
        /// facebook, instagram, bluesky, mastodon or threads.
        public let provider: String
        /// scheduled, publishing, published or failed.
        public let status: String
        public let remoteUrl: String?
        public let error: String?
        public let publishedAt: String?

        public init(id: String, provider: String, status: String, remoteUrl: String? = nil, error: String? = nil,
                    publishedAt: String? = nil) {
            self.id = id
            self.provider = provider
            self.status = status
            self.remoteUrl = remoteUrl
            self.error = error
            self.publishedAt = publishedAt
        }

        /// Whether the network has answered, either way.
        public var isFinished: Bool { status == "published" || status == "failed" || status == "canceled" }
    }

    public let id: String
    public let body: String
    /// draft, scheduled, publishing, published, partial (some accounts refused), failed or canceled.
    public let status: String
    public let publishedAt: String?
    public let deliveries: [Delivery]

    public init(id: String, body: String, status: String, publishedAt: String? = nil, deliveries: [Delivery]) {
        self.id = id
        self.body = body
        self.status = status
        self.publishedAt = publishedAt
        self.deliveries = deliveries
    }

    /// Whether every account has answered.
    public var isFinished: Bool { !deliveries.isEmpty && deliveries.allSatisfy(\.isFinished) }
}

/// Which networks the apps may offer to link for posting (and Automatic posting with them): the server's switch, so
/// linking can wait for Meta's App Review without an app build. `everyone` is for every build, App Store included;
/// `sandbox` is for builds in Apple's sandbox (TestFlight, App Review, Xcode) and includes `everyone`.
public struct SocialLinkAvailability: Sendable, Hashable {
    public let everyone: Set<String>
    public let sandbox: Set<String>
    public init(everyone: Set<String> = [], sandbox: Set<String> = []) {
        self.everyone = everyone
        self.sandbox = sandbox.union(everyone)
    }

    /// Nothing offered: a server without the switch, or one that couldn't be asked.
    public static let none = SocialLinkAvailability()

    /// The networks this install offers. An App Store install gets `everyone`; TestFlight, App Review, Xcode and an
    /// install StoreKit can't place get `sandbox`, so App Review is never locked out when StoreKit can't answer.
    public func providers(for source: InstallSource) -> Set<String> {
        source == .appStore ? everyone : sandbox
    }
}

/// Links and unlinks a listing's Facebook Page and Instagram account for posting as them, for Backstage (a person)
/// and Velvet (a venue). Linking signs in to Facebook with the platform's publishing Login for Business configuration
/// (``ManagementPlatform/facebookPublishLoginConfigurationID``) and hands the code to the API, which exchanges it with
/// the app's secret and keeps the Page token (`connectSocialFacebook`).
public struct SocialAccountsClient: Sendable {
    public enum Owner: Sendable, Hashable {
        case person(id: String)
        case venue(id: String)
        var id: String {
            switch self {
            case let .person(id), let .venue(id): id
            }
        }
    }

    public let session: AudienceManagementSession
    public init(session: AudienceManagementSession) { self.session = session }

    /// The server's switch for which networks to offer (`socialLinkProviders`, `socialLinkSandboxProviders`). A server
    /// without it, or one that fails, offers ``SocialLinkAvailability/none``.
    public func availability() async -> SocialLinkAvailability {
        struct Response: Decodable, Sendable {
            let socialLinkProviders: [String]
            let socialLinkSandboxProviders: [String]
        }
        do {
            let response = try await session.graphQL(
                "query StaffSocialLinkProviders { socialLinkProviders socialLinkSandboxProviders }", as: Response.self)
            return SocialLinkAvailability(everyone: Set(response.socialLinkProviders),
                                          sandbox: Set(response.socialLinkSandboxProviders))
        } catch {
            return .none
        }
    }

    /// The networks this install offers to link: ``availability()`` for ``InstallSource/current``.
    public func offeredProviders() async -> Set<String> {
        await availability().providers(for: InstallSource.current)
    }

    /// The listing's Facebook, Instagram and Bluesky accounts, linked or not. Empty for someone who doesn't manage it.
    public func accounts(of owner: Owner) async throws -> LinkedSocialAccounts {
        switch owner {
        case let .person(id):
            struct Person: Decodable, Sendable { let socialAccounts: [LinkedSocialAccount] }
            struct People: Decodable, Sendable { let person: Person? }
            struct Response: Decodable, Sendable { let people: People }
            let response = try await session.graphQL("""
                query StaffPersonSocialAccounts($id: ID!) {
                  people { person(id: $id) { socialAccounts { id provider handle name profileUrl connected connectedAt connectedByName lastError } } }
                }
                """, variables: ["id": .string(id)], as: Response.self)
            return LinkedSocialAccounts(response.people.person?.socialAccounts ?? [])
        case let .venue(id):
            struct Venue: Decodable, Sendable { let socialAccounts: [LinkedSocialAccount] }
            struct Venues: Decodable, Sendable { let venue: Venue? }
            struct Response: Decodable, Sendable { let venues: Venues }
            let response = try await session.graphQL("""
                query StaffVenueSocialAccounts($id: ID!) {
                  venues { venue(id: $id) { socialAccounts { id provider handle name profileUrl connected connectedAt connectedByName lastError } } }
                }
                """, variables: ["id": .string(id)], as: Response.self)
            return LinkedSocialAccounts(response.venues.venue?.socialAccounts ?? [])
        }
    }

    /// Links the listing's Facebook Page (its own Page by default, or `pageID`), and the Instagram account linked to
    /// it, with the code from signing in with the publishing configuration. The person must be able to create content
    /// on the Page. Returns its accounts after.
    public func linkFacebook(_ owner: Owner, code: String, redirectURI: String, facebookAppID: String,
                             pageID: String? = nil) async throws -> LinkedSocialAccounts {
        struct Payload: Decodable, Sendable { let accounts: [LinkedSocialAccount] }
        struct Response: Decodable, Sendable { let connectSocialFacebook: Payload? }
        var input: [String: GraphQLValue] = [
            "ownerId": .string(owner.id), "facebookCode": .string(code), "redirectUri": .string(redirectURI),
            "facebookAppId": .string(facebookAppID),
        ]
        if let pageID, !pageID.isEmpty { input["pageId"] = .string(pageID) }
        let response = try await session.graphQL("""
            mutation StaffConnectSocialFacebook($input: SocialFacebookConnectInput!) {
              connectSocialFacebook(input: $input) { accounts { id provider handle name profileUrl connected connectedAt connectedByName lastError } }
            }
            """, variables: ["input": .object(input)], as: Response.self)
        guard let payload = response.connectSocialFacebook else { throw AudienceKitError.decoding("The accounts were missing") }
        return LinkedSocialAccounts(payload.accounts)
    }

    /// Links an Instagram professional (Business or Creator) account with Instagram's own login, no Facebook Page
    /// needed: the ticket and verifier from ``InstagramSignIn`` run with `publish: true` (``InstagramOAuth/publish``).
    /// The API keeps a 60-day token that renews as it posts (`connectSocialInstagram`). Returns its accounts after.
    public func linkInstagram(_ owner: Owner, ticket: String, verifier: String) async throws -> LinkedSocialAccounts {
        struct Payload: Decodable, Sendable { let accounts: [LinkedSocialAccount] }
        struct Response: Decodable, Sendable { let connectSocialInstagram: Payload? }
        let input: [String: GraphQLValue] = [
            "ownerId": .string(owner.id), "ticket": .string(ticket), "verifier": .string(verifier),
        ]
        let response = try await session.graphQL("""
            mutation StaffConnectSocialInstagram($input: SocialInstagramConnectInput!) {
              connectSocialInstagram(input: $input) { accounts { id provider handle name profileUrl connected connectedAt connectedByName lastError } }
            }
            """, variables: ["input": .object(input)], as: Response.self)
        guard let payload = response.connectSocialInstagram else { throw AudienceKitError.decoding("The accounts were missing") }
        return LinkedSocialAccounts(payload.accounts)
    }

    /// Links a Bluesky account with an app password the person made for AudienceKit in Bluesky (Settings, Privacy and
    /// security, App passwords), never their account password. No review anywhere, so it works for everyone
    /// (`connectSocialBluesky`). Returns its accounts after.
    public func linkBluesky(_ owner: Owner, handle: String, appPassword: String) async throws -> LinkedSocialAccounts {
        struct Payload: Decodable, Sendable { let accounts: [LinkedSocialAccount] }
        struct Response: Decodable, Sendable { let connectSocialBluesky: Payload? }
        let input: [String: GraphQLValue] = [
            "ownerId": .string(owner.id), "handle": .string(handle), "appPassword": .string(appPassword),
        ]
        let response = try await session.graphQL("""
            mutation StaffConnectSocialBluesky($input: SocialBlueskyConnectInput!) {
              connectSocialBluesky(input: $input) { accounts { id provider handle name profileUrl connected connectedAt connectedByName lastError } }
            }
            """, variables: ["input": .object(input)], as: Response.self)
        guard let payload = response.connectSocialBluesky else { throw AudienceKitError.decoding("The accounts were missing") }
        return LinkedSocialAccounts(payload.accounts)
    }

    /// The sign-in page on the person's Mastodon server (`instance`: mastodon.social, or their @name@server), for
    /// ``MastodonSignIn``. The API registers AudienceKit on that server the first time and, once they allow it,
    /// connects the listing's mastodon account itself; reload ``accounts(of:)`` after (`startSocialMastodon`).
    public func mastodonAuthorizationURL(_ owner: Owner, instance: String,
                                         app: String = Bundle.main.bundleIdentifier ?? "") async throws -> URL {
        struct Payload: Decodable, Sendable { let authorizeUrl: String }
        struct Response: Decodable, Sendable { let startSocialMastodon: Payload? }
        let input: [String: GraphQLValue] = [
            "ownerId": .string(owner.id), "instance": .string(instance), "platform": .string("ios"), "app": .string(app),
        ]
        let response = try await session.graphQL("""
            mutation StaffStartSocialMastodon($input: SocialMastodonStartInput!) {
              startSocialMastodon(input: $input) { authorizeUrl }
            }
            """, variables: ["input": .object(input)], as: Response.self)
        guard let value = response.startSocialMastodon?.authorizeUrl, let url = URL(string: value) else {
            throw AudienceKitError.decoding("The Mastodon sign-in page was missing")
        }
        return url
    }

    /// Threads' sign-in page, for ``ThreadsSignIn``. Once they allow AudienceKit to post, the API connects the
    /// listing's threads account itself; reload ``accounts(of:)`` after (`startSocialThreads`). Offered only where
    /// ``offeredProviders()`` includes "threads": the API leaves it out until Threads is set up on that server, and an
    /// older API refuses the mutation.
    public func threadsAuthorizationURL(_ owner: Owner,
                                        app: String = Bundle.main.bundleIdentifier ?? "") async throws -> URL {
        struct Payload: Decodable, Sendable { let authorizeUrl: String }
        struct Response: Decodable, Sendable { let startSocialThreads: Payload? }
        let input: [String: GraphQLValue] = [
            "ownerId": .string(owner.id), "platform": .string("ios"), "app": .string(app),
        ]
        let response = try await session.graphQL("""
            mutation StaffStartSocialThreads($input: SocialThreadsStartInput!) {
              startSocialThreads(input: $input) { authorizeUrl }
            }
            """, variables: ["input": .object(input)], as: Response.self)
        guard let value = response.startSocialThreads?.authorizeUrl, let url = URL(string: value) else {
            throw AudienceKitError.decoding("The Threads sign-in page was missing")
        }
        return url
    }

    static let postFields = "id body status publishedAt deliveries { id provider status remoteUrl error publishedAt }"

    /// Posts now as some of the listing's connected accounts (`createSocialPost`): `body`, and a photo, an https image
    /// address or a `data:` URI, which Instagram requires. Each account gets it in the background; read
    /// ``posts(of:limit:)`` for where it went live. Posting by hand needs no subscription.
    public func post(_ owner: Owner, accountIDs: [String], body: String, photo: String? = nil) async throws -> SocialPost {
        struct Payload: Decodable, Sendable { let post: SocialPost }
        struct Response: Decodable, Sendable { let createSocialPost: Payload? }
        var input: [String: GraphQLValue] = [
            "ownerId": .string(owner.id), "accountIds": .array(accountIDs.map(GraphQLValue.string)), "body": .string(body),
        ]
        if let photo, !photo.isEmpty { input["photo"] = .string(photo) }
        let response = try await session.graphQL("""
            mutation StaffCreateSocialPost($input: SocialPostCreateInput!) {
              createSocialPost(input: $input) { post { \(Self.postFields) } }
            }
            """, variables: ["input": .object(input)], as: Response.self)
        guard let payload = response.createSocialPost else { throw AudienceKitError.decoding("The post was missing") }
        return payload.post
    }

    /// The listing's posts to its social accounts, newest first, with where each went.
    public func posts(of owner: Owner, limit: Int = 10) async throws -> [SocialPost] {
        let variables: [String: GraphQLValue] = ["id": .string(owner.id), "limit": .int(limit)]
        switch owner {
        case .person:
            struct Person: Decodable, Sendable { let socialPosts: [SocialPost] }
            struct People: Decodable, Sendable { let person: Person? }
            struct Response: Decodable, Sendable { let people: People }
            let response = try await session.graphQL("""
                query StaffPersonSocialPosts($id: ID!, $limit: Int) {
                  people { person(id: $id) { socialPosts(limit: $limit) { \(Self.postFields) } } }
                }
                """, variables: variables, as: Response.self)
            return response.people.person?.socialPosts ?? []
        case .venue:
            struct Venue: Decodable, Sendable { let socialPosts: [SocialPost] }
            struct Venues: Decodable, Sendable { let venue: Venue? }
            struct Response: Decodable, Sendable { let venues: Venues }
            let response = try await session.graphQL("""
                query StaffVenueSocialPosts($id: ID!, $limit: Int) {
                  venues { venue(id: $id) { socialPosts(limit: $limit) { \(Self.postFields) } } }
                }
                """, variables: variables, as: Response.self)
            return response.venues.venue?.socialPosts ?? []
        }
    }

    /// Stops posting as one of the listing's accounts and forgets its token. The account stays on the listing's
    /// profile. Unlinking a Facebook Page doesn't unlink its Instagram account, which has its own row.
    public func unlink(_ account: LinkedSocialAccount, of owner: Owner) async throws -> LinkedSocialAccounts {
        struct Payload: Decodable, Sendable { let accounts: [LinkedSocialAccount] }
        struct Response: Decodable, Sendable { let disconnectSocialAccount: Payload? }
        let response = try await session.graphQL("""
            mutation StaffDisconnectSocialAccount($input: SocialAccountDisconnectInput!) {
              disconnectSocialAccount(input: $input) { accounts { id provider handle name profileUrl connected connectedAt connectedByName lastError } }
            }
            """, variables: ["input": .object(["ownerId": .string(owner.id), "id": .string(account.id)])], as: Response.self)
        guard let payload = response.disconnectSocialAccount else { throw AudienceKitError.decoding("The accounts were missing") }
        return LinkedSocialAccounts(payload.accounts)
    }
}
