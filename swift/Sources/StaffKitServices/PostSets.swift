import Foundation
import AudienceCore
import StaffKitCore

/// A named set of social posts with their days and times, such as Christmas week or HIV testing and PrEP week, that a
/// listing schedules for its own linked accounts in one go (the API's `postSets` and `schedulePostSet`,
/// doc/POST_SETS.md). Each post becomes an ordinary social post: it shows in ``SocialAccountsClient/posts(of:limit:)``
/// and goes out at its time.
public struct PostSet: Decodable, Sendable, Hashable, Identifiable {
    /// A poster to use for every post instead of each post's own.
    public struct Poster: Decodable, Sendable, Hashable, Identifiable {
        public let file: String
        public let name: String
        public let alt: String
        public let url: String
        public var id: String { file }
    }

    /// A style a poster is drawn in from the picture of the page the posts point at ("page:<key>").
    public struct PosterStyle: Decodable, Sendable, Hashable, Identifiable {
        public let key: String
        public let name: String
        public var id: String { key }
    }

    /// One post of the set before it's filled in.
    public struct Item: Decodable, Sendable, Hashable, Identifiable {
        public let key: String
        /// Days after ``PostSet/anchorOn`` (or the first day picked); negative for before.
        public let day: Int
        /// Local time, as "18:00".
        public let time: String
        public let headline: String
        public var id: String { key }
    }

    public let key: String
    public let name: String
    public let description: String
    /// The set's day ("2026-12-25"), or nil when whoever schedules it picks the first day.
    public let anchorOn: String?
    /// Whether it comes round every year; ``anchorOn`` is then the next one.
    public let everyYear: Bool
    public let timeZone: String
    public let posterChoices: [Poster]
    public let posterStyles: [PosterStyle]
    public let posts: [Item]

    public var id: String { key }
    /// Whether the scheduler picks the first day (the set has no day of its own).
    public var picksStart: Bool { anchorOn == nil }

    public init(key: String, name: String, description: String = "", anchorOn: String? = nil, everyYear: Bool = false,
                timeZone: String = "America/Denver", posterChoices: [Poster] = [], posterStyles: [PosterStyle] = [],
                posts: [Item] = []) {
        self.key = key
        self.name = name
        self.description = description
        self.anchorOn = anchorOn
        self.everyYear = everyYear
        self.timeZone = timeZone
        self.posterChoices = posterChoices
        self.posterStyles = posterStyles
        self.posts = posts
    }
}

/// One post of a set as it goes out for a listing and page (`schedulePostSet` planned): when, what it says, where it
/// links, its poster, and whether it's gone by or already scheduled.
public struct PlannedSetPost: Decodable, Sendable, Hashable, Identifiable {
    public let key: String
    public let scheduledAt: String
    public let headline: String
    public let body: String
    public let linkUrl: String?
    /// Its poster; nil for a drawn one (``drawn``) until it's scheduled.
    public let posterUrl: String?
    /// The style the page's picture is drawn in, when it is.
    public let style: String?
    /// Whether it gets a poster drawn with its headline in the set's look when it's scheduled.
    public let drawn: Bool
    public let alt: String
    public let past: Bool
    public let taken: Bool

    public var id: String { key }
    /// Whether scheduling the set now sends it.
    public var isAhead: Bool { !past && !taken }
    public var date: Date? { ISO8601DateFormatter().date(from: scheduledAt) }

    public init(key: String, scheduledAt: String, headline: String, body: String, linkUrl: String? = nil,
                posterUrl: String? = nil, style: String? = nil, drawn: Bool = false, alt: String = "",
                past: Bool = false, taken: Bool = false) {
        self.key = key
        self.scheduledAt = scheduledAt
        self.headline = headline
        self.body = body
        self.linkUrl = linkUrl
        self.posterUrl = posterUrl
        self.style = style
        self.drawn = drawn
        self.alt = alt
        self.past = past
        self.taken = taken
    }
}

/// What a set's posts point at: nothing, or a city, venue, event or person page (each post then links to it).
public enum PostSetTarget: Sendable, Hashable {
    case none
    case city(id: String)
    case venue(id: String)
    case event(id: String)
    case person(id: String)

    var type: String? {
        switch self {
        case .none: nil
        case .city: "Locale"
        case .venue: "Venue"
        case .event: "Event"
        case .person: "Person"
        }
    }

    var id: String? {
        switch self {
        case .none: nil
        case let .city(id), let .venue(id), let .event(id), let .person(id): id
        }
    }
}

/// The posters of a scheduled set (`schedulePostSet` poster).
public enum PostSetPosters: Sendable, Hashable {
    /// Each post's own (a drawn one where it has none).
    case own
    /// One of the set's ``PostSet/posterChoices`` on every post.
    case choice(file: String)
    /// One of the set's choices picked for each post.
    case random
    /// The picture of the event, venue or person the posts point at, as it is.
    case page
    /// That picture drawn on a poster in one of the set's ``PostSet/posterStyles``, or "random" for one per post.
    case pageStyle(String)

    var value: String? {
        switch self {
        case .own: nil
        case let .choice(file): file
        case .random: "random"
        case .page: "page"
        case let .pageStyle(style): "page:\(style)"
        }
    }
}

/// Post sets for Backstage (a performer's listing) and Velvet (a venue): the sets the audience offers, a preview of
/// what a set would post, and scheduling it on the listing's linked accounts.
public struct PostSetsClient: Sendable {
    static let setFields = """
        key name description anchorOn everyYear timeZone posterChoices { file name alt url } \
        posterStyles { key name } posts { key day time headline }
        """
    static let plannedFields = "key scheduledAt headline body linkUrl posterUrl style drawn alt past taken"

    public let session: AudienceManagementSession
    public init(session: AudienceManagementSession) { self.session = session }

    /// The sets the chosen audience offers, in the API's order.
    public func sets() async throws -> [PostSet] {
        struct Response: Decodable, Sendable { let postSets: [PostSet] }
        return try await session.graphQL("query StaffPostSets { postSets { \(Self.setFields) } }", as: Response.self).postSets
    }

    /// What the set would post for the listing, without saving anything (`dryRun`).
    public func preview(_ set: PostSet, for owner: SocialAccountsClient.Owner, target: PostSetTarget = .none,
                        posters: PostSetPosters = .own, startsOn: String? = nil) async throws -> [PlannedSetPost] {
        try await schedule(set, for: owner, accountIDs: [], target: target, posters: posters, startsOn: startsOn,
                           dryRun: true).planned
    }

    /// Schedules the set's posts still ahead (or only `postKeys`) on the listing's accounts, each with its poster.
    /// `draft` saves them to wait for approval. Returns the posts scheduled and the plan as it stands after.
    public func schedule(_ set: PostSet, for owner: SocialAccountsClient.Owner, accountIDs: [String],
                         target: PostSetTarget = .none, posters: PostSetPosters = .own, startsOn: String? = nil,
                         postKeys: [String]? = nil, draft: Bool = false) async throws -> (posts: [SocialPost], planned: [PlannedSetPost]) {
        try await schedule(set, for: owner, accountIDs: accountIDs, target: target, posters: posters, startsOn: startsOn,
                           postKeys: postKeys, draft: draft, dryRun: false)
    }

    private func schedule(_ set: PostSet, for owner: SocialAccountsClient.Owner, accountIDs: [String],
                          target: PostSetTarget, posters: PostSetPosters, startsOn: String?, postKeys: [String]? = nil,
                          draft: Bool = false, dryRun: Bool) async throws -> (posts: [SocialPost], planned: [PlannedSetPost]) {
        struct Payload: Decodable, Sendable { let planned: [PlannedSetPost]; let posts: [SocialPost] }
        struct Response: Decodable, Sendable { let schedulePostSet: Payload? }
        var input: [String: GraphQLValue] = [
            "key": .string(set.key), "ownerId": .string(owner.id), "accountIds": .array(accountIDs.map(GraphQLValue.string)),
            "dryRun": .bool(dryRun), "draft": .bool(draft),
        ]
        if let type = target.type, let id = target.id {
            input["targetType"] = .string(type)
            input["targetId"] = .string(id)
        }
        if let poster = posters.value { input["poster"] = .string(poster) }
        if let startsOn, set.picksStart { input["startsOn"] = .string(startsOn) }
        if let postKeys, !postKeys.isEmpty { input["postKeys"] = .array(postKeys.map(GraphQLValue.string)) }
        let response = try await session.graphQL("""
            mutation StaffSchedulePostSet($input: PostSetScheduleInput!) {
              schedulePostSet(input: $input) { planned { \(Self.plannedFields) } posts { \(SocialAccountsClient.postFields) } }
            }
            """, variables: ["input": .object(input)], as: Response.self)
        guard let payload = response.schedulePostSet else { throw AudienceKitError.decoding("The post set was missing") }
        return (payload.posts, payload.planned)
    }
}
