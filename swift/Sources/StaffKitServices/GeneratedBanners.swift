import Foundation
import AudienceCore
import StaffKitCore

/// AI-generated banners for a venue's or event's page in the apps (audience_kit_api doc/BANNERS.md): a wide (3:2),
/// text-free picture with no people in it, painted on an Arbiter Mac (FLUX.1 schnell) when one is ready, else by the
/// audience's image provider. Nothing changes in the apps until someone applies one: a venue's becomes its first
/// banner image, an event's its photo.
///
/// Velvet uses ``VenueManagementClient`` for its venues; Backstage uses ``TalentManagementClient`` for its nights.
/// Both answer ``SharePack/Art`` with kind BANNER.
enum GeneratedBanners {
    static let artFields = "id kind status orientation url artistName error"

    static let generateMutation = """
        mutation StaffGenerateBanner($type: BannerSubjectType!, $id: ID!, $hint: String) {
          generateBanner(input: { subjectType: $type, subjectId: $id, hint: $hint }) { posterArt { \(artFields) } }
        }
        """

    static let applyMutation = """
        mutation StaffApplyBanner($id: ID!) {
          applyBanner(input: { posterArtId: $id }) { posterArt { id } venue { id bannerUrl } event { id bannerUrl } }
        }
        """

    /// Asks for a banner for the VENUE or EVENT; it answers GENERATING at once.
    static func generate(_ session: AudienceManagementSession, type: String, id: String,
                         hint: String?) async throws -> SharePack.Art? {
        struct Response: Decodable, Sendable {
            struct Payload: Decodable, Sendable { let posterArt: SharePack.Art? }
            let generateBanner: Payload?
        }
        var variables: [String: GraphQLValue] = ["type": .string(type), "id": .string(id)]
        if let hint = hint?.trimmingCharacters(in: .whitespacesAndNewlines), !hint.isEmpty { variables["hint"] = .string(hint) }
        return try await session.graphQL(generateMutation, variables: variables, as: Response.self).generateBanner?.posterArt
    }

    /// Applies a READY banner; answers the venue's or event's banner URL afterwards.
    static func apply(_ session: AudienceManagementSession, artID: String) async throws -> String? {
        struct Response: Decodable, Sendable {
            struct Subject: Decodable, Sendable { let bannerUrl: String? }
            struct Payload: Decodable, Sendable { let venue: Subject?; let event: Subject? }
            let applyBanner: Payload?
        }
        let payload = try await session.graphQL(applyMutation, variables: ["id": .string(artID)], as: Response.self).applyBanner
        return payload?.venue?.bannerUrl ?? payload?.event?.bannerUrl
    }

    /// The banners among `art` (newest first), generating and failed ones too.
    static func banners(_ art: [SharePack.Art]) -> [SharePack.Art] { art.filter(\.banner) }
}

extension VenueManagementClient {
    /// Asks the image model for a banner for the venue (see ``GeneratedBanners``), in the style of `hint` (e.g.
    /// "warm candlelight, velvet"). Poll ``venueBanners(venueID:)`` until it is READY or FAILED (up to a minute). Only
    /// whoever may change the venue may ask; the API refuses with a message when no image model is set up.
    public func generateVenueBanner(venueID: String, hint: String? = nil) async throws -> SharePack.Art? {
        try await GeneratedBanners.generate(session, type: "VENUE", id: venueID, hint: hint)
    }

    /// The venue's generated banners, newest first.
    public func venueBanners(venueID: String) async throws -> [SharePack.Art] {
        struct Response: Decodable, Sendable {
            struct Venue: Decodable, Sendable { let posterArt: [SharePack.Art] }
            struct Venues: Decodable, Sendable { let venue: Venue? }
            let venues: Venues
        }
        let query = "query StaffVenueBanners($id: ID!) { venues { venue(id: $id) { id posterArt { \(GeneratedBanners.artFields) } } } }"
        let art = try await session.graphQL(query, variables: ["id": .string(venueID)], as: Response.self).venues.venue?.posterArt ?? []
        return GeneratedBanners.banners(art)
    }

    /// Makes a READY banner the venue's first banner image. Answers the venue's banner URL.
    @discardableResult
    public func applyVenueBanner(artID: String) async throws -> String? {
        try await GeneratedBanners.apply(session, artID: artID)
    }
}

extension TalentManagementClient {
    /// Asks the image model for a banner for the event (see ``GeneratedBanners``). Poll ``eventBanners(eventID:)``.
    public func generateEventBanner(eventID: String, hint: String? = nil) async throws -> SharePack.Art? {
        try await GeneratedBanners.generate(session, type: "EVENT", id: eventID, hint: hint)
    }

    /// The event's generated banners, newest first.
    public func eventBanners(eventID: String) async throws -> [SharePack.Art] {
        GeneratedBanners.banners(try await posterArt(subjectType: "EVENT", id: eventID))
    }

    /// Makes a READY banner the event's photo. Answers the event's banner URL.
    @discardableResult
    public func applyEventBanner(artID: String) async throws -> String? {
        try await GeneratedBanners.apply(session, artID: artID)
    }
}
