import AudienceCore
import Foundation

// Show control (the API's doc/SHOW_CONTROL.md): the parts of a venue's show its guests see. Entries are acts,
// intermissions or segments (a generic time block, e.g. "Photos with cast"); a segment or intermission can run an
// activity in the venue's chat, such as group trivia. An act is a set of scenes (one per number), and the running order
// projects when each entry is on, moved out when the show runs late. An act can have a curtain call; guests see only how
// many are ready, never who.
//
// It's fetched apart from ``AudienceSession/lineup(venueID:)`` so an API without show control (older than its
// 2026-10-22 release) only fails this call: apps show the lineup as before and leave these parts out.

/// One number in an act: drag sets are an act of several performances, each maybe by one of its performers.
public struct ShowScene: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    /// The number, e.g. a song name.
    public let title: String?
    /// Who performs it, if one of the set (and shown to the viewer).
    public let performer: LineupEntry.Person?
    /// How long it runs, if known.
    public let lengthSeconds: Int?

    public init(id: String, title: String? = nil, performer: LineupEntry.Person? = nil, lengthSeconds: Int? = nil) {
        self.id = id
        self.title = title
        self.performer = performer
        self.lengthSeconds = lengthSeconds
    }
}

/// What show control knows about one lineup entry: its kind, its activity, its scenes and its projected times. Match it
/// to a ``LineupEntry`` by ``id``.
public struct ShowEntry: Decodable, Sendable, Hashable, Identifiable {
    /// An act, an intermission, or a segment (a generic time block with a title).
    public enum Kind: String, Codable, Sendable, Hashable {
        case act = "ACT", intermission = "INTERMISSION", segment = "SEGMENT", unknown

        public init(from decoder: any Decoder) throws {
            self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }

    /// What runs in the venue's chat while a segment or intermission is on.
    public enum Activity: String, Codable, Sendable, Hashable {
        case trivia = "TRIVIA", prompts = "PROMPTS", unknown

        public init(from decoder: any Decoder) throws {
            self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }

    public let id: String
    public let kind: Kind
    /// Nil for nothing.
    public let activity: Activity?
    /// An act the curtain rises on: places is called this many minutes before it.
    public let curtainCallMinutes: Int?
    /// How long it's expected to run, if anything says.
    public let estimatedMinutes: Int?
    /// When it's expected on: when it went on, its hard time, else moved out behind what ran late.
    public let projectedStartsAt: Date?
    /// When it's expected off.
    public let projectedEndsAt: Date?
    /// How many minutes after its set time it's projected to start (negative: early); nil without a set time.
    public let lateMinutes: Int?
    /// An act's numbers, in order.
    public let scenes: [ShowScene]

    public init(id: String, kind: Kind = .act, activity: Activity? = nil, curtainCallMinutes: Int? = nil,
                estimatedMinutes: Int? = nil, projectedStartsAt: Date? = nil, projectedEndsAt: Date? = nil,
                lateMinutes: Int? = nil, scenes: [ShowScene] = []) {
        self.id = id
        self.kind = kind
        self.activity = activity
        self.curtainCallMinutes = curtainCallMinutes
        self.estimatedMinutes = estimatedMinutes
        self.projectedStartsAt = projectedStartsAt
        self.projectedEndsAt = projectedEndsAt
        self.lateMinutes = lateMinutes
        self.scenes = scenes
    }

    private enum CodingKeys: String, CodingKey {
        case id, activity, curtainCallMinutes, estimatedMinutes, projectedStartsAt, projectedEndsAt, lateMinutes, scenes
        case kind = "entryKind"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        kind = try container.decodeIfPresent(Kind.self, forKey: .kind) ?? .act
        activity = try container.decodeIfPresent(Activity.self, forKey: .activity)
        curtainCallMinutes = try container.decodeIfPresent(Int.self, forKey: .curtainCallMinutes)
        estimatedMinutes = try container.decodeIfPresent(Int.self, forKey: .estimatedMinutes)
        projectedStartsAt = try container.decodeIfPresent(Date.self, forKey: .projectedStartsAt)
        projectedEndsAt = try container.decodeIfPresent(Date.self, forKey: .projectedEndsAt)
        lateMinutes = try container.decodeIfPresent(Int.self, forKey: .lateMinutes)
        scenes = try container.decodeIfPresent([ShowScene].self, forKey: .scenes) ?? []
    }

    /// Whether trivia runs in the chat while it's on.
    public var runsTrivia: Bool { activity == .trivia }
}

/// How a curtain call's go/no-go stands.
public enum GoNoGoVerdict: String, Codable, Sendable, Hashable {
    case go = "GO", noGo = "NO_GO", pending = "PENDING", unknown

    public init(from decoder: any Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }
}

/// How many of one area (the venue, the talent, the support staff) are ready for a curtain call. Counts only.
public struct ReadinessCount: Codable, Sendable, Hashable {
    /// Who the count is about.
    public enum Area: String, Codable, Sendable, Hashable {
        case venue = "VENUE", talent = "TALENT", staff = "STAFF", unknown

        public init(from decoder: any Decoder) throws {
            self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }

    public let area: Area
    public let ready: Int
    public let total: Int

    public init(area: Area, ready: Int, total: Int) {
        self.area = area
        self.ready = ready
        self.total = total
    }
}

/// Tonight's next curtain call, as guests see it: which act it's for and how many are ready, by area.
public struct CurtainReadiness: Decodable, Sendable, Hashable {
    private struct Ref: Decodable, Sendable, Hashable { var id: String }

    /// The act the curtain rises on.
    public let actID: String
    public let verdict: GoNoGoVerdict
    public let counts: [ReadinessCount]

    public init(actID: String, verdict: GoNoGoVerdict, counts: [ReadinessCount]) {
        self.actID = actID
        self.verdict = verdict
        self.counts = counts
    }

    private enum CodingKeys: String, CodingKey { case act, verdict, counts }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        actID = try container.decode(Ref.self, forKey: .act).id
        verdict = try container.decodeIfPresent(GoNoGoVerdict.self, forKey: .verdict) ?? .unknown
        counts = try container.decodeIfPresent([ReadinessCount].self, forKey: .counts) ?? []
    }
}

/// One round of a venue's group trivia (Myth or Legend so far), posted as a card in its chat. The whole room talks it
/// over and votes together: there are only counts, never names, scores or winners. Once revealed it carries the answer
/// and the room's call; a segment can hold every answer until it ends (``revealsAtEnd``).
public struct TriviaRound: Decodable, Sendable, Hashable, Identifiable {
    /// A choice and how many picked it.
    public struct Choice: Codable, Sendable, Hashable, Identifiable {
        public let label: String
        public let count: Int
        public var id: String { label }

        public init(label: String, count: Int) {
            self.label = label
            self.count = count
        }
    }

    private struct Ref: Decodable, Sendable, Hashable { var id: String }

    public let id: String
    /// The statement to call, e.g. "RuPaul once fronted a punk band."
    public let statement: String
    public let choices: [Choice]
    /// The signed-in user's vote, if any.
    public let myChoice: String?
    /// Whether votes are taken now (they can change their vote until it closes).
    public let voting: Bool
    public let closesAt: Date?
    /// The right choice, once revealed.
    public let answer: String?
    /// The choice the room picked most, once revealed; nil when the room was split.
    public let roomCall: String?
    /// The story behind the answer, once revealed.
    public let reveal: String?
    /// Whether its answer waits for the end of the segment.
    public let revealsAtEnd: Bool
    public let revealedAt: Date?
    /// Its card in the venue's chat.
    public let messageID: String?
    /// Whether teams play it: each team locks in one answer (``AudienceSession/lockInTrivia(roundID:answer:)``) and
    /// scores a point if right. Choice counts stay at zero until it's revealed.
    public let teams: Bool
    /// A team round: every team tonight, whether it has locked in and, once revealed, whether it was right.
    public let lockIns: [TriviaLockIn]
    /// A team round: what the signed-in user's team locked in, if it has.
    public let myTeamAnswer: String?

    public init(id: String, statement: String, choices: [Choice], myChoice: String? = nil, voting: Bool = true,
                closesAt: Date? = nil, answer: String? = nil, roomCall: String? = nil, reveal: String? = nil,
                revealsAtEnd: Bool = false, revealedAt: Date? = nil, messageID: String? = nil, teams: Bool = false,
                lockIns: [TriviaLockIn] = [], myTeamAnswer: String? = nil) {
        self.id = id
        self.statement = statement
        self.choices = choices
        self.myChoice = myChoice
        self.voting = voting
        self.closesAt = closesAt
        self.answer = answer
        self.roomCall = roomCall
        self.reveal = reveal
        self.revealsAtEnd = revealsAtEnd
        self.revealedAt = revealedAt
        self.messageID = messageID
        self.teams = teams
        self.lockIns = lockIns
        self.myTeamAnswer = myTeamAnswer
    }

    private enum CodingKeys: String, CodingKey {
        case id, statement, choices, myChoice, voting, closesAt, answer, roomCall, reveal, revealsAtEnd, revealedAt
        case message, teams, lockIns, myTeamAnswer
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        statement = try container.decode(String.self, forKey: .statement)
        choices = try container.decodeIfPresent([Choice].self, forKey: .choices) ?? []
        myChoice = try container.decodeIfPresent(String.self, forKey: .myChoice)
        voting = try container.decodeIfPresent(Bool.self, forKey: .voting) ?? false
        closesAt = try container.decodeIfPresent(Date.self, forKey: .closesAt)
        answer = try container.decodeIfPresent(String.self, forKey: .answer)
        roomCall = try container.decodeIfPresent(String.self, forKey: .roomCall)
        reveal = try container.decodeIfPresent(String.self, forKey: .reveal)
        revealsAtEnd = try container.decodeIfPresent(Bool.self, forKey: .revealsAtEnd) ?? false
        revealedAt = try container.decodeIfPresent(Date.self, forKey: .revealedAt)
        messageID = try container.decodeIfPresent(Ref.self, forKey: .message)?.id
        teams = try container.decodeIfPresent(Bool.self, forKey: .teams) ?? false
        lockIns = try container.decodeIfPresent([TriviaLockIn].self, forKey: .lockIns) ?? []
        myTeamAnswer = try container.decodeIfPresent(String.self, forKey: .myTeamAnswer)
    }

    /// Whether it's fill in the blank: no choices, the team writes its answer.
    public var isFillBlank: Bool { choices.isEmpty }

    /// A team round: how many teams have locked in.
    public var lockedInCount: Int { lockIns.filter(\.locked).count }

    /// The question to show above the statement: "Myth or Legend?"
    public var question: String {
        choices.map(\.label).joined(separator: " or ") + "?"
    }

    /// Whether the answer is out.
    public var isRevealed: Bool { revealedAt != nil || answer != nil }

    /// Votes cast so far.
    public var totalVotes: Int { choices.reduce(0) { $0 + $1.count } }

    /// A choice's share of the votes, from 0 to 1.
    public func share(of choice: Choice) -> Double {
        totalVotes == 0 ? 0 : Double(choice.count) / Double(totalVotes)
    }
}

/// A team playing trivia at a venue tonight. Only its name is shown to the room; who is on it never is.
public struct TriviaTeam: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    /// How many are on it (never who).
    public let memberCount: Int
    /// Whether the signed-in user is on it.
    public let mine: Bool

    public init(id: String, name: String, memberCount: Int = 0, mine: Bool = false) {
        self.id = id
        self.name = name
        self.memberCount = memberCount
        self.mine = mine
    }

    private enum CodingKeys: String, CodingKey { case id, name, memberCount, mine }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        memberCount = try container.decodeIfPresent(Int.self, forKey: .memberCount) ?? 0
        mine = try container.decodeIfPresent(Bool.self, forKey: .mine) ?? false
    }
}

/// Where a team stands on a team trivia round. Its answer shows to its own members, and to everyone once revealed.
public struct TriviaLockIn: Decodable, Sendable, Hashable, Identifiable {
    public let team: TriviaTeam
    public let locked: Bool
    /// Whether it was right; nil until revealed.
    public let correct: Bool?
    public let answer: String?
    public var id: String { team.id }

    public init(team: TriviaTeam, locked: Bool, correct: Bool? = nil, answer: String? = nil) {
        self.team = team
        self.locked = locked
        self.correct = correct
        self.answer = answer
    }
}

/// Tonight's team trivia standings at a venue: points per round and in all, by rank. Team names only.
public struct TriviaStandings: Decodable, Sendable, Hashable {
    /// A team's row.
    public struct Row: Decodable, Sendable, Hashable, Identifiable {
        public let team: TriviaTeam
        /// From 1; tied teams share one.
        public let rank: Int
        /// Its rank before the latest round; nil after the first.
        public let previousRank: Int?
        public let total: Int
        /// Points per round, in ``TriviaStandings/rounds`` order.
        public let roundScores: [Int]
        public var id: String { team.id }

        public init(team: TriviaTeam, rank: Int, previousRank: Int? = nil, total: Int, roundScores: [Int] = []) {
            self.team = team
            self.rank = rank
            self.previousRank = previousRank
            self.total = total
            self.roundScores = roundScores
        }

        /// Places gained since the last round (negative when it slipped); 0 with no last round.
        public var movement: Int { previousRank.map { $0 - rank } ?? 0 }
    }

    /// The rounds so far, in order: "Round 1: Divas", or each trivia segment's title.
    public let rounds: [String]
    public let teams: [Row]

    public init(rounds: [String], teams: [Row]) {
        self.rounds = rounds
        self.teams = teams
    }
}

/// A venue's show tonight, as guests see it: what ``ShowEntry`` knows about each lineup entry, the next curtain call's
/// readiness counts, and the latest trivia round.
public struct VenueShow: Sendable, Hashable {
    public let venueID: String
    /// In running order, like ``VenueLineup/entries``.
    public let entries: [ShowEntry]
    /// The next curtain call, while one is coming.
    public let curtain: CurtainReadiness?
    /// Tonight's latest trivia round: open, or the last revealed.
    public let trivia: TriviaRound?
    /// Tonight's trivia teams, oldest first (empty on an API without team trivia).
    public let teams: [TriviaTeam]
    /// The signed-in user's team tonight, if any.
    public let myTeam: TriviaTeam?
    /// Tonight's team standings; nil with no teams.
    public let standings: TriviaStandings?

    public init(venueID: String, entries: [ShowEntry] = [], curtain: CurtainReadiness? = nil, trivia: TriviaRound? = nil,
                teams: [TriviaTeam] = [], myTeam: TriviaTeam? = nil, standings: TriviaStandings? = nil) {
        self.venueID = venueID
        self.entries = entries
        self.curtain = curtain
        self.trivia = trivia
        self.teams = teams
        self.myTeam = myTeam
        self.standings = standings
    }

    /// What show control knows about a lineup entry.
    public func entry(for lineupEntry: LineupEntry) -> ShowEntry? { entries.first { $0.id == lineupEntry.id } }

    /// The entry running trivia now, if any.
    public func triviaEntry(in lineup: VenueLineup) -> ShowEntry? {
        let onNow = Set(lineup.entries.filter { $0.state == .on }.map(\.id))
        return entries.last { $0.runsTrivia && onNow.contains($0.id) }
    }
}

// MARK: - Operations

extension Queries {
    static let showEntryFields = """
    id entryKind activity curtainCallMinutes estimatedMinutes projectedStartsAt projectedEndsAt lateMinutes
    scenes { id title lengthSeconds performer { id name avatarUrl } }
    """
    static let triviaRoundFields = """
    id statement choices { label count } myChoice voting closesAt answer roomCall reveal revealsAtEnd revealedAt
    message { id }
    """

    static let triviaTeamFields = "id name memberCount mine"
    static let teamTriviaRoundFields = """
    \(triviaRoundFields) teams myTeamAnswer lockIns { team { \(triviaTeamFields) } locked correct answer }
    """
    static let triviaStandingsFields = """
    rounds teams { team { \(triviaTeamFields) } rank previousRank total roundScores }
    """

    /// The show with team trivia; an API from before it refuses this, and ``venueShow`` is asked instead.
    static let venueShowTeams = """
    query VenueShowTeams($id: ID!) {
      venues {
        venue(id: $id) {
          id
          people {
            runningOrder { nodes { \(showEntryFields) } }
            curtainReadiness { act { id } verdict counts { area ready total } }
          }
          trivia {
            current { \(teamTriviaRoundFields) }
            teams { \(triviaTeamFields) }
            myTeam { \(triviaTeamFields) }
            standings { \(triviaStandingsFields) }
          }
        }
      }
    }
    """

    static let createTriviaTeam = """
    mutation CreateTriviaTeam($venueId: ID!, $name: String!) {
      createTriviaTeam(input: { venueId: $venueId, name: $name }) { team { \(triviaTeamFields) } }
    }
    """

    static let joinTriviaTeam = """
    mutation JoinTriviaTeam($teamId: ID!) {
      joinTriviaTeam(input: { teamId: $teamId }) { team { \(triviaTeamFields) } }
    }
    """

    static let leaveTriviaTeam = """
    mutation LeaveTriviaTeam($venueId: ID!) {
      leaveTriviaTeam(input: { venueId: $venueId }) { venue { id } }
    }
    """

    static let lockInTrivia = """
    mutation LockInTrivia($roundId: ID!, $answer: String!) {
      lockInTrivia(input: { roundId: $roundId, answer: $answer }) { round { \(teamTriviaRoundFields) } }
    }
    """

    static let venueShow = """
    query VenueShow($id: ID!) {
      venues {
        venue(id: $id) {
          id
          people {
            runningOrder { nodes { \(showEntryFields) } }
            curtainReadiness { act { id } verdict counts { area ready total } }
          }
          trivia { current { \(triviaRoundFields) } }
        }
      }
    }
    """

    static let voteTrivia = """
    mutation VoteTrivia($roundId: ID!, $choice: String!) {
      voteTrivia(input: { roundId: $roundId, choice: $choice }) { round { \(triviaRoundFields) } }
    }
    """
}

struct VenueShowResponse: Decodable, Sendable {
    struct Venue: Decodable, Sendable {
        struct People: Decodable, Sendable {
            var runningOrder: Nodes<ShowEntry>
            var curtainReadiness: CurtainReadiness?
        }
        struct Trivia: Decodable, Sendable {
            var current: TriviaRound?
            var teams: [TriviaTeam]?
            var myTeam: TriviaTeam?
            var standings: TriviaStandings?
        }
        var id: String
        var people: People
        var trivia: Trivia?
    }
    struct Venues: Decodable, Sendable { var venue: Venue? }
    var venues: Venues

    var show: VenueShow? {
        venues.venue.map { venue in
            VenueShow(venueID: venue.id, entries: venue.people.runningOrder.nodes,
                      curtain: venue.people.curtainReadiness, trivia: venue.trivia?.current,
                      teams: venue.trivia?.teams ?? [], myTeam: venue.trivia?.myTeam,
                      standings: venue.trivia?.standings)
        }
    }
}

struct VoteTriviaResponse: Decodable, Sendable {
    struct Payload: Decodable, Sendable { var round: TriviaRound }
    var voteTrivia: Payload
}

struct TriviaTeamPayload: Decodable, Sendable { var team: TriviaTeam }
struct CreateTriviaTeamResponse: Decodable, Sendable { var createTriviaTeam: TriviaTeamPayload }
struct JoinTriviaTeamResponse: Decodable, Sendable { var joinTriviaTeam: TriviaTeamPayload }
struct LeaveTriviaTeamResponse: Decodable, Sendable {
    struct Venue: Decodable, Sendable { var id: String }
    struct Payload: Decodable, Sendable { var venue: Venue }
    var leaveTriviaTeam: Payload
}
struct LockInTriviaResponse: Decodable, Sendable {
    struct Payload: Decodable, Sendable { var round: TriviaRound }
    var lockInTrivia: Payload
}

extension AudienceSession {
    /// A venue's show tonight: segments and activities, scenes, projected times, the next curtain call's readiness
    /// counts and the latest trivia round. `nil` when the venue doesn't exist; throws on an API without show control,
    /// so show the lineup without these parts then.
    public func show(venueID: String) async throws -> VenueShow? {
        if let show = try? await graphQL(Queries.venueShowTeams, variables: ["id": .string(venueID)],
                                         operationName: "VenueShowTeams", as: VenueShowResponse.self) {
            return show.show
        }
        return try await graphQL(Queries.venueShow, variables: ["id": .string(venueID)], operationName: "VenueShow",
                          as: VenueShowResponse.self).show
    }

    /// Votes in a trivia round, or changes the vote, while it's open. They must be at the venue; otherwise this throws
    /// with the server's reason. Returns the round with its new counts.
    @discardableResult
    public func voteTrivia(roundID: String, choice: String) async throws -> TriviaRound {
        try await graphQL(Queries.voteTrivia, variables: ["roundId": .string(roundID), "choice": .string(choice)],
                          operationName: "VoteTrivia", as: VoteTriviaResponse.self).voteTrivia.round
    }

    /// Starts a trivia team for tonight at the venue with the signed-in user on it (leaving any other team). Its name
    /// shows on the venue's screens; who is on it never does. They must be at the venue; throws the server's reason
    /// otherwise, or for a name that's taken tonight or breaks the community rules.
    @discardableResult
    public func createTriviaTeam(venueID: String, name: String) async throws -> TriviaTeam {
        try await graphQL(Queries.createTriviaTeam, variables: ["venueId": .string(venueID), "name": .string(name)],
                          operationName: "CreateTriviaTeam", as: CreateTriviaTeamResponse.self).createTriviaTeam.team
    }

    /// Joins one of tonight's trivia teams (leaving any other).
    @discardableResult
    public func joinTriviaTeam(teamID: String) async throws -> TriviaTeam {
        try await graphQL(Queries.joinTriviaTeam, variables: ["teamId": .string(teamID)],
                          operationName: "JoinTriviaTeam", as: JoinTriviaTeamResponse.self).joinTriviaTeam.team
    }

    /// Leaves their trivia team tonight.
    public func leaveTriviaTeam(venueID: String) async throws {
        _ = try await graphQL(Queries.leaveTriviaTeam, variables: ["venueId": .string(venueID)],
                              operationName: "LeaveTriviaTeam", as: LeaveTriviaTeamResponse.self)
    }

    /// Locks in their team's answer to a team round: a choice, or the team's words for fill in the blank. One answer
    /// per team, final once locked. Returns the round with where each team stands.
    @discardableResult
    public func lockInTrivia(roundID: String, answer: String) async throws -> TriviaRound {
        try await graphQL(Queries.lockInTrivia, variables: ["roundId": .string(roundID), "answer": .string(answer)],
                          operationName: "LockInTrivia", as: LockInTriviaResponse.self).lockInTrivia.round
    }
}
