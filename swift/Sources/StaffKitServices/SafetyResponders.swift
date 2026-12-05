import Foundation
import AudienceCore
import StaffKitCore

/// A safety responder (api doc/SAFETY_ALERTS.md, "Responders"): a social worker or moderator an audience's admins
/// named to back up venue staff on safety alerts, for the whole community or for some of its locales. Arbiter shows
/// them the alerts they cover and lets them act as venue staff would.
public struct SafetyResponder: Decodable, Sendable, Hashable {
    public struct LocaleRef: Decodable, Sendable, Hashable, Identifiable {
        public let id: String
        public let name: String
    }

    /// SOCIAL_WORKER or MODERATOR.
    public let kind: String
    /// ALL, ESCALATED or NONE: when they are pushed.
    public let hears: String
    public let onDuty: Bool
    /// Whether they cover every venue in the community.
    public let everywhere: Bool
    /// The locales they cover (with those within them); empty when `everywhere`.
    public let locales: [LocaleRef]

    public init(kind: String, hears: String, onDuty: Bool, everywhere: Bool, locales: [LocaleRef] = []) {
        self.kind = kind; self.hears = hears; self.onDuty = onDuty; self.everywhere = everywhere; self.locales = locales
    }

    /// "Every venue", or the locales' names ("Salt Lake, Provo").
    public var coverage: String {
        everywhere || locales.isEmpty ? "Every venue" : locales.map(\.name).joined(separator: ", ")
    }

    /// The choices for when they're pushed, in the order Arbiter offers them.
    public static let hearsChoices: [(value: String, title: String, detail: String)] = [
        ("ESCALATED", "When staff need backup", "Nobody on shift picked it up within two minutes, or the guest sent it again."),
        ("ALL", "Every alert", "As soon as a guest sends one, alongside the venue's staff."),
        ("NONE", "Never", "Look in Arbiter when you choose."),
    ]
}

/// What Arbiter reads and does for a safety responder: the alerts at the venues they cover (admins: every venue),
/// their own responder settings, and the same actions venue staff have, plus sharing a community resource.
public struct SafetyResponderClient: Sendable {
    public let session: AudienceManagementSession
    /// Backstage's safety crew at a festival: reads also ask for the festival fields (FestivalSafety.swift), which an
    /// API before festival safety response doesn't have, so Arbiter leaves it off.
    public let festival: Bool
    public init(session: AudienceManagementSession, festival: Bool = false) { self.session = session; self.festival = festival }

    /// What every read and mutation answers with.
    var fields: String { festival ? Self.alertFields + " " + Self.festivalFields : Self.alertFields }

    static let resourceFields = "id title phone textNumber address url intakeNote sensitive"
    /// What a responder sees: everything venue staff see but who sent it, plus the venue and shared resources.
    static let alertFields = """
        id state place concerns description summary seen seenByMe acknowledgedByName acknowledgedByResponder \
        acknowledgedAt escalatedAt remindedAt closedAt outcome staffNote supportSharedAt supportNote createdAt \
        venue { id name locale { id name } } event { id name } \
        messages { id body fromStaff senderName createdAt internal resource { \(resourceFields) } }
        """
    static let responderFields = "kind hears onDuty everywhere locales { id name }"

    /// The caller as a safety responder here; nil when they aren't one (an admin still sees every venue's alerts).
    public func responder() async throws -> SafetyResponder? {
        struct Response: Decodable, Sendable { let safetyResponder: SafetyResponder? }
        return try await session.graphQL("query ArbiterSafetyResponder { safetyResponder { \(Self.responderFields) } }",
                                         as: Response.self).safetyResponder
    }

    /// The alerts the caller covers, newest first: open or picked up, and those closed in the last 12 hours.
    /// `localeID` narrows it to one locale and those within it.
    public func alerts(localeID: String? = nil) async throws -> [StaffSafetyAlert] {
        struct Response: Decodable, Sendable { let responderSafetyAlerts: GraphQLNodes<StaffSafetyAlert> }
        var variables: [String: GraphQLValue] = [:]
        if let localeID { variables["localeId"] = .string(localeID) }
        return try await session.graphQL("query ArbiterSafetyAlerts($localeId: ID) { responderSafetyAlerts(localeId: $localeId, first: 100) { nodes { \(fields) } } }",
                                         variables: variables, as: Response.self).responderSafetyAlerts.nodes
    }

    /// Closed and cancelled alerts the caller covers, newest closed first, however long ago (API
    /// `pastSafetyAlerts`): the times, outcome and staff note stay; the thread is gone once purged. `localeID`
    /// narrows it to one locale and those within it. An API before alert history refuses the field.
    public func closedAlerts(localeID: String? = nil, first: Int = 50) async throws -> [StaffSafetyAlert] {
        struct Response: Decodable, Sendable { let pastSafetyAlerts: GraphQLNodes<StaffSafetyAlert> }
        var variables: [String: GraphQLValue] = ["first": .int(first)]
        if let localeID { variables["localeId"] = .string(localeID) }
        return try await session.graphQL("query ArbiterClosedSafetyAlerts($localeId: ID, $first: Int) { pastSafetyAlerts(localeId: $localeId, first: $first) { nodes { \(fields) } } }",
                                         variables: variables, as: Response.self).pastSafetyAlerts.nodes
    }

    /// On or off duty, and when they're pushed (nil keeps it).
    @discardableResult
    public func setDuty(onDuty: Bool, hears: String? = nil) async throws -> SafetyResponder? {
        struct Payload: Decodable, Sendable { let safetyResponder: SafetyResponder? }
        struct Response: Decodable, Sendable { let setSafetyResponderDuty: Payload? }
        var input: [String: GraphQLValue] = ["onDuty": .bool(onDuty)]
        if let hears { input["hears"] = .string(hears) }
        return try await session.graphQL("mutation ArbiterSetSafetyResponderDuty($input: SafetyResponderDutySetInput!) { setSafetyResponderDuty(input: $input) { safetyResponder { \(Self.responderFields) } } }",
                                         variables: ["input": .object(input)], as: Response.self).setSafetyResponderDuty?.safetyResponder
    }

    /// An admin makes themselves a responder for every venue (`kind` MODERATOR or SOCIAL_WORKER), on duty and pushed
    /// for escalated alerts. Refused for anyone who isn't an admin of the audience.
    @discardableResult
    public func coverEveryVenue(kind: String = "MODERATOR") async throws -> SafetyResponder {
        struct Payload: Decodable, Sendable { let safetyResponder: SafetyResponder }
        struct Response: Decodable, Sendable { let saveSafetyResponder: Payload }
        return try await session.graphQL("mutation ArbiterCoverEveryVenue($input: SafetyResponderSaveInput!) { saveSafetyResponder(input: $input) { safetyResponder { \(Self.responderFields) } } }",
                                         variables: ["input": .object(["kind": .string(kind), "localeIds": .array([])])],
                                         as: Response.self).saveSafetyResponder.safetyResponder
    }

    /// The community resources in a locale (and the locales above and within it), to share with a guest.
    public func resources(localeID: String) async throws -> [StaffSafetyAlert.SharedResource] {
        struct Response: Decodable, Sendable { let communityResources: [StaffSafetyAlert.SharedResource] }
        return try await session.graphQL("query ArbiterCommunityResources($localeId: ID!) { communityResources(localeId: $localeId) { \(Self.resourceFields) } }",
                                         variables: ["localeId": .string(localeID)], as: Response.self).communityResources
    }

    /// Stores this device's APNs token on the session, so the responder's alerts push Arbiter. `appID` is the app's
    /// bundle ID, which the push is addressed to.
    public func registerDevice(token: String, appID: String, sandbox: Bool) async throws {
        _ = try await session.graphQL(RoomsClient.registerDeviceMutation, variables: ["input": .object([
            "notificationToken": .string(token), "appId": .string(appID), "sandbox": .bool(sandbox)
        ])], as: GraphQLValue.self)
    }

    @discardableResult
    public func see(id: String) async throws -> StaffSafetyAlert {
        try await StaffSafetyAlertMutations.run(session, "seeSafetyAlert", "mutation ArbiterSeeSafetyAlert($input: SafetyAlertSeeInput!) { seeSafetyAlert(input: $input) { safetyAlert { \(fields) } } }", ["id": .string(id)])
    }

    /// "I'm on it": the guest is told `name` (or the account's first name) is here to help in the thread.
    @discardableResult
    public func acknowledge(id: String, name: String? = nil) async throws -> StaffSafetyAlert {
        try await StaffSafetyAlertMutations.run(session, "acknowledgeSafetyAlert", "mutation ArbiterAcknowledgeSafetyAlert($input: SafetyAlertAcknowledgeInput!) { acknowledgeSafetyAlert(input: $input) { safetyAlert { \(fields) } } }",
                                                StaffSafetyAlertMutations.acknowledgeInput(id: id, staffName: name))
    }

    /// Tells AudienceKit this device took a screenshot of the alert (the crisis audit log, and a staff-only note).
    @discardableResult
    public func reportScreenshot(id: String) async throws -> StaffSafetyAlert {
        try await StaffSafetyAlertMutations.run(session, "reportSafetyAlertScreenshot", "mutation ArbiterReportSafetyAlertScreenshot($input: SafetyAlertScreenshotReportInput!) { reportSafetyAlertScreenshot(input: $input) { safetyAlert { \(fields) } } }", ["id": .string(id)])
    }

    /// A message to the guest, or with `staffOnly` a note only staff and responders see (the incident's staff room).
    @discardableResult
    public func sendMessage(id: String, body: String, staffOnly: Bool = false) async throws -> StaffSafetyAlert {
        try await StaffSafetyAlertMutations.run(session, "sendSafetyAlertMessage", "mutation ArbiterSendSafetyAlertMessage($input: SafetyAlertMessageSendInput!) { sendSafetyAlertMessage(input: $input) { safetyAlert { \(fields) } } }",
                                                StaffSafetyAlertMutations.messageInput(id: id, body: body, staffOnly: staffOnly))
    }

    /// Shares "Need support?" (crisis and support lines), with a note if you like.
    @discardableResult
    public func shareSupport(id: String, note: String?) async throws -> StaffSafetyAlert {
        try await StaffSafetyAlertMutations.run(session, "shareSafetyAlertSupport", "mutation ArbiterShareSafetyAlertSupport($input: SafetyAlertSupportShareInput!) { shareSafetyAlertSupport(input: $input) { safetyAlert { \(fields) } } }",
                                                StaffSafetyAlertMutations.noteInput(id: id, note: note))
    }

    /// Shares one community resource in the thread (and its chat room), with a line before it if you like.
    @discardableResult
    public func shareResource(id: String, resourceID: String, note: String?) async throws -> StaffSafetyAlert {
        try await StaffSafetyAlertMutations.run(session, "shareSafetyAlertResource", "mutation ArbiterShareSafetyAlertResource($input: SafetyAlertResourceShareInput!) { shareSafetyAlertResource(input: $input) { safetyAlert { \(fields) } } }",
                                                StaffSafetyAlertMutations.noteInput(id: id, note: note, extra: ["resourceId": .string(resourceID)]))
    }

    @discardableResult
    public func close(id: String, outcome: String, note: String?) async throws -> StaffSafetyAlert {
        try await StaffSafetyAlertMutations.run(session, "closeSafetyAlert", "mutation ArbiterCloseSafetyAlert($input: SafetyAlertCloseInput!) { closeSafetyAlert(input: $input) { safetyAlert { \(fields) } } }",
                                                StaffSafetyAlertMutations.closeInput(id: id, outcome: outcome, note: note))
    }
}

extension SafetyAlertPush {
    /// Whether the push was for a safety responder (`data.responder`), which Arbiter opens in its Need help page.
    public static func isForResponder(_ userInfo: [AnyHashable: Any]) -> Bool {
        (userInfo["responder"] as? String) == "true" || (userInfo["responder"] as? Bool) == true
    }
}
