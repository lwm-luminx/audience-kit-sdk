import Foundation
import Testing
import AudienceKit
import StaffKitCore
import StaffKitServices

private func socialAccounts(_ stub: Stub) -> SocialAccountsClient {
    SocialAccountsClient(session: AudienceManagementSession(baseURL: stub.baseURL, credentialStore: InMemoryCredentialStore(credential: makeCredential(audienceID: "audience", on: stub.baseURL)), session: stub.session))
}

@Test func aListingsAccountsSayWhatIsLinked() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"""
        {"data":{"people":{"person":{"socialAccounts":[
          {"id":"f1","provider":"facebook","handle":"1480867398434400","name":"The Demo Room","profileUrl":null,"connected":true,
           "connectedAt":"2026-11-26T21:30:00Z","connectedByName":"Rick M.","lastError":null},
          {"id":"i1","provider":"instagram","handle":"anyabacon","name":null,"profileUrl":"https://instagram.com/anyabacon","connected":false,
           "connectedAt":null,"connectedByName":null,"lastError":null}]}}}}
        """#) }
    let accounts = try await socialAccounts(stub).accounts(of: .person(id: "p1"))
    #expect(accounts.isLinked("facebook"))
    #expect(!accounts.isLinked("instagram"))
    #expect(accounts.facebook?.displayName == "The Demo Room")
    #expect(accounts.instagram?.displayName == "@anyabacon")
    #expect(accounts.instagramHint?.contains("Link Instagram") == true)
    let body = try #require(stub.requests.last).jsonBody()
    #expect((body["query"] as? String)?.contains("people { person(id: $id) { socialAccounts") == true)
    #expect((body["variables"] as? [String: Any])?["id"] as? String == "p1")
}

@Test func linkingFacebookSendsTheCodeForTheAPIToExchange() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"""
        {"data":{"connectSocialFacebook":{"accounts":[
          {"id":"f1","provider":"facebook","handle":"anyabacon","name":"Anya Bacon","profileUrl":null,"connected":true,"connectedAt":null,"connectedByName":null,"lastError":null},
          {"id":"i1","provider":"instagram","handle":"anyabacon","name":"Anya","profileUrl":null,"connected":true,"connectedAt":null,"connectedByName":null,"lastError":null}]}}}
        """#) }
    let accounts = try await socialAccounts(stub).linkFacebook(.person(id: "p1"), code: "the-code",
                                                              redirectURI: "fb713525445368431://authorize/",
                                                              facebookAppID: "713525445368431")
    #expect(accounts.isLinked("instagram"))
    #expect(accounts.instagramHint == nil)
    let request = try #require(stub.requests.last)
    let input = try #require(((try request.jsonBody()["variables"] as? [String: Any])?["input"]) as? [String: Any])
    #expect(input["ownerId"] as? String == "p1")
    #expect(input["facebookCode"] as? String == "the-code")
    #expect(input["redirectUri"] as? String == "fb713525445368431://authorize/")
    #expect(input["facebookAppId"] as? String == "713525445368431")
    #expect(input["pageId"] == nil)
}

@Test func unlinkingNamesTheOwnerAndTheAccount() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"""
        {"data":{"disconnectSocialAccount":{"accounts":[
          {"id":"i1","provider":"instagram","handle":"milkplus","name":null,"profileUrl":null,"connected":false,"connectedAt":null,"connectedByName":null,"lastError":null}]}}}
        """#) }
    let account = LinkedSocialAccount(id: "i1", provider: "instagram", handle: "milkplus", connected: true)
    let accounts = try await socialAccounts(stub).unlink(account, of: .venue(id: "v1"))
    #expect(!accounts.isLinked("instagram"))
    let request = try #require(stub.requests.last)
    let input = try #require(((try request.jsonBody()["variables"] as? [String: Any])?["input"]) as? [String: Any])
    #expect(input["ownerId"] as? String == "v1")
    #expect(input["id"] as? String == "i1")
}

@Test func eachPlatformLinksPagesWithItsOwnPublishingConfiguration() {
    #expect(ManagementPlatform.production.facebookPublishLoginConfigurationID == "1658512575778916")
    #expect(ManagementPlatform.next.facebookPublishLoginConfigurationID == "1160883476308008")
    #expect(ManagementPlatform.next.canLinkSocialAccounts)
    let unconfigured = ManagementPlatform(baseURL: ManagementPlatform.next.baseURL, host: "example", facebookAppID: "1",
                                          facebookLoginConfigurationID: "2")
    #expect(!unconfigured.canLinkSocialAccounts)
}

@Test func linkingOpensTheDialogWithThePublishingConfiguration() {
    let flow = FacebookOAuth(appID: "713525445368431", configurationID: ManagementPlatform.production.facebookPublishLoginConfigurationID)
    let items = URLComponents(url: flow.authorizationURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
    #expect(items.first(where: { $0.name == "config_id" })?.value == "1658512575778916")
    #expect(items.first(where: { $0.name == "scope" }) == nil)
}

@Test func linkingInstagramHandsTheAPIThePostingTicket() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"""
        {"data":{"connectSocialInstagram":{"accounts":[
          {"id":"i1","provider":"instagram","handle":"anyabacon","name":"Anya","profileUrl":null,"connected":true,"connectedAt":null,"connectedByName":null,"lastError":null}]}}}
        """#) }
    let accounts = try await socialAccounts(stub).linkInstagram(.person(id: "p1"), ticket: "sealed", verifier: "mine")
    #expect(accounts.isLinked("instagram"))
    let request = try #require(stub.requests.last)
    let body = try request.jsonBody()
    #expect((body["query"] as? String)?.contains("connectSocialInstagram(input: $input)") == true)
    let input = try #require((body["variables"] as? [String: Any])?["input"] as? [String: Any])
    #expect(input["ownerId"] as? String == "p1")
    #expect(input["ticket"] as? String == "sealed")
    #expect(input["verifier"] as? String == "mine")
}

@Test func instagramLinkingAsksToPublishOnlyWhenPosting() throws {
    let base = try #require(URL(string: "https://api.audiencekit.com"))
    let signIn = InstagramOAuth(baseURL: base, app: "com.audiencekit.Backstage")
    #expect(URLComponents(url: signIn.authorizationURL, resolvingAgainstBaseURL: false)?.queryItems?
        .contains(where: { $0.name == "publish" }) == false)
    let posting = InstagramOAuth(baseURL: base, app: "com.audiencekit.Backstage", publish: true)
    let items = URLComponents(url: posting.authorizationURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
    #expect(items.first(where: { $0.name == "publish" })?.value == "1")
    #expect(items.first(where: { $0.name == "app" })?.value == "com.audiencekit.Backstage")
}

@Test func theServerSwitchSaysWhichNetworksEachInstallOffers() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"{"data":{"socialLinkProviders":[],"socialLinkSandboxProviders":["instagram"]}}"#) }
    let availability = await socialAccounts(stub).availability()
    #expect(availability.providers(for: .appStore).isEmpty)
    #expect(availability.providers(for: .testFlight) == ["instagram"])
    #expect(availability.providers(for: .unknown) == ["instagram"])
    let body = try #require(stub.requests.last).jsonBody()
    #expect((body["query"] as? String)?.contains("socialLinkSandboxProviders") == true)
}

@Test func aServerWithoutTheSwitchOffersNothing() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"{"errors":[{"message":"Field 'socialLinkProviders' doesn't exist on type 'Audience'"}]}"#) }
    #expect(await socialAccounts(stub).availability() == .none)
    #expect(SocialLinkAvailability(everyone: ["facebook"], sandbox: ["instagram"]).sandbox == ["facebook", "instagram"])
}

@Test func linkingBlueskySendsTheHandleAndAppPassword() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"""
        {"data":{"connectSocialBluesky":{"accounts":[
          {"id":"b1","provider":"bluesky","handle":"anya.bsky.social","name":"Anya","profileUrl":null,"connected":true,"connectedAt":null,"connectedByName":null,"lastError":null}]}}}
        """#) }
    let accounts = try await socialAccounts(stub).linkBluesky(.person(id: "p1"), handle: "anya.bsky.social", appPassword: "abcd-efgh-ijkl-mnop")
    #expect(accounts.bluesky?.displayName == "@anya.bsky.social")
    #expect(accounts.hasConnected)
    let body = try #require(stub.requests.last).jsonBody()
    #expect((body["query"] as? String)?.contains("connectSocialBluesky(input: $input)") == true)
    let input = try #require((body["variables"] as? [String: Any])?["input"] as? [String: Any])
    #expect(input["handle"] as? String == "anya.bsky.social")
    #expect(input["appPassword"] as? String == "abcd-efgh-ijkl-mnop")
}

@Test func linkingMastodonAsksTheAPIForTheServersSignInPage() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"{"data":{"startSocialMastodon":{"authorizeUrl":"https://mastodon.social/oauth/authorize?client_id=x"}}}"#) }
    let url = try await socialAccounts(stub).mastodonAuthorizationURL(.person(id: "p1"), instance: "mastodon.social", app: "com.audiencekit.Backstage")
    #expect(url.host == "mastodon.social")
    let request = try #require(stub.requests.last)
    let body = try request.jsonBody()
    let input = try #require((body["variables"] as? [String: Any])?["input"] as? [String: Any])
    #expect(input["instance"] as? String == "mastodon.social")
    #expect(input["platform"] as? String == "ios")
    #expect(input["app"] as? String == "com.audiencekit.Backstage")
}

@Test func mastodonCallbackGivesTheHandleOrWhy() throws {
    #expect(try MastodonLink.handle(from: #require(URL(string: "audiencekit-social://mastodon?handle=anya%40mastodon.social"))) == "anya@mastodon.social")
    #expect(throws: MastodonLink.LinkError.declined) {
        try MastodonLink.handle(from: #require(URL(string: "audiencekit-social://mastodon?error=access_denied")))
    }
    #expect(throws: MastodonLink.LinkError.failed("Try again")) {
        try MastodonLink.handle(from: #require(URL(string: "audiencekit-social://mastodon?error=link_failed&error_description=Try%20again")))
    }
}

@Test func postingNowSendsTheAccountsBodyAndPhoto() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"""
        {"data":{"createSocialPost":{"post":{"id":"sp1","body":"Tonight at The Review Room","status":"publishing","publishedAt":null,
          "deliveries":[{"id":"d1","provider":"instagram","status":"publishing","remoteUrl":null,"error":null,"publishedAt":null}]}}}}
        """#) }
    let post = try await socialAccounts(stub).post(.person(id: "p1"), accountIDs: ["i1"], body: "Tonight at The Review Room",
                                                   photo: "https://example.com/poster.jpg")
    #expect(post.id == "sp1")
    #expect(post.deliveries.first?.provider == "instagram")
    #expect(!post.isFinished)
    let request = try #require(stub.requests.last)
    let input = try #require(((try request.jsonBody()["variables"] as? [String: Any])?["input"]) as? [String: Any])
    #expect(input["ownerId"] as? String == "p1")
    #expect(input["accountIds"] as? [String] == ["i1"])
    #expect(input["body"] as? String == "Tonight at The Review Room")
    #expect(input["photo"] as? String == "https://example.com/poster.jpg")
}

@Test func aVenuesPostsSayWhereTheyWentLive() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"""
        {"data":{"venues":{"venue":{"socialPosts":[{"id":"sp1","body":"Hi","status":"partial","publishedAt":"2026-12-04T20:00:00Z",
          "deliveries":[
            {"id":"d1","provider":"instagram","status":"published","remoteUrl":"https://www.instagram.com/p/abc/","error":null,"publishedAt":"2026-12-04T20:00:00Z"},
            {"id":"d2","provider":"facebook","status":"failed","remoteUrl":null,"error":"Token expired","publishedAt":null}]}]}}}}
        """#) }
    let posts = try await socialAccounts(stub).posts(of: .venue(id: "v1"), limit: 5)
    let post = try #require(posts.first)
    #expect(post.isFinished)
    #expect(post.deliveries.first?.remoteUrl == "https://www.instagram.com/p/abc/")
    #expect(post.deliveries.last?.error == "Token expired")
    let body = try #require(stub.requests.last).jsonBody()
    #expect((body["query"] as? String)?.contains("venues { venue(id: $id) { socialPosts(limit: $limit)") == true)
    #expect((body["variables"] as? [String: Any])?["limit"] as? Int == 5)
}

@Test func linkingThreadsAsksTheAPIForThreadsSignInPage() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"{"data":{"startSocialThreads":{"authorizeUrl":"https://threads.net/oauth/authorize?client_id=x"}}}"#) }
    let url = try await socialAccounts(stub).threadsAuthorizationURL(.person(id: "p1"), app: "com.audiencekit.Backstage")
    #expect(url.host == "threads.net")
}

@Test func threadsCallbackGivesTheHandleOrWhy() throws {
    #expect(try ThreadsLink.handle(from: #require(URL(string: "audiencekit-social://threads?handle=hotmess"))) == "hotmess")
    #expect(throws: ThreadsLink.LinkError.declined) {
        try ThreadsLink.handle(from: #require(URL(string: "audiencekit-social://threads?error=access_denied")))
    }
    #expect(throws: ThreadsLink.LinkError.failed("Testers only")) {
        try ThreadsLink.handle(from: #require(URL(string: "audiencekit-social://threads?error=link_failed&error_description=Testers%20only")))
    }
    #expect(throws: ThreadsLink.LinkError.invalidCallback) {
        try ThreadsLink.handle(from: #require(URL(string: "audiencekit-social://mastodon?handle=x%40y.z")))
    }
}
