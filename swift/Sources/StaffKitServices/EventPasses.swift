import Foundation
import AudienceCore
import StaffKitCore
#if canImport(StoreKit)
import StoreKit
#endif

/// A tier of large-event pass on sale (the API's doc/EVENT_PASSES.md): the same price in Backstage and on the web.
public struct EventPassOffer: Decodable, Sendable, Hashable, Identifiable {
    /// CROWD_1K, CROWD_5K or CROWD_10K.
    public let tier: String
    public let attendeeCap: Int
    public let priceCents: Int
    /// Backstage's App Store product; nil when it isn't sold in the app.
    public let productId: String?
    /// Whether it's sold on the web (``EventPassClient/startCheckout(personID:tier:returnURL:)``).
    public let web: Bool

    public var id: String { tier }
    /// "Up to 5,000 people".
    public var title: String { "Up to \(attendeeCap.formatted()) people" }
    /// "$499".
    public var price: String {
        (Decimal(priceCents) / 100).formatted(.currency(code: "USD").precision(.fractionLength(priceCents % 100 == 0 ? 0 : 2)))
    }
}

/// A pass an organization holds: unspent until redeemed on one of its events.
public struct EventPass: Decodable, Sendable, Hashable, Identifiable {
    public struct Event: Decodable, Sendable, Hashable {
        public let id: String
        public let name: String?
        public let startAt: String?
    }
    public let id: String
    public let tier: String
    /// AWAITING_PAYMENT, UNSPENT, REDEEMED or REVOKED.
    public let status: String
    public let attendeeCap: Int
    public let priceCents: Int?
    /// app_store, stripe or comp.
    public let source: String
    public let createdAt: String
    public let redeemedAt: String?
    /// Whether it can come back off its event (until the event starts).
    public let releasable: Bool
    public let event: Event?

    public var unspent: Bool { status == "UNSPENT" }
    public var redeemed: Bool { status == "REDEEMED" }
    public var title: String { "Up to \(attendeeCap.formatted()) people" }
}

/// An organization's passes and the tiers on sale (`Person.eventPasses`).
public struct EventPassAccount: Decodable, Sendable, Hashable {
    public let personId: String
    /// How many people an event without a pass holds.
    public let freeCap: Int
    public let unspentCount: Int
    public let offers: [EventPassOffer]
    public let passes: [EventPass]

    public var unspent: [EventPass] { passes.filter(\.unspent) }
}

/// Large-event passes for an organization in Backstage: what it holds, buying one (App Store or the web), and putting
/// one on an event or taking it back off. Those who manage the listing only; the API checks.
public struct EventPassClient: Sendable {
    /// Backstage's consumables, smallest first, before the API has answered.
    public static let backstageProductIDs = ["1k", "5k", "10k"].map { "com.audiencekit.backstage.event_pass.\($0)" }

    public let session: AudienceManagementSession
    public init(session: AudienceManagementSession) { self.session = session }

    static let passFields = "id tier status attendeeCap priceCents source createdAt redeemedAt releasable event { id name startAt }"
    static let accountFields = "personId freeCap unspentCount offers { tier attendeeCap priceCents productId web } passes { \(passFields) }"

    /// The organization's passes; nil when they may not manage the listing.
    public func account(personID: String) async throws -> EventPassAccount? {
        struct Holder: Decodable, Sendable { let eventPasses: EventPassAccount? }
        struct Response: Decodable, Sendable { let node: Holder? }
        return try await session.graphQL("""
            query BackstageEventPasses($id: ID!) { node(id: $id) { ... on Person { eventPasses { \(Self.accountFields) } } } }
            """, variables: ["id": .string(personID)], as: Response.self).node?.eventPasses
    }

    /// A Stripe Checkout page for a pass of `tier`; the pass turns unspent when it's paid. `returnURL` is where
    /// Checkout comes back to: an https page, or the app's own link.
    public func startCheckout(personID: String, tier: String, returnURL: String? = nil) async throws -> URL {
        struct Payload: Decodable, Sendable { let checkoutUrl: String? }
        struct Response: Decodable, Sendable { let startEventPassCheckout: Payload? }
        var input: [String: GraphQLValue] = ["personId": .string(personID), "tier": .string(tier)]
        if let returnURL { input["returnUrl"] = .string(returnURL) }
        let response = try await session.graphQL("""
            mutation BackstageEventPassCheckout($input: EventPassCheckoutStartInput!) {
              startEventPassCheckout(input: $input) { checkoutUrl }
            }
            """, variables: ["input": .object(input)], as: Response.self)
        guard let text = response.startEventPassCheckout?.checkoutUrl, let url = URL(string: text) else {
            throw AudienceKitError.decoding("Checkout wasn't available")
        }
        return url
    }

    /// Sends a verified App Store transaction for a pass, bought with the organization's ID as its
    /// `appAccountToken`. Each transaction adds one pass, however often it's sent.
    @discardableResult
    public func record(signedTransaction: String, personID: String) async throws -> EventPassAccount? {
        try await mutate("""
            mutation BackstageRecordEventPass($input: EventPassPurchaseRecordInput!) {
              recordEventPassPurchase(input: $input) { eventPasses { \(Self.accountFields) } }
            }
            """, input: ["personId": .string(personID), "signedTransaction": .string(signedTransaction)])
    }

    /// Puts an unspent pass on one of the organization's events (one it owns or is billed on as organizer,
    /// co-presenter or host; top-level, not over, up to four days).
    @discardableResult
    public func redeem(passID: String, eventID: String) async throws -> EventPassAccount? {
        try await mutate("""
            mutation BackstageRedeemEventPass($input: EventPassRedeemInput!) {
              redeemEventPass(input: $input) { eventPasses { \(Self.accountFields) } }
            }
            """, input: ["passId": .string(passID), "eventId": .string(eventID)])
    }

    /// Takes a pass back off its event, unspent again, until the event starts.
    @discardableResult
    public func release(passID: String) async throws -> EventPassAccount? {
        try await mutate("""
            mutation BackstageReleaseEventPass($input: EventPassReleaseInput!) {
              releaseEventPass(input: $input) { eventPasses { \(Self.accountFields) } }
            }
            """, input: ["passId": .string(passID)])
    }

    /// Every pass mutation answers the organization's passes after, under its own field name.
    private func mutate(_ query: String, input: [String: GraphQLValue]) async throws -> EventPassAccount? {
        struct Payload: Decodable, Sendable { let eventPasses: EventPassAccount? }
        struct Response: Decodable, Sendable {
            let payload: Payload?
            struct Key: CodingKey {
                var stringValue: String; var intValue: Int? { nil }
                init(stringValue: String) { self.stringValue = stringValue }
                init?(intValue: Int) { nil }
            }
            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: Key.self)
                payload = try container.allKeys.first.flatMap { try container.decodeIfPresent(Payload.self, forKey: $0) }
            }
        }
        return try await session.graphQL(query, variables: ["input": .object(input)], as: Response.self).payload?.eventPasses
    }
}

#if canImport(StoreKit)
/// Event passes bought with StoreKit 2 as consumables in Backstage. The organization's ID is the purchase's
/// `appAccountToken`. Every verified transaction goes to the API before it's finished, so a pass that couldn't be
/// recorded is offered again (`Transaction.unfinished`) and never lost.
@MainActor
public final class EventPassStore: ObservableObject {
    public enum Outcome: Equatable, Sendable { case purchased, pending, cancelled }

    public enum StoreError: LocalizedError, Equatable {
        case badOwner, unverified, unavailable
        public var errorDescription: String? {
            switch self {
            case .badOwner: "This pass can’t be bought from the app."
            case .unverified: "The App Store couldn’t verify that purchase."
            case .unavailable: "Event passes aren’t available in the app right now. You can pay on the web."
            }
        }
    }

    public let productIDs: [String]
    /// Where a verified transaction goes: set when the app has a session.
    public var recorder: (@Sendable (_ personID: String, _ jws: String) async throws -> EventPassAccount?)?

    @Published public private(set) var products: [Product] = []
    @Published public private(set) var loadError: String?
    /// The passes the API answered after the last purchase recorded here.
    @Published public private(set) var lastAccount: EventPassAccount?
    private var updates: Task<Void, Never>?

    public init(productIDs: [String] = EventPassClient.backstageProductIDs) { self.productIDs = productIDs }

    /// Records each transaction with `client`, then sends any left unfinished.
    public func record(with client: EventPassClient) {
        recorder = { personID, jws in try await client.record(signedTransaction: jws, personID: personID) }
        Task { await recordUnfinished() }
    }

    /// Listens for transactions finished outside the purchase sheet (Ask to Buy, other devices). Call once at launch.
    public func start() {
        guard updates == nil else { return }
        updates = Task { [weak self] in
            for await result in Transaction.updates { try? await self?.record(result, fallbackPersonID: nil) }
        }
    }

    public func recordUnfinished() async {
        for await result in Transaction.unfinished { try? await record(result, fallbackPersonID: nil) }
    }

    public func loadProducts() async {
        guard products.isEmpty else { return }
        do {
            products = try await Product.products(for: productIDs).sorted { $0.price < $1.price }
            loadError = products.isEmpty ? StoreError.unavailable.errorDescription : nil
        } catch { loadError = error.localizedDescription }
    }

    /// The store product for a tier the API named; nil when the App Store doesn't have it (buy on the web).
    public func product(for offer: EventPassOffer) -> Product? { products.first { $0.id == offer.productId } }

    /// Buys `product` for the organization with `personID`, and records it with the API before finishing it.
    public func purchase(_ product: Product, personID: String) async throws -> Outcome {
        guard let token = UUID(uuidString: personID) else { throw StoreError.badOwner }
        switch try await product.purchase(options: [.appAccountToken(token)]) {
        case .success(let result):
            try await record(result, fallbackPersonID: personID)
            return .purchased
        case .pending: return .pending
        case .userCancelled: return .cancelled
        @unknown default: return .cancelled
        }
    }

    private func record(_ result: VerificationResult<Transaction>, fallbackPersonID: String?) async throws {
        guard case .verified(let transaction) = result else { throw StoreError.unverified }
        guard productIDs.contains(transaction.productID) else { return }
        guard let personID = transaction.appAccountToken?.uuidString.lowercased() ?? fallbackPersonID?.lowercased(),
              let recorder else { return }
        lastAccount = try await recorder(personID, result.jwsRepresentation)
        await transaction.finish()
    }
}
#endif
