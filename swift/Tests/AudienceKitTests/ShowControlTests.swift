@testable import AudienceCore
import Foundation
import Testing
@testable import AudienceKit

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private let showAudienceID = "00000000-0000-4000-8000-000000000001"

private func showClient(_ stub: Stub) -> AudienceKitClient {
    let endpoint = URL(string: GraphQLEndpoint.consumer.path(audienceID: showAudienceID), relativeTo: stub.baseURL)!
        .absoluteURL
    let store = InMemoryCredentialStore(credential: Credential(token: "session-token", userId: "u-1",
                                                               audienceId: showAudienceID, role: "member",
                                                               endpoint: endpoint))
    let configuration = AudienceKitConfiguration(baseURL: stub.baseURL, host: "hotmess.admin.audiencekit.com",
                                                 audienceID: showAudienceID, facebookAppID: "100000000000001",
                                                 environment: .production)
    return AudienceKitClient(configuration: configuration, credentialStore: store, session: stub.session)
}

private let round = """
{"id":"t-1","statement":"RuPaul once fronted a punk band.","choices":[{"label":"Myth","count":1},{"label":"Legend","count":3}],
 "myChoice":"Legend","voting":true,"closesAt":"2026-10-22T05:01:30Z","answer":null,"roomCall":null,"reveal":null,
 "revealsAtEnd":true,"revealedAt":null,"message":{"id":"m-9"}}
"""

private let showJSON = """
{"data":{"venues":{"venue":{"id":"v-1",
  "people":{"runningOrder":{"nodes":[
    {"id":"pre","entryKind":"SEGMENT","activity":"TRIVIA","curtainCallMinutes":null,"estimatedMinutes":null,
     "projectedStartsAt":"2026-10-22T05:00:00Z","projectedEndsAt":null,"lateMinutes":null,"scenes":[]},
    {"id":"set","entryKind":"ACT","activity":null,"curtainCallMinutes":5,"estimatedMinutes":20,
     "projectedStartsAt":"2026-10-22T05:37:00Z","projectedEndsAt":"2026-10-22T05:57:00Z","lateMinutes":7,
     "scenes":[{"id":"sc-1","title":"Opener","lengthSeconds":180,"performer":{"id":"p-1","name":"Contessa","avatarUrl":null}},
               {"id":"sc-2","title":"Lip sync","lengthSeconds":null,"performer":null}]},
    {"id":"new","entryKind":"SOMETHING_NEW","activity":"KARAOKE_BATTLE","scenes":null}
  ]},
  "curtainReadiness":{"act":{"id":"set"},"verdict":"PENDING","counts":[{"area":"VENUE","ready":1,"total":1},
    {"area":"TALENT","ready":0,"total":2}]}},
  "trivia":{"current":\(round)}
}}}}
"""

@Suite struct ShowControlTests {
    @Test func readsTheShowWithScenesTimesReadinessAndTrivia() async throws {
        let stub = Stub { _ in .json(status: 200, body: showJSON) }
        let show = try #require(try await showClient(stub).show(venueID: "v-1"))

        #expect(show.entries.map(\.kind) == [.segment, .act, .unknown])
        #expect(show.entries.first?.runsTrivia == true)
        #expect(show.entries.last?.activity == .unknown && show.entries.last?.scenes == [])
        let set = try #require(show.entries.first { $0.id == "set" })
        #expect(set.curtainCallMinutes == 5 && set.estimatedMinutes == 20 && set.lateMinutes == 7)
        #expect(set.scenes.map(\.title) == ["Opener", "Lip sync"] && set.scenes.first?.performer?.name == "Contessa")
        #expect(set.projectedStartsAt == ISO8601DateFormatter().date(from: "2026-10-22T05:37:00Z"))
        #expect(show.curtain == CurtainReadiness(actID: "set", verdict: .pending,
                                                  counts: [ReadinessCount(area: .venue, ready: 1, total: 1),
                                                           ReadinessCount(area: .talent, ready: 0, total: 2)]))
        let trivia = try #require(show.trivia)
        #expect(trivia.question == "Myth or Legend?" && trivia.totalVotes == 4 && trivia.messageID == "m-9")
        #expect(trivia.revealsAtEnd && !trivia.isRevealed && trivia.myChoice == "Legend")
        #expect(trivia.share(of: trivia.choices[1]) == 0.75)
    }

    @Test func votesInATriviaRound() async throws {
        let stub = Stub { _ in .json(status: 200, body: #"{"data":{"voteTrivia":{"round":\#(round)}}}"#) }
        let voted = try await showClient(stub).voteTrivia(roundID: "t-1", choice: "Legend")

        let body = try #require(stub.requests.first).jsonBody()
        #expect(body["variables"] as? [String: String] == ["roundId": "t-1", "choice": "Legend"])
        #expect((body["query"] as? String)?.contains("voteTrivia(input:") == true)
        #expect(voted.myChoice == "Legend")
    }

    @Test func fallsBackToTheShowWithoutTeamsOnAnOlderAPI() async throws {
        let stub = Stub { request in
            let query = (try? request.jsonBody()["query"] as? String) ?? ""
            if query.contains("VenueShowTeams") {
                return .json(status: 200, body: #"{"errors":[{"message":"Field 'teams' doesn't exist on type 'TriviaRound'"}]}"#)
            }
            return .json(status: 200, body: showJSON)
        }
        let show = try #require(try await showClient(stub).show(venueID: "v-1"))
        #expect(show.trivia?.teams == false && show.teams.isEmpty && show.myTeam == nil && show.standings == nil)
        #expect(stub.requests.count == 2)
    }

    @Test func readsTeamTriviaAndLocksIn() async throws {
        let teamRound = """
        {"id":"t-2","statement":"Who released Believe in 1998?","choices":[{"label":"Cher","count":0},{"label":"Madonna","count":0}],
         "myChoice":null,"voting":true,"closesAt":null,"answer":null,"roomCall":null,"reveal":null,"revealsAtEnd":false,
         "revealedAt":null,"message":null,"teams":true,"myTeamAnswer":"Cher",
         "lockIns":[{"team":{"id":"a","name":"Quizteama Aguilera","memberCount":3,"mine":true},"locked":true,"correct":null,"answer":"Cher"},
                    {"team":{"id":"b","name":"Les Quizerables","memberCount":2,"mine":false},"locked":false,"correct":null,"answer":null}]}
        """
        let body = """
        {"data":{"venues":{"venue":{"id":"v-1","people":{"runningOrder":{"nodes":[]},"curtainReadiness":null},
          "trivia":{"current":\(teamRound),
            "teams":[{"id":"a","name":"Quizteama Aguilera","memberCount":3,"mine":true},{"id":"b","name":"Les Quizerables","memberCount":2,"mine":false}],
            "myTeam":{"id":"a","name":"Quizteama Aguilera","memberCount":3,"mine":true},
            "standings":{"rounds":["Round 1: Divas","Round 2: Fill in the blank"],"teams":[
              {"team":{"id":"b","name":"Les Quizerables"},"rank":1,"previousRank":2,"total":3,"roundScores":[1,2]},
              {"team":{"id":"a","name":"Quizteama Aguilera"},"rank":2,"previousRank":1,"total":2,"roundScores":[2,0]}]}}}}}}
        """
        let stub = Stub { request in
            let query = (try? request.jsonBody()["query"] as? String) ?? ""
            if query.contains("lockInTrivia") { return .json(status: 200, body: #"{"data":{"lockInTrivia":{"round":\#(teamRound)}}}"#) }
            return .json(status: 200, body: body)
        }
        let client = showClient(stub)
        let show = try #require(try await client.show(venueID: "v-1"))
        let round = try #require(show.trivia)
        #expect(round.teams && round.lockedInCount == 1 && round.myTeamAnswer == "Cher" && !round.isFillBlank)
        #expect(show.myTeam?.name == "Quizteama Aguilera" && show.teams.count == 2)
        let standings = try #require(show.standings)
        #expect(standings.teams.map(\.movement) == [1, -1] && standings.teams.first?.roundScores == [1, 2])

        let locked = try await client.lockInTrivia(roundID: "t-2", answer: "Cher")
        #expect(locked.myTeamAnswer == "Cher")
        let sent = try #require(stub.requests.last).jsonBody()
        #expect(sent["variables"] as? [String: String] == ["roundId": "t-2", "answer": "Cher"])
    }
}
