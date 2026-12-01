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

@Test func managersRegisterTagsMakeClaimCodesAndReadTotals() async throws {
    let stub = Stub { request in
        let query = (try? request.jsonBody()["query"] as? String) ?? ""
        if query.contains("saveLoyaltyTapTag") {
            return .json(status: 200, body: #"{"data":{"saveLoyaltyTapTag":{"tag":{"id":"t1","uid":"04a1b2c3d4e5f6","label":"Front bar","taps":0}}}}"#)
        }
        if query.contains("createLoyaltyClaimCode") {
            return .json(status: 200, body: #"{"data":{"createLoyaltyClaimCode":{"code":"AKC1.p1.flyer","claimCode":{"id":"c1","label":"Pride flyer","maxClaims":50,"claims":0,"expiresAt":null}}}}"#)
        }
        if query.contains("totals(") {
            return .json(status: 200, body: #"{"data":{"venues":{"venue":{"loyalty":{"programs":[{"id":"p1","totals":{"days":30,"stampsGiven":12,"rewardsClaimed":1,"rewardsRedeemed":1,"regularTrades":0,"passesScanned":0,"cardsRenewed":0,"discountsGiven":0}}]}}}}}"#)
        }
        return .json(status: 200, body: #"{"data":{"venues":{"venue":{"loyalty":{"hasBeacon":false,"tapTags":[]}}}}}"#)
    }
    let venues = client(stub)

    let tag = try await venues.saveLoyaltyTapTag(venueID: "venue", uid: "04A1B2C3D4E5F6", metaKey: "00", fileKey: "11",
                                                 label: "Front bar")
    #expect(tag.label == "Front bar")
    #expect(Set(try sent(stub).input.keys) == ["venueId", "uid", "metaKey", "fileKey", "label"])

    let made = try await venues.createLoyaltyClaimCode(programID: "p1", maxClaims: 50, label: "Pride flyer")
    #expect(made.code.hasPrefix("AKC1.") && made.claimCode.maxClaims == 50)

    #expect(try await venues.loyaltyTotals(programID: "p1", venueID: "venue")?.stampsGiven == 12)
    #expect(try await venues.loyaltyTotals(programID: "other", venueID: "venue") == nil)
    let proofs = try await venues.loyaltyProofs(venueID: "venue")
    #expect(proofs.tapTags.isEmpty && !proofs.hasBeacon)
}

@Test func doorStaffSellTipsAndManagersSettleThem() async throws {
    let stub = Stub { request in
        let query = (try? request.jsonBody()["query"] as? String) ?? ""
        if query.contains("grantLoyaltyTips") {
            return .json(status: 200, body: #"{"data":{"grantLoyaltyTips":{"code":"AKG1.p1.s3cret.5x100","expiresAt":"2026-11-30T07:02:00Z"}}}"#)
        }
        return .json(status: 200, body: #"{"data":{"venues":{"venue":{"loyalty":{"programs":[{"id":"p1","tipStatement":{"from":"2026-11-30","to":"2026-11-30","givenCents":300,"soldCents":500,"given":[{"count":3,"cents":300,"person":{"id":"dj","name":"DUGAN"}}],"sold":[{"count":5,"cents":500,"staff":{"id":"u1","name":"Sam"}}]}}]}}}}}"#)
    }
    let venues = client(stub)

    let sale = try await venues.grantLoyaltyTips(programID: "p1", venueID: "venue", count: 5, cents: 100)
    #expect(sale.code.hasSuffix(".5x100"))
    // Who bought them is never sent.
    #expect(Set(try sent(stub).input.keys) == ["programId", "venueId", "count", "cents"])

    let statement = try #require(try await venues.loyaltyTipStatement(programID: "p1", venueID: "venue"))
    #expect(statement.givenCents == 300 && statement.soldCents == 500)
    #expect(statement.given.first?.person?.name == "DUGAN" && statement.sold.first?.staff?.name == "Sam")
}
