import Foundation
import AudienceCore
import StaffKitCore

// Partner offers as Velvet cards (audience_kit_api doc/REFERRAL_OFFERS.md, Rick 2026-11-24): vendors that pay Love
// Wins Media a referral fee, shown to a venue's managers only where each answers something the venue is missing.
// Stored like TV posters: AudienceKit's own show in every audience, and an audience can add its own. Each card carries
// its disclosure. A click is counted against the venue and the offer only, never the person.

/// One partner offer for a venue (`ReferralOffer`).
public struct StaffReferralOffer: Codable, Sendable, Hashable, Identifiable {
    /// Where Velvet shows it (`ReferralOfferPlacement`).
    public enum Placement: String, Codable, Sendable, CaseIterable {
        case tonight = "TONIGHT", music = "MUSIC", ordering = "ORDERING", karaoke = "KARAOKE", staff = "STAFF"
        case screens = "SCREENS"
    }

    public let id: String
    public let key: String
    public let partner: String
    public let category: String
    /// Nil for a placement this build doesn't know yet.
    public let placement: Placement?
    public let headline: String
    public let body: String
    /// The button's label.
    public let cta: String
    /// The referral link. Open the one ``VenueManagementClient/recordReferralOfferClick(venueID:offerID:)`` answers.
    public let url: String
    public let imageUrl: String?
    /// Shown on the card every time: Love Wins Media may earn a referral fee, or (the Soundtrack Player) that it earns
    /// nothing.
    public let disclosure: String
    /// Why it shows at this venue, for the card's "Shown because" line (e.g. "Main Bar plays from a computer and went
    /// silent 3 times while open"). Nil when its condition gives none, or from an API before 2026-11-30.
    public let reason: String?
    /// The music service zones it is about (``StaffMusicZone/zoneID``), so it shows under them; empty when it is
    /// about the whole venue.
    public let zoneIDs: [String]

    public init(id: String, key: String, partner: String, category: String, placement: Placement?, headline: String,
                body: String, cta: String, url: String, imageUrl: String?, disclosure: String, reason: String? = nil,
                zoneIDs: [String] = []) {
        self.id = id; self.key = key; self.partner = partner; self.category = category; self.placement = placement
        self.headline = headline; self.body = body; self.cta = cta; self.url = url; self.imageUrl = imageUrl
        self.disclosure = disclosure; self.reason = reason; self.zoneIDs = zoneIDs
    }

    enum CodingKeys: String, CodingKey {
        case id, key, partner, category, placement, headline, body, cta, url, imageUrl, disclosure, reason
        case zoneIDs = "zoneIds"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        key = try container.decode(String.self, forKey: .key)
        partner = try container.decode(String.self, forKey: .partner)
        category = try container.decode(String.self, forKey: .category)
        placement = try container.decodeIfPresent(String.self, forKey: .placement).flatMap(Placement.init(rawValue:))
        headline = try container.decode(String.self, forKey: .headline)
        body = try container.decode(String.self, forKey: .body)
        cta = try container.decode(String.self, forKey: .cta)
        url = try container.decode(String.self, forKey: .url)
        imageUrl = try container.decodeIfPresent(String.self, forKey: .imageUrl)
        disclosure = try container.decode(String.self, forKey: .disclosure)
        reason = try container.decodeIfPresent(String.self, forKey: .reason)
        zoneIDs = try container.decodeIfPresent([String].self, forKey: .zoneIDs) ?? []
    }
}

/// One zone of the venue's licensed music service (`Venue.musicNowPlaying`), with what it plays from, for the Computer
/// and Player labels beside it and the Soundtrack Player offer.
public struct StaffMusicZone: Codable, Sendable, Hashable, Identifiable {
    /// What a zone plays from (`MusicZoneDeviceKind`).
    public enum DeviceKind: String, Codable, Sendable {
        case player = "PLAYER", computer = "COMPUTER", mobile = "MOBILE", unknown = "UNKNOWN"

        /// The label beside the zone.
        public var label: String {
            switch self {
            case .player: "Player"
            case .computer: "Computer"
            case .mobile: "Phone or tablet"
            case .unknown: "Device unknown"
            }
        }
    }

    public var id: String { zoneID ?? zoneName ?? "zone" }
    public let zoneID: String?
    public let zoneName: String?
    /// Unknown from an API before 2026-11-30, or a device the API can't place.
    public let deviceKind: DeviceKind
    public let deviceName: String?
    /// Nights in the last two weeks it went silent while the venue was open.
    public let dropoutNights: Int
    /// The song on now, nil when nothing plays.
    public let songTitle: String?

    public init(zoneID: String?, zoneName: String?, deviceKind: DeviceKind = .unknown, deviceName: String? = nil,
                dropoutNights: Int = 0, songTitle: String? = nil) {
        self.zoneID = zoneID; self.zoneName = zoneName; self.deviceKind = deviceKind; self.deviceName = deviceName
        self.dropoutNights = dropoutNights; self.songTitle = songTitle
    }

    enum CodingKeys: String, CodingKey { case zoneID = "zoneId", zoneName, deviceKind, deviceName, dropoutNights, song }
    struct Song: Codable, Sendable { let title: String? }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        zoneID = try container.decodeIfPresent(String.self, forKey: .zoneID)
        zoneName = try container.decodeIfPresent(String.self, forKey: .zoneName)
        deviceKind = (try container.decodeIfPresent(String.self, forKey: .deviceKind)).flatMap(DeviceKind.init(rawValue:))
            ?? .unknown
        deviceName = try container.decodeIfPresent(String.self, forKey: .deviceName)
        dropoutNights = try container.decodeIfPresent(Int.self, forKey: .dropoutNights) ?? 0
        songTitle = try container.decodeIfPresent(Song.self, forKey: .song)?.title
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(zoneID, forKey: .zoneID)
        try container.encodeIfPresent(zoneName, forKey: .zoneName)
        try container.encode(deviceKind.rawValue, forKey: .deviceKind)
        try container.encodeIfPresent(deviceName, forKey: .deviceName)
        try container.encode(dropoutNights, forKey: .dropoutNights)
        try container.encodeIfPresent(Song(title: songTitle), forKey: .song)
    }
}

extension VenueManagementClient {
    static let referralOfferFields = "id key partner category placement headline body cta url imageUrl disclosure"
    /// With why it shows and the zones it is about (API 2026-11-30); an older API refuses them, so the read falls back.
    static let referralOfferFieldsWithReason = referralOfferFields + " reason zoneIds"

    /// The partner offers the venue's managers see on `placement` (nil for every placement). Empty for anyone who
    /// doesn't manage the venue.
    public func referralOffers(venueID: String,
                               placement: StaffReferralOffer.Placement? = nil) async throws -> [StaffReferralOffer] {
        do {
            return try await referralOffers(venueID: venueID, placement: placement,
                                            fields: Self.referralOfferFieldsWithReason)
        } catch let error where !error.isCancellation {
            // An API from before reasons and zones: the same cards without them.
            return try await referralOffers(venueID: venueID, placement: placement, fields: Self.referralOfferFields)
        }
    }

    private func referralOffers(venueID: String, placement: StaffReferralOffer.Placement?,
                                fields: String) async throws -> [StaffReferralOffer] {
        struct Venue: Decodable, Sendable { let referralOffers: [StaffReferralOffer] }
        struct Venues: Decodable, Sendable { let venue: Venue? }
        struct Response: Decodable, Sendable { let venues: Venues }
        let response = try await session.graphQL("""
            query VelvetReferralOffers($id: ID!, $placement: ReferralOfferPlacement) {
              venues { venue(id: $id) { referralOffers(placement: $placement) { \(fields) } } }
            }
            """, variables: ["id": .string(venueID), "placement": placement.map { .string($0.rawValue) } ?? .null],
            as: Response.self)
        return response.venues.venue?.referralOffers ?? []
    }

    /// The zones of the venue's licensed music service and what each plays from (Soundtrack only says), for the
    /// venue's managers and Velvet devices. Falls back to the zones alone on an API from before 2026-11-30.
    public func musicZones(venueID: String) async throws -> [StaffMusicZone] {
        do {
            return try await musicZones(venueID: venueID,
                                        fields: "zoneId zoneName deviceKind deviceName dropoutNights song { title }")
        } catch let error where !error.isCancellation {
            return try await musicZones(venueID: venueID, fields: "zoneId zoneName song { title }")
        }
    }

    private func musicZones(venueID: String, fields: String) async throws -> [StaffMusicZone] {
        struct Venue: Decodable, Sendable { let musicNowPlaying: [StaffMusicZone]? }
        struct Venues: Decodable, Sendable { let venue: Venue? }
        struct Response: Decodable, Sendable { let venues: Venues }
        let response = try await session.graphQL("""
            query VelvetMusicZones($id: ID!) { venues { venue(id: $id) { musicNowPlaying { \(fields) } } } }
            """, variables: ["id": .string(venueID)], as: Response.self)
        return response.venues.venue?.musicNowPlaying ?? []
    }

    /// Counts a tap on an offer (the venue and the offer only) and answers the referral link to open.
    public func recordReferralOfferClick(venueID: String, offerID: String) async throws -> URL? {
        struct Payload: Decodable, Sendable { let url: String }
        struct Response: Decodable, Sendable { let recordReferralOfferClick: Payload }
        let response = try await session.graphQL("""
            mutation VelvetReferralOfferClick($input: ReferralOfferClickRecordInput!) {
              recordReferralOfferClick(input: $input) { url }
            }
            """, variables: ["input": .object(["venueId": .string(venueID), "id": .string(offerID)])],
            as: Response.self)
        return URL(string: response.recordReferralOfferClick.url)
    }

    /// Stops an offer showing for the venue ("Not for us").
    public func dismissReferralOffer(venueID: String, offerID: String) async throws {
        struct Payload: Decodable, Sendable {}
        struct Response: Decodable, Sendable { let dismissReferralOffer: Payload }
        _ = try await session.graphQL("""
            mutation VelvetReferralOfferDismiss($input: ReferralOfferDismissInput!) {
              dismissReferralOffer(input: $input) { venue { id } }
            }
            """, variables: ["input": .object(["venueId": .string(venueID), "id": .string(offerID)])],
            as: Response.self)
    }
}
