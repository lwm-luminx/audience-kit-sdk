import Foundation
import AudienceCore
import StaffKitCore

/// A pack of promotion credit an app sells as a consumable in-app purchase (the API's `AdCreditPack`). Its store
/// price matches its credit.
public struct PromotionCreditPack: Decodable, Sendable, Hashable, Identifiable {
    public let productId: String
    /// How much credit it adds, in US cents.
    public let cents: Int
    public var id: String { productId }

    public init(productId: String, cents: Int) {
        self.productId = productId
        self.cents = cents
    }
}

/// One change to a promotion credit balance: a pack bought, a booking paid, a booking given back, a store refund, an
/// earning or a grant.
public struct PromotionCreditEntry: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    /// Added (positive) or spent (negative), in US cents.
    public let cents: Int
    /// purchase, booking, refund, revocation, earning or comp.
    public let kind: String
    public let createdAt: String
    public let note: String?
}

/// A venue's or person's promotion credit (the API's `AdCreditAccount`, doc/AD_CREDIT.md): what it has to spend on
/// promoted cards, the packs its app sells and its latest changes. Credit never expires.
public struct PromotionCreditAccount: Decodable, Sendable, Hashable {
    public let balanceCents: Int
    public let currency: String
    public let packs: [PromotionCreditPack]
    public let entries: [PromotionCreditEntry]

    /// The cheapest pack covering `cents`, or the largest when none does.
    public func pack(covering cents: Int) -> PromotionCreditPack? {
        packs.sorted { $0.cents < $1.cents }.first { $0.cents >= cents } ?? packs.max { $0.cents < $1.cents }
    }
}

/// What a promoted card costs and anything in its way (the API's `PromoQuote`).
public struct PromotionQuote: Decodable, Sendable, Hashable {
    public let nights: Int
    public let listCents: Int
    public let priceCents: Int
    public let tier: String?
    public let citySize: String?
    public let problems: [String]
}

/// A promoted card bought with credit.
public struct PromotedCard: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let priceCents: Int
    /// awaiting_payment or paid.
    public let paymentStatus: String?
    public let startsOn: String
    public let endsOn: String?
}

/// The answer to booking (or quoting) a promoted card with credit.
public struct PromotionBooking: Decodable, Sendable, Hashable {
    public let quote: PromotionQuote
    /// The payer's credit: after the booking, or before it on a quote.
    public let creditBalanceCents: Int?
    /// When credit is short: the cheapest pack covering what is missing.
    public let creditPack: PromotionCreditPack?
    /// The card booked; nil on a quote.
    public let promoPlacement: PromotedCard?

    /// Whether it can be booked now: nothing in the way.
    public var bookable: Bool { quote.problems.isEmpty }
}

/// Promotion credit (doc/AD_CREDIT.md): Velvet buys it for a venue and Backstage for a person, as consumable in-app
/// purchases, and spends it on promoted cards in the venue's city (`bookPromoPlacement` with `payWith: CREDIT`).
/// Rate card prices change with nights, tier and city, so the apps sell credit rather than one product per price.
public struct PromotionCreditClient: Sendable {
    public enum Owner: Sendable, Hashable {
        case venue(id: String)
        case person(id: String)

        public var id: String {
            switch self { case let .venue(id), let .person(id): id }
        }

        /// The API's AdCreditOwnerKind.
        public var kind: String {
            switch self { case .venue: "VENUE"; case .person: "PERSON" }
        }
    }

    /// What a card promotes: a venue (Velvet), or an event at one, bought as the venue or, in Backstage, as a person
    /// on its bill.
    public enum Subject: Sendable, Hashable {
        case venue(id: String)
        case event(id: String, asPersonID: String? = nil)
    }

    /// The packs each app sells, cheapest first, before the API has answered.
    public static let velvetProductIDs = [25, 50, 100, 250].map { "com.audiencekit.velvet.credit.\($0)" }
    public static let backstageProductIDs = [25, 50, 100, 250].map { "com.audiencekit.backstage.credit.\($0)" }

    public let session: AudienceManagementSession
    public init(session: AudienceManagementSession) { self.session = session }

    /// `owner`'s credit. Its owner and admins (a venue) or those who manage the listing (a person) only.
    public func account(of owner: Owner) async throws -> PromotionCreditAccount {
        struct Holder: Decodable, Sendable { let adCredit: PromotionCreditAccount? }
        struct Response: Decodable, Sendable { let node: Holder? }
        let response = try await session.graphQL("""
            query StaffPromotionCredit($id: ID!) {
              node(id: $id) {
                ... on Venue { adCredit { balanceCents currency packs { productId cents } entries { id cents kind createdAt note } } }
                ... on Person { adCredit { balanceCents currency packs { productId cents } entries { id cents kind createdAt note } } }
              }
            }
            """, variables: ["id": .string(owner.id)], as: Response.self)
        guard let account = response.node?.adCredit else {
            throw AudienceKitError.decoding("Promotion credit wasn't available")
        }
        return account
    }

    /// Sends a verified StoreKit transaction for a credit pack (`Transaction.jwsRepresentation`), bought with
    /// `owner`'s ID as its `appAccountToken`; answers the credit after it. Sending one twice adds it once.
    public func record(signedTransaction: String, for owner: Owner) async throws -> PromotionCreditAccount {
        try await record(owner: owner, extra: ["signedTransaction": .string(signedTransaction)])
    }

    /// A Google Play credit pack (Velvet): the product and its purchase token. The API consumes it.
    public func record(productID: String, purchaseToken: String, for owner: Owner) async throws -> PromotionCreditAccount {
        try await record(owner: owner, extra: ["productId": .string(productID), "purchaseToken": .string(purchaseToken)])
    }

    private func record(owner: Owner, extra: [String: GraphQLValue]) async throws -> PromotionCreditAccount {
        struct Payload: Decodable, Sendable { let adCredit: PromotionCreditAccount }
        struct Response: Decodable, Sendable { let recordAdCreditPurchase: Payload? }
        var input: [String: GraphQLValue] = ["ownerKind": .string(owner.kind), "ownerId": .string(owner.id)]
        input.merge(extra) { $1 }
        let response = try await session.graphQL("""
            mutation StaffRecordAdCreditPurchase($input: AdCreditPurchaseRecordInput!) {
              recordAdCreditPurchase(input: $input) { adCredit { balanceCents currency packs { productId cents } entries { id cents kind createdAt note } } }
            }
            """, variables: ["input": .object(input)], as: Response.self)
        guard let payload = response.recordAdCreditPurchase else {
            throw AudienceKitError.decoding("The credit was missing")
        }
        return payload.adCredit
    }

    /// Quotes (`dryRun`) or books a promoted card for `subject` from `startsOn` to `endsOn` (inclusive, the
    /// venue's nights, "yyyy-MM-dd"), paid with credit: the venue's, or the person's when buying as one. `weekdays`
    /// (0 is Sunday) picks nights; empty is every night. A quote with too little credit carries a problem and
    /// `creditPack` to offer.
    public func book(_ subject: Subject, startsOn: String, endsOn: String, weekdays: [Int] = [],
                     dryRun: Bool) async throws -> PromotionBooking {
        struct Response: Decodable, Sendable { let bookPromoPlacement: PromotionBooking? }
        var input: [String: GraphQLValue] = [
            "startsOn": .string(startsOn), "endsOn": .string(endsOn), "dryRun": .bool(dryRun),
            "payWith": .string("CREDIT"), "weekdays": .array(weekdays.map { .int($0) }),
        ]
        switch subject {
        case let .venue(id):
            input["venueId"] = .string(id)
        case let .event(id, person):
            input["eventId"] = .string(id)
            if let person { input["personId"] = .string(person) }
        }
        let response = try await session.graphQL("""
            mutation StaffBookPromotion($input: PromoPlacementBookInput!) {
              bookPromoPlacement(input: $input) {
                creditBalanceCents
                creditPack { productId cents }
                quote { nights listCents priceCents tier citySize problems }
                promoPlacement { id priceCents paymentStatus startsOn endsOn }
              }
            }
            """, variables: ["input": .object(input)], as: Response.self)
        guard let booking = response.bookPromoPlacement else {
            throw AudienceKitError.decoding("The booking was missing")
        }
        return booking
    }

    /// "yyyy-MM-dd" for a night, in the current calendar's time zone.
    public static func night(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

#if canImport(StoreKit)
import StoreKit

/// Promotion credit packs bought with StoreKit 2 as consumables, for one owner at a time: a venue in Velvet, a
/// person in Backstage. The owner's ID is the purchase's `appAccountToken`. Every verified transaction goes to the API
/// before it is finished, so a pack that couldn't be recorded is offered again (`Transaction.unfinished`) and never
/// lost.
@MainActor
public final class PromotionCreditStore: ObservableObject {
    public enum Outcome: Equatable, Sendable { case purchased, pending, cancelled }

    public enum StoreError: LocalizedError, Equatable {
        case badOwner, unverified, unavailable
        public var errorDescription: String? {
            switch self {
            case .badOwner: "This can’t be bought from the app."
            case .unverified: "The App Store couldn’t verify that purchase."
            case .unavailable: "Promotion credit isn’t available right now."
            }
        }
    }

    public let productIDs: [String]
    /// How an owner is made from a transaction's account token (`.venue(id:)`, `.person(id:)`).
    public let owner: @Sendable (String) -> PromotionCreditClient.Owner
    /// Where a verified transaction goes: set when the app has a session.
    public var recorder: (@Sendable (PromotionCreditClient.Owner, String) async throws -> PromotionCreditAccount)?

    @Published public private(set) var products: [Product] = []
    @Published public private(set) var loadError: String?
    /// The credit the API answered after the last purchase recorded here.
    @Published public private(set) var lastAccount: PromotionCreditAccount?
    private var updates: Task<Void, Never>?

    public init(productIDs: [String], owner: @escaping @Sendable (String) -> PromotionCreditClient.Owner) {
        self.productIDs = productIDs
        self.owner = owner
    }

    /// Records each transaction with `client`, then sends any left unfinished.
    public func record(with client: PromotionCreditClient) {
        recorder = { owner, jws in try await client.record(signedTransaction: jws, for: owner) }
        Task { await recordUnfinished() }
    }

    /// Listens for transactions finished outside the purchase sheet (Ask to Buy, other devices). Call once at launch.
    public func start() {
        guard updates == nil else { return }
        updates = Task { [weak self] in
            for await result in Transaction.updates { try? await self?.record(result, fallbackOwnerID: nil) }
        }
    }

    /// Sends packs bought but not yet recorded (the app quit, the network dropped).
    public func recordUnfinished() async {
        for await result in Transaction.unfinished { try? await record(result, fallbackOwnerID: nil) }
    }

    public func loadProducts() async {
        guard products.isEmpty else { return }
        do {
            products = try await Product.products(for: productIDs).sorted { $0.price < $1.price }
            loadError = products.isEmpty ? StoreError.unavailable.errorDescription : nil
        } catch { loadError = error.localizedDescription }
    }

    /// The store product for a pack the API named.
    public func product(for pack: PromotionCreditPack) -> Product? { products.first { $0.id == pack.productId } }

    /// Buys `product` for the owner with `ownerID`, and records it with the API before finishing it.
    public func purchase(_ product: Product, ownerID: String) async throws -> Outcome {
        guard let token = UUID(uuidString: ownerID) else { throw StoreError.badOwner }
        switch try await product.purchase(options: [.appAccountToken(token)]) {
        case .success(let result):
            try await record(result, fallbackOwnerID: ownerID)
            return .purchased
        case .pending: return .pending
        case .userCancelled: return .cancelled
        @unknown default: return .cancelled
        }
    }

    private func record(_ result: VerificationResult<Transaction>, fallbackOwnerID: String?) async throws {
        guard case .verified(let transaction) = result else { throw StoreError.unverified }
        guard productIDs.contains(transaction.productID) else { return }
        guard let ownerID = transaction.appAccountToken?.uuidString.lowercased() ?? fallbackOwnerID?.lowercased(),
              let recorder else { return }
        lastAccount = try await recorder(owner(ownerID), result.jwsRepresentation)
        await transaction.finish()
    }
}
#endif
