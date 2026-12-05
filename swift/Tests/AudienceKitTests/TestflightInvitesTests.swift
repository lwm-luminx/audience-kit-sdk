import AudienceCore
import Foundation
import Testing

@Test func testflightAppsDecodeWithInvitableGroups() throws {
    let json = """
        {"me":{"testflightApps":[{"id":"6821187977","name":"Focus by AudienceKit","bundleId":"com.audiencekit.Focus",
         "groups":[{"id":"g-ext","name":"Focus Testers","isInternal":false,"invitable":true,
                    "publicLink":"https://testflight.apple.com/join/abc"},
                   {"id":"g-int","name":"Focus Internal","isInternal":true,"invitable":false,"publicLink":null}]}]}}
        """
    let apps = try JSONDecoder().decode(TestflightInvites.AppsResponse.self, from: Data(json.utf8)).apps
    #expect(apps.map(\.bundleId) == ["com.audiencekit.Focus"])
    #expect(apps.first?.invitableGroups.map(\.id) == ["g-ext"])
}

@Test func testflightAppsForNonAdminsAreEmpty() throws {
    let apps = try JSONDecoder().decode(TestflightInvites.AppsResponse.self, from: Data(#"{"me":null}"#.utf8)).apps
    #expect(apps.isEmpty)
}

@Test func testflightTesterNames() {
    let anonymous = TestflightTester(id: "t1", email: nil, firstName: "Anonymous", lastName: nil, state: "INSTALLED",
                                     inviteType: "PUBLIC_LINK")
    #expect(anonymous.displayName == "Public link tester")
    #expect(anonymous.isPublicLink)
    #expect(anonymous.stateTitle == "Installed")
    let jamie = TestflightTester(id: "t2", email: "jamie@example.com", firstName: "Jamie", lastName: "Rivera",
                                 state: "INVITED", inviteType: "EMAIL")
    #expect(jamie.displayName == "Jamie Rivera")
    #expect(!jamie.isPublicLink)
}

@Test func testflightInviteVariablesDropBlankNames() {
    let variables = TestflightInvites.inviteVariables(groupID: "g-ext", email: " sam@example.com ", firstName: "Sam", lastName: " ")
    #expect(variables == ["input": .object(["groupId": .string("g-ext"), "email": .string("sam@example.com"),
                                            "firstName": .string("Sam")])])
}
