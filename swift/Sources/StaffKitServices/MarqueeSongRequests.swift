import Foundation
import StaffKitCore

/// Tonight's song requests for the screens' Request a song screen (`Venue.requests.song`): whether the room takes them
/// now, whether they're picked from the venue's Soundtrack, and the queue, each by the requester's first name and
/// initial as the room shows them. Guests never control playback: a request is playing (called up), up next (staff
/// queued it on the venue's Soundtrack), or with the DJ (waiting for staff).
public struct MarqueeSongRequests: Sendable, Equatable {
    public struct Entry: Sendable, Equatable, Identifiable, Decodable {
        public let id: String
        public let title: String
        public let artist: String?
        /// "Ada L.", as the room shows them.
        public let requesterName: String?
        public let state: String
        /// Whether staff queued it on the venue's Soundtrack (false from an API before catalogues).
        public let serviceQueued: Bool

        public init(id: String, title: String, artist: String? = nil, requesterName: String? = nil,
                    state: String = "QUEUED", serviceQueued: Bool = false) {
            self.id = id; self.title = title; self.artist = artist; self.requesterName = requesterName
            self.state = state; self.serviceQueued = serviceQueued
        }

        private enum CodingKeys: String, CodingKey { case id, title, artist, requesterName, state, serviceQueued }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            title = try c.decode(String.self, forKey: .title)
            artist = try c.decodeIfPresent(String.self, forKey: .artist)
            requesterName = try c.decodeIfPresent(String.self, forKey: .requesterName)
            state = try c.decode(String.self, forKey: .state)
            serviceQueued = try c.decodeIfPresent(Bool.self, forKey: .serviceQueued) ?? false
        }

        public var isPlaying: Bool { state == "UP" }
        /// "Believe · Cher".
        public var songLine: String { [title, artist ?? ""].filter { !$0.isEmpty }.joined(separator: " · ") }
    }

    /// Whether the room takes song requests right now (a DJ or host is on and the venue takes them).
    public var open: Bool
    /// Whether they're picked from the venue's Soundtrack.
    public var catalog: Bool
    public var queue: [Entry]

    public init(open: Bool = false, catalog: Bool = false, queue: [Entry] = []) {
        self.open = open; self.catalog = catalog; self.queue = queue
    }

    /// The request playing now.
    public var playing: Entry? { queue.first(where: \.isPlaying) }
    /// Queued on the venue's Soundtrack, in order: what plays next.
    public var upNext: [Entry] { queue.filter { !$0.isPlaying && $0.serviceQueued } }
    /// Waiting for the DJ, in order.
    public var withDJ: [Entry] { queue.filter { !$0.isPlaying && !$0.serviceQueued } }
    /// Who asked for the song playing now, for "requested by Ada L." on the now-playing strip.
    public var requestedBy: String? { playing?.requesterName }

    /// The link a phone opens to request a song tonight: the event's page with /request, or the venue's chat.
    public static func requestLink(eventID: String?, venueID: String) -> String {
        if let eventID, !eventID.isEmpty { return "https://hotmess.social/events/\(eventID)/request" }
        return "https://hotmess.social/venues/\(venueID)/request"
    }
}

extension VenueManagementClient {
    /// Tonight's song requests at the venue for the screens; nil when the read fails. Falls back to the fields an API
    /// before Soundtrack catalogues has, so the screen still lists the queue.
    public func songRequestScreen(venueID: String) async -> MarqueeSongRequests? {
        struct Queue: Decodable, Sendable { let nodes: [MarqueeSongRequests.Entry] }
        struct Song: Decodable, Sendable { let open: Bool; let catalog: Bool?; let queue: Queue }
        struct Requests: Decodable, Sendable { let song: Song }
        struct Venue: Decodable, Sendable { let requests: Requests }
        struct Venues: Decodable, Sendable { let venue: Venue? }
        struct Response: Decodable, Sendable { let venues: Venues }
        func read(_ extra: String, _ entryExtra: String) async throws -> Response {
            try await session.graphQL("""
                query StaffSongRequestScreen($id: ID!) { venues { venue(id: $id) { requests { song { open \(extra) queue { nodes { id title artist requesterName state \(entryExtra) } } } } } } }
                """, variables: ["id": .string(venueID)], as: Response.self)
        }
        let response: Response?
        if let full = try? await read("catalog", "serviceQueued") { response = full }
        else { response = try? await read("", "") }
        guard let song = response?.venues.venue?.requests.song else { return nil }
        return MarqueeSongRequests(open: song.open, catalog: song.catalog ?? false, queue: song.queue.nodes)
    }
}
