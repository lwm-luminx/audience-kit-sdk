import AudienceCore
import Foundation

// Discount cards on tokens, claim codes, activity tokens and digital tips (the API's doc/LOYALTY.md). All of it is
// the same machinery as stamps: the phone blinds a token, the server signs what it can't read, and what is later
// shown or given can't be matched to what was signed.
//
// - A discount card is a `card` token plus a batch of single-use `show` passes for the period. Each new period the
//   phone trades the card for a new card and batch.
// - A claim code (`AKC1.`) is a printed code that works wherever a staff code does.
// - An activity token is one a day for a signed-in member; enough days trade for a stamp, with no session.
// - A tip is a token bought at the bar and given to a performer. The venue holds the money and pays the performer.
//
// Every request here is kept until it is answered, so a dropped connection sends the same request again and loses
// nothing. The same as the Kotlin SDK's LoyaltyCards.kt.

/// One token being asked for: what was sent, and what turns the answer into a token.
public struct LoyaltyBlank: Codable, Sendable, Hashable {
    var keyID: String
    var nonce: Data
    var blinded: Data
    var inverse: Data
}

/// A request for several tokens, kept until the server answers it.
public struct LoyaltyPendingBatch: Codable, Sendable, Hashable {
    /// The discount card itself, when the request is for one.
    var card: LoyaltyBlank?
    var blanks: [LoyaltyBlank]
    /// Tokens the request trades in.
    var spend: [String] = []
    /// The code it was started with, or for an activity token the day.
    var code: String?
}

/// Tips on their way to a performer, kept until the server answers.
public struct LoyaltyPendingGift: Codable, Sendable, Hashable {
    public var tokens: [String]
    public var venueID: String
    public var personID: String
}

/// A discount card as this phone holds it.
public struct LoyaltyDiscountCard: Sendable, Hashable {
    public let program: LoyaltyProgram
    /// Whether the phone holds the card.
    public let isHeld: Bool
    /// Passes not yet shown, as the text to show staff as a QR code. One is used each time the discount is given.
    public let passes: [String]
    /// Whether a new period has started: ``LoyaltyWallet/renewDiscountCard(program:)`` gets this period's passes.
    public let needsRenewal: Bool
}

/// A tip this phone holds.
public struct LoyaltyTip: Sendable, Hashable {
    public let token: String
    public let cents: Int
}

extension LoyaltyTokenService {
    struct CardBatch: Decodable { var cardKeyId: String; var cardSignature: String; var keyId: String; var blindSignatures: [String] }
    struct Given: Decodable { var given: Int; var cents: Int }

    func cards(_ body: [String: Any]) async throws -> CardBatch {
        try await send("v1/loyalty/cards", body, as: CardBatch.self)
    }

    func activityStamp(programID: String, activity: [String], blinded: Data) async throws -> (keyID: String, signatures: [Data]) {
        try await postForSignatures("v1/loyalty/stamps", ["program_id": programID, "activity": activity,
                                                          "blinded": blinded.base64EncodedString()])
    }

    func tips(grant: String, blinded: [Data]) async throws -> (keyID: String, signatures: [Data]) {
        try await postForSignatures("v1/loyalty/tips", ["grant": grant,
                                                        "blinded": blinded.map { $0.base64EncodedString() }])
    }

    func giveTips(programID: String, gift: LoyaltyPendingGift) async throws -> Given {
        try await send("v1/loyalty/tips", ["program_id": programID, "venue_id": gift.venueID,
                                           "person_id": gift.personID, "tokens": gift.tokens], as: Given.self)
    }
}

// MARK: - Discount cards

extension LoyaltyWallet {
    /// The discount card for `program`, counting only what its current keys still honor.
    public func discountCard(for program: LoyaltyProgram) throws -> LoyaltyDiscountCard {
        let holdings = try store.holdings(programID: program.id)
        let key = holdings.card.flatMap(LoyaltyToken.init).flatMap { card in
            program.keys.first { $0.id.lowercased() == card.keyID }
        }
        return LoyaltyDiscountCard(program: program, isHeld: key != nil, passes: honored(holdings.shows, by: program),
                                   needsRenewal: key.map { !$0.issuing } ?? false)
    }

    /// Trades the code staff showed, or a claim code the venue printed, for the card and this period's passes.
    @discardableResult
    public func claimDiscountCard(code text: String, program: LoyaltyProgram) async throws -> LoyaltyDiscountCard {
        guard let code = LoyaltyStampCode(text), code.programID == program.id.lowercased() else {
            throw LoyaltyError.notAStampCode
        }
        var holdings = try store.holdings(programID: program.id)
        if holdings.pendingCard == nil {
            holdings.pendingCard = try cardRequest(program, code: code.text, spend: [])
            try store.save(holdings, programID: program.id)
        }
        return try await finishCard(program)
    }

    /// In a new period, trades the card for this period's card and passes. Throws ``LoyaltyError/noCard`` when there
    /// is no card, or it is already good for this period.
    @discardableResult
    public func renewDiscountCard(program: LoyaltyProgram) async throws -> LoyaltyDiscountCard {
        var holdings = try store.holdings(programID: program.id)
        if holdings.pendingCard == nil {
            guard try discountCard(for: program).needsRenewal, let card = holdings.card else {
                throw LoyaltyError.noCard
            }
            holdings.pendingCard = try cardRequest(program, code: nil, spend: [card])
            try store.save(holdings, programID: program.id)
        }
        return try await finishCard(program)
    }

    /// Forgets a pass once staff have scanned it.
    public func removeDiscountPass(_ text: String, program: LoyaltyProgram) throws {
        var holdings = try store.holdings(programID: program.id)
        holdings.shows.removeAll { $0 == text }
        try store.save(holdings, programID: program.id)
    }

    private func cardRequest(_ program: LoyaltyProgram, code: String?, spend: [String]) throws -> LoyaltyPendingBatch {
        try LoyaltyPendingBatch(card: blank(program, .card),
                                blanks: (0 ..< max(program.cardUses ?? 8, 1)).map { _ in try blank(program, .show) },
                                spend: spend, code: code)
    }

    private func finishCard(_ program: LoyaltyProgram) async throws -> LoyaltyDiscountCard {
        var holdings = try store.holdings(programID: program.id)
        guard let pending = holdings.pendingCard, let cardBlank = pending.card else { throw LoyaltyError.noCard }
        var body: [String: Any] = ["blinded_card": cardBlank.blinded.base64EncodedString(),
                                   "blinded": pending.blanks.map { $0.blinded.base64EncodedString() }]
        if let code = pending.code {
            body["grant"] = code
        } else {
            body["program_id"] = program.id
            body["card"] = pending.spend.first ?? ""
        }

        let answer: LoyaltyTokenService.CardBatch
        do {
            answer = try await service.cards(body)
        } catch let refusal as LoyaltyRefusal {
            // The server will never sign this request: drop it, and drop a card it says is used up or lapsed.
            holdings.pendingCard = nil
            if ["spent", "expired", "unreadable"].contains(refusal.reason), pending.code == nil { holdings.card = nil }
            try store.save(holdings, programID: program.id)
            throw refusal
        }

        guard let cardSignature = Data(base64Encoded: answer.cardSignature),
              answer.blindSignatures.count == pending.blanks.count
        else { throw LoyaltyError.badResponse }
        let card = try finish(cardBlank, program: program, keyID: answer.cardKeyId, signature: cardSignature)
        let shows = try zip(pending.blanks, answer.blindSignatures).map { blank, signature in
            guard let signature = Data(base64Encoded: signature) else { throw LoyaltyError.badResponse }
            return try finish(blank, program: program, keyID: answer.keyId, signature: signature)
        }

        holdings.pendingCard = nil
        holdings.card = card
        // Last period's passes are honored a little longer: keep the ones that still are.
        holdings.shows = honored(holdings.shows, by: program) + shows
        try store.save(holdings, programID: program.id)
        return try discountCard(for: program)
    }
}

// MARK: - Activity tokens

extension Queries {
    static let signLoyaltyActivity = """
    mutation SignLoyaltyActivity($input: LoyaltyActivitySignInput!) {
      signLoyaltyActivity(input: $input) { keyId blindSignature }
    }
    """
}

struct SignLoyaltyActivityResponse: Decodable, Sendable {
    struct Payload: Decodable, Sendable { var keyId: String; var blindSignature: String }
    var signLoyaltyActivity: Payload
}

extension LoyaltyWallet {
    /// Days in the app held toward the next stamp.
    public func activityDays(for program: LoyaltyProgram) throws -> Int {
        try honored(store.holdings(programID: program.id).activity, by: program).count
    }

    /// Counts today toward a stamp, once a day, for a program that gives stamps for using the app
    /// (``LoyaltyProgram/activityDays``). This is the one loyalty call that is signed in: the server learns that this
    /// member opened the app today, as it does from any signed-in request, and keeps only "already counted today",
    /// until the day is over. The token it signs is blinded, so it can't be matched to the stamp it later earns.
    /// Returns the days now held.
    @discardableResult
    public func collectActivity(program: LoyaltyProgram, session: AudienceSession, on date: Date = Date()) async throws
        -> Int
    {
        guard program.activityDays != nil else { throw LoyaltyError.noKey }
        let today = Self.day(date)
        var holdings = try store.holdings(programID: program.id)
        if holdings.pendingActivity?.code != today { holdings.pendingActivity = nil }
        if holdings.activityDay == today, holdings.pendingActivity == nil { return try activityDays(for: program) }
        if holdings.pendingActivity == nil {
            holdings.pendingActivity = try LoyaltyPendingBatch(blanks: [blank(program, .activity)], code: today)
            try store.save(holdings, programID: program.id)
        }
        guard let blank = holdings.pendingActivity?.blanks.first else { throw LoyaltyError.noKey }

        let answer: SignLoyaltyActivityResponse.Payload
        do {
            answer = try await session.graphQL(
                Queries.signLoyaltyActivity,
                variables: ["input": .object(["programId": .string(program.id),
                                              "blinded": .string(blank.blinded.base64EncodedString())])],
                operationName: "SignLoyaltyActivity", as: SignLoyaltyActivityResponse.self
            ).signLoyaltyActivity
        } catch let error as AudienceKitError {
            // The server answered and said no (today is already counted, or the program stopped): don't ask again
            // today.
            holdings.pendingActivity = nil
            holdings.activityDay = today
            try store.save(holdings, programID: program.id)
            throw error
        }

        guard let signature = Data(base64Encoded: answer.blindSignature) else { throw LoyaltyError.badResponse }
        let token = try finish(blank, program: program, keyID: answer.keyId, signature: signature)
        holdings.pendingActivity = nil
        holdings.activityDay = today
        holdings.activity.append(token)
        try store.save(holdings, programID: program.id)
        return try activityDays(for: program)
    }

    /// Trades enough days for one stamp, with no session. Call it a random while after the last day was counted, not
    /// straight away: a stamp asked for the moment a day is counted could be matched to it by timing.
    @discardableResult
    public func tradeActivity(program: LoyaltyProgram) async throws -> LoyaltyCard {
        var holdings = try store.holdings(programID: program.id)
        if holdings.pendingActivityStamp == nil {
            guard let needed = program.activityDays else { throw LoyaltyError.noKey }
            let days = Array(honored(holdings.activity, by: program).prefix(needed))
            guard days.count == needed else { throw LoyaltyError.notEnoughDays }
            holdings.pendingActivityStamp = try LoyaltyPendingBatch(blanks: [blank(program, .stamp)], spend: days)
            try store.save(holdings, programID: program.id)
        }
        guard let pending = holdings.pendingActivityStamp, let blank = pending.blanks.first else {
            throw LoyaltyError.noKey
        }

        let answer: (keyID: String, signatures: [Data])
        do {
            answer = try await service.activityStamp(programID: program.id, activity: pending.spend,
                                                     blinded: blank.blinded)
        } catch let refusal as LoyaltyRefusal {
            holdings.pendingActivityStamp = nil
            if ["spent", "expired"].contains(refusal.reason) { holdings.activity.removeAll { pending.spend.contains($0) } }
            try store.save(holdings, programID: program.id)
            throw refusal
        }

        guard let signature = answer.signatures.first else { throw LoyaltyError.badResponse }
        let stamp = try finish(blank, program: program, keyID: answer.keyID, signature: signature)
        holdings.pendingActivityStamp = nil
        holdings.activity.removeAll { pending.spend.contains($0) }
        holdings.stamps.append(stamp)
        try store.save(holdings, programID: program.id)
        return try card(for: program)
    }

    /// The day a date falls on, in UTC, as the wallet remembers it.
    static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

// MARK: - Digital tips

extension LoyaltyWallet {
    /// The tips this phone holds for `program`, counting only ones its keys still honor.
    public func tips(for program: LoyaltyProgram) throws -> [LoyaltyTip] {
        try honored(store.holdings(programID: program.id).tips, by: program).compactMap { text in
            guard let keyID = LoyaltyToken(text)?.keyID,
                  let cents = program.keys.first(where: { $0.id.lowercased() == keyID })?.cents
            else { return nil }
            return LoyaltyTip(token: text, cents: cents)
        }
    }

    /// Trades the code staff showed, once the guest has paid the bar, for the tips it is for.
    @discardableResult
    public func collectTips(code text: String, program: LoyaltyProgram) async throws -> [LoyaltyTip] {
        guard let code = LoyaltyStampCode(text), code.programID == program.id.lowercased(),
              let count = code.tipCount, let cents = code.tipCents, (1 ... 100).contains(count),
              let kind = LoyaltyTokenKind(tipCents: cents)
        else { throw LoyaltyError.notATipCode }
        var holdings = try store.holdings(programID: program.id)
        if holdings.pendingTips?.code != code.text {
            holdings.pendingTips = try LoyaltyPendingBatch(blanks: (0 ..< count).map { _ in try blank(program, kind) },
                                                           code: code.text)
            try store.save(holdings, programID: program.id)
        }
        guard let pending = holdings.pendingTips else { throw LoyaltyError.noKey }

        let answer: (keyID: String, signatures: [Data])
        do {
            answer = try await service.tips(grant: code.text, blinded: pending.blanks.map(\.blinded))
        } catch let refusal as LoyaltyRefusal {
            holdings.pendingTips = nil
            try store.save(holdings, programID: program.id)
            throw refusal
        }

        guard answer.signatures.count == pending.blanks.count else { throw LoyaltyError.badResponse }
        let tips = try zip(pending.blanks, answer.signatures).map { blank, signature in
            try finish(blank, program: program, keyID: answer.keyID, signature: signature)
        }
        holdings.pendingTips = nil
        holdings.tips.append(contentsOf: tips)
        try store.save(holdings, programID: program.id)
        return try self.tips(for: program)
    }

    /// Gives tips to a performer at a venue, with no session: the performer is known, the tipper is not. All of them
    /// or none. A gift that lost its connection is sent again first, unchanged. Returns what was given, in cents.
    @discardableResult
    public func giveTips(_ tips: [LoyaltyTip], to personID: String, at venueID: String, program: LoyaltyProgram)
        async throws -> Int
    {
        if try store.holdings(programID: program.id).pendingGift != nil { try await finishGift(program) }
        var holdings = try store.holdings(programID: program.id)
        let tokens = tips.map(\.token).filter { holdings.tips.contains($0) }
        guard !tokens.isEmpty else { return 0 }
        holdings.pendingGift = LoyaltyPendingGift(tokens: tokens, venueID: venueID, personID: personID)
        try store.save(holdings, programID: program.id)
        return try await finishGift(program)
    }

    /// Sends a gift that never got its answer; 0 when there is none.
    @discardableResult
    public func finishGift(_ program: LoyaltyProgram) async throws -> Int {
        var holdings = try store.holdings(programID: program.id)
        guard let gift = holdings.pendingGift else { return 0 }
        let given: LoyaltyTokenService.Given
        do {
            given = try await service.giveTips(programID: program.id, gift: gift)
        } catch let refusal as LoyaltyRefusal {
            holdings.pendingGift = nil
            if ["spent", "expired"].contains(refusal.reason) { holdings.tips.removeAll { gift.tokens.contains($0) } }
            try store.save(holdings, programID: program.id)
            throw refusal
        }
        holdings.pendingGift = nil
        holdings.tips.removeAll { gift.tokens.contains($0) }
        try store.save(holdings, programID: program.id)
        return given.cents
    }
}

// MARK: - Shared

extension LoyaltyWallet {
    /// A fresh token of `kind`, blinded, with what it takes to finish it later.
    func blank(_ program: LoyaltyProgram, _ kind: LoyaltyTokenKind) throws -> LoyaltyBlank {
        let (key, nonce, pending) = try blindToken(program, kind)
        guard let inverse = pending.inverse.bytes(count: pending.key.size) else { throw LoyaltyError.noKey }
        return LoyaltyBlank(keyID: key.id.lowercased(), nonce: nonce, blinded: pending.blinded, inverse: inverse)
    }

    /// The token a blank becomes, once the server's signature is checked against the key it was blinded for.
    func finish(_ blank: LoyaltyBlank, program: LoyaltyProgram, keyID: String, signature: Data) throws -> String {
        guard let key = program.keys.first(where: { $0.id.lowercased() == blank.keyID }),
              let publicKey = try? BlindRSA.PublicKey(base64: key.publicKey),
              let message = LoyaltyToken.message(keyID: blank.keyID, nonce: blank.nonce)
        else { throw LoyaltyError.noKey }
        let pending = BlindRSA.Pending(key: publicKey, message: message, blinded: blank.blinded,
                                       inverse: BigUInt(blank.inverse))
        return try finish(pending, key: key, nonce: blank.nonce, answer: (keyID.lowercased(), signature)).text
    }
}
