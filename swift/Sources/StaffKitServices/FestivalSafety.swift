import Foundation
import AudienceCore
import StaffKitCore

// Festival safety response (audience-kit api doc/EVENT_PASSES.md, "Festival safety response"): Backstage's safety crew
// at a festival see which stage or area a guest is at and, if the guest chose, where they are; they say they're with
// the guest, ask for backup (medical, security, more crew) and hand an alert off; leads send crew and read the roster.

/// One of a festival's stages or areas (a venue's stage zone).
public struct SafetyZone: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}

/// Where the guest chose to share they are, while the alert is open.
public struct GuestLocation: Decodable, Sendable, Hashable {
    public let latitude: Double
    public let longitude: Double
    /// Meters.
    public let accuracy: Double?
    public let sharedAt: String
    public init(latitude: Double, longitude: Double, accuracy: Double?, sharedAt: String) {
        self.latitude = latitude; self.longitude = longitude; self.accuracy = accuracy; self.sharedAt = sharedAt
    }
}

/// Where an alert stands for whoever responds: the steps the crew see across the top of an alert.
public enum SafetyAlertStep: Int, CaseIterable, Sendable, Comparable {
    case sent, takenBy, withThem, closed

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    public var title: String {
        switch self {
        case .sent: "Sent"
        case .takenBy: "On the way"
        case .withThem: "With them"
        case .closed: "Closed"
        }
    }
}

extension StaffSafetyAlert {
    /// The step it's at: closed or cancelled, with them, picked up (on the way), or just sent.
    public var step: SafetyAlertStep {
        if !isActive { return .closed }
        if arrivedAt != nil { return .withThem }
        return state == "ACKNOWLEDGED" ? .takenBy : .sent
    }

    /// "Medical and security", for the backup asked for; nil when none was.
    public var backupTitle: String? {
        let titles = (backupKinds ?? []).compactMap { kind in SafetyBackupKind(rawValue: kind)?.title }
        guard !titles.isEmpty else { return nil }
        return ListFormatter.localizedString(byJoining: titles)
    }

    /// The zone's name, or "No area given": what the festival board groups alerts by.
    public var zoneTitle: String { stageZone?.name ?? "No area given" }
}

/// The backup whoever is on an alert can ask for.
public enum SafetyBackupKind: String, CaseIterable, Sendable, Identifiable {
    case medical = "MEDICAL", security = "SECURITY", crew = "CREW"

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .medical: "Medical"
        case .security: "Security"
        case .crew: "More safety crew"
        }
    }
    public var detail: String {
        switch self {
        case .medical: "Crew with the medical role on site"
        case .security: "Crew with the security or ops role on site"
        case .crew: "Every other safety crew member on site"
        }
    }
}

/// One safety crew member on a festival's roster, as its leads and safety crew see them.
public struct SafetyRosterEntry: Decodable, Sendable, Hashable, Identifiable {
    public struct Member: Decodable, Sendable, Hashable {
        public let id: String
        public let userId: String
        public let roles: [String]
        public let title: String?
        public let avatarUrl: String?
    }
    public struct AlertRef: Decodable, Sendable, Hashable {
        public let id: String
        public let summary: String
    }

    public let crewMember: Member
    public let firstName: String
    /// AVAILABLE, ON_CALL or ON_BREAK.
    public let status: String
    public let postZone: SafetyZone?
    public let alert: AlertRef?
    public let since: String?

    public var id: String { crewMember.id }
    public var isLead: Bool { crewMember.roles.contains("safety_lead") || crewMember.roles.contains("ops") }

    /// "On a call · Dance Tent", "Free · posted at Gate", "On a break".
    public var statusLine: String {
        switch status {
        case "ON_CALL": ["On a call", alert?.summary].compactMap { $0 }.joined(separator: " · ")
        case "ON_BREAK": "On a break"
        default: postZone.map { "Free · posted at \($0.name)" } ?? "Free"
        }
    }
}

extension SafetyResponderClient {
    /// What a festival's safety crew read on top of a responder's fields.
    static let festivalFields = """
        stageZone { id name } locationShared guestLocation { latitude longitude accuracy sharedAt } arrivedAt \
        backupKinds backupRequestedAt assignedToName assignedToMe
        """
    static let rosterFields = "crewMember { id userId roles title avatarUrl } firstName status postZone { id name } alert { id summary } since"

    /// "I'm with them".
    @discardableResult
    public func arrive(id: String) async throws -> StaffSafetyAlert {
        try await festivalMutation("arriveAtSafetyAlert", "SafetyAlertArriveInput", ["id": .string(id)])
    }

    /// Asks for backup; whoever holds those roles on site is pushed, and the venue's managers.
    @discardableResult
    public func requestBackup(id: String, kinds: [SafetyBackupKind], note: String? = nil) async throws -> StaffSafetyAlert {
        var input: [String: GraphQLValue] = ["id": .string(id), "kinds": .array(kinds.map { .string($0.rawValue) })]
        if let note, !note.isEmpty { input["note"] = .string(note) }
        return try await festivalMutation("requestSafetyAlertBackup", "SafetyAlertBackupRequestInput", input)
    }

    /// Hands it off: it's open for the crew again.
    @discardableResult
    public func release(id: String) async throws -> StaffSafetyAlert {
        try await festivalMutation("releaseSafetyAlert", "SafetyAlertReleaseInput", ["id": .string(id)])
    }

    /// A lead sends a safety crew member (a roster entry's `crewMember.id`).
    @discardableResult
    public func assign(id: String, crewMemberID: String) async throws -> StaffSafetyAlert {
        try await festivalMutation("assignSafetyAlert", "SafetyAlertAssignInput",
                                   ["id": .string(id), "crewMemberId": .string(crewMemberID)])
    }

    /// The event's safety crew with their status, post and alert; nil for anyone who may not see it.
    public func roster(eventID: String) async throws -> [SafetyRosterEntry]? {
        struct Event: Decodable, Sendable { let id: String; let safetyRoster: [SafetyRosterEntry]? }
        struct Response: Decodable, Sendable { let myCrewEvents: [Event] }
        let events = try await session.graphQL("query BackstageSafetyRoster { myCrewEvents { id safetyRoster { \(Self.rosterFields) } } }",
                                               as: Response.self).myCrewEvents
        return events.first { $0.id == eventID }?.safetyRoster
    }

    /// The festival's stages and areas, to post at.
    public func zones(eventID: String) async throws -> [SafetyZone] {
        struct Event: Decodable, Sendable { let id: String; let safetyZones: [SafetyZone] }
        struct Response: Decodable, Sendable { let myCrewEvents: [Event] }
        let events = try await session.graphQL("query BackstageSafetyZones { myCrewEvents { id safetyZones { id name } } }",
                                               as: Response.self).myCrewEvents
        return events.first { $0.id == eventID }?.safetyZones ?? []
    }

    /// Your status on the event's safety crew (AVAILABLE or ON_BREAK) and post; nil keeps each, `clearPost` unposts.
    public func setCrewStatus(eventID: String, status: String? = nil, postZoneID: String? = nil, clearPost: Bool = false) async throws {
        var input: [String: GraphQLValue] = ["eventId": .string(eventID)]
        if let status { input["status"] = .string(status) }
        if let postZoneID { input["postZoneId"] = .string(postZoneID) }
        if clearPost { input["clearPost"] = .bool(true) }
        _ = try await session.graphQL("mutation BackstageSetSafetyCrewStatus($input: SafetyCrewStatusSetInput!) { setSafetyCrewStatus(input: $input) { crewMember { id } } }",
                                      variables: ["input": .object(input)], as: GraphQLValue.self)
    }

    private struct FestivalPayload: Decodable, Sendable { let safetyAlert: StaffSafetyAlert? }

    private func festivalMutation(_ name: String, _ inputType: String, _ input: [String: GraphQLValue]) async throws -> StaffSafetyAlert {
        let document = "mutation Backstage\(name.prefix(1).uppercased() + name.dropFirst())($input: \(inputType)!) { \(name)(input: $input) { safetyAlert { \(fields) } } }"
        let response = try await session.graphQL(document, variables: ["input": .object(input)], as: [String: FestivalPayload?].self)
        guard let alert = response[name]??.safetyAlert else { throw SafetyAlertError.missing }
        return alert
    }
}
