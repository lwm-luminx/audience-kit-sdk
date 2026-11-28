import Foundation
import Testing
import AudienceKit
import StaffKitCore
import StaffKitServices

private func creditSession(_ stub: Stub) -> AudienceManagementSession {
    AudienceManagementSession(baseURL: stub.baseURL, credentialStore: InMemoryCredentialStore(credential: makeCredential(audienceID: "audience", on: stub.baseURL)), session: stub.session)
}

private let accountJSON = #"""
    {"balanceCents":2500,"currency":"usd","packs":[{"productId":"com.audiencekit.velvet.credit.25","cents":2500},
      {"productId":"com.audiencekit.velvet.credit.50","cents":5000}],
     "entries":[{"id":"c1","cents":2500,"kind":"purchase","createdAt":"2026-11-28T21:00:00Z","note":null}]}
    """#

@Test func recordingACreditPackNamesItsOwner() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"{"data":{"recordAdCreditPurchase":{"adCredit":"# + accountJSON + "}}}") }
    let account = try await PromotionCreditClient(session: creditSession(stub))
        .record(signedTransaction: "jws", for: .venue(id: "v1"))
    #expect(account.balanceCents == 2500)
    #expect(account.pack(covering: 3000)?.cents == 5000)
    #expect(account.pack(covering: 9000)?.cents == 5000)
    let request = try #require(stub.requests.last)
    let input = try #require(((try request.jsonBody()["variables"] as? [String: Any])?["input"]) as? [String: Any])
    #expect(input["signedTransaction"] as? String == "jws")
    #expect(input["ownerKind"] as? String == "VENUE")
    #expect(input["ownerId"] as? String == "v1")
    #expect(PromotionCreditClient.Owner.person(id: "p").kind == "PERSON")
    #expect(PromotionCreditClient.backstageProductIDs.first == "com.audiencekit.backstage.credit.25")
}

@Test func quotingAPromotionAsAPersonSaysWhatCreditIsMissing() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"""
        {"data":{"bookPromoPlacement":{"creditBalanceCents":0,
          "creditPack":{"productId":"com.audiencekit.backstage.credit.25","cents":2500},
          "quote":{"nights":1,"listCents":1500,"priceCents":1500,"tier":"small","citySize":"large",
                   "problems":["Not enough promotion credit: $15.00 more is needed"]},
          "promoPlacement":null}}}
        """#) }
    let booking = try await PromotionCreditClient(session: creditSession(stub))
        .book(.event(id: "e1", asPersonID: "p1"), startsOn: "2026-12-04", endsOn: "2026-12-04", dryRun: true)
    #expect(!booking.bookable)
    #expect(booking.creditPack?.cents == 2500)
    #expect(booking.promoPlacement == nil)
    let request = try #require(stub.requests.last)
    let input = try #require(((try request.jsonBody()["variables"] as? [String: Any])?["input"]) as? [String: Any])
    #expect(input["eventId"] as? String == "e1")
    #expect(input["personId"] as? String == "p1")
    #expect(input["payWith"] as? String == "CREDIT")
    #expect(input["dryRun"] as? Bool == true)
    #expect(input["venueId"] == nil)
}

@Test func aNightIsItsCalendarDate() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Denver")!
    let date = ISO8601DateFormatter().date(from: "2026-12-05T05:30:00Z")!
    #expect(PromotionCreditClient.night(date, calendar: calendar) == "2026-12-04")
}
