@testable import AudienceCore
import Foundation
import Testing
@testable import AudienceKit

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private let vectorKey = try! BlindRSA.PublicKey(base64: LoyaltyVectors.publicKey)

private func bigHex(_ text: String) -> BigUInt {
    var bytes: [UInt8] = []
    var digits = Array(text)
    if digits.count % 2 == 1 { digits.insert("0", at: 0) }
    for index in stride(from: 0, to: digits.count, by: 2) {
        bytes.append(UInt8(String(digits[index ... index + 1]), radix: 16)!)
    }
    return BigUInt(Data(bytes))
}

/// The server's half, for tests: signs a blinded value with the vectors' private key.
private func serverSign(_ blinded: String) -> String {
    BigUInt(Data(base64Encoded: blinded) ?? Data())
        .power(bigHex(LoyaltyVectors.privateExponentHex), mod: vectorKey.modulus).bytes(count: 256)!
        .base64EncodedString()
}

private let programID = "3b8f4c1e-7a2d-4f60-9c15-0d2e6a7b8c9d"
private let periodOne = "11111111-1111-4111-8111-111111111111"
private let periodTwo = "22222222-2222-4222-8222-222222222222"
private let showOne = "33333333-3333-4333-8333-333333333333"
private let showTwo = "44444444-4444-4444-8444-444444444444"
private let stampKey = "55555555-5555-4555-8555-555555555555"
private let activityKey = "66666666-6666-4666-8666-666666666666"
private let tipKey = "77777777-7777-4777-8777-777777777777"

private func key(_ id: String, _ kind: LoyaltyTokenKind, _ issuing: Bool = true, cents: Int? = nil) -> LoyaltyKey {
    LoyaltyKey(id: id, kind: kind, publicKey: LoyaltyVectors.publicKey, issuing: issuing, cents: cents)
}

/// A discount card program in its first or second period: each period has its own card and pass keys.
private func cardProgram(period: Int) -> LoyaltyProgram {
    LoyaltyProgram(id: programID, name: "Stonewall Card", kind: .discountCard, reward: "10% off drinks",
                   keys: [key(periodOne, .card, period == 1), key(showOne, .show, period == 1)]
                       + (period == 2 ? [key(periodTwo, .card), key(showTwo, .show)] : []),
                   cardUses: 3, cardWeeks: 4)
}

private func punchCard() -> LoyaltyProgram {
    LoyaltyProgram(id: programID, name: "Stonewall Regulars", stampsRequired: 2, reward: "A free well drink",
                   keys: [key(stampKey, .stamp), key(activityKey, .activity)], activityDays: 2)
}

private func tipsProgram() -> LoyaltyProgram {
    LoyaltyProgram(id: programID, name: "Stonewall Tips", kind: .tips, keys: [key(tipKey, .tip100, cents: 100)])
}

private final class Tally: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var value = 1
    func next() -> Int { lock.withLock { count += 1; return count } }
    var period: Int {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

/// A server that signs whatever is asked, with the keys of the period it is in.
private func signingStub(_ tally: Tally = Tally(), failFirst: String? = nil) -> Stub {
    Stub { request in
        let body = (try? request.jsonBody()) ?? [:]
        func signatures(_ name: String) -> String {
            (body[name] as? [String] ?? []).map { "\"\(serverSign($0))\"" }.joined(separator: ",")
        }
        if let failFirst, request.path.hasSuffix(failFirst), tally.next() == 1 {
            return .failure(URLError(.networkConnectionLost))
        }
        if request.path.hasSuffix("/v1/loyalty/cards") {
            let (card, show) = tally.period == 1 ? (periodOne, showOne) : (periodTwo, showTwo)
            return .json(status: 200, body: #"{"card_key_id":"\#(card)","card_signature":"\#(serverSign(body["blinded_card"] as? String ?? ""))","key_id":"\#(show)","blind_signatures":[\#(signatures("blinded"))]}"#)
        }
        if request.path.hasSuffix("/v1/loyalty/tips") {
            if body["grant"] == nil { return .json(status: 200, body: #"{"given":\#((body["tokens"] as? [String] ?? []).count),"cents":200}"#) }
            return .json(status: 200, body: #"{"key_id":"\#(tipKey)","blind_signatures":[\#(signatures("blinded"))]}"#)
        }
        if request.path.hasSuffix("/v1/loyalty/stamps") {
            return .json(status: 200, body: #"{"key_id":"\#(stampKey)","blind_signature":"\#(serverSign(body["blinded"] as? String ?? ""))"}"#)
        }
        // The one signed-in call: an activity token.
        let input = (body["variables"] as? [String: Any])?["input"] as? [String: Any] ?? [:]
        return .json(status: 200, body: #"{"data":{"signLoyaltyActivity":{"keyId":"\#(activityKey)","blindSignature":"\#(serverSign(input["blinded"] as? String ?? ""))"}}}"#)
    }
}

private func wallet(_ stub: Stub, store: any LoyaltyTokenStore = InMemoryLoyaltyTokenStore()) -> LoyaltyWallet {
    LoyaltyWallet(service: LoyaltyTokenService(baseURL: stub.baseURL, urlSession: stub.session), store: store)
}

private func verified(_ text: String, keyID: String) throws -> Bool {
    let token = try #require(LoyaltyToken(text))
    let message = try #require(LoyaltyToken.message(keyID: keyID, nonce: token.nonce))
    return token.keyID == keyID && BlindRSA.verify(token.signature, of: message, key: vectorKey)
}

@Test func aDiscountCardIsACardAndABatchOfPasses() async throws {
    let stub = signingStub()
    let wallet = wallet(stub)
    let program = cardProgram(period: 1)
    #expect(try await !wallet.discountCard(for: program).isHeld)

    let card = try await wallet.claimDiscountCard(code: "AKC1.\(programID).flyer", program: program)
    #expect(card.isHeld && !card.needsRenewal)
    #expect(card.passes.count == 3)
    #expect(try verified(card.passes[0], keyID: showOne))

    let body = try #require(stub.requests.first).jsonBody()
    #expect(Set(body.keys) == ["grant", "blinded_card", "blinded"])
    #expect(stub.requests[0].header("Authorization") == nil)

    try await wallet.removeDiscountPass(card.passes[0], program: program)
    #expect(try await wallet.discountCard(for: program).passes.count == 2)
    await #expect(throws: LoyaltyError.noCard) { try await wallet.renewDiscountCard(program: program) }
}

@Test func aNewPeriodTradesTheCardForANewOneAndSurvivesALostAnswer() async throws {
    let tally = Tally()
    let stub = signingStub(tally)
    let store = InMemoryLoyaltyTokenStore()
    let wallet = wallet(stub, store: store)
    try await wallet.claimDiscountCard(code: "AKG1.\(programID).door", program: cardProgram(period: 1))
    let old = try #require(store.holdings(programID: programID).card)

    tally.period = 2
    let program = cardProgram(period: 2)
    #expect(try await wallet.discountCard(for: program).needsRenewal)
    let renewed = try await wallet.renewDiscountCard(program: program)
    #expect(!renewed.needsRenewal)
    // Last period's three passes are still honored for now, and this period's three are new.
    #expect(renewed.passes.count == 6)
    #expect(try verified(renewed.passes[5], keyID: showTwo))
    #expect(try verified(#require(store.holdings(programID: programID).card), keyID: periodTwo))

    let sent = try #require(stub.requests.last).jsonBody()
    #expect(sent["card"] as? String == old && sent["program_id"] as? String == programID && sent["grant"] == nil)
}

@Test func aRenewalThatLostItsConnectionIsSentAgainUnchanged() async throws {
    let tally = Tally()
    let store = InMemoryLoyaltyTokenStore()
    let first = wallet(signingStub(tally), store: store)
    try await first.claimDiscountCard(code: "AKG1.\(programID).door", program: cardProgram(period: 1))

    tally.period = 2
    let flaky = signingStub(tally, failFirst: "/v1/loyalty/cards")
    let wallet = wallet(flaky, store: store)
    await #expect(throws: URLError.self) { try await wallet.renewDiscountCard(program: cardProgram(period: 2)) }
    #expect(store.holdings(programID: programID).pendingCard != nil)
    try await wallet.renewDiscountCard(program: cardProgram(period: 2))
    #expect(store.holdings(programID: programID).pendingCard == nil)
    #expect(try flaky.requests[0].jsonBody()["blinded_card"] as? String
        == flaky.requests[1].jsonBody()["blinded_card"] as? String)
}

@Test func daysInTheAppTradeForAStampWithNoSession() async throws {
    let stub = signingStub()
    let wallet = wallet(stub)
    let program = punchCard()
    let audienceID = "00000000-0000-4000-8000-000000000082"
    let endpoint = URL(string: GraphQLEndpoint.consumer.path(audienceID: audienceID),
                       relativeTo: stub.baseURL)!.absoluteURL
    let credentials = InMemoryCredentialStore(credential: Credential(token: "session-token", userId: "u-1",
                                                                     audienceId: audienceID, role: "member",
                                                                     endpoint: endpoint))
    let session = AudienceKitClient(configuration: AudienceKitConfiguration(baseURL: stub.baseURL, audienceID: audienceID),
                                    credentialStore: credentials, session: stub.session)
    let monday = Date(timeIntervalSince1970: 1_796_000_000)

    #expect(try await wallet.collectActivity(program: program, session: session, on: monday) == 1)
    // The same day again asks for nothing.
    #expect(try await wallet.collectActivity(program: program, session: session, on: monday.addingTimeInterval(60)) == 1)
    #expect(stub.requests.count == 1)
    await #expect(throws: LoyaltyError.notEnoughDays) { try await wallet.tradeActivity(program: program) }
    #expect(try await wallet.collectActivity(program: program, session: session, on: monday.addingTimeInterval(86400)) == 2)

    let card = try await wallet.tradeActivity(program: program)
    #expect(card.stamps == 1)
    #expect(try await wallet.activityDays(for: program) == 0)
    let trade = try #require(stub.requests.last)
    #expect(trade.path == "/v1/loyalty/stamps" && trade.header("Authorization") == nil)
    #expect(try Set(trade.jsonBody().keys) == ["program_id", "activity", "blinded"])
}

@Test func tipsAreBoughtWithACodeAndGivenToAPerformer() async throws {
    let stub = signingStub()
    let wallet = wallet(stub)
    let program = tipsProgram()
    await #expect(throws: LoyaltyError.notATipCode) {
        try await wallet.collectTips(code: "AKG1.\(programID).plain", program: program)
    }

    let tips = try await wallet.collectTips(code: "AKG1.\(programID).s3cret.3x100", program: program)
    #expect(tips.map(\.cents) == [100, 100, 100])
    #expect(try verified(tips[0].token, keyID: tipKey))

    #expect(try await wallet.giveTips(Array(tips.prefix(2)), to: "person", at: "venue", program: program) == 200)
    #expect(try await wallet.tips(for: program).count == 1)
    let gift = try #require(stub.requests.last)
    #expect(gift.header("Authorization") == nil)
    let body = try gift.jsonBody()
    #expect(Set(body.keys) == ["program_id", "venue_id", "person_id", "tokens"])
    #expect(body["person_id"] as? String == "person")
}

@Test func codesSayWhatTheyAre() {
    #expect(LoyaltyStampCode("AKG1.\(programID).s3cret")?.isClaimCode == false)
    #expect(LoyaltyStampCode("AKC1.\(programID).flyer")?.isClaimCode == true)
    let tips = LoyaltyStampCode("AKG1.\(programID).s3cret.5x500")
    #expect(tips?.tipCount == 5 && tips?.tipCents == 500)
    #expect(LoyaltyStampCode("AKX1.\(programID).s3cret") == nil)
    #expect(LoyaltyTokenKind(tipCents: 2000) == .tip2000 && LoyaltyTokenKind(tipCents: 250) == nil)
}

@Test func aCardSavedBeforeDiscountCardsStillReads() throws {
    let old = Data(#"{"stamps":["a"],"rewards":[]}"#.utf8)
    let holdings = try JSONDecoder().decode(LoyaltyHoldings.self, from: old)
    #expect(holdings.stamps == ["a"] && holdings.card == nil && holdings.tips.isEmpty)
}

@Test func loyaltyCardsRefusalsAndInvalidCodesCleanUpPendingRequests() async throws {
    let refusedStub = Stub { request in
        if request.path.contains("/graphql") {
            return .json(status: 200, body: #"{"errors":[{"message":"Already counted today"}]}"#)
        }
        return .json(status: 422, body: #"{"error":"spent","message":"Already used"}"#)
    }
    let store = InMemoryLoyaltyTokenStore()
    let w = wallet(refusedStub, store: store)
    let cardProg = cardProgram(period: 1)

    await #expect(throws: LoyaltyError.notAStampCode) {
        try await w.claimDiscountCard(code: "not-a-code", program: cardProg)
    }
    #expect(try await w.finishGift(tipsProgram()) == 0)
    #expect(try await w.giveTips([], to: "person", at: "venue", program: tipsProgram()) == 0)

    // A program without activityDays throws noKey before touching the network.
    let noActivityProg = LoyaltyProgram(id: programID, name: "Plain", stampsRequired: 2, reward: "Drink", keys: [])
    let audienceID = "00000000-0000-4000-8000-000000000082"
    let endpoint = URL(string: GraphQLEndpoint.consumer.path(audienceID: audienceID), relativeTo: refusedStub.baseURL)!.absoluteURL
    let session = AudienceKitClient(
        configuration: AudienceKitConfiguration(baseURL: refusedStub.baseURL, audienceID: audienceID),
        credentialStore: InMemoryCredentialStore(credential: Credential(token: "t", userId: "u", audienceId: audienceID, role: "member", endpoint: endpoint)),
        session: refusedStub.session
    )
    await #expect(throws: LoyaltyError.noKey) {
        try await w.collectActivity(program: noActivityProg, session: session)
    }
    await #expect(throws: LoyaltyError.noKey) {
        try await w.tradeActivity(program: noActivityProg)
    }

    // Pre-seeded pending requests drop cleanly on server refusal (no RSA blinding needed).
    let dummyBlank = LoyaltyBlank(keyID: periodOne, nonce: Data(repeating: 1, count: 32),
                                  blinded: Data(repeating: 2, count: 32), inverse: Data(repeating: 3, count: 32))
    var cardHoldings = LoyaltyHoldings()
    cardHoldings.card = "old-card"
    cardHoldings.pendingCard = LoyaltyPendingBatch(card: dummyBlank, blanks: [dummyBlank], spend: ["old-card"], code: nil)
    store.save(cardHoldings, programID: programID)
    await #expect(throws: LoyaltyRefusal.self) {
        try await w.renewDiscountCard(program: cardProgram(period: 2))
    }
    #expect(store.holdings(programID: programID).pendingCard == nil)
    #expect(store.holdings(programID: programID).card == nil)

    var activityHoldings = LoyaltyHoldings()
    activityHoldings.activity = ["act-1", "act-2"]
    activityHoldings.pendingActivity = LoyaltyPendingBatch(blanks: [dummyBlank], code: LoyaltyWallet.day(Date()))
    activityHoldings.pendingActivityStamp = LoyaltyPendingBatch(blanks: [dummyBlank], spend: ["act-1", "act-2"])
    store.save(activityHoldings, programID: programID)
    await #expect(throws: AudienceKitError.self) {
        try await w.collectActivity(program: punchCard(), session: session)
    }
    #expect(store.holdings(programID: programID).pendingActivity == nil)
    await #expect(throws: LoyaltyRefusal.self) {
        try await w.tradeActivity(program: punchCard())
    }
    #expect(store.holdings(programID: programID).pendingActivityStamp == nil)
    #expect(store.holdings(programID: programID).activity.isEmpty)

    var tipHoldings = LoyaltyHoldings()
    tipHoldings.tips = ["tip-1"]
    tipHoldings.pendingTips = LoyaltyPendingBatch(blanks: [dummyBlank], code: "AKG1.\(programID).s3cret.1x100")
    tipHoldings.pendingGift = LoyaltyPendingGift(tokens: ["tip-1"], venueID: "v1", personID: "p1")
    store.save(tipHoldings, programID: programID)
    await #expect(throws: LoyaltyRefusal.self) {
        try await w.collectTips(code: "AKG1.\(programID).s3cret.1x100", program: tipsProgram())
    }
    #expect(store.holdings(programID: programID).pendingTips == nil)
    await #expect(throws: LoyaltyRefusal.self) {
        try await w.finishGift(tipsProgram())
    }
    #expect(store.holdings(programID: programID).pendingGift == nil)
    #expect(store.holdings(programID: programID).tips.isEmpty)
}
