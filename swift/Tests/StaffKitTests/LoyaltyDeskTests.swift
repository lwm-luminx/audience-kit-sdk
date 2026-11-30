import Foundation
import Testing
import AudienceKit
import StaffKitCore
import StaffKitServices

private func client(_ stub: Stub) -> VenueManagementClient {
    VenueManagementClient(session: AudienceManagementSession(baseURL: stub.baseURL, credentialStore: InMemoryCredentialStore(credential: makeCredential(audienceID: "audience", on: stub.baseURL)), session: stub.session))
}

private func sent(_ stub: Stub) throws -> (query: String, variables: [String: Any], input: [String: Any]) {
    let body = try #require(stub.requests.last).jsonBody()
    let variables = body["variables"] as? [String: Any] ?? [:]
    return (body["query"] as? String ?? "", variables, variables["input"] as? [String: Any] ?? [:])
}

@Test func doorStaffSeeTheVenuesLoyaltyPrograms() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"{"data":{"venues":{"venue":{"loyalty":{"canGiveStamps":true,"programs":[{"id":"p1","name":"Regulars","kind":"PUNCH_CARD","provider":"AUDIENCEKIT","stampsRequired":8,"reward":"A free well drink","terms":null,"active":true}]}}}}}"#) }
    let desk = try await client(stub).loyaltyDesk(venueID: "venue")
    #expect(desk.canGiveStamps)
    #expect(desk.programs.first?.stampsRequired == 8)
    #expect(try sent(stub).variables["id"] as? String == "venue")

    let none = Stub { _ in .json(status: 200, body: #"{"data":{"venues":{"venue":{"loyalty":null}}}}"#) }
    let empty = try await client(none).loyaltyDesk(venueID: "venue")
    #expect(empty.programs.isEmpty && !empty.canGiveStamps)
}

@Test func doorStaffGiveAStampAndScanAReward() async throws {
    let stub = Stub { request in
        let query = (try? request.jsonBody()["query"] as? String) ?? ""
        if query.contains("grantLoyaltyStamp") {
            return .json(status: 200, body: #"{"data":{"grantLoyaltyStamp":{"code":"AKG1.3b8f4c1e-7a2d-4f60-9c15-0d2e6a7b8c9d.s3cret","expiresAt":"2026-11-30T07:02:00Z"}}}"#)
        }
        return .json(status: 200, body: #"{"data":{"redeemLoyaltyReward":{"result":{"outcome":"VALID","message":"A free well drink · Regulars"}}}}"#)
    }
    let venues = client(stub)

    let grant = try await venues.grantLoyaltyStamp(programID: "p1", venueID: "venue")
    #expect(grant.code.hasPrefix("AKG1."))
    var request = try sent(stub)
    #expect(request.input["programId"] as? String == "p1" && request.input["venueId"] as? String == "venue")
    // Nothing about the guest goes with it.
    #expect(Set(request.input.keys) == ["programId", "venueId"])

    let redemption = try await venues.redeemLoyaltyReward(code: "AKT1.abc", venueID: "venue")
    #expect(redemption.isGood && redemption.message.hasPrefix("A free well drink"))
    request = try sent(stub)
    #expect(Set(request.input.keys) == ["code", "venueId"])
}

@Test func aRewardThatIsNotGoodSaysWhy() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"{"data":{"redeemLoyaltyReward":{"result":{"outcome":"SOMETHING_NEW","message":"Ask a manager"}}}}"#) }
    let redemption = try await client(stub).redeemLoyaltyReward(code: "AKT1.abc", venueID: "venue")
    #expect(redemption.outcome == nil && !redemption.isGood)
    #expect(redemption.message == "Ask a manager")
}
