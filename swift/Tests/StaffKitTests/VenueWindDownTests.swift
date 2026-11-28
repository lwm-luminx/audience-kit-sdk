import Foundation
import Testing
import AudienceKit
import StaffKitCore
import StaffKitServices

private func windDownClient(_ handler: @escaping @Sendable (String) -> String) -> (VenueManagementClient, Stub) {
    let stub = Stub { request in
        .json(status: 200, body: handler(String(data: request.body ?? Data(), encoding: .utf8) ?? ""))
    }
    let client = VenueManagementClient(session: AudienceManagementSession(baseURL: stub.baseURL, credentialStore: InMemoryCredentialStore(credential: makeCredential(audienceID: "audience", on: stub.baseURL)), session: stub.session))
    return (client, stub)
}

@Test func tonightsWindDownReadsAndSwitchesOnByItself() async throws {
    let (client, _) = windDownClient { _ in
        #"{"data":{"venues":{"venue":{"screenWindDown":{"active":false,"manual":false,"startsAt":"2026-11-29T04:45:00Z","endsAt":"2026-11-29T13:00:00Z","eventId":"e1","headline":"Thanks for coming out","message":null,"lines":["Last call at the bar"]}}}}}"#
    }
    let windDown = try #require(try await client.screenWindDown(venueID: "venue"))
    #expect(windDown.headline == "Thanks for coming out")
    #expect(windDown.lines == ["Last call at the bar"])
    #expect(!windDown.showing(at: windDown.startsAt.addingTimeInterval(-60)))
    #expect(windDown.showing(at: windDown.startsAt.addingTimeInterval(60)))
    #expect(!windDown.showing(at: windDown.endsAt))
}

@Test func anOlderServerHasNoWindDown() async throws {
    let (client, _) = windDownClient { _ in #"{"errors":[{"message":"Field 'screenWindDown' doesn't exist on type 'Venue'"}]}"# }
    #expect(try await client.screenWindDown(venueID: "venue") == nil)
}

@Test func savingAWindDownSendsOnlyTheChangedFieldsAndNullToInherit() async throws {
    let (client, stub) = windDownClient { _ in
        #"{"data":{"saveWindDown":{"settings":{"venueId":"venue","eventId":"e1","headline":"Night, loves","message":null,"lines":null,"minutesBeforeEnd":null,"off":null,"inherited":{"headline":"Thanks for coming out","message":null,"lines":[],"minutesBeforeEnd":15,"off":false},"effective":{"headline":"Night, loves","message":null,"lines":[],"minutesBeforeEnd":15,"off":false}}}}}"#
    }
    let saved = try await client.saveWindDown(eventID: "e1", WindDownChange(headline: .set("Night, loves"), lines: .inherit))
    #expect(saved.effective.headline == "Night, loves")
    #expect(saved.inherited.minutesBeforeEnd == 15)
    let sent = try #require(stub.requests.last).jsonBody()
    let input = try #require((sent["variables"] as? [String: Any])?["input"] as? [String: Any])
    #expect(input["eventId"] as? String == "e1")
    #expect(input["headline"] as? String == "Night, loves")
    #expect(input["lines"] is NSNull)
    #expect(input["message"] == nil)
}
