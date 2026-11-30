import AudienceCore
import StaffKitCore
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Food and drink pickup on a venue's screens (audience_kit_api doc/PICKUP_ORDERS.md, Rick 2026-11-30): staff mark
// orders ready in Velvet (later the venue's POS does), every screen slides up a "your order is ready" banner, and the
// pickup board and order screen carry one code to the venue's ordering page.

/// One order on the pickup board. `label` names who it's for the way Hot Mess does (first name and initial) or a
/// table, never a full name.
public struct VenuePickupOrder: Decodable, Sendable, Hashable, Identifiable {
    public enum Status: String, Decodable, Sendable { case waiting, making, ready, collected, canceled }

    public var id: String
    public var number: String
    public var label: String?
    public var items: String?
    public var pickupPoint: String?
    public var status: Status
    public var readyAt: Date?
    public var followed: Bool

    public init(id: String, number: String, label: String? = nil, items: String? = nil, pickupPoint: String? = nil,
                status: Status = .ready, readyAt: Date? = nil, followed: Bool = false) {
        self.id = id; self.number = number; self.label = label; self.items = items; self.pickupPoint = pickupPoint
        self.status = status; self.readyAt = readyAt; self.followed = followed
    }

    private enum CodingKeys: String, CodingKey { case id, number, label, items, pickupPoint, status, readyAt, followed }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        number = try c.decode(String.self, forKey: .number)
        label = try c.decodeIfPresent(String.self, forKey: .label)
        items = try c.decodeIfPresent(String.self, forKey: .items)
        pickupPoint = try c.decodeIfPresent(String.self, forKey: .pickupPoint)
        status = (try? c.decode(Status.self, forKey: .status)) ?? .making
        readyAt = (try c.decodeIfPresent(String.self, forKey: .readyAt)).flatMap(VenuePickupOrder.date)
        followed = try c.decodeIfPresent(Bool.self, forKey: .followed) ?? false
    }

    /// "Jamie R., your drinks are ready": the banner's headline.
    public var bannerHeadline: String {
        let what = items.map { "your \($0)" } ?? "your order"
        let verb = what.hasSuffix("s") ? "are" : "is"
        guard let label, !label.isEmpty else { return "\(what.prefix(1).uppercased())\(what.dropFirst()) \(verb) ready" }
        return "\(label), \(what) \(verb) ready"
    }

    static func date(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }

    static let fields = "id number label items pickupPoint status readyAt followed"
}

/// What a venue's screens show for pickup now (`Venue.pickupBoard`).
public struct VenuePickupBoard: Decodable, Sendable, Equatable {
    /// Whether the venue has had an order tonight: poll every few seconds while true, every minute while false.
    public var active: Bool
    /// Ready to collect, newest first.
    public var ready: [VenuePickupOrder]
    /// Being made, oldest first.
    public var making: [VenuePickupOrder]
    /// Just became ready (the last 20 seconds), oldest first: the banners to slide up.
    public var banners: [VenuePickupOrder]
    /// The venue's ordering page, for the screen's one code.
    public var orderURL: URL?
    /// Where orders are collected unless one says otherwise, e.g. "the bar".
    public var pickupPoint: String

    public init(active: Bool = false, ready: [VenuePickupOrder] = [], making: [VenuePickupOrder] = [],
                banners: [VenuePickupOrder] = [], orderURL: URL? = nil, pickupPoint: String = "the bar") {
        self.active = active; self.ready = ready; self.making = making; self.banners = banners
        self.orderURL = orderURL; self.pickupPoint = pickupPoint
    }

    private enum CodingKeys: String, CodingKey { case active, ready, making, banners, orderUrl, pickupPoint }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        active = try c.decodeIfPresent(Bool.self, forKey: .active) ?? false
        ready = try c.decodeIfPresent([VenuePickupOrder].self, forKey: .ready) ?? []
        making = try c.decodeIfPresent([VenuePickupOrder].self, forKey: .making) ?? []
        banners = try c.decodeIfPresent([VenuePickupOrder].self, forKey: .banners) ?? []
        orderURL = (try c.decodeIfPresent(String.self, forKey: .orderUrl)).flatMap(URL.init(string:))
        pickupPoint = try c.decodeIfPresent(String.self, forKey: .pickupPoint) ?? "the bar"
    }

    static let fields = "active orderUrl pickupPoint ready { \(VenuePickupOrder.fields) } " +
        "making { \(VenuePickupOrder.fields) } banners { \(VenuePickupOrder.fields) }"
}

/// One line of a venue's order screen menu (`Venue.menuItems`).
public struct VenueMenuItem: Decodable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var description: String?
    public var price: String?
    public var position: Int
    public var hidden: Bool

    public init(id: String, name: String, description: String? = nil, price: String? = nil, position: Int = 0,
                hidden: Bool = false) {
        self.id = id; self.name = name; self.description = description; self.price = price
        self.position = position; self.hidden = hidden
    }

    static let fields = "id name description price position hidden"
}

extension VenueManagementClient {
    /// The venue's pickup board now; nil on a server from before pickup or when the read fails, so a screen just
    /// shows nothing for it. Managers and the venue's devices may read it.
    public func pickupBoard(venueID: String) async throws -> VenuePickupBoard? {
        struct Venue: Decodable, Sendable { let pickupBoard: VenuePickupBoard? }
        struct Venues: Decodable, Sendable { let venue: Venue? }
        struct Response: Decodable, Sendable { let venues: Venues }
        guard let response = try? await session.graphQL("""
            query VelvetPickupBoard($id: ID!) { venues { venue(id: $id) { pickupBoard { \(VenuePickupBoard.fields) } } } }
            """, variables: ["id": .string(venueID)], as: Response.self) else { return nil }
        return response.venues.venue?.pickupBoard
    }

    /// Puts an order on the board as being made; the same number again updates it.
    @discardableResult
    public func startPickupOrder(venueID: String, number: String, label: String? = nil, items: String? = nil,
                                 pickupPoint: String? = nil) async throws -> VenuePickupOrder {
        struct Payload: Decodable, Sendable { let order: VenuePickupOrder }
        struct Response: Decodable, Sendable { let startPickupOrder: Payload }
        var input: [String: GraphQLValue] = ["venueId": .string(venueID), "number": .string(number)]
        Self.putPickupDetails(&input, label: label, items: items, pickupPoint: pickupPoint)
        return try await session.graphQL("""
            mutation VelvetStartPickupOrder($input: PickupOrderStartInput!) { startPickupOrder(input: $input) { order { \(VenuePickupOrder.fields) } } }
            """, variables: ["input": .object(input)], as: Response.self).startPickupOrder.order
    }

    /// Marks tonight's order with this number ready (making it if the board never heard of it): the screens put up
    /// its banner, and a guest following it gets a notification.
    @discardableResult
    public func markPickupOrderReady(venueID: String, number: String, label: String? = nil, items: String? = nil,
                                     pickupPoint: String? = nil) async throws -> VenuePickupOrder {
        var input: [String: GraphQLValue] = ["venueId": .string(venueID), "number": .string(number)]
        Self.putPickupDetails(&input, label: label, items: items, pickupPoint: pickupPoint)
        return try await markReady(input)
    }

    /// Marks an order on the board ready.
    @discardableResult
    public func markPickupOrderReady(orderID: String) async throws -> VenuePickupOrder {
        try await markReady(["id": .string(orderID)])
    }

    private func markReady(_ input: [String: GraphQLValue]) async throws -> VenuePickupOrder {
        struct Payload: Decodable, Sendable { let order: VenuePickupOrder }
        struct Response: Decodable, Sendable { let markPickupOrderReady: Payload }
        return try await session.graphQL("""
            mutation VelvetMarkPickupOrderReady($input: PickupOrderReadyInput!) { markPickupOrderReady(input: $input) { order { \(VenuePickupOrder.fields) } } }
            """, variables: ["input": .object(input)], as: Response.self).markPickupOrderReady.order
    }

    /// Takes an order off the board: picked up, or canceled.
    @discardableResult
    public func closePickupOrder(orderID: String, canceled: Bool = false) async throws -> VenuePickupOrder {
        struct Payload: Decodable, Sendable { let order: VenuePickupOrder }
        struct Response: Decodable, Sendable { let closePickupOrder: Payload }
        return try await session.graphQL("""
            mutation VelvetClosePickupOrder($id: ID!, $canceled: Boolean!) { closePickupOrder(input: { id: $id, canceled: $canceled }) { order { \(VenuePickupOrder.fields) } } }
            """, variables: ["id": .string(orderID), "canceled": .bool(canceled)], as: Response.self).closePickupOrder.order
    }

    /// The venue's order screen menu, hidden lines included for its managers and devices; [] on an older server.
    public func menuItems(venueID: String) async throws -> [VenueMenuItem] {
        struct Venue: Decodable, Sendable { let menuItems: [VenueMenuItem]? }
        struct Venues: Decodable, Sendable { let venue: Venue? }
        struct Response: Decodable, Sendable { let venues: Venues }
        guard let response = try? await session.graphQL("""
            query VelvetMenuItems($id: ID!) { venues { venue(id: $id) { menuItems { \(VenueMenuItem.fields) } } } }
            """, variables: ["id": .string(venueID)], as: Response.self) else { return [] }
        return response.venues.venue?.menuItems ?? []
    }

    /// Adds a menu line (`venueID`) or changes one (`itemID`); nil fields stay as they are.
    @discardableResult
    public func saveMenuItem(venueID: String? = nil, itemID: String? = nil, name: String? = nil,
                             description: String? = nil, price: String? = nil, position: Int? = nil,
                             hidden: Bool? = nil) async throws -> VenueMenuItem {
        struct Payload: Decodable, Sendable { let item: VenueMenuItem }
        struct Response: Decodable, Sendable { let saveVenueMenuItem: Payload }
        var input: [String: GraphQLValue] = [:]
        if let itemID { input["id"] = .string(itemID) } else if let venueID { input["venueId"] = .string(venueID) }
        if let name { input["name"] = .string(name) }
        if let description { input["description"] = .string(description) }
        if let price { input["price"] = .string(price) }
        if let position { input["position"] = .int(position) }
        if let hidden { input["hidden"] = .bool(hidden) }
        return try await session.graphQL("""
            mutation VelvetSaveMenuItem($input: VenueMenuItemSaveInput!) { saveVenueMenuItem(input: $input) { item { \(VenueMenuItem.fields) } } }
            """, variables: ["input": .object(input)], as: Response.self).saveVenueMenuItem.item
    }

    public func removeMenuItem(itemID: String) async throws {
        struct Payload: Decodable, Sendable { let removedId: String }
        struct Response: Decodable, Sendable { let removeVenueMenuItem: Payload }
        _ = try await session.graphQL("""
            mutation VelvetRemoveMenuItem($id: ID!) { removeVenueMenuItem(input: { id: $id }) { removedId } }
            """, variables: ["id": .string(itemID)], as: Response.self)
    }

    private static func putPickupDetails(_ input: inout [String: GraphQLValue], label: String?, items: String?,
                                         pickupPoint: String?) {
        if let label, !label.isEmpty { input["label"] = .string(label) }
        if let items, !items.isEmpty { input["items"] = .string(items) }
        if let pickupPoint, !pickupPoint.isEmpty { input["pickupPoint"] = .string(pickupPoint) }
    }
}
