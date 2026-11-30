@testable import AudienceCore
import Foundation
import Testing
@testable import AudienceKit

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private func data(_ base64: String) -> Data { Data(base64Encoded: base64)! }

private func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

private func bigHex(_ text: String) -> BigUInt {
    var bytes: [UInt8] = []
    var digits = Array(text)
    if digits.count % 2 == 1 { digits.insert("0", at: 0) }
    for index in stride(from: 0, to: digits.count, by: 2) {
        bytes.append(UInt8(String(digits[index ... index + 1]), radix: 16)!)
    }
    return BigUInt(Data(bytes))
}

private let vectorKey = try! BlindRSA.PublicKey(base64: LoyaltyVectors.publicKey)

/// The server's half, for tests: signs a blinded value with the vectors' private key.
private func serverSign(_ blinded: Data) -> Data {
    BigUInt(blinded).power(bigHex(LoyaltyVectors.privateExponentHex), mod: vectorKey.modulus).bytes(count: 256)!
}

private let programID = "3b8f4c1e-7a2d-4f60-9c15-0d2e6a7b8c9d"
private let rewardKeyID = "7c1d2e3f-4a5b-4c6d-8e7f-90a1b2c3d4e5"

private func program(stamps: Int = 2) -> LoyaltyProgram {
    LoyaltyProgram(id: programID, name: "Stonewall Regulars", stampsRequired: stamps, reward: "A free well drink",
                   keys: [LoyaltyKey(id: LoyaltyVectors.keyID, kind: .stamp, publicKey: LoyaltyVectors.publicKey,
                                     issuing: true),
                          LoyaltyKey(id: rewardKeyID, kind: .reward, publicKey: LoyaltyVectors.publicKey,
                                     issuing: true)])
}

/// A server that signs whatever is asked, as the API does for a good grant or a full card.
private func signingStub(failFirstReward: Bool = false) -> Stub {
    let failed = Counter()
    return Stub { request in
        let body = (try? request.jsonBody()) ?? [:]
        let blinded = Data(base64Encoded: body["blinded"] as? String ?? "") ?? Data()
        let isReward = request.path.hasSuffix("/v1/loyalty/rewards")
        if isReward, failFirstReward, failed.next() == 1 { return .failure(URLError(.networkConnectionLost)) }
        let keyID = isReward ? rewardKeyID : LoyaltyVectors.keyID
        return .json(status: 200, body: #"{"key_id":"\#(keyID)","blind_signature":"\#(serverSign(blinded).base64EncodedString())"}"#)
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func next() -> Int { lock.withLock { count += 1; return count } }
}

private func wallet(_ stub: Stub, store: any LoyaltyTokenStore = InMemoryLoyaltyTokenStore()) -> LoyaltyWallet {
    LoyaltyWallet(service: LoyaltyTokenService(baseURL: stub.baseURL, urlSession: stub.session), store: store)
}

@Test func sha384AndItsHMACMatchTheServers() {
    #expect(hex(SHA384.hash(Data("abc".utf8))) == LoyaltyVectors.sha384ABC)
    #expect(hex(SHA384.hash(Data(String(repeating: "a", count: 300).utf8))) == LoyaltyVectors.sha384Long)
    let key = Data(String(repeating: "k", count: 32).utf8)
    #expect(hex(SHA384.hmac(key: key, message: Data("loyalty:program-1".utf8))) == LoyaltyVectors.hmac)
    let long = Data(String(repeating: "k", count: 200).utf8)
    #expect(hex(SHA384.hmac(key: long, message: Data("loyalty:program-1".utf8))) == LoyaltyVectors.hmacLongKey)
}

@Test func bigNumbersDivideAndInvert() {
    let modulus = vectorKey.modulus
    let random = BigUInt(data(LoyaltyVectors.random))
    let product = random * modulus + random
    let (quotient, remainder) = product.dividedBy(modulus)
    #expect(quotient == random)
    #expect(remainder == random)
    #expect((product * product).dividedBy(product).quotient == product)
    #expect(BigUInt(Data([0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]))
        .dividedBy(BigUInt(Data([0xff, 0xff, 0xff, 0xff, 0xff]))).remainder == BigUInt(Data([0x01, 0x00, 0x00, 0x00])))

    let inverse = random.inverse(mod: modulus)
    #expect(inverse?.bytes(count: 256) == data(LoyaltyVectors.inverse))
    #expect(inverse?.multiplied(by: random, mod: modulus) == .one)
    #expect(BigUInt(Data([6])).inverse(mod: BigUInt(Data([9]))) == nil)
    #expect(random.bytes(count: 8) == nil)
}

@Test func blindsUnblindsAndVerifiesExactlyAsTheServerDoes() throws {
    let message = data(LoyaltyVectors.message)
    let pending = try #require(BlindRSA.blind(message, for: vectorKey, random: BigUInt(data(LoyaltyVectors.random)),
                                              salt: data(LoyaltyVectors.salt)))
    #expect(pending.blinded == data(LoyaltyVectors.blinded))

    let signature = try BlindRSA.finalize(pending, blindSignature: data(LoyaltyVectors.blindSignature))
    #expect(signature == data(LoyaltyVectors.signature))
    #expect(BlindRSA.verify(signature, of: message, key: vectorKey))
    #expect(!BlindRSA.verify(signature, of: message + Data([0]), key: vectorKey))
    var forged = signature
    forged[10] ^= 1
    #expect(!BlindRSA.verify(forged, of: message, key: vectorKey))
    #expect(throws: BlindRSA.Failure.badSignature) {
        try BlindRSA.finalize(pending, blindSignature: data(LoyaltyVectors.signature))
    }
}

@Test func freshBlindingHidesTheMessageAndStillFinishes() throws {
    let message = Data("a token only this phone knows".utf8)
    let first = BlindRSA.blind(message, for: vectorKey)
    let second = BlindRSA.blind(message, for: vectorKey)
    #expect(first.blinded != second.blinded)
    #expect(first.blinded.count == 256)

    let signature = try BlindRSA.finalize(first, blindSignature: serverSign(first.blinded))
    #expect(BlindRSA.verify(signature, of: message, key: vectorKey))
}

@Test func refusesKeysThatAreNotRSA2048() {
    #expect(throws: BlindRSA.Failure.badKey) { try BlindRSA.PublicKey(base64: "bm90IGEga2V5") }
    #expect(throws: BlindRSA.Failure.badKey) { try BlindRSA.PublicKey(base64: "not base64") }
    #expect(vectorKey.size == 256)
}

@Test func tokensReadAndWriteTheServersText() throws {
    let token = try #require(LoyaltyToken(LoyaltyVectors.token))
    #expect(token.keyID == LoyaltyVectors.keyID)
    #expect(token.nonce == data(LoyaltyVectors.nonce))
    #expect(token.signature == data(LoyaltyVectors.signature))
    #expect(token.text == LoyaltyVectors.token)
    #expect(LoyaltyToken.message(keyID: token.keyID, nonce: token.nonce) == data(LoyaltyVectors.message))
    #expect(LoyaltyToken("AKT1.short") == nil)
    #expect(LoyaltyToken("HMC1.something") == nil)
    #expect(LoyaltyStampCode("AKG1.\(programID).s3cret")?.programID == programID)
    #expect(LoyaltyStampCode("AKG1.not-a-program.s3cret") == nil)
}

@Test func aWholeCardStampsThenARewardToShow() async throws {
    let stub = signingStub()
    let wallet = wallet(stub)
    let program = program()

    #expect(try await wallet.card(for: program).stamps == 0)
    try await wallet.collectStamp(code: "AKG1.\(programID).one", program: program)
    var card = try await wallet.collectStamp(code: "AKG1.\(programID).two", program: program)
    #expect(card.stamps == 2)
    #expect(card.canClaimReward)

    card = try await wallet.claimReward(program: program)
    #expect(card.stamps == 0)
    let reward = try #require(card.rewards.first.flatMap(LoyaltyToken.init))
    #expect(reward.keyID == rewardKeyID)
    let message = try #require(LoyaltyToken.message(keyID: rewardKeyID, nonce: reward.nonce))
    #expect(BlindRSA.verify(reward.signature, of: message, key: vectorKey))

    try await wallet.removeReward(card.rewards[0], program: program)
    #expect(try await wallet.card(for: program).rewards.isEmpty)
}

@Test func tokenCallsCarryNothingAboutThePhoneOrTheSession() async throws {
    let stub = signingStub()
    let program = program()
    try await wallet(stub).collectStamp(code: "AKG1.\(programID).one", program: program)

    let request = try #require(stub.requests.first)
    #expect(request.method == "POST")
    #expect(request.path == "/v1/loyalty/stamps")
    #expect(request.header("Authorization") == nil)
    #expect(request.header("Cookie") == nil)
    #expect(request.header("User-Agent") == "AudienceKit-Loyalty")
    #expect(!request.headers.keys.contains { $0.lowercased().hasPrefix("x-") })
    let body = try request.jsonBody()
    #expect(Set(body.keys) == ["grant", "blinded"])
    #expect(body["grant"] as? String == "AKG1.\(programID).one")
    // What was sent is not the token, and doesn't contain its nonce.
    #expect(Data(base64Encoded: body["blinded"] as? String ?? "")?.count == 256)
}

@Test func aClaimThatLostItsConnectionIsSentAgainUnchanged() async throws {
    let stub = signingStub(failFirstReward: true)
    let store = InMemoryLoyaltyTokenStore()
    let wallet = wallet(stub, store: store)
    let program = program()
    try await wallet.collectStamp(code: "AKG1.\(programID).one", program: program)
    try await wallet.collectStamp(code: "AKG1.\(programID).two", program: program)

    await #expect(throws: URLError.self) { try await wallet.claimReward(program: program) }
    #expect(store.holdings(programID: programID).pendingReward != nil)
    #expect(try await wallet.card(for: program).stamps == 2)

    let card = try await wallet.claimReward(program: program)
    #expect(card.rewards.count == 1)
    #expect(store.holdings(programID: programID).pendingReward == nil)
    let rewards = stub.requests.filter { $0.path == "/v1/loyalty/rewards" }
    #expect(rewards.count == 2)
    #expect(try rewards[0].jsonBody()["blinded"] as? String == rewards[1].jsonBody()["blinded"] as? String)
    #expect(try rewards[0].jsonBody()["tokens"] as? [String] == rewards[1].jsonBody()["tokens"] as? [String])
}

@Test func refusalsComeBackAsTheServersWords() async throws {
    let stub = Stub { request in
        if request.path.hasSuffix("/rewards") {
            return .json(status: 422, body: #"{"error":"spent","message":"That stamp was already used"}"#)
        }
        return .json(status: 422, body: #"{"error":"used_grant","message":"That stamp was already collected"}"#)
    }
    let store = InMemoryLoyaltyTokenStore()
    let wallet = wallet(stub, store: store)
    let program = program(stamps: 1)

    await #expect(throws: LoyaltyRefusal(reason: "used_grant", message: "That stamp was already collected")) {
        try await wallet.collectStamp(code: "AKG1.\(programID).one", program: program)
    }
    await #expect(throws: LoyaltyError.notAStampCode) {
        try await wallet.collectStamp(code: "AKG1.\(rewardKeyID).one", program: program)
    }
    await #expect(throws: LoyaltyError.notEnoughStamps) { try await wallet.claimReward(program: program) }

    // A stamp the server says is used up is dropped, with the claim.
    var holdings = LoyaltyHoldings()
    holdings.stamps = [LoyaltyVectors.token]
    store.save(holdings, programID: programID)
    await #expect(throws: LoyaltyRefusal.self) { try await wallet.claimReward(program: program) }
    #expect(store.holdings(programID: programID) == LoyaltyHoldings())
}

@Test func stampsFromAKeyNoLongerHonoredDoNotCount() async throws {
    let store = InMemoryLoyaltyTokenStore()
    var holdings = LoyaltyHoldings()
    holdings.stamps = [LoyaltyVectors.token]
    store.save(holdings, programID: programID)
    let wallet = wallet(signingStub(), store: store)

    #expect(try await wallet.card(for: program()).stamps == 1)
    let rotated = LoyaltyProgram(id: programID, name: "Regulars", stampsRequired: 2, keys: [])
    #expect(try await wallet.card(for: rotated).stamps == 0)
    await #expect(throws: LoyaltyError.noKey) {
        try await wallet.collectStamp(code: "AKG1.\(programID).one", program: rotated)
    }
}

private let loyaltyAudienceID = "00000000-0000-4000-8000-000000000081"

private func loyaltyClient(_ stub: Stub) -> AudienceKitClient {
    let endpoint = URL(string: GraphQLEndpoint.consumer.path(audienceID: loyaltyAudienceID),
                       relativeTo: stub.baseURL)!.absoluteURL
    let store = InMemoryCredentialStore(credential: Credential(token: "session-token", userId: "u-1",
                                                               audienceId: loyaltyAudienceID, role: "member",
                                                               endpoint: endpoint))
    let configuration = AudienceKitConfiguration(baseURL: stub.baseURL, audienceID: loyaltyAudienceID)
    return AudienceKitClient(configuration: configuration, credentialStore: store, session: stub.session)
}

@Test func readsAVenuesProgramsAndToleratesAudiencesWithoutLoyalty() async throws {
    let stub = Stub { _ in
        .json(status: 200, body: #"{"data":{"venues":{"venue":{"id":"v1","loyalty":{"programs":[{"id":"\#(programID)","name":"Stonewall Regulars","kind":"PUNCH_CARD","provider":"AUDIENCEKIT","stampsRequired":8,"reward":"A free well drink","terms":null,"barcodeFormat":null,"vendor":null,"url":null,"keys":[{"id":"\#(LoyaltyVectors.keyID)","kind":"STAMP","publicKey":"\#(LoyaltyVectors.publicKey)","issuing":true},{"id":"\#(rewardKeyID)","kind":"SOMETHING_NEW","publicKey":"x","issuing":true}],"venues":[{"id":"v1"},{"id":"v2"}]},{"id":"p2","name":"Chain card","kind":"DISCOUNT_CARD","provider":"HOLOGRAM","stampsRequired":null,"reward":null,"terms":null,"barcodeFormat":null,"vendor":null,"url":null,"keys":[],"venues":[]}]}}}}}"#)
    }

    let programs = try await loyaltyClient(stub).loyaltyPrograms(venueID: "v1")

    #expect(programs.count == 2)
    #expect(programs[0].stampsRequired == 8)
    #expect(programs[0].venueIDs == ["v1", "v2"])
    #expect(programs[0].issuingKey(.stamp)?.id == LoyaltyVectors.keyID)
    #expect(programs[0].issuingKey(.reward) == nil)
    #expect(programs[1].kind == .discountCard)
    #expect(programs[1].provider == nil)

    let without = Stub { _ in
        .json(status: 200, body: #"{"errors":[{"message":"Field 'loyalty' doesn't exist on type 'Venue'","extensions":{"code":"undefinedField"}}]}"#)
    }
    #expect(try await loyaltyClient(without).loyaltyPrograms(venueID: "v1").isEmpty)
    let none = Stub { _ in .json(status: 200, body: #"{"data":{"venues":{"venue":{"id":"v1","loyalty":null}}}}"#) }
    #expect(try await loyaltyClient(none).loyaltyPrograms(venueID: "v1").isEmpty)
}

private struct VendorStub: LoyaltyProvider {
    let pseudonym: PairwisePseudonym

    func state(of program: LoyaltyProgram) async throws -> LoyaltyCardState {
        try LoyaltyCardState(enrolled: true, presentation: .qr(pseudonym.id(programID: program.id)))
    }

    func accept(_: String, for program: LoyaltyProgram) async throws -> LoyaltyCardState {
        try await state(of: program)
    }
}

@Test func oneSeamForTokensTheVenuesOwnCardAndVendors() async throws {
    let secrets = InMemoryLoyaltySecretStore()
    let stub = signingStub()
    let tokens = LoyaltyWallet(service: LoyaltyTokenService(baseURL: stub.baseURL, urlSession: stub.session),
                               store: secrets.tokens)
    var providers = LoyaltyProviders(wallet: tokens, cards: LoyaltyCardNumbers(secrets: secrets))
    providers.register(VendorStub(pseudonym: PairwisePseudonym(secrets: secrets)), vendor: "acme")

    let punch = program()
    let tokenProvider = try #require(providers.provider(for: punch))
    #expect(try await tokenProvider.state(of: punch).enrolled == false)
    let stamped = try await tokenProvider.accept("AKG1.\(programID).one", for: punch)
    #expect(stamped.progress?.held == 1)
    #expect(stamped.progress?.needed == 2)
    #expect(stamped.presentation == .none)

    let plastic = LoyaltyProgram(id: "card-1", name: "Discount card", kind: .discountCard, provider: .card,
                                 barcodeFormat: "code39")
    let cardProvider = try #require(providers.provider(for: plastic))
    #expect(try await cardProvider.state(of: plastic).presentation == .none)
    #expect(try await cardProvider.accept(" 0042 1337 ", for: plastic).presentation
        == .barcode("0042 1337", format: "code39"))
    #expect(try await cardProvider.state(of: plastic).enrolled)
    #expect(try await cardProvider.accept("", for: plastic).enrolled == false)

    let vendor = LoyaltyProgram(id: "vendor-1", name: "Acme", provider: .external, vendor: "acme")
    #expect(try await providers.provider(for: vendor)?.state(of: vendor).enrolled == true)
    #expect(providers.provider(for: LoyaltyProgram(id: "x", name: "Other", provider: .external, vendor: "nobody")) == nil)
    #expect(providers.provider(for: LoyaltyProgram(id: "y", name: "Newer", provider: nil)) == nil)
    // The wallet's tokens went into the same on-device store.
    #expect(try secrets.tokens.holdings(programID: programID).stamps.count == 1)
}

@Test func pseudonymsAreStablePerProgramAndUnrelatedAcrossPrograms() throws {
    let secrets = InMemoryLoyaltySecretStore()
    let pseudonym = PairwisePseudonym(secrets: secrets)

    let first = try pseudonym.id(programID: "Program-A")
    #expect(first.count == 64)
    #expect(try pseudonym.id(programID: "program-a") == first)
    #expect(try pseudonym.id(programID: "program-b") != first)
    #expect(try PairwisePseudonym(secrets: InMemoryLoyaltySecretStore()).id(programID: "program-a") != first)

    // Its secret is the server's HMAC-SHA-384, so a vendor could check the construction, never the guest.
    secrets.set(Data(String(repeating: "k", count: 32).utf8), for: PairwisePseudonym.secretName)
    #expect(try pseudonym.id(programID: "program-1") == String(LoyaltyVectors.hmac.prefix(64)))
    try pseudonym.reset()
    #expect(try pseudonym.id(programID: "program-1") != String(LoyaltyVectors.hmac.prefix(64)))
}
