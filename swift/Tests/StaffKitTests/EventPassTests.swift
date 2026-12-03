import Foundation
import Testing
import AudienceKit
import StaffKitCore
@testable import StaffKitServices

private func passClient(_ stub: Stub) -> EventPassClient {
    EventPassClient(session: AudienceManagementSession(baseURL: stub.baseURL, credentialStore: InMemoryCredentialStore(credential: makeCredential(audienceID: "audience", on: stub.baseURL)), session: stub.session))
}

private let accountJSON = #"""
{"personId":"p1","freeCap":250,"unspentCount":1,
 "offers":[{"tier":"CROWD_1K","attendeeCap":1000,"priceCents":19900,"productId":"com.audiencekit.backstage.event_pass.1k","web":true},
           {"tier":"CROWD_10K","attendeeCap":10000,"priceCents":99900,"productId":"com.audiencekit.backstage.event_pass.10k","web":true}],
 "passes":[{"id":"x1","tier":"CROWD_1K","status":"UNSPENT","attendeeCap":1000,"priceCents":19900,"source":"app_store",
            "createdAt":"2026-11-29T01:00:00Z","redeemedAt":null,"releasable":false,"event":null},
           {"id":"x2","tier":"CROWD_10K","status":"REDEEMED","attendeeCap":10000,"priceCents":99900,"source":"stripe",
            "createdAt":"2026-11-28T01:00:00Z","redeemedAt":"2026-11-28T02:00:00Z","releasable":true,"event":{"id":"e1","name":"Spokane Pride","startAt":"2027-06-05T17:00:00Z"}}]}
"""#

@Test func anOrganizationsPassesDecode() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"{"data":{"node":{"eventPasses":\#(accountJSON)}}}"#) }
    let account = try #require(try await passClient(stub).account(personID: "p1"))
    #expect(account.freeCap == 250 && account.unspent.map(\.id) == ["x1"])
    #expect(["$199", "US$199"].contains(account.offers.first?.price) && account.offers.last?.title == "Up to 10,000 people")
    #expect(account.passes.last?.event?.name == "Spokane Pride" && account.passes.last?.releasable == true)
}

@Test func redeemingAnswersThePassesAfter() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"{"data":{"redeemEventPass":{"eventPasses":\#(accountJSON)}}}"#) }
    let account = try await passClient(stub).redeem(passID: "x1", eventID: "e1")
    #expect(account?.unspentCount == 1)
    let input = (try #require(stub.requests.last).jsonBody()["variables"] as? [String: Any])?["input"] as? [String: Any]
    #expect(input?["passId"] as? String == "x1" && input?["eventId"] as? String == "e1")
}

@Test func webCheckoutAnswersItsURL() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"{"data":{"startEventPassCheckout":{"checkoutUrl":"https://checkout.stripe.com/c/pay/cs_1"}}}"#) }
    let url = try await passClient(stub).startCheckout(personID: "p1", tier: "CROWD_10K", returnURL: "audiencekit-backstage://passes")
    #expect(url.host == "checkout.stripe.com")
    let input = (try #require(stub.requests.last).jsonBody()["variables"] as? [String: Any])?["input"] as? [String: Any]
    #expect(input?["tier"] as? String == "CROWD_10K" && input?["returnUrl"] as? String == "audiencekit-backstage://passes")
}
