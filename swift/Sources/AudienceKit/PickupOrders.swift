import Foundation
import AudienceCore

// Guests' side of food and drink pickup (PickupOrder): follow the number on a receipt, see where it's at, stop.

extension Queries {
    static let myPickupOrders = """
    query MyPickupOrders($id: ID!) { venues { venue(id: $id) { myPickupOrders { \(PickupOrder.pickupOrderFields) } } } }
    """

    static let followPickupOrder = """
    mutation FollowPickupOrder($venueId: ID!, $number: String!, $leave: Boolean) {
      followPickupOrder(input: { venueId: $venueId, number: $number, leave: $leave }) { order { \(PickupOrder.pickupOrderFields) } }
    }
    """
}

struct MyPickupOrdersResponse: Decodable, Sendable {
    struct Venue: Decodable, Sendable { var myPickupOrders: [PickupOrder]? }
    struct Venues: Decodable, Sendable { var venue: Venue? }
    var venues: Venues
}

struct FollowPickupOrderResponse: Decodable, Sendable {
    struct Payload: Decodable, Sendable { var order: PickupOrder }
    var followPickupOrder: Payload
}

extension AudienceSession {
    /// The orders they follow at a venue tonight, newest first: open ones and ones collected. Empty for an unknown
    /// venue; throws on an API without pickup, which refuses the field.
    public func myPickupOrders(venueID: String) async throws -> [PickupOrder] {
        try await graphQL(Queries.myPickupOrders, variables: ["id": .string(venueID)], operationName: "MyPickupOrders",
                          as: MyPickupOrdersResponse.self).venues.venue?.myPickupOrders ?? []
    }

    /// Follows tonight's order with this number at a venue: a push when it's ready, and the screens name it for them.
    /// A number staff haven't started yet waits until they do. Throws with the server's reason ("Someone is already
    /// following that order", "You're already following 3 orders here").
    @discardableResult
    public func followPickupOrder(venueID: String, number: String) async throws -> PickupOrder {
        try await graphQL(Queries.followPickupOrder,
                          variables: ["venueId": .string(venueID), "number": .string(number), "leave": .bool(false)],
                          operationName: "FollowPickupOrder", as: FollowPickupOrderResponse.self).followPickupOrder.order
    }

    /// Stops following: no push, and the screens stop naming them.
    @discardableResult
    public func unfollowPickupOrder(venueID: String, number: String) async throws -> PickupOrder {
        try await graphQL(Queries.followPickupOrder,
                          variables: ["venueId": .string(venueID), "number": .string(number), "leave": .bool(true)],
                          operationName: "FollowPickupOrder", as: FollowPickupOrderResponse.self).followPickupOrder.order
    }
}
