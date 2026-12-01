import Foundation
import AudienceCore
import StaffKitCore

/// What a store purchase unlocks, held by an audience, a venue, a person or a user (the API's `Entitlement`). The
/// API grants one when it has checked the store's signature (`recordStorePurchase`); an audience's entitlement also
/// counts for its venues and people.
public struct StoreEntitlement: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    /// velvet, audience or social_posting.
    public let plan: String
    /// app_store, google_play, stripe or comp.
    public let source: String
    /// NONE, TRIALING, ACTIVE, PAST_DUE, LAPSED or CANCELED.
    public let status: String
    public let active: Bool
    public let expiresAt: String?
    public let ownerKind: String
    public let ownerId: String

    public init(id: String, plan: String, source: String, status: String, active: Bool, expiresAt: String? = nil,
                ownerKind: String, ownerId: String) {
        self.id = id
        self.plan = plan
        self.source = source
        self.status = status
        self.active = active
        self.expiresAt = expiresAt
        self.ownerKind = ownerKind
        self.ownerId = ownerId
    }
}

/// Records App Store purchases with the API, which checks Apple's signature itself and grants the entitlement to the
/// owner the purchase was made for (its `appAccountToken` is the owner's ID). Shared by Backstage (a person's social
/// posting), Focus (an audience) and Velvet.
public struct StorePurchasesClient: Sendable {
    public enum Owner: Sendable, Hashable {
        case audience(id: String)
        case person(id: String)
        case venue(id: String)
        case user(id: String)

        public var id: String {
            switch self {
            case let .audience(id), let .person(id), let .venue(id), let .user(id): id
            }
        }

        /// The API's EntitlementOwnerKind.
        public var kind: String {
            switch self {
            case .audience: "AUDIENCE"
            case .person: "PERSON"
            case .venue: "VENUE"
            case .user: "USER"
            }
        }
    }

    public let session: AudienceManagementSession
    public init(session: AudienceManagementSession) { self.session = session }

    /// Sends a verified StoreKit transaction (`Transaction.jwsRepresentation`) for `owner`; returns the entitlement
    /// it grants. Refused (INVALID) when it was bought for another owner or another app.
    public func record(signedTransaction: String, for owner: Owner) async throws -> StoreEntitlement {
        struct Payload: Decodable, Sendable { let entitlement: StoreEntitlement }
        struct Response: Decodable, Sendable { let recordStorePurchase: Payload? }
        let response = try await session.graphQL("""
            mutation StaffRecordStorePurchase($input: StorePurchaseRecordInput!) {
              recordStorePurchase(input: $input) { entitlement { id plan source status active expiresAt ownerKind ownerId } }
            }
            """, variables: ["input": .object([
                "signedTransaction": .string(signedTransaction), "ownerKind": .string(owner.kind),
                "ownerId": .string(owner.id),
            ])], as: Response.self)
        guard let payload = response.recordStorePurchase else {
            throw AudienceKitError.decoding("The entitlement was missing")
        }
        return payload.entitlement
    }
}

#if canImport(StoreKit)
import StoreKit

/// An auto-renewing App Store subscription bought for one owner, with StoreKit 2: Backstage's social posting for a
/// person, Focus's audience plan. The owner's ID is the purchase's `appAccountToken`, which is how the API (and
/// Apple's server notifications) know whom it unlocks. Every verified transaction is sent to the API before it is
/// finished, so one that couldn't be recorded is offered again by StoreKit.
@MainActor
public final class SubscriptionStore: ObservableObject {
    public enum Outcome: Equatable, Sendable { case purchased, pending, cancelled }

    public enum StoreError: LocalizedError, Equatable {
        case badOwner, unverified, unavailable
        public var errorDescription: String? {
            switch self {
            case .badOwner: "This can’t be bought from the app."
            case .unverified: "The App Store couldn’t verify that purchase."
            case .unavailable: "Subscriptions aren’t available right now."
            }
        }
    }

    public let productIDs: [String]
    /// How an owner is made from a transaction's account token (`.person(id:)`, `.audience(id:)`).
    public let owner: @Sendable (String) -> StorePurchasesClient.Owner
    /// Where a verified transaction goes: set when the app has a session.
    public var recorder: (@Sendable (StorePurchasesClient.Owner, String) async throws -> StoreEntitlement)?

    @Published public private(set) var products: [Product] = []
    @Published public private(set) var loadError: String?
    /// The last entitlement the API granted from a purchase here.
    @Published public private(set) var lastEntitlement: StoreEntitlement?
    private var updates: Task<Void, Never>?

    public init(productIDs: [String], owner: @escaping @Sendable (String) -> StorePurchasesClient.Owner) {
        self.productIDs = productIDs
        self.owner = owner
    }

    /// Records each transaction with `client`.
    public func record(with client: StorePurchasesClient) {
        recorder = { owner, jws in try await client.record(signedTransaction: jws, for: owner) }
    }

    /// Listens for transactions made outside the purchase sheet: renewals, Ask to Buy approvals, offer codes, other
    /// devices. Call once at launch.
    public func start() {
        guard updates == nil else { return }
        updates = Task { [weak self] in
            for await result in Transaction.updates { try? await self?.record(result, fallbackOwnerID: nil) }
        }
    }

    public func loadProducts() async {
        guard products.isEmpty else { return }
        do {
            products = try await Product.products(for: productIDs).sorted { $0.price < $1.price }
            loadError = products.isEmpty ? StoreError.unavailable.errorDescription : nil
        } catch { loadError = error.localizedDescription }
    }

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

    /// Restore: syncs with the App Store, then records every current entitlement among these products.
    public func restore(ownerID: String) async throws {
        try await AppStore.sync()
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result, productIDs.contains(transaction.productID) else { continue }
            try await record(result, fallbackOwnerID: ownerID)
        }
    }

    /// Whether StoreKit holds a current, verified subscription to one of these products for `ownerID` on this
    /// Apple ID. The API's entitlement is what unlocks anything; this only steers the screen.
    public func hasCurrentSubscription(ownerID: String) async -> Bool {
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result, productIDs.contains(transaction.productID),
                  transaction.revocationDate == nil else { continue }
            if transaction.appAccountToken?.uuidString.lowercased() == ownerID.lowercased() { return true }
        }
        return false
    }

    private func record(_ result: VerificationResult<Transaction>, fallbackOwnerID: String?) async throws {
        guard case .verified(let transaction) = result else { throw StoreError.unverified }
        guard productIDs.contains(transaction.productID) else { return }
        guard let ownerID = transaction.appAccountToken?.uuidString.lowercased() ?? fallbackOwnerID?.lowercased(),
              let recorder else { return }
        lastEntitlement = try await recorder(owner(ownerID), result.jwsRepresentation)
        await transaction.finish()
    }
}
#endif
