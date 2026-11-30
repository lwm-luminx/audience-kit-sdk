import Foundation
import StaffKitCore

// The staff side of loyalty programs (the API's doc/LOYALTY.md): whoever works a venue's door gives stamps and scans
// rewards. Neither call says who the guest is, because staff never learn it: a stamp is a code the guest's phone
// scans, and a reward is a token that names nobody. The guest's side is AudienceKit's LoyaltyWallet.

/// A loyalty program as staff see it.
public struct StaffLoyaltyProgram: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    /// PUNCH_CARD, DISCOUNT_CARD or TIPS.
    public let kind: String
    /// AUDIENCEKIT, CARD or EXTERNAL. Only AUDIENCEKIT programs take stamps from ``VenueManagementClient/grantLoyaltyStamp(programID:venueID:)``.
    public let provider: String
    public let stampsRequired: Int?
    public let reward: String?
    public let terms: String?
    public let active: Bool
}

/// A venue's loyalty programs and whether the viewer may work them.
public struct VenueLoyaltyDesk: Sendable, Hashable {
    public let programs: [StaffLoyaltyProgram]
    /// Whether the viewer can give stamps and scan rewards here.
    public let canGiveStamps: Bool
}

/// A stamp for one guest: show `code` as a QR code for their phone to scan.
public struct LoyaltyStampGrant: Decodable, Sendable, Hashable {
    /// Good once, until `expiresAt` (two minutes).
    public let code: String
    public let expiresAt: Date
}

/// What scanning a guest's reward found.
public struct LoyaltyRedemption: Decodable, Sendable, Hashable {
    public enum Outcome: String, Sendable, Hashable {
        /// A real reward, now used: give it to them.
        case valid = "VALID"
        case used = "USED"
        case expired = "EXPIRED"
        case wrongVenue = "WRONG_VENUE"
        case unreadable = "UNREADABLE"
    }

    /// Nil for an outcome this SDK doesn't know: show `message`, and give nothing.
    public let outcome: Outcome?
    /// What to show staff, e.g. "A free well drink · Regulars".
    public let message: String

    private enum CodingKeys: String, CodingKey { case outcome, message }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        outcome = try Outcome(rawValue: container.decode(String.self, forKey: .outcome))
        message = try container.decode(String.self, forKey: .message)
    }

    /// Whether to hand over the reward.
    public var isGood: Bool { outcome == .valid }
}

extension VenueManagementClient {
    /// The venue's loyalty programs. Empty, with `canGiveStamps` false, when it has none.
    public func loyaltyDesk(venueID: String) async throws -> VenueLoyaltyDesk {
        struct Desk: Decodable, Sendable { let programs: [StaffLoyaltyProgram]; let canGiveStamps: Bool }
        struct Venue: Decodable, Sendable { let loyalty: Desk? }
        struct Venues: Decodable, Sendable { let venue: Venue? }
        struct Response: Decodable, Sendable { let venues: Venues? }
        let desk = try await session.graphQL("""
            query LoyaltyDesk($id: ID!) {
              venues { venue(id: $id) { loyalty {
                canGiveStamps
                programs { id name kind provider stampsRequired reward terms active }
              } } }
            }
            """, variables: ["id": .string(venueID)], as: Response.self).venues?.venue?.loyalty
        return VenueLoyaltyDesk(programs: desk?.programs ?? [], canGiveStamps: desk?.canGiveStamps ?? false)
    }

    /// Makes a stamp code for the guest in front of you. Each staff member can make 200 a day per program.
    public func grantLoyaltyStamp(programID: String, venueID: String) async throws -> LoyaltyStampGrant {
        struct Response: Decodable, Sendable { let grantLoyaltyStamp: LoyaltyStampGrant }
        return try await session.graphQL("""
            mutation LoyaltyGrantStamp($input: LoyaltyStampGrantInput!) { grantLoyaltyStamp(input: $input) { code expiresAt } }
            """, variables: ["input": .object(["programId": .string(programID), "venueId": .string(venueID)])],
            as: Response.self).grantLoyaltyStamp
    }

    /// Checks the reward a guest shows and uses it up. `code` is what the scanner read.
    public func redeemLoyaltyReward(code: String, venueID: String) async throws -> LoyaltyRedemption {
        struct Payload: Decodable, Sendable { let result: LoyaltyRedemption }
        struct Response: Decodable, Sendable { let redeemLoyaltyReward: Payload }
        return try await session.graphQL("""
            mutation LoyaltyRedeemReward($input: LoyaltyRewardRedeemInput!) {
              redeemLoyaltyReward(input: $input) { result { outcome message } }
            }
            """, variables: ["input": .object(["code": .string(code), "venueId": .string(venueID)])],
            as: Response.self).redeemLoyaltyReward.result
    }
}

// MARK: - Setting up and running a program

/// An NFC tag on the bar that guests tap for a visit (NTAG 424 DNA). Its keys go in once and are never read back.
public struct LoyaltyTapTag: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    /// The tag's 7-byte UID, hex.
    public let uid: String
    /// Where it is, e.g. Front bar.
    public let label: String?
    /// The tag's own tap counter at the last tap taken.
    public let taps: Int
}

/// How a venue proves a guest was there, for regulars: its tags, and whether its presence beacon is set up.
public struct VenueLoyaltyProofs: Sendable, Hashable {
    public let tapTags: [LoyaltyTapTag]
    public let hasBeacon: Bool
}

/// How much a program was used over some days. Counts only: nothing in it says who, or how many different guests.
public struct LoyaltyTotals: Decodable, Sendable, Hashable {
    public let days: Int
    public let stampsGiven: Int
    public let rewardsClaimed: Int
    public let rewardsRedeemed: Int
    public let regularTrades: Int
    public let passesScanned: Int
    public let cardsRenewed: Int
    public let discountsGiven: Int
}

/// A code the venue prints or posts that works in place of a staff code, a set number of times.
public struct LoyaltyClaimCode: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let label: String?
    public let maxClaims: Int
    public let claims: Int
    public let expiresAt: Date?
}

/// A new claim code: `code` is what to print, and is shown this once.
public struct NewLoyaltyClaimCode: Decodable, Sendable, Hashable {
    public let code: String
    public let claimCode: LoyaltyClaimCode
}

/// One line of a tip statement: a performer's tips, or one staff member's sales.
public struct LoyaltyTipLine: Decodable, Sendable, Hashable {
    public struct Named: Decodable, Sendable, Hashable { public let id: String; public let name: String? }

    public let count: Int
    public let cents: Int
    public let person: Named?
    public let staff: Named?
}

/// Digital tips at one venue over some days: what it owes each performer, and what its staff sold. Nothing in it says
/// who tipped.
public struct LoyaltyTipStatement: Decodable, Sendable, Hashable {
    public let from: String
    public let to: String
    public let given: [LoyaltyTipLine]
    public let sold: [LoyaltyTipLine]
    /// What the venue owes its performers.
    public let givenCents: Int
    /// What the till should hold.
    public let soldCents: Int
}

extension VenueManagementClient {
    /// The venue's tap tags and whether its beacon is set up. Admins and listing managers.
    public func loyaltyProofs(venueID: String) async throws -> VenueLoyaltyProofs {
        struct Proofs: Decodable, Sendable { let tapTags: [LoyaltyTapTag]; let hasBeacon: Bool }
        struct Venue: Decodable, Sendable { let loyalty: Proofs? }
        struct Venues: Decodable, Sendable { let venue: Venue? }
        struct Response: Decodable, Sendable { let venues: Venues? }
        let proofs = try await session.graphQL("""
            query LoyaltyProofs($id: ID!) {
              venues { venue(id: $id) { loyalty { hasBeacon tapTags { id uid label taps } } } }
            }
            """, variables: ["id": .string(venueID)], as: Response.self).venues?.venue?.loyalty
        return VenueLoyaltyProofs(tapTags: proofs?.tapTags ?? [], hasBeacon: proofs?.hasBeacon ?? false)
    }

    /// Registers a tap tag at a venue. `metaKey` and `fileKey` are the tag's two AES-128 keys, hex, as it was
    /// programmed: they are stored encrypted and never read back.
    public func saveLoyaltyTapTag(venueID: String, uid: String, metaKey: String, fileKey: String,
                                  label: String? = nil) async throws -> LoyaltyTapTag
    {
        struct Payload: Decodable, Sendable { let tag: LoyaltyTapTag }
        struct Response: Decodable, Sendable { let saveLoyaltyTapTag: Payload }
        var input: [String: GraphQLValue] = ["venueId": .string(venueID), "uid": .string(uid),
                                             "metaKey": .string(metaKey), "fileKey": .string(fileKey)]
        if let label { input["label"] = .string(label) }
        return try await session.graphQL("""
            mutation LoyaltySaveTapTag($input: LoyaltyTapTagSaveInput!) {
              saveLoyaltyTapTag(input: $input) { tag { id uid label taps } }
            }
            """, variables: ["input": .object(input)], as: Response.self).saveLoyaltyTapTag.tag
    }

    /// Takes a tap tag off its venue: taps on it stop counting.
    public func removeLoyaltyTapTag(id: String) async throws {
        struct Payload: Decodable, Sendable { let id: String }
        struct Response: Decodable, Sendable { let removeLoyaltyTapTag: Payload }
        _ = try await session.graphQL("""
            mutation LoyaltyRemoveTapTag($input: LoyaltyTapTagRemoveInput!) { removeLoyaltyTapTag(input: $input) { id } }
            """, variables: ["input": .object(["id": .string(id)])], as: Response.self)
    }

    /// How much one of the venue's programs was used over the last `days` days (1 to 366). Nil when the viewer
    /// can't see it or the venue doesn't honor that program.
    public func loyaltyTotals(programID: String, venueID: String, days: Int = 30) async throws -> LoyaltyTotals? {
        struct Program: Decodable, Sendable { let id: String; let totals: LoyaltyTotals? }
        struct Desk: Decodable, Sendable { let programs: [Program] }
        struct Venue: Decodable, Sendable { let loyalty: Desk? }
        struct Venues: Decodable, Sendable { let venue: Venue? }
        struct Response: Decodable, Sendable { let venues: Venues? }
        let programs = try await session.graphQL("""
            query LoyaltyTotals($id: ID!, $days: Int!) {
              venues { venue(id: $id) { loyalty { programs { id totals(days: $days) {
                days stampsGiven rewardsClaimed rewardsRedeemed regularTrades passesScanned cardsRenewed discountsGiven
              } } } } }
            }
            """, variables: ["id": .string(venueID), "days": .int(days)], as: Response.self)
            .venues?.venue?.loyalty?.programs ?? []
        return programs.first { $0.id == programID }?.totals
    }

    /// Makes a claim code to print or post: each use gives one stamp, or on a discount card program one card. Nobody
    /// is identified, so one guest can use it more than once: set `maxClaims` to what the venue will give away.
    public func createLoyaltyClaimCode(programID: String, maxClaims: Int, label: String? = nil,
                                       expiresAt: Date? = nil) async throws -> NewLoyaltyClaimCode
    {
        struct Response: Decodable, Sendable { let createLoyaltyClaimCode: NewLoyaltyClaimCode }
        var input: [String: GraphQLValue] = ["programId": .string(programID), "maxClaims": .int(maxClaims)]
        if let label { input["label"] = .string(label) }
        if let expiresAt { input["expiresAt"] = .string(ISO8601DateFormatter().string(from: expiresAt)) }
        return try await session.graphQL("""
            mutation LoyaltyCreateClaimCode($input: LoyaltyClaimCodeCreateInput!) {
              createLoyaltyClaimCode(input: $input) { code claimCode { id label maxClaims claims expiresAt } }
            }
            """, variables: ["input": .object(input)], as: Response.self).createLoyaltyClaimCode
    }

    /// Ends a claim code.
    public func removeLoyaltyClaimCode(id: String) async throws {
        struct Payload: Decodable, Sendable { let id: String }
        struct Response: Decodable, Sendable { let removeLoyaltyClaimCode: Payload }
        _ = try await session.graphQL("""
            mutation LoyaltyRemoveClaimCode($input: LoyaltyClaimCodeRemoveInput!) { removeLoyaltyClaimCode(input: $input) { id } }
            """, variables: ["input": .object(["id": .string(id)])], as: Response.self)
    }

    /// Sells digital tips once the guest has paid the bar: `count` tips (1 to 100) of `cents` each (100, 500 or
    /// 2000). Show the code as a QR code for their phone. The venue holds the money and pays the performers.
    public func grantLoyaltyTips(programID: String, venueID: String, count: Int, cents: Int) async throws
        -> LoyaltyStampGrant
    {
        struct Response: Decodable, Sendable { let grantLoyaltyTips: LoyaltyStampGrant }
        return try await session.graphQL("""
            mutation LoyaltyGrantTips($input: LoyaltyTipsGrantInput!) { grantLoyaltyTips(input: $input) { code expiresAt } }
            """, variables: ["input": .object(["programId": .string(programID), "venueId": .string(venueID),
                                                 "count": .int(count), "cents": .int(cents)])],
            as: Response.self).grantLoyaltyTips
    }

    /// What the venue owes each performer for tips given from `from` to `to` (yyyy-MM-dd; today when nil), and what
    /// each staff member sold. Nil when the viewer can't see it or the program isn't a tips program here.
    public func loyaltyTipStatement(programID: String, venueID: String, from: String? = nil, to: String? = nil)
        async throws -> LoyaltyTipStatement?
    {
        struct Program: Decodable, Sendable { let id: String; let tipStatement: LoyaltyTipStatement? }
        struct Desk: Decodable, Sendable { let programs: [Program] }
        struct Venue: Decodable, Sendable { let loyalty: Desk? }
        struct Venues: Decodable, Sendable { let venue: Venue? }
        struct Response: Decodable, Sendable { let venues: Venues? }
        var variables: [String: GraphQLValue] = ["id": .string(venueID)]
        if let from { variables["from"] = .string(from) }
        if let to { variables["to"] = .string(to) }
        let programs = try await session.graphQL("""
            query LoyaltyTipStatement($id: ID!, $from: ISO8601Date, $to: ISO8601Date) {
              venues { venue(id: $id) { loyalty { programs { id tipStatement(venueId: $id, from: $from, to: $to) {
                from to givenCents soldCents
                given { count cents person { id name } }
                sold { count cents staff { id name } }
              } } } } }
            }
            """, variables: variables, as: Response.self).venues?.venue?.loyalty?.programs ?? []
        return programs.first { $0.id == programID }?.tipStatement
    }
}
