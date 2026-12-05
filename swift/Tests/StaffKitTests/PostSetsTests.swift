import Foundation
import Testing
import AudienceKit
import StaffKitCore
import StaffKitServices

private func postSets(_ stub: Stub) -> PostSetsClient {
    PostSetsClient(session: AudienceManagementSession(baseURL: stub.baseURL, credentialStore: InMemoryCredentialStore(credential: makeCredential(audienceID: "audience", on: stub.baseURL)), session: stub.session))
}

private let christmas = PostSet(key: "christmas", name: "Christmas week", anchorOn: "2026-12-25", everyYear: true)
private let mentalHealth = PostSet(key: "mental-health-week", name: "Mental health check-in week")

@Test func theSetsComeWithTheirPostsAndPosters() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"""
        {"data":{"postSets":[
          {"key":"christmas","name":"Christmas week","description":"Six posts","anchorOn":"2026-12-25","everyYear":true,
           "timeZone":"America/Denver","posterChoices":[],"posterStyles":[{"key":"ribbon","name":"Red ribbon"}],
           "posts":[{"key":"xmas-day","day":0,"time":"10:00","headline":"Merry Christmas"}]},
          {"key":"mental-health-week","name":"Mental health check-in week","description":"Five posts","anchorOn":null,"everyYear":false,
           "timeZone":"America/Denver","posterChoices":[],"posterStyles":[],"posts":[]}]}}
        """#) }
    let sets = try await postSets(stub).sets()
    #expect(sets.map(\.key) == ["christmas", "mental-health-week"])
    #expect(sets[0].everyYear && !sets[0].picksStart)
    #expect(sets[1].picksStart)
    #expect(sets[0].posts.first?.headline == "Merry Christmas")
}

@Test func aPreviewIsADryRunPointedAtTheListingsOwnPage() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"""
        {"data":{"schedulePostSet":{"posts":[],"planned":[
          {"key":"xmas-day","scheduledAt":"2026-12-25T10:00:00-07:00","headline":"Merry Christmas","body":"Merry Christmas from all of us.",
           "linkUrl":"https://hotmess.social/people/p1","posterUrl":null,"style":null,"drawn":true,"alt":"A poster that says Merry Christmas.",
           "past":false,"taken":false}]}}}
        """#) }
    let planned = try await postSets(stub).preview(christmas, for: .person(id: "p1"), target: .person(id: "p1"), startsOn: "2027-01-04")
    #expect(planned.first?.drawn == true)
    #expect(planned.first?.isAhead == true)
    #expect(planned.first?.date != nil)
    let request = try #require(stub.requests.last)
    let input = try #require(((try request.jsonBody()["variables"] as? [String: Any])?["input"]) as? [String: Any])
    #expect(input["key"] as? String == "christmas")
    #expect(input["ownerId"] as? String == "p1")
    #expect(input["dryRun"] as? Bool == true)
    #expect(input["targetType"] as? String == "Person")
    #expect(input["targetId"] as? String == "p1")
    #expect(input["poster"] == nil)
    // Christmas has a day of its own, so the start picked is left out.
    #expect(input["startsOn"] == nil)
}

@Test func schedulingSendsTheAccountsPostersAndFirstDay() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"""
        {"data":{"schedulePostSet":{"planned":[],"posts":[
          {"id":"s1","body":"It's okay to not be okay.","status":"scheduled","publishedAt":null,
           "deliveries":[{"id":"d1","provider":"instagram","status":"scheduled","remoteUrl":null,"error":null,"publishedAt":null}]}]}}}
        """#) }
    let result = try await postSets(stub).schedule(mentalHealth, for: .venue(id: "v1"), accountIDs: ["i1"],
                                                   posters: .pageStyle("random"), startsOn: "2027-01-04", draft: true)
    #expect(result.posts.first?.deliveries.first?.provider == "instagram")
    let request = try #require(stub.requests.last)
    let input = try #require(((try request.jsonBody()["variables"] as? [String: Any])?["input"]) as? [String: Any])
    #expect(input["dryRun"] as? Bool == false)
    #expect(input["draft"] as? Bool == true)
    #expect(input["accountIds"] as? [String] == ["i1"])
    #expect(input["poster"] as? String == "page:random")
    #expect(input["startsOn"] as? String == "2027-01-04")
    #expect(input["targetType"] == nil)
}

@Test func onlyAWorkingLinkIsPostable() {
    let accounts = LinkedSocialAccounts([
        LinkedSocialAccount(id: "i1", provider: "instagram", handle: "anyabacon", connected: true, lastError: "Token expired"),
        LinkedSocialAccount(id: "f1", provider: "facebook", handle: "anyabacon", connected: true),
        LinkedSocialAccount(id: "b1", provider: "bluesky", handle: "anya.bsky.social", connected: false),
    ])
    #expect(accounts.postable("instagram") == nil)
    #expect(accounts.postable("facebook")?.id == "f1")
    #expect(accounts.postable("bluesky") == nil)
}
