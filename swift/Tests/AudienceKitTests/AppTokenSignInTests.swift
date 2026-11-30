import Foundation
import Testing
@testable import AudienceCore
@testable import AudienceKit

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private let device = DeviceDescription(identifier: "device-1", model: "iPhone17,1", version: "2.0", build: "42")

/// A token shaped like the ones a host app signs: three base64url parts, with the characters that would be mangled
/// by form or URL encoding.
private let appToken = "eyJhbGciOiJSUzI1NiIsImtpZCI6ImstMSJ9.eyJpc3MiOiJodHRwczovL2FwcC5leGFtcGxlIn0.c2ln-bmF0_dXJl"

private func appClient(_ stub: Stub, host: String? = "hotmess.social",
                       token: String? = nil) -> (AudienceKitClient, InMemoryCredentialStore) {
    let configuration = AudienceKitConfiguration(baseURL: stub.baseURL, host: host, audienceID: "a-1")
    let base = stub.baseURL.absoluteString
    let store = InMemoryCredentialStore(credential: token.map {
        Credential(token: $0, userId: "u-1", audienceId: "a-1", role: "member",
                   endpoint: URL(string: "\(base)/v1/audiences/a-1/graphql")!)
    })
    let client = AudienceKitClient(configuration: configuration, credentialStore: store, session: stub.session,
                                   deviceAttestor: nil)
    return (client, store)
}

private func sessionJSON(_ request: RecordedRequest, token: String = "jwt-app", userId: String = "u-app") -> String {
    let base = "\(request.url.scheme!)://\(request.url.host!)"
    return #"{"token":"\#(token)","userId":"\#(userId)","audienceId":"a-1","role":"member","endpoint":"\#(base)/v1/audiences/a-1/graphql","venueDeviceId":null,"expiresAt":null}"#
}

private func refusal(_ status: Int, error: String = "UNAUTHENTICATED", message: String, reason: String? = nil) -> StubResponse {
    let reasonField = reason.map { #","reason":"\#($0)""# } ?? ""
    return .json(status: status, body: #"{"error":"\#(error)","message":"\#(message)"\#(reasonField)}"#)
}

/// Signing in with a JWT the host app issued (`POST /v1/token/exchange`).
@Suite struct AppTokenSignInTests {
    @Test func postsTheTokenAsItIsAndNothingAboutThePerson() async throws {
        let stub = Stub { request in .json(status: 200, body: sessionJSON(request)) }
        let (client, _) = appClient(stub)

        try await client.signIn(appToken: appToken, device: device)

        let request = try #require(stub.requests.first)
        #expect(stub.requests.count == 1)
        #expect(request.method == "POST")
        #expect(request.path == "/v1/token/exchange")
        #expect(request.header("Content-Type")?.hasPrefix("application/json") == true)
        let body = try request.jsonBody()
        #expect(body["subject_token"] as? String == appToken)
        // The API takes who they are from the token alone: no name, email or ID goes beside it.
        #expect(Set(body.keys) == ["subject_token", "host", "device"])
        let sent = try #require(body["device"] as? [String: Any])
        #expect(sent["identifier"] as? String == "device-1")
        #expect(sent["model"] as? String == "iPhone17,1")
        #expect(sent["version"] as? String == "2.0")
        #expect(sent["build"] as? String == "42")
    }

    @Test func storesTheSessionAndSaysSomeoneSignedIn() async throws {
        let stub = Stub { request in .json(status: 200, body: sessionJSON(request)) }
        let (client, store) = appClient(stub)
        var events = client.sessionEvents.makeAsyncIterator()

        let result = try await client.signIn(appToken: appToken, device: device)

        #expect(result.userId == "u-app")
        #expect(result.credential.token == "jwt-app")
        #expect(result.credential.audienceId == "a-1")
        #expect(try store.load() == result.credential)
        #expect(await client.isSignedIn)
        #expect(await events.next() == .signedIn)
    }

    @Test func leavesTheHostOutWhenTheAppHasNone() async throws {
        let stub = Stub { request in .json(status: 200, body: sessionJSON(request)) }
        let (client, _) = appClient(stub, host: nil)

        try await client.signIn(appToken: appToken, device: device)

        let body = try #require(stub.requests.first).jsonBody()
        #expect(body["host"] == nil)
        #expect(body["subject_token"] as? String == appToken)
    }

    @Test func aSessionAlreadyThereIsReplacedAndNeverSentAlong() async throws {
        let stub = Stub { request in .json(status: 200, body: sessionJSON(request, token: "jwt-new", userId: "u-9")) }
        let (client, store) = appClient(stub, token: "jwt-old")

        let result = try await client.signIn(appToken: appToken, device: device)

        // Not a connect: the old session's token doesn't ride along, so the API can't join the two accounts.
        #expect(try #require(stub.requests.first).header("Authorization") == nil)
        #expect(result.userId == "u-9")
        #expect(try store.load()?.token == "jwt-new")
    }

    @Test(arguments: ["replayed", "expired", "wrong_audience", "untrusted_issuer", "bad_signature", "keys_unavailable"])
    func everyRefusalOfTheTokenIsARejectedSignIn(reason: String) async throws {
        let stub = Stub { _ in refusal(401, message: "That token can't be used", reason: reason) }
        let (client, store) = appClient(stub)

        await #expect(throws: AudienceKitError.signInRejected) {
            try await client.signIn(appToken: appToken, device: device)
        }
        #expect(try store.load() == nil)
        // A one-time token is spent or refused for good: trying it again would only burn the sign-in allowance.
        #expect(stub.requests.count == 1)
    }

    @Test func aRefusalKeepsTheSessionThatWasThere() async throws {
        let stub = Stub { _ in refusal(401, message: "That token was already used", reason: "replayed") }
        let (client, store) = appClient(stub, token: "jwt-old")

        await #expect(throws: AudienceKitError.signInRejected) {
            try await client.signIn(appToken: appToken, device: device)
        }
        #expect(try store.load()?.token == "jwt-old")
    }

    @Test func aRequestTheApiCantReadIsAFailedSignInWithItsMessage() async throws {
        let stub = Stub { _ in refusal(400, error: "INVALID", message: "subject_token is missing") }
        let (client, store) = appClient(stub)

        await #expect(throws: AudienceKitError.signInFailed(message: "subject_token is missing")) {
            try await client.signIn(appToken: "", device: device)
        }
        #expect(try store.load() == nil)
    }

    @Test func tooManyTriesIsRateLimitedNotRejected() async throws {
        let stub = Stub { _ in refusal(429, error: "RATE_LIMITED", message: "Too many sign-ins. Try again shortly.") }
        let (client, store) = appClient(stub)

        do {
            try await client.signIn(appToken: appToken, device: device)
            Issue.record("A 429 should throw")
        } catch let error as AudienceKitError {
            #expect(error.code == AudienceKitError.Code.rateLimited)
            #expect(error.status == 429)
        }
        #expect(try store.load() == nil)
    }

    @Test func anOutageIsNotMistakenForARefusal() async throws {
        let stub = Stub { _ in .json(status: 503, body: "") }
        let (client, store) = appClient(stub, token: "jwt-old")

        do {
            try await client.signIn(appToken: appToken, device: device)
            Issue.record("A 503 should throw")
        } catch let error as AudienceKitError {
            #expect(error != .signInRejected)
            #expect(error.status == 503)
        }
        #expect(try store.load()?.token == "jwt-old")
    }

    @Test func anAnswerThatIsntASessionStoresNothing() async throws {
        let stub = Stub { _ in .json(status: 200, body: #"{"ok":true}"#) }
        let (client, store) = appClient(stub)

        do {
            try await client.signIn(appToken: appToken, device: device)
            Issue.record("An answer without a session should throw")
        } catch let error as AudienceKitError {
            #expect(error.code == AudienceKitError.Code.decoding)
        }
        #expect(try store.load() == nil)
        #expect(await client.isSignedIn == false)
    }

    @Test func noConnectionThrowsAndStoresNothing() async throws {
        let stub = Stub { _ in .failure(URLError(.notConnectedToInternet)) }
        let (client, store) = appClient(stub)

        await #expect(throws: (any Error).self) {
            try await client.signIn(appToken: appToken, device: device)
        }
        #expect(try store.load() == nil)
    }

    @Test func theSessionItGetsIsUsedForWhatComesNext() async throws {
        struct Viewer: Decodable, Sendable { let me: [String: String?] }
        let stub = Stub { request in
            request.path == "/v1/token/exchange"
                ? .json(status: 200, body: sessionJSON(request))
                : .json(status: 200, body: #"{"data":{"me":{"id":"u-app"}}}"#)
        }
        let (client, _) = appClient(stub)

        try await client.signIn(appToken: appToken, device: device)
        let viewer = try await client.graphQL("{ me { id } }", as: Viewer.self)

        #expect(viewer.me["id"] == "u-app")

        let after = try #require(stub.requests.last)
        #expect(after.path != "/v1/token/exchange")
        #expect(after.header("Authorization") == "Bearer jwt-app")
    }
}
