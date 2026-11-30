import Foundation
import Testing
import AudienceCore
import AudienceKit
import StaffKitCore
import StaffKitServices

private func client(_ stub: Stub) -> VenueManagementClient {
    VenueManagementClient(session: AudienceManagementSession(baseURL: stub.baseURL, credentialStore: InMemoryCredentialStore(credential: makeCredential(audienceID: "audience", on: stub.baseURL)), session: stub.session))
}

private let openJSON = #"{"id":"d-1","prize":"A bottle of bubbly","claimNote":"Show this at the bar","#
    + #""drawsAt":"2026-11-30T07:30:00Z","state":"OPEN","entryCount":24,"winnerName":null,"#
    + #""enterUrl":"https://hotmess.social/venues/v-1/drawing","entered":false,"won":false,"drawnAt":null}"#

private let drawnJSON = #"{"id":"d-1","prize":"A bottle of bubbly","claimNote":null,"drawsAt":null,"state":"DRAWN","#
    + #""entryCount":24,"winnerName":"Jamie R.","enterUrl":"https://hotmess.social/venues/v-1/drawing","#
    + #""entered":false,"won":false,"drawnAt":"2026-11-30T07:31:00Z"}"#

@Test func aRoomDrawingTakesOverTheGamesScreen() async throws {
    let stub = Stub { request in
        let query = (try? request.jsonBody()["query"] as? String) ?? ""
        if query.contains("drawing") { return .json(status: 200, body: #"{"data":{"venues":{"venue":{"drawing":{"showing":\#(openJSON)}}}}}"#) }
        if query.contains("liveActivity") { return .json(status: 200, body: #"{"data":{"venues":{"venue":{"liveActivity":{"kind":"BINGO","song":null}}}}}"#) }
        return .json(status: 200, body: #"{"data":{"venues":{"venue":{}}}}"#)
    }
    let games = try await client(stub).venueGames(venueID: "venue")
    let drawing = try #require(games.drawing)
    #expect(games.showing == .drawing(drawing))
    #expect(drawing.isOpen && drawing.entriesLabel == "24 entries" && drawing.enterURL?.hasSuffix("/drawing") == true)

    let now = try #require(ISO8601.date(from: "2026-11-30T07:17:55Z"))
    #expect(drawing.countdownLabel(at: now) == "12:05")
    #expect(drawing.countdownLabel(at: now.addingTimeInterval(3600)) == "Drawing soon")
    #expect(drawing.claimLabel == "Show this at the bar")

    let closed = RoomDrawing(id: "d-0", prize: "Drinks", state: RoomDrawing.closed)
    #expect(VenueGames(drawing: closed).showing == .nothing)
}

@Test func roomDrawingStaffMutationsSendTheDrawing() async throws {
    let stub = Stub { request in
        let query = (try? request.jsonBody()["query"] as? String) ?? ""
        let name = ["openRoomDrawing", "drawRoomDrawing", "closeRoomDrawing"].first { query.contains($0) } ?? ""
        return .json(status: 200, body: #"{"data":{"\#(name)":{"drawing":\#(name == "openRoomDrawing" ? openJSON : drawnJSON)}}}"#)
    }
    let venues = client(stub)
    let at = try #require(ISO8601.date(from: "2026-11-30T07:30:00Z"))
    let opened = try await venues.openRoomDrawing(venueID: "v-1", prize: "A bottle of bubbly", claimNote: "", drawsAt: at)
    let variables = try #require(stub.requests.last).jsonBody()["variables"] as? [String: Any] ?? [:]
    #expect(variables["drawsAt"] as? String == "2026-11-30T07:30:00Z" && variables["claimNote"] is NSNull)
    #expect(opened.drawDate == at)

    let drawn = try await venues.drawRoomDrawing(id: "d-1")
    #expect(drawn.isDrawn && drawn.winnerName == "Jamie R." && drawn.claimLabel.hasPrefix("Show your phone"))
    _ = try await venues.closeRoomDrawing(id: "d-1")
    #expect(stub.requests.count == 3)
}

@Test func theSyntheticDrawingCountsUpAndHasAWinner() throws {
    let started = Date(timeIntervalSince1970: 1_000_000)
    let open = try #require(SyntheticActivity.games("drawing", now: started.addingTimeInterval(60), started: started))
    guard case .drawing(let drawing) = open.showing else { Issue.record("expected a drawing"); return }
    #expect(drawing.entryCount == 47 && drawing.countdownLabel(at: started.addingTimeInterval(60)) == "14:00")
    let won = try #require(SyntheticActivity.games("drawing_winner", started: started))
    #expect(won.drawing?.winnerName == "Jamie R.")
}
