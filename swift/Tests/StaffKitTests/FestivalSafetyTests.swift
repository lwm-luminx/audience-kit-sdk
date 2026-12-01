import Foundation
import Testing
import AudienceKit
import StaffKitCore
@testable import StaffKitServices

private func festivalClient(_ stub: Stub, festival: Bool = true) -> SafetyResponderClient {
    SafetyResponderClient(session: AudienceManagementSession(baseURL: stub.baseURL, credentialStore: InMemoryCredentialStore(credential: makeCredential(audienceID: "audience", on: stub.baseURL)), session: stub.session),
                          festival: festival)
}

private let festivalAlertJSON = #"""
{"id":"s9","state":"ACKNOWLEDGED","place":null,"concerns":["FOLLOWING"],"description":null,"summary":"Dance Tent · Someone’s following them",
 "seen":true,"seenByMe":true,"acknowledgedByName":"Ash","acknowledgedByResponder":false,"acknowledgedAt":"2026-11-30T03:00:00Z",
 "escalatedAt":null,"remindedAt":null,"closedAt":null,"outcome":null,"staffNote":null,"supportSharedAt":null,"supportNote":null,
 "createdAt":"2026-11-30T02:59:00Z","venue":{"id":"v1","name":"Riverfront Park","locale":null},"event":{"id":"e1","name":"Spokane Pride Festival"},
 "messages":[],"stageZone":{"id":"z1","name":"Dance Tent"},"locationShared":true,
 "guestLocation":{"latitude":47.66,"longitude":-117.42,"accuracy":12,"sharedAt":"2026-11-30T03:01:00Z"},
 "arrivedAt":"2026-11-30T03:02:00Z","backupKinds":["MEDICAL","SECURITY"],"backupRequestedAt":"2026-11-30T03:03:00Z",
 "assignedToName":null,"assignedToMe":false}
"""#

@Test func aFestivalAlertDecodesWhereTheGuestIsAndItsStep() throws {
    let alert = try JSONDecoder().decode(StaffSafetyAlert.self, from: Data(festivalAlertJSON.utf8))
    #expect(alert.zoneTitle == "Dance Tent")
    #expect(alert.guestLocation?.accuracy == 12 && alert.locationShared == true)
    #expect(alert.step == .withThem)
    #expect(alert.backupTitle?.contains("Medical") == true && alert.backupTitle?.contains("Security") == true)
}

@Test func onlyAFestivalClientAsksForFestivalFields() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"{"data":{"responderSafetyAlerts":{"nodes":[\#(festivalAlertJSON)]}}}"#) }
    _ = try await festivalClient(stub).alerts()
    #expect((try #require(stub.requests.last).jsonBody()["query"] as? String)?.contains("guestLocation") == true)
    _ = try await festivalClient(stub, festival: false).alerts()
    #expect((try #require(stub.requests.last).jsonBody()["query"] as? String)?.contains("guestLocation") == false)
}

@Test func askingForBackupSendsItsKinds() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"{"data":{"requestSafetyAlertBackup":{"safetyAlert":\#(festivalAlertJSON)}}}"#) }
    let alert = try await festivalClient(stub).requestBackup(id: "s9", kinds: [.medical], note: "Fainted")
    #expect(alert.id == "s9")
    let body = try #require(stub.requests.last).jsonBody()
    let input = (body["variables"] as? [String: Any])?["input"] as? [String: Any]
    #expect(input?["kinds"] as? [String] == ["MEDICAL"] && input?["note"] as? String == "Fainted")
    #expect((body["query"] as? String)?.contains("SafetyAlertBackupRequestInput!") == true)
}

@Test func theRosterSaysWhoIsFree() throws {
    let json = #"[{"crewMember":{"id":"c1","userId":"u1","roles":["safety","safety_lead"],"title":null,"avatarUrl":null},"firstName":"Ash","status":"ON_CALL","postZone":null,"alert":{"id":"s9","summary":"Dance Tent"},"since":null},{"crewMember":{"id":"c2","userId":"u2","roles":["safety"],"title":null,"avatarUrl":null},"firstName":"Jo","status":"AVAILABLE","postZone":{"id":"z2","name":"Gate"},"alert":null,"since":null}]"#
    let roster = try JSONDecoder().decode([SafetyRosterEntry].self, from: Data(json.utf8))
    #expect(roster.map(\.statusLine) == ["On a call · Dance Tent", "Free · posted at Gate"])
    #expect(roster.map(\.isLead) == [true, false])
}
