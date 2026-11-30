import AudienceCore
import Foundation

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Loyalty programs (the API's doc/LOYALTY.md): a venue's or a chain's punch card or discount card. The guest's card
// lives on their phone and nowhere else. Discount cards on tokens, activity tokens and digital tips are in
// LoyaltyCards.swift. On the `audiencekit` provider its stamps and rewards are blind-signed tokens
// (BlindRSA): the server signs them without seeing them, so it can check a reward and can't say who earned it. The
// other providers go through LoyaltyProvider (LoyaltyProviders.swift). The same as the Kotlin SDK's Loyalty.kt.

/// What a loyalty program is.
public enum LoyaltyKind: String, Sendable, Hashable, Codable {
    case punchCard = "PUNCH_CARD"
    case discountCard = "DISCOUNT_CARD"
    /// Digital tips: bought at the bar, given to a performer (LoyaltyCards.swift).
    case tips = "TIPS"
}

/// Where the guest's side of a program lives.
public enum LoyaltyProviderKind: String, Sendable, Hashable, Codable {
    /// Blind-signed stamps and rewards kept on the phone (``LoyaltyWallet``).
    case audienceKit = "AUDIENCEKIT"
    /// The venue's own card, scanned once and kept on the phone (``LoyaltyCardNumbers``).
    case card = "CARD"
    /// A loyalty vendor the app talks to directly (``LoyaltyProvider``).
    case external = "EXTERNAL"
}

/// What a loyalty key signs.
public enum LoyaltyTokenKind: String, Sendable, Hashable, Codable {
    case stamp = "STAMP"
    case reward = "REWARD"
    /// One visit toward being a regular (LoyaltyRegulars.swift). Its key changes every week.
    case visit = "VISIT"
    /// A regular's pass, shown to staff once.
    case regular = "REGULAR"
    /// A discount card as of one period (LoyaltyCards.swift): traded for the next period's card and passes.
    case card = "CARD"
    /// A discount card's pass, shown to staff for the discount once.
    case show = "SHOW"
    /// One day of using the app: enough of them trade for a stamp.
    case activity = "ACTIVITY"
    case tip100 = "TIP_100"
    case tip500 = "TIP_500"
    case tip2000 = "TIP_2000"

    /// The kind of key that signs tips worth `cents`.
    public init?(tipCents cents: Int) { self.init(rawValue: "TIP_\(cents)") }
}

/// What a phone sends to earn a visit.
public enum LoyaltyVisitProof: String, Sendable, Hashable, Codable {
    /// The frame it just heard from the venue's presence beacon.
    case beacon = "BEACON"
    /// A tap on the venue's tag (``LoyaltyTap``).
    case tap = "TAP"
    case beaconAndTap = "BEACON_AND_TAP"
}

/// One of a program's public keys.
public struct LoyaltyKey: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    /// Nil for a kind this SDK doesn't know.
    public let kind: LoyaltyTokenKind?
    /// Base64 of its DER SubjectPublicKeyInfo.
    public let publicKey: String
    /// Whether it signs new tokens now; older keys only check tokens already held.
    public let issuing: Bool
    /// For a tip key, what each of its tokens is worth, in cents.
    public let cents: Int?

    public init(id: String, kind: LoyaltyTokenKind?, publicKey: String, issuing: Bool, cents: Int? = nil) {
        self.id = id
        self.kind = kind
        self.publicKey = publicKey
        self.issuing = issuing
        self.cents = cents
    }

    private enum CodingKeys: String, CodingKey { case id, kind, publicKey, issuing, cents }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        kind = try LoyaltyTokenKind(rawValue: container.decode(String.self, forKey: .kind))
        publicKey = try container.decode(String.self, forKey: .publicKey)
        issuing = try container.decode(Bool.self, forKey: .issuing)
        cents = try container.decodeIfPresent(Int.self, forKey: .cents)
    }
}

/// A venue's or a chain's loyalty program.
public struct LoyaltyProgram: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    /// Nil for a kind this SDK doesn't know.
    public let kind: LoyaltyKind?
    /// Nil for a provider this SDK doesn't know: show the program's name and nothing to tap.
    public let provider: LoyaltyProviderKind?
    /// Stamps for one reward (the `audiencekit` provider).
    public let stampsRequired: Int?
    /// What a full card earns, in the venue's words.
    public let reward: String?
    public let terms: String?
    /// The `card` provider: how to draw the card's number (code128, code39, ean13, qr, pdf417 or text).
    public let barcodeFormat: String?
    /// The `external` provider: the vendor's key, which ``LoyaltyProviders`` goes by.
    public let vendor: String?
    /// The `external` provider: the vendor's page for the program.
    public let url: String?
    public let keys: [LoyaltyKey]
    /// The venues that honor it: several for a chain.
    public let venueIDs: [String]
    /// Visits in this many different weeks make a regular; nil when the program doesn't count visits.
    public let regularWeeks: Int?
    /// What a regular's pass earns, in the venue's words.
    public let regularPerk: String?
    /// What earns a visit. Nil when the program doesn't count visits, or asks for something this SDK doesn't know.
    public let regularProof: LoyaltyVisitProof?
    /// A discount card on tokens: the single-use passes in each period's batch.
    public let cardUses: Int?
    /// A discount card on tokens: how many weeks a batch is for.
    public let cardWeeks: Int?
    /// Days of using the app that trade for one stamp; nil when the program doesn't give stamps for that.
    public let activityDays: Int?

    public init(id: String, name: String, kind: LoyaltyKind? = .punchCard, provider: LoyaltyProviderKind? = .audienceKit,
                stampsRequired: Int? = nil, reward: String? = nil, terms: String? = nil, barcodeFormat: String? = nil,
                vendor: String? = nil, url: String? = nil, keys: [LoyaltyKey] = [], venueIDs: [String] = [],
                regularWeeks: Int? = nil, regularPerk: String? = nil, regularProof: LoyaltyVisitProof? = nil,
                cardUses: Int? = nil, cardWeeks: Int? = nil, activityDays: Int? = nil)
    {
        self.id = id
        self.name = name
        self.kind = kind
        self.provider = provider
        self.stampsRequired = stampsRequired
        self.reward = reward
        self.terms = terms
        self.barcodeFormat = barcodeFormat
        self.vendor = vendor
        self.url = url
        self.keys = keys
        self.venueIDs = venueIDs
        self.regularWeeks = regularWeeks
        self.regularPerk = regularPerk
        self.regularProof = regularProof
        self.cardUses = cardUses
        self.cardWeeks = cardWeeks
        self.activityDays = activityDays
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, kind, provider, stampsRequired, reward, terms, barcodeFormat, vendor, url, keys, venues
        case regularWeeks, regularPerk, regularProof, cardUses, cardWeeks, activityDays
    }

    private struct VenueRef: Decodable { var id: String }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        kind = try LoyaltyKind(rawValue: container.decode(String.self, forKey: .kind))
        provider = try LoyaltyProviderKind(rawValue: container.decode(String.self, forKey: .provider))
        stampsRequired = try container.decodeIfPresent(Int.self, forKey: .stampsRequired)
        reward = try container.decodeIfPresent(String.self, forKey: .reward)
        terms = try container.decodeIfPresent(String.self, forKey: .terms)
        barcodeFormat = try container.decodeIfPresent(String.self, forKey: .barcodeFormat)
        vendor = try container.decodeIfPresent(String.self, forKey: .vendor)
        url = try container.decodeIfPresent(String.self, forKey: .url)
        keys = try container.decodeIfPresent([LoyaltyKey].self, forKey: .keys) ?? []
        venueIDs = try (container.decodeIfPresent([VenueRef].self, forKey: .venues) ?? []).map(\.id)
        regularWeeks = try container.decodeIfPresent(Int.self, forKey: .regularWeeks)
        regularPerk = try container.decodeIfPresent(String.self, forKey: .regularPerk)
        regularProof = try container.decodeIfPresent(String.self, forKey: .regularProof)
            .flatMap(LoyaltyVisitProof.init(rawValue:))
        cardUses = try container.decodeIfPresent(Int.self, forKey: .cardUses)
        cardWeeks = try container.decodeIfPresent(Int.self, forKey: .cardWeeks)
        activityDays = try container.decodeIfPresent(Int.self, forKey: .activityDays)
    }

    /// The key signing `kind` tokens now.
    public func issuingKey(_ kind: LoyaltyTokenKind) -> LoyaltyKey? {
        keys.first { $0.kind == kind && $0.issuing }
    }
}

/// A finished loyalty token: `AKT1.` and the unpadded URL-safe Base64 of its key's ID (16 bytes), the nonce this phone
/// chose (32) and the key's signature over them. It names no guest, venue or time.
public struct LoyaltyToken: Sendable, Hashable {
    public static let prefix = "AKT1."
    static let context = Data("audiencekit-loyalty-v1".utf8) + Data([0])
    static let nonceSize = 32

    public let keyID: String
    public let nonce: Data
    public let signature: Data

    /// What a key signs for a token: the context, the key's own ID and the nonce. Nil when `keyID` isn't a UUID.
    public static func message(keyID: String, nonce: Data) -> Data? {
        guard let id = UUID(uuidString: keyID) else { return nil }
        return context + withUnsafeBytes(of: id.uuid) { Data($0) } + nonce
    }

    public init(keyID: String, nonce: Data, signature: Data) {
        self.keyID = keyID.lowercased()
        self.nonce = nonce
        self.signature = signature
    }

    /// Reads a token's text; nil when it isn't one.
    public init?(_ text: String) {
        guard text.hasPrefix(Self.prefix) else { return nil }
        var base64 = String(text.dropFirst(Self.prefix.count))
            .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64.append("=") }
        guard let raw = Data(base64Encoded: base64), raw.count > 16 + Self.nonceSize else { return nil }
        let bytes = [UInt8](raw)
        let id = UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                             bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
        self.init(keyID: id.uuidString, nonce: Data(bytes[16 ..< 16 + Self.nonceSize]),
                  signature: Data(bytes[(16 + Self.nonceSize)...]))
    }

    /// The text to keep, send and show as a QR code.
    public var text: String {
        guard let id = UUID(uuidString: keyID) else { return "" }
        let raw = withUnsafeBytes(of: id.uuid) { Data($0) } + nonce + signature
        return Self.prefix + raw.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// A reward being claimed: kept until the server's answer arrives, so a dropped connection can ask again with the same
/// request and lose nothing (the server signs the same blinded value again for the same stamps).
public struct LoyaltyPendingReward: Codable, Sendable, Hashable {
    public var keyID: String
    public var nonce: Data
    public var blinded: Data
    var inverse: Data
    public var stamps: [String]
}

/// What this phone holds for one program. This is the whole card: it exists nowhere else.
public struct LoyaltyHoldings: Codable, Sendable, Hashable {
    /// Stamp tokens, as ``LoyaltyToken/text``.
    public var stamps: [String] = []
    /// Reward tokens not yet used.
    public var rewards: [String] = []
    public var pendingReward: LoyaltyPendingReward?
    /// Visits toward being a regular, each with the key on this phone it was made for.
    public var visits: [LoyaltyHeldToken] = []
    /// A regular's passes not yet shown.
    public var passes: [LoyaltyHeldToken] = []
    public var pendingRegular: LoyaltyPendingRegular?
    /// A discount card as of its period, and the passes not yet shown (LoyaltyCards.swift).
    public var card: String?
    public var shows: [String] = []
    public var pendingCard: LoyaltyPendingBatch?
    /// Days of using the app not yet traded for a stamp, and the last day (UTC, yyyy-MM-dd) one was asked for.
    public var activity: [String] = []
    public var activityDay: String?
    public var pendingActivity: LoyaltyPendingBatch?
    public var pendingActivityStamp: LoyaltyPendingBatch?
    /// Tips bought and not yet given.
    public var tips: [String] = []
    public var pendingTips: LoyaltyPendingBatch?
    public var pendingGift: LoyaltyPendingGift?

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case stamps, rewards, pendingReward, visits, passes, pendingRegular
        case card, shows, pendingCard, activity, activityDay, pendingActivity, pendingActivityStamp
        case tips, pendingTips, pendingGift
    }

    // Written by hand so a card saved before visits existed still reads.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        stamps = try container.decodeIfPresent([String].self, forKey: .stamps) ?? []
        rewards = try container.decodeIfPresent([String].self, forKey: .rewards) ?? []
        pendingReward = try container.decodeIfPresent(LoyaltyPendingReward.self, forKey: .pendingReward)
        visits = try container.decodeIfPresent([LoyaltyHeldToken].self, forKey: .visits) ?? []
        passes = try container.decodeIfPresent([LoyaltyHeldToken].self, forKey: .passes) ?? []
        pendingRegular = try container.decodeIfPresent(LoyaltyPendingRegular.self, forKey: .pendingRegular)
        card = try container.decodeIfPresent(String.self, forKey: .card)
        shows = try container.decodeIfPresent([String].self, forKey: .shows) ?? []
        pendingCard = try container.decodeIfPresent(LoyaltyPendingBatch.self, forKey: .pendingCard)
        activity = try container.decodeIfPresent([String].self, forKey: .activity) ?? []
        activityDay = try container.decodeIfPresent(String.self, forKey: .activityDay)
        pendingActivity = try container.decodeIfPresent(LoyaltyPendingBatch.self, forKey: .pendingActivity)
        pendingActivityStamp = try container.decodeIfPresent(LoyaltyPendingBatch.self, forKey: .pendingActivityStamp)
        tips = try container.decodeIfPresent([String].self, forKey: .tips) ?? []
        pendingTips = try container.decodeIfPresent(LoyaltyPendingBatch.self, forKey: .pendingTips)
        pendingGift = try container.decodeIfPresent(LoyaltyPendingGift.self, forKey: .pendingGift)
    }
}

/// Where a phone keeps its loyalty tokens. They are bearer tokens: keep them where the app keeps secrets
/// (``KeychainLoyaltyStore``'s ``LoyaltySecretStore/tokens`` on Apple platforms), never on a server.
public protocol LoyaltyTokenStore: Sendable {
    func holdings(programID: String) throws -> LoyaltyHoldings
    func save(_ holdings: LoyaltyHoldings, programID: String) throws
}

/// Keeps tokens in memory: for tests and previews.
public final class InMemoryLoyaltyTokenStore: LoyaltyTokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String: LoyaltyHoldings] = [:]

    public init() {}

    public func holdings(programID: String) -> LoyaltyHoldings {
        lock.lock()
        defer { lock.unlock() }
        return stored[programID] ?? LoyaltyHoldings()
    }

    public func save(_ holdings: LoyaltyHoldings, programID: String) {
        lock.lock()
        defer { lock.unlock() }
        stored[programID] = holdings
    }
}

/// The server said no to a token call (HTTP 422): `reason` is its code (`used_grant`, `expired_grant`,
/// `unknown_grant`, `not_enough`, `spent`, `inactive`...), `message` its words for the guest.
public struct LoyaltyRefusal: Error, Sendable, Equatable {
    public let reason: String
    public let message: String
}

/// Something about the program or the code doesn't fit, found before anything was sent.
public enum LoyaltyError: Error, Sendable, Equatable {
    /// Not a stamp code, or one for another program.
    case notAStampCode
    /// The program has no key signing that kind of token (not the `audiencekit` provider, or switched off).
    case noKey
    /// Fewer stamps than a reward takes.
    case notEnoughStamps
    /// The server's answer wasn't one.
    case badResponse
    /// The wallet was made without ``LoyaltyHolderKeys``, which visits and passes need.
    case noHolderKeys
    /// The program doesn't count visits, or asks for proof this phone didn't bring.
    case noProof
    /// Visits in fewer different weeks than a regular takes.
    case notEnoughVisits
    /// No discount card to renew, or the one held is already good for this period.
    case noCard
    /// Not a code for tips, or one that doesn't say how many.
    case notATipCode
    /// Fewer days in the app than a stamp takes.
    case notEnoughDays
}

/// A code that earns a stamp, a discount card or tips: one staff show, good once (`AKG1.<program ID>.<secret>`), or
/// a claim code the venue printed, good as many times as it set (`AKC1.<program ID>.<secret>`). A code for tips
/// ends with how many and of what: `.<count>x<cents>`.
public struct LoyaltyStampCode: Sendable, Hashable {
    public static let prefix = "AKG1."
    public static let claimPrefix = "AKC1."
    public let programID: String
    public let text: String
    /// Whether it is a printed claim code, not one staff just showed.
    public let isClaimCode: Bool
    /// For a tips code, how many tips and what each is worth.
    public let tipCount: Int?
    public let tipCents: Int?

    /// Reads what the scanner read; nil when it isn't a stamp code.
    public init?(_ text: String) {
        guard let prefix = [Self.prefix, Self.claimPrefix].first(where: { text.hasPrefix($0) }) else { return nil }
        let parts = text.dropFirst(prefix.count).split(separator: ".", maxSplits: 2)
        guard parts.count >= 2, UUID(uuidString: String(parts[0])) != nil, !parts[1].isEmpty else { return nil }
        programID = String(parts[0]).lowercased()
        self.text = text
        isClaimCode = prefix == Self.claimPrefix
        let amounts = parts.count == 3 ? parts[2].split(separator: "x").map { Int($0) } : []
        tipCount = amounts.count == 2 ? amounts[0] : nil
        tipCents = amounts.count == 2 ? amounts[1] : nil
    }
}

/// The two calls that sign tokens. They carry no session, cookie, device ID or SDK header, on purpose: the server
/// must have nothing to tie a stamp or a reward to a person. Never route them through ``AudienceSession``.
public struct LoyaltyTokenService: Sendable {
    public let baseURL: URL
    let urlSession: URLSession

    /// `baseURL` is the API's, as in ``AudienceKitConfiguration/baseURL``. The default session keeps no cookies or
    /// cache.
    public init(baseURL: URL, urlSession: URLSession? = nil) {
        self.baseURL = baseURL
        if let urlSession {
            self.urlSession = urlSession
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpCookieStorage = nil
            configuration.httpShouldSetCookies = false
            configuration.urlCache = nil
            self.urlSession = URLSession(configuration: configuration)
        }
    }

    struct Signed: Decodable { var keyId: String; var blindSignature: String?; var blindSignatures: [String]? }
    private struct Refused: Decodable { var error: String; var message: String? }

    func stamp(grant: String, blinded: Data) async throws -> (keyID: String, blindSignature: Data) {
        try await post("v1/loyalty/stamps", ["grant": grant, "blinded": blinded.base64EncodedString()])
    }

    func reward(programID: String, tokens: [String], blinded: Data) async throws
        -> (keyID: String, blindSignature: Data)
    {
        try await post("v1/loyalty/rewards",
                       ["program_id": programID, "tokens": tokens, "blinded": blinded.base64EncodedString()])
    }

    private func post(_ path: String, _ body: [String: Any]) async throws -> (keyID: String, blindSignature: Data) {
        let (keyID, signatures) = try await postForSignatures(path, body)
        guard let signature = signatures.first else { throw LoyaltyError.badResponse }
        return (keyID, signature)
    }

    func postForSignatures(_ path: String, _ body: [String: Any]) async throws -> (keyID: String, signatures: [Data]) {
        let signed = try await send(path, body, as: Signed.self)
        let signatures = (signed.blindSignatures ?? [signed.blindSignature].compactMap { $0 })
            .compactMap { Data(base64Encoded: $0) }
        guard !signatures.isEmpty, signatures.count == (signed.blindSignatures?.count ?? 1) else {
            throw LoyaltyError.badResponse
        }
        return (signed.keyId.lowercased(), signatures)
    }

    /// One token call: the same bare request whatever it asks for, and the server's refusal as ``LoyaltyRefusal``.
    func send<Answer: Decodable>(_ path: String, _ body: [String: Any], as _: Answer.Type) async throws -> Answer {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        // The same for every app and version, so it says nothing about the phone.
        request.setValue("AudienceKit-Loyalty", forHTTPHeaderField: "User-Agent")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await urlSession.data(for: request)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        if (response as? HTTPURLResponse)?.statusCode == 422, let refused = try? decoder.decode(Refused.self, from: data) {
            throw LoyaltyRefusal(reason: refused.error, message: refused.message ?? "")
        }
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let answer = try? decoder.decode(Answer.self, from: data)
        else { throw LoyaltyError.badResponse }
        return answer
    }
}

/// A program's card as this phone holds it.
public struct LoyaltyCard: Sendable, Hashable {
    public let program: LoyaltyProgram
    /// Stamps held toward the next reward.
    public let stamps: Int
    /// Rewards earned and not yet used, as the text to show staff as a QR code.
    public let rewards: [String]

    /// Whether there are enough stamps to claim a reward.
    public var canClaimReward: Bool {
        guard let needed = program.stampsRequired else { return false }
        return stamps >= needed
    }
}

/// The guest's loyalty cards: collects stamps, trades a full card for a reward, and hands out the reward to show.
/// Everything it knows is in its ``LoyaltyTokenStore`` on this phone.
public actor LoyaltyWallet {
    let service: LoyaltyTokenService
    let store: any LoyaltyTokenStore
    /// Makes the keys that tie visits and passes to this phone; nil for a wallet that only keeps punch cards.
    let holderKeys: (any LoyaltyHolderKeys)?

    public init(service: LoyaltyTokenService, store: any LoyaltyTokenStore,
                holderKeys: (any LoyaltyHolderKeys)? = nil)
    {
        self.service = service
        self.store = store
        self.holderKeys = holderKeys
    }

    /// The card for `program`, counting only stamps its current keys still honor.
    public func card(for program: LoyaltyProgram) throws -> LoyaltyCard {
        let holdings = try store.holdings(programID: program.id)
        return LoyaltyCard(program: program, stamps: honored(holdings.stamps, by: program).count,
                           rewards: honored(holdings.rewards, by: program))
    }

    /// Trades the stamp code staff showed for one stamp. The code must be for `program`.
    @discardableResult
    public func collectStamp(code text: String, program: LoyaltyProgram) async throws -> LoyaltyCard {
        guard let code = LoyaltyStampCode(text), code.programID == program.id.lowercased() else {
            throw LoyaltyError.notAStampCode
        }
        let (key, nonce, pending) = try blindToken(program, .stamp)
        let answer = try await service.stamp(grant: code.text, blinded: pending.blinded)
        let token = try finish(pending, key: key, nonce: nonce, answer: answer)

        var holdings = try store.holdings(programID: program.id)
        holdings.stamps.append(token.text)
        try store.save(holdings, programID: program.id)
        return try card(for: program)
    }

    /// Trades a full card's stamps for a reward. Safe to call again after a failed attempt: an unfinished claim is
    /// sent again exactly as it was.
    @discardableResult
    public func claimReward(program: LoyaltyProgram) async throws -> LoyaltyCard {
        var holdings = try store.holdings(programID: program.id)
        let claim: LoyaltyPendingReward
        if let unfinished = holdings.pendingReward {
            claim = unfinished
        } else {
            guard let needed = program.stampsRequired else { throw LoyaltyError.noKey }
            let stamps = Array(honored(holdings.stamps, by: program).prefix(needed))
            guard stamps.count == needed else { throw LoyaltyError.notEnoughStamps }
            let (key, nonce, pending) = try blindToken(program, .reward)
            guard let inverse = pending.inverse.bytes(count: pending.key.size) else { throw LoyaltyError.noKey }
            claim = LoyaltyPendingReward(keyID: key.id.lowercased(), nonce: nonce, blinded: pending.blinded,
                                         inverse: inverse, stamps: stamps)
            holdings.pendingReward = claim
            try store.save(holdings, programID: program.id)
        }

        let answer: (keyID: String, blindSignature: Data)
        do {
            answer = try await service.reward(programID: program.id, tokens: claim.stamps, blinded: claim.blinded)
        } catch let refusal as LoyaltyRefusal {
            // The server will never sign this claim: drop it, and drop stamps it says are used up.
            holdings.pendingReward = nil
            if refusal.reason == "spent" { holdings.stamps.removeAll { claim.stamps.contains($0) } }
            try store.save(holdings, programID: program.id)
            throw refusal
        }

        guard let key = program.keys.first(where: { $0.id.lowercased() == claim.keyID }),
              let publicKey = try? BlindRSA.PublicKey(base64: key.publicKey),
              let message = LoyaltyToken.message(keyID: claim.keyID, nonce: claim.nonce)
        else { throw LoyaltyError.noKey }
        let pending = BlindRSA.Pending(key: publicKey, message: message, blinded: claim.blinded,
                                       inverse: BigUInt(claim.inverse))
        let token = try finish(pending, key: key, nonce: claim.nonce, answer: answer)

        holdings.pendingReward = nil
        holdings.stamps.removeAll { claim.stamps.contains($0) }
        holdings.rewards.append(token.text)
        try store.save(holdings, programID: program.id)
        return try card(for: program)
    }

    /// Forgets a reward once staff have scanned it.
    public func removeReward(_ text: String, program: LoyaltyProgram) throws {
        var holdings = try store.holdings(programID: program.id)
        holdings.rewards.removeAll { $0 == text }
        try store.save(holdings, programID: program.id)
    }

    func honored(_ tokens: [String], by program: LoyaltyProgram) -> [String] {
        let keys = Set(program.keys.map { $0.id.lowercased() })
        return tokens.filter { text in LoyaltyToken(text).map { keys.contains($0.keyID) } ?? false }
    }

    func blindToken(_ program: LoyaltyProgram, _ kind: LoyaltyTokenKind, nonce: Data? = nil) throws
        -> (key: LoyaltyKey, nonce: Data, pending: BlindRSA.Pending)
    {
        guard let key = program.issuingKey(kind), let publicKey = try? BlindRSA.PublicKey(base64: key.publicKey)
        else { throw LoyaltyError.noKey }
        let nonce = nonce ?? BlindRSA.randomBytes(LoyaltyToken.nonceSize)
        guard let message = LoyaltyToken.message(keyID: key.id, nonce: nonce) else { throw LoyaltyError.noKey }
        return (key, nonce, BlindRSA.blind(message, for: publicKey))
    }

    func finish(_ pending: BlindRSA.Pending, key: LoyaltyKey, nonce: Data,
                        answer: (keyID: String, blindSignature: Data)) throws -> LoyaltyToken
    {
        // Signed with another key (it rotated between reading the program and asking): nothing usable.
        guard answer.keyID == key.id.lowercased() else { throw LoyaltyError.badResponse }
        let signature = try BlindRSA.finalize(pending, blindSignature: answer.blindSignature)
        return LoyaltyToken(keyID: key.id, nonce: nonce, signature: signature)
    }
}

// MARK: - Reading programs

extension Queries {
    /// `regulars` adds the fields an API older than regulars by beacon doesn't have, and `cards` the ones older than
    /// discount cards on tokens, activity tokens and tips.
    static func venueLoyalty(regulars: Bool, cards: Bool = false) -> String {
        """
        query VenueLoyalty($id: ID!) {
          venues {
            venue(id: $id) {
              id
              loyalty {
                programs {
                  id name kind provider stampsRequired reward terms barcodeFormat vendor url
                  \(regulars ? "regularWeeks regularPerk regularProof" : "")
                  \(cards ? "cardUses cardWeeks activityDays" : "")
                  keys { id kind publicKey issuing \(cards ? "cents" : "") }
                  venues { id }
                }
              }
            }
          }
        }
        """
    }
}

struct VenueLoyaltyResponse: Decodable, Sendable {
    struct Venues: Decodable, Sendable { var venue: Venue? }
    struct Venue: Decodable, Sendable { var loyalty: Loyalty? }
    struct Loyalty: Decodable, Sendable { var programs: [LoyaltyProgram] }

    var venues: Venues?
}

extension AudienceSession {
    /// The loyalty programs a venue honors: empty when it has none, or its audience doesn't run the loyalty module.
    /// Reading them says nothing about the reader's card, which never leaves the phone.
    public func loyaltyPrograms(venueID: String) async throws -> [LoyaltyProgram] {
        // Newest first: an API from before regulars doesn't know those fields, and one without loyalty knows none.
        for (regulars, cards) in [(true, true), (true, false), (false, false)] {
            do {
                let response = try await graphQL(Queries.venueLoyalty(regulars: regulars, cards: cards),
                                                 variables: ["id": .string(venueID)],
                                                 operationName: "VenueLoyalty", as: VenueLoyaltyResponse.self)
                return response.venues?.venue?.loyalty?.programs ?? []
            } catch let error as AudienceKitError where error.code == "undefinedField" {
                continue
            }
        }
        return []
    }

    /// The token calls for this session's API, which run without the session (``LoyaltyTokenService``).
    public nonisolated var loyaltyTokenService: LoyaltyTokenService {
        LoyaltyTokenService(baseURL: configuration.baseURL)
    }
}
