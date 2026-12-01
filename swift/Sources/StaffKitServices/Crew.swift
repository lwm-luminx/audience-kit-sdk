import Foundation
import AudienceCore
import StaffKitCore
#if canImport(CryptoKit)
import CryptoKit
#endif

/// A shift on an event's crew (volunteer mode, the API's doc/EVENT_PASSES.md): a role's people at a stage or area for
/// a while. Crew holding the role sign up; the organizer assigns anyone on the crew.
public struct CrewShift: Decodable, Sendable, Hashable, Identifiable {
    public struct Zone: Decodable, Sendable, Hashable { public let id: String; public let name: String }
    public struct Member: Decodable, Sendable, Hashable, Identifiable {
        public let id: String
        public let name: String?
        public let userId: String
    }
    public let id: String
    public let role: String
    public let title: String?
    public let startsAt: String
    public let endsAt: String
    public let needed: Int
    public let openSpots: Int
    public let stageZone: Zone?
    public let members: [Member]?

    public var starts: Date? { CrewDates.parse(startsAt) }
    public var ends: Date? { CrewDates.parse(endsAt) }
    /// "Gate 3 wristbands · Main Stage", or the role when it has neither.
    public var label: String {
        let parts = [title, stageZone?.name].compactMap { $0?.isEmpty == false ? $0 : nil }
        return parts.isEmpty ? CrewRoles.title(role) : parts.joined(separator: " · ")
    }
    /// Whether the user is on it.
    public func has(userID: String) -> Bool { members?.contains { $0.userId == userID } ?? false }
}

/// The signed-in user's own place on an event's crew (`Event.myCrew`).
public struct MyCrew: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let userId: String
    /// APPLIED, APPROVED, DECLINED or REMOVED.
    public let status: String
    public let roles: [String]
    public let title: String?
    public let idChecked: Bool
    public let checkedInAt: String?
    /// Signs their rotating crew code (``CrewPass``); only ever their own.
    public let passSecret: String?
    public let shifts: [CrewShift]

    public var approved: Bool { status == "APPROVED" }
    /// Ops and safety crew scan crew codes (the API's VolunteerMode::SCAN_ROLES).
    public var scans: Bool { approved && roles.contains { CrewRoles.scanning.contains($0) } }
    /// Safety crew answer safety alerts at the event (CrewResponders).
    public var answersSafety: Bool { approved && roles.contains(CrewRoles.safety) }
    /// "Safety, Volunteers".
    public var rolesLabel: String { roles.map(CrewRoles.title).joined(separator: ", ") }
}

/// An event whose crew the signed-in user is on or asked to join, with their place on it and the shifts they may
/// sign up for (`Audience.myCrewEvents`).
public struct CrewEvent: Decodable, Sendable, Hashable, Identifiable {
    public struct Venue: Decodable, Sendable, Hashable { public let name: String }
    public let id: String
    public let name: String?
    public let startAt: String?
    public let endAt: String?
    public let venue: Venue?
    public let myCrew: MyCrew?
    public let openCrewShifts: [CrewShift]?

    public var starts: Date? { startAt.flatMap(CrewDates.parse) }
    public var ends: Date? { endAt.flatMap(CrewDates.parse) }
    public var displayName: String { name?.isEmpty == false ? name! : "Event" }
}

/// What scanning a crew code found (`scanCrewCode`).
public struct CrewScan: Decodable, Sendable, Hashable {
    public struct Member: Decodable, Sendable, Hashable {
        public let id: String
        public let name: String?
        public let avatarUrl: String?
        public let roles: [String]
        public let title: String?
        public let idChecked: Bool
    }
    /// OK, EXPIRED, UNREADABLE, UNKNOWN or NOT_APPROVED.
    public let result: String
    /// Whether this scan checked them in.
    public let firstScan: Bool
    /// Look at their physical ID now (nothing from it is kept), then ``CrewClient/confirmIDCheck(memberID:)``.
    public let idCheckNeeded: Bool
    public let member: Member?

    public var ok: Bool { result == "OK" }
    /// What to tell the scanner, in a few words.
    public var headline: String {
        switch result {
        case "OK": return idCheckNeeded ? "Check their ID" : (firstScan ? "Checked in" : "On the crew")
        case "EXPIRED": return "Old code: ask them to open Backstage"
        case "NOT_APPROVED": return "Not approved yet"
        case "UNKNOWN": return "Not on this crew"
        default: return "Not a crew code"
        }
    }
}

/// Crew role keys and what Backstage calls them.
public enum CrewRoles {
    public static let safety = "safety"
    public static let scanning: Set<String> = ["ops", "safety"]
    static let titles = ["ops": "Ops", "av": "A/V", "bar": "Bar", "safety": "Safety", "volunteer": "Volunteers",
                         "vip": "VIP", "security": "Security", "medical": "Medical", "stage": "Stage"]
    public static func title(_ role: String) -> String {
        titles[role] ?? role.replacingOccurrences(of: "_", with: " ").capitalized
    }
}

enum CrewDates {
    static func parse(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }
}

/// Backstage's volunteer mode: the events someone crews, their crew code and shifts, and for ops and safety crew,
/// scanning other crew's codes with the in-person ID check. Joining with a join code is on the session
/// (``AudienceManagementSession/joinCrew(code:)``). Safety crew answer alerts with ``SafetyResponderClient``.
public struct CrewClient: Sendable {
    public let session: AudienceManagementSession
    public init(session: AudienceManagementSession) { self.session = session }

    static let shiftFields = "id role title startsAt endsAt needed openSpots stageZone { id name } members { id name userId }"
    static let myCrewFields = "id userId status roles title idChecked checkedInAt passSecret shifts { \(shiftFields) }"
    static let eventFields = "id name startAt endAt venue { name } myCrew { \(myCrewFields) } openCrewShifts { \(shiftFields) }"

    /// The events here they crew or asked to, that haven't closed, soonest first. An API from before volunteer mode
    /// throws; callers treat that as none.
    public func events() async throws -> [CrewEvent] {
        struct Response: Decodable, Sendable { let myCrewEvents: [CrewEvent] }
        return try await session.graphQL("query BackstageCrewEvents { myCrewEvents { \(Self.eventFields) } }",
                                         as: Response.self).myCrewEvents
    }

    /// Signs up for a shift (`on`) or off it. Returns the shift after.
    @discardableResult
    public func signUp(shiftID: String, on: Bool) async throws -> CrewShift? {
        struct Payload: Decodable, Sendable { let shift: CrewShift? }
        struct Response: Decodable, Sendable { let signUpForCrewShift: Payload? }
        let query = """
            mutation BackstageCrewShiftSignUp($input: CrewShiftSignUpInput!) {
              signUpForCrewShift(input: $input) { shift { \(Self.shiftFields) } }
            }
            """
        let input: [String: GraphQLValue] = ["shiftId": .string(shiftID), "on": .bool(on)]
        return try await session.graphQL(query, variables: ["input": .object(input)], as: Response.self)
            .signUpForCrewShift?.shift
    }

    /// Scans another crew member's code at the event (ops and safety crew, and its managers).
    public func scan(code: String, eventID: String) async throws -> CrewScan? {
        struct Payload: Decodable, Sendable { let scan: CrewScan? }
        struct Response: Decodable, Sendable { let scanCrewCode: Payload? }
        let query = """
            mutation BackstageCrewScan($input: CrewCodeScanInput!) {
              scanCrewCode(input: $input) { scan { result firstScan idCheckNeeded \
            member { id name avatarUrl roles title idChecked } } }
            }
            """
        let input: [String: GraphQLValue] = ["code": .string(code), "eventId": .string(eventID)]
        return try await session.graphQL(query, variables: ["input": .object(input)], as: Response.self)
            .scanCrewCode?.scan
    }

    /// Records that their physical ID was looked at in person. Nothing from the ID is kept.
    public func confirmIDCheck(memberID: String) async throws {
        struct Payload: Decodable, Sendable { let member: CrewScan.Member? }
        struct Response: Decodable, Sendable { let confirmCrewIdCheck: Payload? }
        let query = """
            mutation BackstageCrewIdCheck($input: CrewIdCheckConfirmInput!) {
              confirmCrewIdCheck(input: $input) { member { id name avatarUrl roles title idChecked } }
            }
            """
        _ = try await session.graphQL(query, variables: ["input": .object(["memberId": .string(memberID)])],
                                      as: Response.self)
    }
}

/// The QR code that proves someone is on an event's crew, made on the device from ``MyCrew/passSecret`` so it works
/// with no signal: `HMV1.<crew member id>.<window>.<signature>`, the cover pass scheme. `window` is the Unix time
/// divided by ``windowLength``; `signature` is the first 16 characters of the unpadded URL-safe Base64
/// HMAC-SHA256 of `"<crew member id>.<window>"`, keyed with the Base64-decoded secret.
public enum CrewPass {
    public static let prefix = "HMV1"
    public static let windowLength = 30

    public static func window(at date: Date) -> Int {
        Int((date.timeIntervalSince1970 / Double(windowLength)).rounded(.down))
    }

    /// Seconds until the code shown at `date` changes.
    public static func secondsRemaining(at date: Date = Date()) -> Int {
        windowLength - Int(date.timeIntervalSince1970.rounded(.down)) % windowLength
    }

    #if canImport(CryptoKit)
    /// The code to show at `date`; nil without a secret or when it isn't Base64.
    public static func code(for crew: MyCrew, at date: Date = Date()) -> String? {
        guard let secret = crew.passSecret else { return nil }
        return code(memberID: crew.id, secret: secret, at: date)
    }

    public static func code(memberID: String, secret: String, at date: Date = Date()) -> String? {
        guard let key = Data(base64Encoded: secret) else { return nil }
        let current = window(at: date)
        let mac = HMAC<SHA256>.authenticationCode(for: Data("\(memberID).\(current)".utf8), using: SymmetricKey(data: key))
        let signature = Data(mac).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return [prefix, memberID, String(current), String(signature.prefix(16))].joined(separator: ".")
    }
    #endif
}
