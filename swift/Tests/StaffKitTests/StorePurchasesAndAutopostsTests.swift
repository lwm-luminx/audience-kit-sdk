import Foundation
import Testing
import AudienceKit
import StaffKitCore
import StaffKitServices

private func managementSession(_ stub: Stub) -> AudienceManagementSession {
    AudienceManagementSession(baseURL: stub.baseURL, credentialStore: InMemoryCredentialStore(credential: makeCredential(audienceID: "audience", on: stub.baseURL)), session: stub.session)
}

@Test func recordingAPurchaseNamesItsOwner() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"""
        {"data":{"recordStorePurchase":{"entitlement":{"id":"e1","plan":"social_posting","source":"app_store","status":"ACTIVE",
          "active":true,"expiresAt":"2026-12-28T19:00:00Z","ownerKind":"PERSON","ownerId":"p1"}}}}
        """#) }
    let entitlement = try await StorePurchasesClient(session: managementSession(stub))
        .record(signedTransaction: "jws", for: .person(id: "p1"))
    #expect(entitlement.active)
    #expect(entitlement.plan == "social_posting")
    let inputRequest = try #require(stub.requests.last)
    let input = try #require(((try inputRequest.jsonBody()["variables"] as? [String: Any])?["input"]) as? [String: Any])
    #expect(input["signedTransaction"] as? String == "jws")
    #expect(input["ownerKind"] as? String == "PERSON")
    #expect(input["ownerId"] as? String == "p1")
    #expect(StorePurchasesClient.Owner.audience(id: "a").kind == "AUDIENCE")
    #expect(StorePurchasesClient.Owner.venue(id: "v").kind == "VENUE")
    #expect(StorePurchasesClient.Owner.user(id: "u").id == "u")
}

@Test func aPersonsAutopostsSayWhetherTheyMayPlan() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"""
        {"data":{"people":{"person":{"socialPostingEntitled":true,"socialAutopostPlan":{"id":"plan1","accountIds":["f1"],
          "autoKinds":["my_gig"],"paused":false,"timeZone":"America/Denver","slots":[{"wday":3,"hour":18,"kind":"my_gig"}],
          "queue":[{"id":"s1","body":"Come see me","status":"draft","scheduledAt":"2026-12-02T01:00:00Z","linkUrl":null,"photo":{"cdnUrl":"https://cdn/x.jpg"}}]}}}}}
        """#) }
    let autoposts = try await SocialAutopostsClient(session: managementSession(stub)).autoposts(personID: "p1")
    #expect(autoposts.entitled)
    #expect(autoposts.plan?.slots == [AutopostSlot(wday: 3, hour: 18, kind: "my_gig")])
    #expect(autoposts.plan?.queue.first?.isDraft == true)
}

@Test func savingAPlanSendsOnlyWhatChanged() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"""
        {"data":{"saveSocialAutopostPlan":{"plan":{"id":"plan1","accountIds":["f1"],"autoKinds":[],"paused":true,
          "timeZone":"America/Denver","slots":[],"queue":[]}}}}
        """#) }
    let client = SocialAutopostsClient(session: managementSession(stub))
    let plan = try await client.save(personID: "p1", slots: [AutopostSlot(wday: 5, hour: 12, kind: "my_post")], paused: true)
    #expect(plan.paused)
    let inputRequest = try #require(stub.requests.last)
    let input = try #require(((try inputRequest.jsonBody()["variables"] as? [String: Any])?["input"]) as? [String: Any])
    #expect(input["ownerId"] as? String == "p1")
    #expect(input["paused"] as? Bool == true)
    #expect(input["accountIds"] == nil)
    let slots = try #require(input["slots"] as? [[String: Any]])
    #expect(slots.first?["kind"] as? String == "my_post")

    let queued = AutopostQueuedPostFixture.draft
    _ = try? await client.approve(queued, personID: "p1", body: "New words")
    let approveRequest = try #require(stub.requests.last)
    let approve = try #require(((try approveRequest.jsonBody()["variables"] as? [String: Any])?["input"]) as? [String: Any])
    #expect(approve["body"] as? String == "New words")
    #expect(approve["id"] as? String == "s1")
}

private enum AutopostQueuedPostFixture {
    static var draft: AutopostQueuedPost {
        try! JSONDecoder().decode(AutopostQueuedPost.self, from: Data(#"{"id":"s1","body":"b","status":"draft","scheduledAt":null,"linkUrl":null,"photo":null}"#.utf8))
    }
}
