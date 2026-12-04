import Foundation
import AudienceCore
import StaffKitCore

/// One weekly slot of an automatic post plan: when, in the plan's time zone, and what kind of post.
public struct AutopostSlot: Codable, Sendable, Hashable {
    /// 0 (Sunday) to 6.
    public var wday: Int
    /// 0 to 23.
    public var hour: Int
    /// For a performer's own plan: my_gig (their next night) or my_post (their latest public Backstage post).
    public var kind: String

    public init(wday: Int, hour: Int, kind: String) {
        self.wday = wday
        self.hour = hour
        self.kind = kind
    }
}

/// A post an automatic plan wrote, waiting as a draft for approval or scheduled to go out.
public struct AutopostQueuedPost: Decodable, Sendable, Hashable, Identifiable {
    public struct Photo: Decodable, Sendable, Hashable { public let cdnUrl: String }
    public let id: String
    public let body: String
    /// draft or scheduled.
    public let status: String
    public let scheduledAt: String?
    public let linkUrl: String?
    public let photo: Photo?

    public var isDraft: Bool { status == "draft" }
}

/// A person's automatic posts to their linked social accounts (the API's doc/SOCIAL_AUTOPOSTS.md).
public struct AutopostPlan: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let accountIds: [String]
    /// Kinds that post at their time without review; the rest wait as drafts.
    public let autoKinds: [String]
    public let paused: Bool
    public let timeZone: String
    public let slots: [AutopostSlot]
    public let queue: [AutopostQueuedPost]
}

/// A person's automatic posting: whether they hold the social posting entitlement (Backstage's $5/month
/// subscription, bought for them or held by their audience) and their plan, if any.
public struct PersonAutoposts: Sendable, Hashable {
    public let entitled: Bool
    public let plan: AutopostPlan?
}

/// A performer's own automatic posts for Backstage: their plan of my_gig and my_post slots, its queue, and approving
/// or skipping its drafts. Planning needs the social_posting entitlement; without it the API refuses with FORBIDDEN
/// (reason subscription_required).
public struct SocialAutopostsClient: Sendable {
    public static let selfKinds = ["my_gig", "my_post"]
    static let planFields = "id accountIds autoKinds paused timeZone slots { wday hour kind } queue { id body status scheduledAt linkUrl photo { cdnUrl } }"

    public let session: AudienceManagementSession
    public init(session: AudienceManagementSession) { self.session = session }

    public func autoposts(personID: String) async throws -> PersonAutoposts {
        struct Person: Decodable, Sendable { let socialPostingEntitled: Bool; let socialAutopostPlan: AutopostPlan? }
        struct People: Decodable, Sendable { let person: Person? }
        struct Response: Decodable, Sendable { let people: People }
        let response = try await session.graphQL("""
            query StaffPersonAutoposts($id: ID!) {
              people { person(id: $id) { socialPostingEntitled socialAutopostPlan { \(Self.planFields) } } }
            }
            """, variables: ["id": .string(personID)], as: Response.self)
        return PersonAutoposts(entitled: response.people.person?.socialPostingEntitled ?? false,
                               plan: response.people.person?.socialAutopostPlan)
    }

    /// A venue's own automatic posting (Velvet): the same plan of my_gig (the venue's next night) and my_post (its
    /// latest public post as the venue) slots, planned by the venue's managers.
    public func autoposts(venueID: String) async throws -> PersonAutoposts {
        struct Venue: Decodable, Sendable { let socialPostingEntitled: Bool; let socialAutopostPlan: AutopostPlan? }
        struct Venues: Decodable, Sendable { let venue: Venue? }
        struct Response: Decodable, Sendable { let venues: Venues }
        let response = try await session.graphQL("""
            query StaffVenueAutoposts($id: ID!) {
              venues { venue(id: $id) { socialPostingEntitled socialAutopostPlan { \(Self.planFields) } } }
            }
            """, variables: ["id": .string(venueID)], as: Response.self)
        return PersonAutoposts(entitled: response.venues.venue?.socialPostingEntitled ?? false,
                               plan: response.venues.venue?.socialAutopostPlan)
    }

    /// The plan of whichever listing `owner` names.
    public func autoposts(of owner: SocialAccountsClient.Owner) async throws -> PersonAutoposts {
        switch owner {
        case .person(let id): try await autoposts(personID: id)
        case .venue(let id): try await autoposts(venueID: id)
        }
    }

    /// Sets up or changes the person's plan. Arguments left nil keep their value.
    public func save(personID: String, accountIDs: [String]? = nil, slots: [AutopostSlot]? = nil,
                     autoKinds: [String]? = nil, paused: Bool? = nil, timeZone: String? = nil) async throws -> AutopostPlan {
        try await save(ownerID: personID, accountIDs: accountIDs, slots: slots, autoKinds: autoKinds, paused: paused,
                       timeZone: timeZone)
    }

    /// Sets up or changes a person's or venue's plan (`ownerID` is either). Arguments left nil keep their value.
    public func save(ownerID: String, accountIDs: [String]? = nil, slots: [AutopostSlot]? = nil,
                     autoKinds: [String]? = nil, paused: Bool? = nil, timeZone: String? = nil) async throws -> AutopostPlan {
        struct Payload: Decodable, Sendable { let plan: AutopostPlan }
        struct Response: Decodable, Sendable { let saveSocialAutopostPlan: Payload? }
        var input: [String: GraphQLValue] = ["ownerId": .string(ownerID)]
        if let accountIDs { input["accountIds"] = .array(accountIDs.map { .string($0) }) }
        if let slots {
            input["slots"] = .array(slots.map { .object(["wday": .int($0.wday), "hour": .int($0.hour), "kind": .string($0.kind)]) })
        }
        if let autoKinds { input["autoKinds"] = .array(autoKinds.map { .string($0) }) }
        if let paused { input["paused"] = .bool(paused) }
        if let timeZone { input["timeZone"] = .string(timeZone) }
        let response = try await session.graphQL("""
            mutation StaffSaveSocialAutopostPlan($input: SocialAutopostPlanSaveInput!) {
              saveSocialAutopostPlan(input: $input) { plan { \(Self.planFields) } }
            }
            """, variables: ["input": .object(input)], as: Response.self)
        guard let payload = response.saveSocialAutopostPlan else { throw AudienceKitError.decoding("The plan was missing") }
        return payload.plan
    }

    /// Writes the plan's posts for the next two days now, to see what it will post.
    public func runNow(planID: String) async throws -> AutopostPlan {
        struct Payload: Decodable, Sendable { let plan: AutopostPlan }
        struct Response: Decodable, Sendable { let runSocialAutopostPlan: Payload? }
        let response = try await session.graphQL("""
            mutation StaffRunSocialAutopostPlan($input: SocialAutopostPlanRunInput!) {
              runSocialAutopostPlan(input: $input) { plan { \(Self.planFields) } }
            }
            """, variables: ["input": .object(["id": .string(planID)])], as: Response.self)
        guard let payload = response.runSocialAutopostPlan else { throw AudienceKitError.decoding("The plan was missing") }
        return payload.plan
    }

    /// Stops the plan for good and cancels what it queued.
    public func delete(planID: String) async throws {
        struct Payload: Decodable, Sendable { let id: String }
        struct Response: Decodable, Sendable { let deleteSocialAutopostPlan: Payload? }
        _ = try await session.graphQL("""
            mutation StaffDeleteSocialAutopostPlan($input: SocialAutopostPlanDeleteInput!) {
              deleteSocialAutopostPlan(input: $input) { id }
            }
            """, variables: ["input": .object(["id": .string(planID)])], as: Response.self)
    }

    /// Approves a draft, optionally with new words: it goes out at its time.
    public func approve(_ post: AutopostQueuedPost, personID: String, body: String? = nil) async throws {
        try await approve(post, ownerID: personID, body: body)
    }

    /// Approves a draft of a person's or venue's plan (`ownerID` is either).
    public func approve(_ post: AutopostQueuedPost, ownerID: String, body: String? = nil) async throws {
        struct Payload: Decodable, Sendable { let post: Post }
        struct Post: Decodable, Sendable { let id: String }
        struct Response: Decodable, Sendable { let approveSocialPost: Payload? }
        var input: [String: GraphQLValue] = ["ownerId": .string(ownerID), "id": .string(post.id)]
        if let body, !body.isEmpty { input["body"] = .string(body) }
        _ = try await session.graphQL("""
            mutation StaffApproveSocialPost($input: SocialPostApproveInput!) { approveSocialPost(input: $input) { post { id } } }
            """, variables: ["input": .object(input)], as: Response.self)
    }

    /// Skips a queued post: it never goes out.
    public func skip(_ post: AutopostQueuedPost, personID: String) async throws {
        try await skip(post, ownerID: personID)
    }

    /// Skips a queued post of a person's or venue's plan (`ownerID` is either).
    public func skip(_ post: AutopostQueuedPost, ownerID: String) async throws {
        struct Response: Decodable, Sendable { let cancelSocialPost: GraphQLValue? }
        _ = try await session.graphQL("""
            mutation StaffCancelSocialPost($input: SocialPostCancelInput!) { cancelSocialPost(input: $input) { post { id } } }
            """, variables: ["input": .object(["ownerId": .string(ownerID), "id": .string(post.id)])], as: Response.self)
    }
}
