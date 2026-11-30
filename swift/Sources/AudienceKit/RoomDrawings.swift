import Foundation
import AudienceCore

// Guests' side of a room drawing (RoomDrawing): see tonight's at a venue, enter it from there, take the entry back.

extension Queries {
    static let roomDrawing = """
    query RoomDrawing($id: ID!) { venues { venue(id: $id) { drawing { current { \(RoomDrawing.roomDrawingFields) } } } } }
    """

    static let enterRoomDrawing = """
    mutation EnterRoomDrawing($id: ID!, $leave: Boolean) {
      enterRoomDrawing(input: { id: $id, leave: $leave }) { drawing { \(RoomDrawing.roomDrawingFields) } }
    }
    """
}

struct RoomDrawingResponse: Decodable, Sendable {
    struct Drawing: Decodable, Sendable { var current: RoomDrawing? }
    struct Venue: Decodable, Sendable { var drawing: Drawing? }
    struct Venues: Decodable, Sendable { var venue: Venue? }
    var venues: Venues
}

struct EnterRoomDrawingResponse: Decodable, Sendable {
    struct Payload: Decodable, Sendable { var drawing: RoomDrawing }
    var enterRoomDrawing: Payload
}

extension AudienceSession {
    /// Tonight's room drawing at a venue: open, drawn, or the last closed; nil before the first (or on an API without
    /// drawings, which refuses the field).
    public func roomDrawing(venueID: String) async throws -> RoomDrawing? {
        try await graphQL(Queries.roomDrawing, variables: ["id": .string(venueID)], operationName: "RoomDrawing",
                          as: RoomDrawingResponse.self).venues.venue?.drawing?.current
    }

    /// Enters the drawing: free, one entry each. They must be at the venue; otherwise this throws with the server's
    /// reason ("Enter from the venue"). Returns the drawing with its new count.
    @discardableResult
    public func enterRoomDrawing(id: String) async throws -> RoomDrawing {
        try await graphQL(Queries.enterRoomDrawing, variables: ["id": .string(id), "leave": .bool(false)],
                          operationName: "EnterRoomDrawing", as: EnterRoomDrawingResponse.self).enterRoomDrawing.drawing
    }

    /// Takes their entry back while it's open.
    @discardableResult
    public func leaveRoomDrawing(id: String) async throws -> RoomDrawing {
        try await graphQL(Queries.enterRoomDrawing, variables: ["id": .string(id), "leave": .bool(true)],
                          operationName: "EnterRoomDrawing", as: EnterRoomDrawingResponse.self).enterRoomDrawing.drawing
    }
}
