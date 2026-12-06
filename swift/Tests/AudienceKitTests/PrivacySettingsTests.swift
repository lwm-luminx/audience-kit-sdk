@testable import AudienceCore
import Foundation
import Testing
@testable import AudienceKit

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private let settingsAudienceID = "00000000-0000-4000-8000-000000000074"

private func settingsClient(_ stub: Stub) -> AudienceKitClient {
    let endpoint = URL(string: GraphQLEndpoint.consumer.path(audienceID: settingsAudienceID),
                       relativeTo: stub.baseURL)!.absoluteURL
    let store = InMemoryCredentialStore(credential: Credential(token: "session-token", userId: "u-1",
                                                               audienceId: settingsAudienceID, role: "member",
                                                               endpoint: endpoint))
    let configuration = AudienceKitConfiguration(baseURL: stub.baseURL, audienceID: settingsAudienceID)
    return AudienceKitClient(configuration: configuration, credentialStore: store, session: stub.session)
}

private extension RecordedRequest {
    var operationName: String? { (try? jsonBody())?["operationName"] as? String }
    var variables: [String: Any] { ((try? jsonBody())?["variables"] as? [String: Any]) ?? [:] }
}

private let settingsJSON = #"""
{"level":"ONLY_ME","showAtVenues":false,"rsvpVisibility":"ONLY_ME","nameDisplay":"FIRST_NAME","chatPhoto":false,"reviewedAt":null,"nudges":["REVIEW","SOMETHING_NEW","SHOW_AT_VENUES"]}
"""#

@Test func readsPrivacySettingsAndSkipsUnknownNudges() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"{"data":{"me":{"privacySettings":"# + settingsJSON + "}}}") }

    let settings = try await settingsClient(stub).privacySettings()

    #expect(settings.level == .onlyMe)
    #expect(!settings.showAtVenues && !settings.chatPhoto)
    #expect(settings.nudges == [.review, .showAtVenues])
    #expect(settings.nudge(in: [.showAtVenues, .rsvpFriends]) == .showAtVenues)
    #expect(settings.nudge(in: [.chatPhoto]) == nil)
}

@Test func anUnknownLevelReadsAsCustom() throws {
    let json = #"{"level":"SOMETHING_NEW","showAtVenues":true,"rsvpVisibility":"FRIENDS","nameDisplay":"FIRST_NAME","chatPhoto":false,"nudges":[]}"#
    let settings = try JSONDecoder().decode(PrivacySettings.self, from: Data(json.utf8))
    #expect(settings.level == .custom)
    #expect(settings.rsvpVisibility == .friends)
}

@Test func choosingALevelSendsOnlyTheLevel() async throws {
    let stub = Stub { _ in
        .json(status: 200, body: #"{"data":{"updatePrivacySettings":{"privacySettings":"# + settingsJSON + "}}}")
    }

    _ = try await settingsClient(stub).updatePrivacySettings(level: .friends)

    let request = try #require(stub.requests.first)
    #expect(request.operationName == "UpdatePrivacySettings")
    #expect(request.variables["level"] as? String == "FRIENDS")
    #expect(request.variables["showAtVenues"] is NSNull)
    #expect(request.variables["rsvpVisibility"] is NSNull)
}

@Test func acceptingANudgeTurnsOnOnlyWhatItOffers() async throws {
    let stub = Stub { _ in
        .json(status: 200, body: #"{"data":{"updatePrivacySettings":{"privacySettings":"# + settingsJSON + "}}}")
    }

    _ = try await settingsClient(stub).acceptPrivacyNudge(.rsvpFriends)

    let request = try #require(stub.requests.first)
    #expect(request.variables["rsvpVisibility"] as? String == "FRIENDS")
    #expect(request.variables["level"] is NSNull)
    #expect(request.variables["showAtVenues"] is NSNull)
}

@Test func dismissingANudgeSendsIt() async throws {
    let stub = Stub { _ in
        .json(status: 200, body: #"{"data":{"dismissPrivacyNudge":{"privacySettings":"# + settingsJSON + "}}}")
    }

    let settings = try await settingsClient(stub).dismissPrivacyNudge(.showAtVenues)

    #expect(settings.level == .onlyMe)
    #expect(stub.requests.first?.operationName == "DismissPrivacyNudge")
    #expect(stub.requests.first?.variables["nudge"] as? String == "SHOW_AT_VENUES")
}

@Test func anOlderAPIWithoutSettingsThrows() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"{"data":{"me":null}}"#) }
    await #expect(throws: PrivacySettingsUnavailable.self) { try await settingsClient(stub).privacySettings() }
}

@Test func privacySettingsCopyNamesEveryLevelAndNudge() {
    for level in PrivacyLevel.allCases {
        #expect(!PrivacySettingsCopy.levelLabel(level).isEmpty)
        #expect(!PrivacySettingsCopy.levelDetail(level).isEmpty)
    }
    for nudge in PrivacyNudge.allCases {
        #expect(!PrivacySettingsCopy.nudgeBody(nudge, appName: "Hot Mess").isEmpty)
        // A nudge never reports what other people are doing.
        #expect(!PrivacySettingsCopy.nudgeBody(nudge, appName: "Hot Mess").contains(where: \.isNumber))
    }
    #expect(PrivacySettingsCopy.nameLabel(.firstName, example: "Aurora B.") == "Aurora")
}
