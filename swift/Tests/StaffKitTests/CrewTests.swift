import Foundation
import Testing
import AudienceKit
import StaffKitCore
@testable import StaffKitServices

private func crewClient(_ stub: Stub) -> CrewClient {
    CrewClient(session: AudienceManagementSession(baseURL: stub.baseURL, credentialStore: InMemoryCredentialStore(credential: makeCredential(audienceID: "audience", on: stub.baseURL)), session: stub.session))
}

private let shiftJSON = #"""
{"id":"sh1","role":"volunteer","title":"Gate 3","startsAt":"2026-12-05T18:00:00Z","endsAt":"2026-12-05T22:00:00Z",
 "needed":2,"openSpots":1,"stageZone":{"id":"z1","name":"Main Stage"},"members":[{"id":"c1","name":"Val Volunteer","userId":"u1"}]}
"""#

private let crewEventJSON = #"""
{"id":"e1","name":"Spokane Pride Festival","startAt":"2026-12-05T17:00:00Z","endAt":"2026-12-07T17:00:00Z","venue":{"name":"Fairgrounds"},
 "myCrew":{"id":"c1","userId":"u1","status":"APPROVED","roles":["volunteer","safety"],"title":null,"idChecked":false,"checkedInAt":null,
   "passSecret":"a2tra2tra2tra2tra2tra2tra2tra2tra2tra2tra2s=","shifts":[\#(shiftJSON)]},
 "openCrewShifts":[\#(shiftJSON)]}
"""#

@Test func theCrewCodeMatchesTheAPIScheme() {
    // The API's CrewPass.code for this member and secret at Unix time 1_700_000_000.
    let date = Date(timeIntervalSince1970: 1_700_000_000)
    #if canImport(CryptoKit)
    #expect(CrewPass.code(memberID: "m-1", secret: "a2tra2tra2tra2tra2tra2tra2tra2tra2tra2tra2s=", at: date)
            == "HMV1.m-1.56666666.lc-iHGuLQgHp75IX")
    #expect(CrewPass.code(memberID: "m-1", secret: "not base64!", at: date) == nil)
    #endif
    #expect(CrewPass.secondsRemaining(at: date) == 10)
}

@Test func crewEventsDecodeWithTheirPlaceOnTheCrew() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"{"data":{"myCrewEvents":[\#(crewEventJSON)]}}"#) }
    let events = try await crewClient(stub).events()
    let event = try #require(events.first)
    let crew = try #require(event.myCrew)
    #expect(event.displayName == "Spokane Pride Festival" && event.venue?.name == "Fairgrounds")
    #expect(crew.approved && crew.scans && crew.answersSafety)
    #expect(crew.rolesLabel == "Volunteers, Safety")
    #expect(crew.shifts.first?.label == "Gate 3 · Main Stage")
    #expect(event.openCrewShifts?.first?.has(userID: "u1") == true)
    let body = try #require(stub.requests.last).jsonBody()
    #expect((body["query"] as? String ?? "").contains("openCrewShifts"))
}

@Test func signingUpSendsTheShiftAndDirection() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"{"data":{"signUpForCrewShift":{"shift":\#(shiftJSON)}}}"#) }
    let shift = try await crewClient(stub).signUp(shiftID: "sh1", on: false)
    #expect(shift?.openSpots == 1)
    let input = try #require(stub.requests.last).jsonBody()["variables"] as? [String: Any]
    let values = input?["input"] as? [String: Any]
    #expect(values?["shiftId"] as? String == "sh1" && values?["on"] as? Bool == false)
}

@Test func aScanSaysWhatToDoNext() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"""
        {"data":{"scanCrewCode":{"scan":{"result":"OK","firstScan":true,"idCheckNeeded":true,
          "member":{"id":"c2","name":"Sam Safety","avatarUrl":null,"roles":["bar"],"title":null,"idChecked":false}}}}}
        """#) }
    let scan = try #require(try await crewClient(stub).scan(code: "HMV1.c2.1.x", eventID: "e1"))
    #expect(scan.ok && scan.headline == "Check their ID" && scan.member?.name == "Sam Safety")
}

@Test func aJoinCodeComesOutOfALinkOrTypedText() {
    #expect(AudienceManagementSession.crewJoinCode(from: " abcd2345 ") == "ABCD2345")
    #expect(AudienceManagementSession.crewJoinCode(from: "https://backstage.audiencekit.com/crew/ABCD2345?x=1") == "ABCD2345")
    #expect(AudienceManagementSession.crewJoinCode(from: "no!") == nil)
}
