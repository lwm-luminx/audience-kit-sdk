import Foundation
import StaffKitCore

// The staff side of loyalty programs (the API's doc/LOYALTY.md): whoever works a venue's door gives stamps and scans
// rewards. Neither call says who the guest is, because staff never learn it: a stamp is a code the guest's phone
// scans, and a reward is a token that names nobody. The guest's side is AudienceKit's LoyaltyWallet.

/// A loyalty program as staff see it.
public struct StaffLoyaltyProgram: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    /// PUNCH_CARD or DISCOUNT_CARD.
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
