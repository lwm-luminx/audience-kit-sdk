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
private let weekOne = "11111111-1111-4111-8111-111111111111"
private let weekTwo = "22222222-2222-4222-8222-222222222222"
private let regularKeyID = "7c1d2e3f-4a5b-4c6d-8e7f-90a1b2c3d4e5"

/// The program in its first or second week: each week's visits are signed by that week's key.
private func program(week: Int, proof: LoyaltyVisitProof = .beacon) -> LoyaltyProgram {
    func key(_ id: String, _ kind: LoyaltyTokenKind, _ issuing: Bool) -> LoyaltyKey {
        LoyaltyKey(id: id, kind: kind, publicKey: LoyaltyVectors.publicKey, issuing: issuing)
    }
    return LoyaltyProgram(id: programID, name: "Stonewall Regulars", stampsRequired: 2, reward: "A free well drink",
                          keys: [key(weekOne, .visit, week == 1), key(weekTwo, .visit, week == 2),
                                 key(regularKeyID, .regular, true)],
                          regularWeeks: 2, regularPerk: "Regulars' price on wells", regularProof: proof)
}

/// A server that signs whatever is asked, with whichever key is signing visits that week.
private func signingStub(visitKey: @escaping @Sendable () -> String, failFirstTrade: Bool = false) -> Stub {
    let failed = Tally()
    return Stub { request in
        let body = (try? request.jsonBody()) ?? [:]
        if request.path.hasSuffix("/v1/loyalty/regulars") {
            if failFirstTrade, failed.next() == 1 { return .failure(URLError(.networkConnectionLost)) }
            let signatures = (body["blinded"] as? [String] ?? []).map { "\"\(serverSign($0))\"" }
            return .json(status: 200,
                         body: #"{"key_id":"\#(regularKeyID)","blind_signatures":[\#(signatures.joined(separator: ","))]}"#)
        }
        return .json(status: 200, body: #"{"key_id":"\#(visitKey())","blind_signature":"\#(serverSign(body["blinded"] as? String ?? ""))"}"#)
    }
}

private final class Tally: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var text = weekOne
    func next() -> Int { lock.withLock { count += 1; return count } }
    var week: String {
        get { lock.withLock { text } }
        set { lock.withLock { text = newValue } }
    }
}

/// Keys that never leave the test: each "signature" names the key and the message, so a test can see what was signed.
private final class FakeHolderKeys: LoyaltyHolderKeys, @unchecked Sendable {
    private let lock = NSLock()
    private var keys: [String: Data] = [:]

    func makeKey(named name: String) -> Data {
        let publicKey = Data([4]) + SHA384.hash(Data(name.utf8)) + Data(count: 16)
        lock.withLock { keys[name] = publicKey }
        return publicKey
    }

    func sign(_ message: Data, keyNamed name: String) throws -> Data {
        guard lock.withLock({ keys[name] }) != nil else { throw LoyaltyError.noHolderKeys }
        return Data(name.utf8) + Data([0]) + message
    }

    func removeKey(named name: String) { lock.withLock { keys[name] = nil } }

    var names: [String] { lock.withLock { keys.keys.sorted() } }
}

private func wallet(_ stub: Stub, keys: FakeHolderKeys?, store: any LoyaltyTokenStore = InMemoryLoyaltyTokenStore())
    -> LoyaltyWallet
{
    LoyaltyWallet(service: LoyaltyTokenService(baseURL: stub.baseURL, urlSession: stub.session), store: store,
                  holderKeys: keys)
}

private let frame = Data("a fresh frame".utf8)

@Test func visitsInTwoWeeksBecomePassesThatAreShownOnce() async throws {
    let week = Tally()
    let stub = signingStub(visitKey: { week.week })
    let keys = FakeHolderKeys()
    let store = InMemoryLoyaltyTokenStore()
    let wallet = wallet(stub, keys: keys, store: store)

    var standing = try await wallet.collectVisit(program: program(week: 1), venueID: "v1", beaconFrame: frame)
    #expect(standing.weeks == 1)
    #expect(!standing.canBecomeRegular)
    // The same week again asks the server for nothing.
    try await wallet.collectVisit(program: program(week: 1), venueID: "v1", beaconFrame: frame)
    #expect(stub.requests.count == 1)

    week.week = weekTwo
    standing = try await wallet.collectVisit(program: program(week: 2), venueID: "v1", beaconFrame: frame)
    #expect(standing.weeks == 2)
    #expect(standing.canBecomeRegular)

    // Each visit's nonce is tied to its own key, and verifies as the server's signature.
    for visit in store.holdings(programID: programID).visits {
        let token = try #require(LoyaltyToken(visit.token))
        #expect(token.nonce == LoyaltyHolder.nonce(publicKey: visit.publicKey))
        let message = try #require(LoyaltyToken.message(keyID: token.keyID, nonce: token.nonce))
        #expect(BlindRSA.verify(token.signature, of: message, key: vectorKey))
    }

    standing = try await wallet.becomeRegular(program: program(week: 2))
    #expect(standing.weeks == 0)
    #expect(standing.passes == 8)
    #expect(keys.names.count == 8)

    let trade = try #require(stub.requests.last).jsonBody()
    let blinded = try #require(trade["blinded"] as? [String])
    let visits = try #require(trade["visits"] as? [[String: String]])
    #expect(Set(trade.keys) == ["program_id", "visits", "blinded"])
    #expect(visits.count == 2)
    let message = LoyaltyHolder.tradeMessage(programID: programID, blinded: blinded.compactMap { Data(base64Encoded: $0) })
    for visit in visits {
        #expect(Set(visit.keys) == ["token", "key", "signature"])
        #expect(Data(base64Encoded: visit["signature"] ?? "")?.suffix(message.count) == message)
    }

    let shown = try #require(try await wallet.passToShow(program: program(week: 2),
                                                         at: Date(timeIntervalSince1970: 1_796_000_015)))
    let parts = shown.dropFirst(5).split(separator: ".").map(String.init)
    #expect(shown.hasPrefix("AKP1."))
    #expect(parts.count == 4)
    #expect(parts[2] == "59866667")
    let pass = try #require(LoyaltyToken("AKT1." + parts[0]))
    #expect(pass.keyID == regularKeyID)

    try await wallet.removePass(shown, program: program(week: 2))
    #expect(try await wallet.regularStanding(for: program(week: 2)).passes == 7)
    #expect(keys.names.count == 7)
}

@Test func visitCallsCarryOnlyTheProofTheProgramAsksFor() async throws {
    let stub = signingStub(visitKey: { weekOne })
    let tap = try #require(LoyaltyTap(url: URL(string: "https://audiencekit.com/t?p=EF963FF7828658A599F3041510671E88&c=94EED9EE65337086")!))
    #expect(tap.picc == "ef963ff7828658a599f3041510671e88")
    #expect(LoyaltyTap(url: URL(string: "https://audiencekit.com/t?p=nope&c=94EED9EE65337086")!) == nil)

    let tapOnly = program(week: 1, proof: .tap)
    await #expect(throws: LoyaltyError.noProof) {
        try await wallet(stub, keys: FakeHolderKeys()).collectVisit(program: tapOnly, venueID: "v1", beaconFrame: frame)
    }
    await #expect(throws: LoyaltyError.noHolderKeys) {
        try await wallet(stub, keys: nil).collectVisit(program: tapOnly, venueID: "v1", tap: tap)
    }
    #expect(stub.requests.isEmpty)

    try await wallet(stub, keys: FakeHolderKeys()).collectVisit(program: tapOnly, venueID: "v1", beaconFrame: frame,
                                                                 tap: tap)
    let request = try #require(stub.requests.first)
    #expect(request.path == "/v1/loyalty/visits")
    #expect(request.header("Authorization") == nil)
    let body = try request.jsonBody()
    #expect(Set(body.keys) == ["program_id", "venue_id", "tap", "blinded"])
    #expect(body["tap"] as? [String: String] == ["picc": tap.picc, "cmac": tap.cmac])

    try await wallet(stub, keys: FakeHolderKeys()).collectVisit(program: program(week: 1, proof: .beaconAndTap),
                                                                 venueID: "v1", beaconFrame: frame, tap: tap)
    let both = try #require(stub.requests.last).jsonBody()
    #expect(both["proof"] as? String == frame.base64EncodedString())
    #expect(both["tap"] != nil)
}

@Test func aTradeThatLostItsConnectionIsSentAgainUnchanged() async throws {
    let week = Tally()
    let stub = signingStub(visitKey: { week.week }, failFirstTrade: true)
    let store = InMemoryLoyaltyTokenStore()
    let wallet = wallet(stub, keys: FakeHolderKeys(), store: store)
    try await wallet.collectVisit(program: program(week: 1), venueID: "v1", beaconFrame: frame)
    week.week = weekTwo
    try await wallet.collectVisit(program: program(week: 2), venueID: "v1", beaconFrame: frame)

    await #expect(throws: URLError.self) { try await wallet.becomeRegular(program: program(week: 2)) }
    #expect(store.holdings(programID: programID).pendingRegular != nil)
    #expect(try await wallet.regularStanding(for: program(week: 2)).weeks == 2)

    #expect(try await wallet.becomeRegular(program: program(week: 2)).passes == 8)
    let trades = stub.requests.filter { $0.path == "/v1/loyalty/regulars" }
    #expect(trades.count == 2)
    #expect(try trades[0].jsonBody()["blinded"] as? [String] == trades[1].jsonBody()["blinded"] as? [String])
    #expect(store.holdings(programID: programID).pendingRegular == nil)
}

@Test func tooFewWeeksIsNotARegularAndOldCardsStillRead() async throws {
    let stub = signingStub(visitKey: { weekOne })
    let wallet = wallet(stub, keys: FakeHolderKeys())
    try await wallet.collectVisit(program: program(week: 1), venueID: "v1", beaconFrame: frame)
    await #expect(throws: LoyaltyError.notEnoughVisits) { try await wallet.becomeRegular(program: program(week: 1)) }
    #expect(try await wallet.passToShow(program: program(week: 1)) == nil)

    // A card saved before visits existed.
    let old = try JSONDecoder().decode(LoyaltyHoldings.self, from: Data(#"{"stamps":["a"],"rewards":[]}"#.utf8))
    #expect(old.stamps == ["a"])
    #expect(old.visits.isEmpty)
}

@Test func holderBindingMatchesTheServersVectors() {
    func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
    let point = Data([4]) + Data(repeating: 0x11, count: 32) + Data(repeating: 0x22, count: 32)
    let nonce = LoyaltyHolder.nonce(publicKey: point)
    #expect(hex(nonce) == "3cb13c30db79965e5b38e2c29e39d4f1467a1d989b57eb5df5a7d07574890720")
    #expect(hex(LoyaltyHolder.tradeMessage(programID: "3B8F4C1E-7a2d-4f60-9c15-0d2e6a7b8c9d",
                                           blinded: [Data("one".utf8), Data("two".utf8)]))
        == "61756469656e63656b69742d6c6f79616c74792d74726164652d763100"
        + "33623866346331652d376132642d346636302d396331352d306432653661376238633964" + "00"
        + "e510450da73137f0d2229841b67d8f6fd36ba97335fdd8ce52836e5001291a897a89a9ac54f6570eaa6452a6f27144cc")
    #expect(hex(LoyaltyHolder.showMessage(nonce: nonce, step: 59_866_667))
        == "61756469656e63656b69742d6c6f79616c74792d73686f772d763100" + hex(nonce) + "03917e2b")
}
