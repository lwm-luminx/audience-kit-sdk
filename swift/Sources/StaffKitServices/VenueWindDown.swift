import AudienceCore
import StaffKitCore
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The wind-down on a venue's screens tonight (`Venue.screenWindDown`, ScreenWindDown in the API): a full-screen
/// closing message at the end of an event, such as a thank-you, last call, take your belongings and get home safe.
/// By default it comes up 15 minutes before an event ends and stays until the end of the night or the next event;
/// staff can also show it or take it down by hand. The API answers the one showing now, else the next one tonight.
public struct ScreenWindDown: Decodable, Sendable, Equatable {
    /// Whether screens show it now.
    public var active: Bool
    /// Whether staff started it by hand.
    public var manual: Bool
    public var startsAt: Date
    public var endsAt: Date
    public var eventId: String?
    public var headline: String?
    public var message: String?
    /// Short reminders, one per row.
    public var lines: [String]

    public init(active: Bool, manual: Bool = false, startsAt: Date, endsAt: Date, eventId: String? = nil,
                headline: String? = nil, message: String? = nil, lines: [String] = []) {
        self.active = active; self.manual = manual; self.startsAt = startsAt; self.endsAt = endsAt
        self.eventId = eventId; self.headline = headline; self.message = message; self.lines = lines
    }

    private enum CodingKeys: String, CodingKey { case active, manual, startsAt, endsAt, eventId, headline, message, lines }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        active = try container.decode(Bool.self, forKey: .active)
        manual = try container.decodeIfPresent(Bool.self, forKey: .manual) ?? false
        startsAt = try ScreenWindDown.date(container, .startsAt)
        endsAt = try ScreenWindDown.date(container, .endsAt)
        eventId = try container.decodeIfPresent(String.self, forKey: .eventId)
        headline = try container.decodeIfPresent(String.self, forKey: .headline)
        message = try container.decodeIfPresent(String.self, forKey: .message)
        lines = try container.decodeIfPresent([String].self, forKey: .lines) ?? []
    }

    /// Whether a screen should show it at `now`: the API's answer is a snapshot, so a screen that read it earlier
    /// switches over by itself at `startsAt` and back at `endsAt` without asking again.
    public func showing(at now: Date = Date()) -> Bool {
        if active { return now < endsAt }
        return startsAt <= now && now < endsAt
    }

    private static func date(_ container: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) throws -> Date {
        let text = try container.decode(String.self, forKey: key)
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        throw DecodingError.dataCorruptedError(forKey: key, in: container, debugDescription: "Not an ISO 8601 time: \(text)")
    }
}

/// Wind-down text and timing with every field filled in (`WindDownSettings.effective` / `.inherited`).
public struct WindDownText: Decodable, Sendable, Equatable {
    public var headline: String?
    public var message: String?
    public var lines: [String]
    public var minutesBeforeEnd: Int
    public var off: Bool

    public init(headline: String? = nil, message: String? = nil, lines: [String] = [], minutesBeforeEnd: Int = 15,
                off: Bool = false) {
        self.headline = headline; self.message = message; self.lines = lines
        self.minutesBeforeEnd = minutesBeforeEnd; self.off = off
    }
}

/// A venue's default wind-down (`eventId` nil) or one event's own (`Venue.windDown`, `Event.windDown`). Each field is
/// nil where it inherits: an event's from its venue, a venue's from the built-in text; `inherited` is what a nil field
/// shows, `effective` what shows.
public struct WindDownSettings: Decodable, Sendable, Equatable {
    public var venueId: String
    public var eventId: String?
    public var headline: String?
    public var message: String?
    public var lines: [String]?
    public var minutesBeforeEnd: Int?
    public var off: Bool?
    public var inherited: WindDownText
    public var effective: WindDownText

    public init(venueId: String, eventId: String? = nil, headline: String? = nil, message: String? = nil,
                lines: [String]? = nil, minutesBeforeEnd: Int? = nil, off: Bool? = nil,
                inherited: WindDownText = WindDownText(), effective: WindDownText = WindDownText()) {
        self.venueId = venueId; self.eventId = eventId; self.headline = headline; self.message = message
        self.lines = lines; self.minutesBeforeEnd = minutesBeforeEnd; self.off = off
        self.inherited = inherited; self.effective = effective
    }

    static let fields = "venueId eventId headline message lines minutesBeforeEnd off " +
        "inherited { headline message lines minutesBeforeEnd off } effective { headline message lines minutesBeforeEnd off }"
}

/// A change to wind-down settings (`saveWindDown`). Each field is left as it is unless set: `.set` changes it and
/// `.inherit` clears it, so it follows the venue (or, for a venue, the built-in text) again.
public struct WindDownChange: Sendable, Equatable {
    public enum Field<Value: Sendable & Equatable>: Sendable, Equatable {
        case keep, set(Value), inherit
    }

    public var headline: Field<String> = .keep
    public var message: Field<String> = .keep
    public var lines: Field<[String]> = .keep
    public var minutesBeforeEnd: Field<Int> = .keep
    public var off: Field<Bool> = .keep

    public init(headline: Field<String> = .keep, message: Field<String> = .keep, lines: Field<[String]> = .keep,
                minutesBeforeEnd: Field<Int> = .keep, off: Field<Bool> = .keep) {
        self.headline = headline; self.message = message; self.lines = lines
        self.minutesBeforeEnd = minutesBeforeEnd; self.off = off
    }

    /// The mutation's input fields: a kept field left out, an inherited one sent as null.
    public var input: [String: GraphQLValue] {
        var fields: [String: GraphQLValue] = [:]
        func put<V>(_ key: String, _ field: Field<V>, _ value: (V) -> GraphQLValue) {
            switch field {
            case .keep: break
            case .inherit: fields[key] = .null
            case let .set(v): fields[key] = value(v)
            }
        }
        put("headline", headline) { .string($0) }
        put("message", message) { .string($0) }
        put("lines", lines) { .array($0.map { .string($0) }) }
        put("minutesBeforeEnd", minutesBeforeEnd) { .int($0) }
        put("off", off) { .bool($0) }
        return fields
    }
}

extension VenueManagementClient {
    /// Tonight's wind-down on the venue's screens: the one showing now, else the next; nil when none is due or the
    /// server is from before wind-downs. The venue's managers and devices may read it.
    public func screenWindDown(venueID: String) async throws -> ScreenWindDown? {
        struct Venue: Decodable, Sendable { let screenWindDown: ScreenWindDown? }
        struct Venues: Decodable, Sendable { let venue: Venue? }
        struct Response: Decodable, Sendable { let venues: Venues }
        guard let response = try? await session.graphQL("""
            query VelvetScreenWindDown($id: ID!) { venues { venue(id: $id) { screenWindDown { active manual startsAt endsAt eventId headline message lines } } } }
            """, variables: ["id": .string(venueID)], as: Response.self) else { return nil }
        return response.venues.venue?.screenWindDown
    }

    /// The venue's default wind-down settings, for its editor.
    public func windDownSettings(venueID: String) async throws -> WindDownSettings {
        struct Venue: Decodable, Sendable { let windDown: WindDownSettings? }
        struct Venues: Decodable, Sendable { let venue: Venue? }
        struct Response: Decodable, Sendable { let venues: Venues }
        let response = try await session.graphQL("""
            query VelvetVenueWindDown($id: ID!) { venues { venue(id: $id) { windDown { \(WindDownSettings.fields) } } } }
            """, variables: ["id": .string(venueID)], as: Response.self)
        guard let settings = response.venues.venue?.windDown else { throw AudienceKitError.notFound }
        return settings
    }

    /// One event's own wind-down settings over its venue's, for its editor.
    public func windDownSettings(eventID: String) async throws -> WindDownSettings {
        struct Event: Decodable, Sendable { let windDown: WindDownSettings? }
        struct Events: Decodable, Sendable { let event: Event? }
        struct Response: Decodable, Sendable { let events: Events }
        let response = try await session.graphQL("""
            query VelvetEventWindDown($id: ID!) { events { event(id: $id) { windDown { \(WindDownSettings.fields) } } } }
            """, variables: ["id": .string(eventID)], as: Response.self)
        guard let settings = response.events.event?.windDown else { throw AudienceKitError.notFound }
        return settings
    }

    /// Changes a venue's default wind-down (`venueID`) or one event's (`eventID`). Venue managers and event staff may.
    public func saveWindDown(venueID: String? = nil, eventID: String? = nil, _ change: WindDownChange) async throws -> WindDownSettings {
        struct Payload: Decodable, Sendable { let settings: WindDownSettings }
        struct Response: Decodable, Sendable { let saveWindDown: Payload }
        var input = change.input
        if let eventID { input["eventId"] = .string(eventID) } else if let venueID { input["venueId"] = .string(venueID) }
        return try await session.graphQL("""
            mutation VelvetSaveWindDown($input: WindDownSaveInput!) { saveWindDown(input: $input) { settings { \(WindDownSettings.fields) } } }
            """, variables: ["input": .object(input)], as: Response.self).saveWindDown.settings
    }

    /// Shows the wind-down on the venue's screens now, until the end of the night or the next event. Venue managers,
    /// event staff and the venue's screen devices may.
    public func startWindDown(venueID: String) async throws -> ScreenWindDown {
        struct Payload: Decodable, Sendable { let windDown: ScreenWindDown }
        struct Response: Decodable, Sendable { let startWindDown: Payload }
        return try await session.graphQL("""
            mutation VelvetStartWindDown($id: ID!) { startWindDown(input: { venueId: $id }) { windDown { active manual startsAt endsAt eventId headline message lines } } }
            """, variables: ["id": .string(venueID)], as: Response.self).startWindDown.windDown
    }

    /// Takes the wind-down off the venue's screens now; the answer is the next one tonight, if any.
    @discardableResult
    public func stopWindDown(venueID: String) async throws -> ScreenWindDown? {
        struct Payload: Decodable, Sendable { let windDown: ScreenWindDown? }
        struct Response: Decodable, Sendable { let stopWindDown: Payload }
        return try await session.graphQL("""
            mutation VelvetStopWindDown($id: ID!) { stopWindDown(input: { venueId: $id }) { windDown { active manual startsAt endsAt eventId headline message lines } } }
            """, variables: ["id": .string(venueID)], as: Response.self).stopWindDown.windDown
    }
}
