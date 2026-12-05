import Foundation

/// An AudienceKit app in App Store Connect and its TestFlight groups (`me { testflightApps }` on the staff endpoint),
/// for inviting testers from Focus. AudienceKit administrators only: everyone else reads none.
public struct TestflightApp: Decodable, Sendable, Identifiable, Hashable {
    public let id: String
    public let name: String
    public let bundleId: String
    /// External groups first.
    public let groups: [TestflightGroup]

    /// The groups an email can be invited to.
    public var invitableGroups: [TestflightGroup] { groups.filter(\.invitable) }

    public init(id: String, name: String, bundleId: String, groups: [TestflightGroup]) {
        self.id = id; self.name = name; self.bundleId = bundleId; self.groups = groups
    }
}

/// One of an app's TestFlight beta groups.
public struct TestflightGroup: Decodable, Sendable, Identifiable, Hashable {
    public let id: String
    public let name: String
    public let isInternal: Bool
    /// Whether an email can be invited to it: external groups only, since Apple keeps internal ones for App Store
    /// Connect users.
    public let invitable: Bool
    /// Its public TestFlight link, when that's on.
    public let publicLink: String?

    public init(id: String, name: String, isInternal: Bool, invitable: Bool, publicLink: String?) {
        self.id = id; self.name = name; self.isInternal = isInternal; self.invitable = invitable; self.publicLink = publicLink
    }
}

/// Someone in a TestFlight group, as App Store Connect lists them.
public struct TestflightTester: Decodable, Sendable, Identifiable, Hashable {
    public let id: String
    /// Nil for someone who joined by the public link.
    public let email: String?
    public let firstName: String?
    public let lastName: String?
    /// NOT_INVITED, INVITED, ACCEPTED, INSTALLED or REVOKED.
    public let state: String?
    /// EMAIL or PUBLIC_LINK.
    public let inviteType: String?

    public init(id: String, email: String?, firstName: String?, lastName: String?, state: String?, inviteType: String?) {
        self.id = id; self.email = email; self.firstName = firstName; self.lastName = lastName
        self.state = state; self.inviteType = inviteType
    }

    /// "Jamie Rivera", else their email, else "Public link tester".
    public var displayName: String {
        let name = [firstName, lastName].compactMap { $0?.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0 != "Anonymous" }.joined(separator: " ")
        if !name.isEmpty { return name }
        return email ?? "Public link tester"
    }

    /// Whether they joined by the public link (no email to resend to).
    public var isPublicLink: Bool { inviteType == "PUBLIC_LINK" || email == nil }

    /// Where the invite stands, in words.
    public var stateTitle: String {
        switch state {
        case "NOT_INVITED": "Not emailed yet"
        case "INVITED": "Invited"
        case "ACCEPTED": "Accepted"
        case "INSTALLED": "Installed"
        case "REVOKED": "Revoked"
        default: state?.capitalized ?? ""
        }
    }
}

/// The GraphQL for TestFlight invites from Focus (the API's doc/TESTFLIGHT_INVITES.md). It runs on an audience's staff
/// endpoint, which this SDK doesn't call (``GraphQLEndpoint``): StaffKit's session sends these.
public enum TestflightInvites {
    public static let groupFields = "id name isInternal invitable publicLink"
    public static let testerFields = "id email firstName lastName state inviteType"

    public static let appsQuery = """
        # endpoint: staff
        query FocusTestflightApps($refresh: Boolean) { me { testflightApps(refresh: $refresh) { \
        id name bundleId groups { \(groupFields) } } } }
        """

    public static let testersQuery = """
        # endpoint: staff
        query FocusTestflightTesters($groupId: ID!) { me { testflightTesters(groupId: $groupId) { \(testerFields) } } }
        """

    public static let inviteMutation = """
        # endpoint: staff
        mutation FocusInviteTestflightTester($input: TestflightTesterInviteInput!) { \
        inviteTestflightTester(input: $input) { emailed note tester { \(testerFields) } } }
        """

    public static let resendMutation = """
        # endpoint: staff
        mutation FocusResendTestflightInvite($input: TestflightInviteResendInput!) { \
        resendTestflightInvite(input: $input) { group { id } } }
        """

    public static let removeMutation = """
        # endpoint: staff
        mutation FocusRemoveTestflightTester($input: TestflightTesterRemoveInput!) { \
        removeTestflightTester(input: $input) { testerId } }
        """

    public static func appsVariables(refresh: Bool = false) -> [String: GraphQLValue] { ["refresh": .bool(refresh)] }
    public static func testersVariables(groupID: String) -> [String: GraphQLValue] { ["groupId": .string(groupID)] }

    /// ``inviteMutation``'s variables; blank names are left out.
    public static func inviteVariables(groupID: String, email: String, firstName: String? = nil,
                                       lastName: String? = nil) -> [String: GraphQLValue] {
        var input: [String: GraphQLValue] = [
            "groupId": .string(groupID), "email": .string(email.trimmingCharacters(in: .whitespacesAndNewlines))
        ]
        if let first = firstName?.trimmingCharacters(in: .whitespacesAndNewlines), !first.isEmpty { input["firstName"] = .string(first) }
        if let last = lastName?.trimmingCharacters(in: .whitespacesAndNewlines), !last.isEmpty { input["lastName"] = .string(last) }
        return ["input": .object(input)]
    }

    /// ``resendMutation``'s and ``removeMutation``'s variables.
    public static func testerVariables(groupID: String, testerID: String) -> [String: GraphQLValue] {
        ["input": .object(["groupId": .string(groupID), "testerId": .string(testerID)])]
    }

    /// ``appsQuery``'s answer.
    public struct AppsResponse: Decodable, Sendable {
        struct Me: Decodable, Sendable { let testflightApps: [TestflightApp] }
        let me: Me?
        public var apps: [TestflightApp] { me?.testflightApps ?? [] }
    }

    /// ``testersQuery``'s answer.
    public struct TestersResponse: Decodable, Sendable {
        struct Me: Decodable, Sendable { let testflightTesters: [TestflightTester] }
        let me: Me?
        public var testers: [TestflightTester] { me?.testflightTesters ?? [] }
    }

    /// ``inviteMutation``'s answer.
    public struct InviteResponse: Decodable, Sendable {
        public struct Payload: Decodable, Sendable {
            /// Whether App Store Connect accepted sending the email.
            public let emailed: Bool
            /// Why it didn't, when it didn't.
            public let note: String?
            public let tester: TestflightTester
        }
        let inviteTestflightTester: Payload?
        public var invite: Payload? { inviteTestflightTester }
    }
}

/// TestFlight invites' words, the same in every app that offers them.
public enum TestflightInvitesCopy {
    public static let title = "TestFlight"
    public static let invite = "Invite"
    public static let detail = "Invite someone by email to test an app. Apple emails them the TestFlight invite."
    public static let internalGroup = "Internal groups are for App Store Connect users; add them in App Store Connect."
    public static let noBuild = "Apple emails new testers once the group has a build approved for external testing."
    public static func invited(_ email: String) -> String { "Invited \(email)" }
}
