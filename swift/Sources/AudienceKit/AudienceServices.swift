import AudienceCore
import Foundation

extension AudienceSession {
    /// The audience, with its theme.
    public func audience() async throws -> Audience {
        try await graphQL(Queries.audience, operationName: "Audience", as: Audience.self)
    }

    /// The name ``venues()`` keeps its answer under in the cache, which ``cachedVenues(maxAge:)`` reads.
    public static let venuesCacheKey = "Venues"

    /// The audience's venues; without their Facebook Pages or Google place IDs in an audience without those modules.
    /// Kept under ``venuesCacheKey`` whatever the audience's modules, so ``cachedVenues(maxAge:)`` finds it after a
    /// relaunch.
    public func venues() async throws -> [Venue] {
        try await graphQL(types: Queries.listingTypes, operationName: "Venues", as: VenuesResponse.self,
                          cacheKey: Self.venuesCacheKey, document: Queries.venues).list
    }

    /// The venues ``venues()`` last fetched, without asking the API: for the Venues screen to draw at once and
    /// refresh behind them. Nil without a ``cache``, or when nothing younger than `maxAge` (a week) is kept.
    public func cachedVenues(maxAge: TimeInterval = GraphQLCachePolicy.defaultMaxAge) async -> [Venue]? {
        await cachedGraphQL(Queries.venues(.everything), as: VenuesResponse.self, maxAge: maxAge,
                            cacheKey: Self.venuesCacheKey)?.value.list
    }

    /// The people the audience follows.
    public func people() async throws -> [Person] {
        try await graphQL(types: Queries.listingTypes, operationName: "People", as: PeopleResponse.self,
                          document: Queries.people).list
    }

    /// The audience's locales; without their Google place IDs for an audience without Listings or Google Places.
    public func locales() async throws -> [AudienceLocale] {
        try await graphQL(types: Queries.listingTypes, operationName: "Locales", as: LocalesResponse.self,
                          document: Queries.locales).locales ?? []
    }

    /// The signed-in user's own profile (`me { self }`), or `nil` when the API has no current user.
    public func me() async throws -> SelfUser? {
        try await graphQL(Queries.me, operationName: "Me", as: MeResponse.self).me?.profile
    }

    /// Any record by its `id` (its UUID), or `nil` when it doesn't exist or belongs to another audience.
    public func node(id: String) async throws -> Node? {
        try await graphQL(Queries.node, variables: ["id": .string(id)], operationName: "Node",
                          as: NodeResponse.self).node
    }

    /// The audience's locale nearest a position, or `nil` when it has none. `beaconMajor` is the iBeacon the device
    /// is near, if any (its major value names a locale).
    public func closestLocale(near position: Coordinate, beaconMajor: Int? = nil) async throws -> AudienceLocale? {
        try await graphQL(types: Queries.listingTypes,
                          variables: ["near": position.coordinatesInput(beaconMajor: beaconMajor)],
                          operationName: "ClosestLocale", as: ClosestLocaleResponse.self,
                          document: Queries.closestLocale).closestLocale
    }

    /// Sets the signed-in user's RSVP to an event in AudienceKit (it isn't sent to Facebook).
    @discardableResult
    public func setRSVP(_ state: RSVPState, forEvent eventID: String) async throws -> RSVPState {
        try await graphQL(Queries.rsvpEvent, variables: ["eventId": .string(eventID), "state": .string(state.rawValue)],
                          operationName: "RSVPEvent", as: RSVPEventResponse.self).rsvpEvent.event.rsvp.mine
    }

    /// The tribes people can identify with here, and the signed-in user's own (empty when signed out).
    public func tribes() async throws -> Tribes {
        let data = try await graphQL(Queries.tribes, operationName: "Tribes", as: TribesResponse.self)
        return Tribes(available: data.tribes ?? [], mine: data.me?.profile?.tribes ?? [])
    }

    /// Identifies the signed-in user with a tribe, privately unless `isPrivate` is false, or changes that. Returns
    /// their tribes here afterwards.
    @discardableResult
    public func identifyWithTribe(_ tagID: String, isPrivate: Bool = true) async throws -> [TribeIdentification] {
        let variables: [String: GraphQLValue] = ["tagId": .string(tagID), "isPrivate": .bool(isPrivate)]
        return try await graphQL(Queries.identifyWithTribe, variables: variables, operationName: "IdentifyWithTribe",
                                 as: IdentifyWithTribeResponse.self).identifyWithTribe.tribes
    }

    /// Takes the signed-in user out of a tribe; nothing is kept. Returns their tribes here afterwards.
    @discardableResult
    public func leaveTribe(_ tagID: String) async throws -> [TribeIdentification] {
        try await graphQL(Queries.leaveTribe, variables: ["tagId": .string(tagID)], operationName: "LeaveTribe",
                          as: LeaveTribeResponse.self).leaveTribe.tribes
    }

    /// Stores the push notification token for the device this session signed in on. `appId` is the build's bundle
    /// ID (the APNs topic), so the API can tell the audience's apps apart, and `sandbox` is true for development
    /// builds, whose tokens only work with APNs' sandbox.
    public func registerDevice(token: String, appId: String? = nil, sandbox: Bool? = nil) async throws {
        var variables: [String: GraphQLValue] = ["notificationToken": .string(token)]
        if let appId { variables["appId"] = .string(appId) }
        if let sandbox { variables["sandbox"] = .bool(sandbox) }
        _ = try await graphQL(Queries.registerDevice, variables: variables, operationName: "RegisterDevice",
                              as: RegisterDeviceResponse.self)
    }

    // MARK: - Cover

    /// A venue's cover tonight and the signed-in user's pass for it, or `nil` when the venue doesn't exist.
    public func venueCover(venueID: String) async throws -> VenueCover? {
        try await graphQL(types: Queries.venueTicketTypes, variables: ["id": .string(venueID)],
                          operationName: "VenueCover", as: VenueCoverResponse.self, document: Queries.venueCover).venue
    }

    /// Every way into a venue on a night (tonight when `night` is nil, as `yyyy-MM-dd` otherwise): its cover and
    /// tickets on its events' partner listings. Empty when there are none, or without the Ticketing module.
    public func venueOffers(venueID: String, night: String? = nil) async throws -> [AdmissionOffer] {
        var variables: [String: GraphQLValue] = ["id": .string(venueID)]
        if let night { variables["night"] = .string(night) }
        return try await graphQL(types: Queries.venueTicketTypes, variables: variables, operationName: "VenueOffers",
                                 as: VenueOffersResponse.self, document: Queries.venueOffers)
            .venues.venue?.tickets?.offers?.nodes ?? []
    }

    /// The signed-in user's cover passes, newest first.
    public func admissions() async throws -> [Admission] {
        try await graphQL(Queries.admissions, operationName: "Admissions", as: AdmissionsResponse.self).admissions
    }

    /// Starts paying tonight's cover at a venue. For a Stripe venue, present Stripe's payment sheet with the
    /// result's client secret, publishable key and connected account (`STPAPIClient.shared.stripeAccount`), then
    /// call ``confirmCover(admissionID:)``. For a Square venue (``CoverPurchase/isSquare``), make a payment token
    /// with Square's In-App Payments SDK and call ``payCover(admissionID:sourceID:verificationToken:)``. Asking
    /// again the same night returns the same pass.
    ///
    /// On a sliding scale (``CoverCharge/scale``) `amountCents` is what the buyer chose, from its min to its max;
    /// `nil` pays the suggested (or fixed) amount.
    public func buyCover(venueID: String, amountCents: Int? = nil) async throws -> CoverPurchase {
        var variables: [String: GraphQLValue] = ["venueId": .string(venueID)]
        if let amountCents {
            variables["amount"] = .object(["cents": .int(amountCents), "currency": .string("usd")])
        }
        return try await graphQL(Queries.buyCover, variables: variables, operationName: "BuyCover",
                                 as: BuyCoverResponse.self).buyCover
    }

    /// Pays a Square venue's cover with a payment token (nonce) from Square's In-App Payments SDK: a card, Apple
    /// Pay or Google Pay. The returned pass is paid when Square took the payment.
    public func payCover(admissionID: String, sourceID: String, verificationToken: String? = nil) async throws
        -> Admission {
        var variables: [String: GraphQLValue] = ["admissionId": .string(admissionID), "sourceId": .string(sourceID)]
        if let verificationToken { variables["verificationToken"] = .string(verificationToken) }
        return try await graphQL(Queries.payCover, variables: variables, operationName: "PayCover",
                                 as: PayCoverResponse.self).payCover.admission
    }

    /// Checks a cover payment with its provider after the app finishes paying, so the pass works before the
    /// webhook arrives.
    public func confirmCover(admissionID: String) async throws -> Admission {
        try await graphQL(Queries.confirmCover, variables: ["admissionId": .string(admissionID)],
                          operationName: "ConfirmCover", as: ConfirmCoverResponse.self).confirmCover.admission
    }

    /// Refunds a cover. Buyers can refund their own while ``Admission/isRefundable``.
    public func refundAdmission(admissionID: String) async throws -> Admission {
        try await graphQL(Queries.refundAdmission, variables: ["admissionId": .string(admissionID)],
                          operationName: "RefundAdmission", as: RefundAdmissionResponse.self).refundAdmission.admission
    }

}

/// Where a reported position is (``AudienceSession/reportLocation(_:beaconMajor:)``): the venue it's in, if any.
public struct WhereYouAre: Decodable, Sendable, Hashable {
    /// A venue by its ID and name: enough to open its page (``AudienceSession/venueDetail(id:recentMessages:)``).
    public struct VenueRef: Decodable, Sendable, Hashable {
        public let id: String
        public let name: String

        public init(id: String, name: String) {
            self.id = id
            self.name = name
        }
    }

    /// The venue the position is in; nil when it's in none.
    public let venue: VenueRef?

    public init(venue: VenueRef?) {
        self.venue = venue
    }
}

struct ReportLocationResponse: Decodable, Sendable {
    var reportLocation: WhereYouAre
}

extension AudienceSession {
    static let reportLocationMutation = """
    mutation ReportLocation($position: CoordinatesInput!) {
      reportLocation(input: { position: $position }) { venue { id name } }
    }
    """

    /// Records where the device is and answers the venue it's in, if any (`reportLocation`). The general app's guest
    /// may call it too: outside every venue it reports ``GuestDemo``'s point to be in the demo room.
    public func reportLocation(_ position: Coordinate, beaconMajor: Int? = nil) async throws -> WhereYouAre {
        try await graphQL(Self.reportLocationMutation,
                          variables: ["position": position.coordinatesInput(beaconMajor: beaconMajor)],
                          operationName: "ReportLocation", as: ReportLocationResponse.self).reportLocation
    }
}
