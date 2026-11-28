import AudienceCore
import StaffKitCore
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A venue's guest Wi-Fi network (`Venue.guestWifi`, the API's doc/GUEST_WIFI.md): its name, password and security,
/// and whether the venue shows it. Shown, its screens put up `joinCode` as a QR code that a phone camera joins, and
/// anyone reading the venue sees it; until then only the venue's managers, staff and devices read it. The password is
/// kept encrypted on the server.
public struct VenueGuestWifi: Codable, Sendable, Equatable {
    /// How the network is secured (`GuestWifiSecurityEnum`).
    public enum Security: String, Codable, Sendable, CaseIterable, Identifiable {
        /// WPA, WPA2 or WPA3 personal: a password of 8 to 64 characters.
        case wpa = "WPA"
        case wep = "WEP"
        /// An open network: no password.
        case none = "NONE"

        public var id: String { rawValue }
        /// Its name in a picker.
        public var label: String {
            switch self {
            case .wpa: "WPA / WPA2 / WPA3"
            case .wep: "WEP"
            case .none: "Open (no password)"
            }
        }
        /// Whether it takes a password.
        public var hasPassword: Bool { self != .none }
        /// The T: value in a join code.
        var codeType: String {
            switch self {
            case .wpa: "WPA"
            case .wep: "WEP"
            case .none: "nopass"
            }
        }
    }

    public var ssid: String
    public var password: String?
    public var security: Security
    public var hidden: Bool
    public var shown: Bool
    /// The network as a QR code joins it, as the API builds it: draw it as is.
    public var joinCode: String

    public init(ssid: String, password: String?, security: Security = .wpa, hidden: Bool = false, shown: Bool = false,
                joinCode: String? = nil) {
        self.ssid = ssid; self.password = password; self.security = security; self.hidden = hidden; self.shown = shown
        self.joinCode = joinCode ?? VenueGuestWifi.joinCode(ssid: ssid, password: password, security: security,
                                                           hidden: hidden)
    }

    /// The WIFI: code iOS and Android cameras join a network from, as the API builds it (`GuestWifi#guest_wifi_join_code`):
    /// `WIFI:T:WPA;S:<ssid>;P:<password>;;`, with `\ ; , : "` backslash-escaped, `T:nopass` and no password for an
    /// open network, and `H:true` only for a hidden one. For a preview before the network is saved.
    public static func joinCode(ssid: String, password: String?, security: Security, hidden: Bool) -> String {
        var parts = ["T:\(security.codeType)", "S:\(escape(ssid))"]
        if security.hasPassword { parts.append("P:\(escape(password ?? ""))") }
        if hidden { parts.append("H:true") }
        return "WIFI:\(parts.joined(separator: ";"));;"
    }

    /// The characters the WIFI: scheme escapes with a backslash.
    static let special: Set<Character> = ["\\", ";", ",", ":", "\""]

    static func escape(_ value: String) -> String {
        var escaped = ""
        for character in value {
            if VenueGuestWifi.special.contains(character) { escaped.append("\\") }
            escaped.append(character)
        }
        return escaped
    }

    /// Why a network can't be saved as typed, or nil when it can: the API's own rules (an SSID of at most 32 bytes,
    /// a WPA password of 8 to 64 characters, a WEP one at all).
    public static func problem(ssid: String, password: String, security: Security) -> String? {
        let name = ssid.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return "Enter the network’s name." }
        if name.utf8.count > 32 { return "Network names are at most 32 characters." }
        switch security {
        case .wpa where !(8...64).contains(password.count): return "WPA passwords are 8 to 64 characters."
        case .wep where password.isEmpty: return "Enter the password."
        default: return nil
        }
    }
}

extension VenueManagementClient {
    static let guestWifiFields = "ssid password security hidden shown joinCode"

    /// The venue's guest Wi-Fi, or nil without one (and from a server from before guest Wi-Fi). Its managers and
    /// devices read it whether or not it's shown.
    public func guestWifi(venueID: String) async throws -> VenueGuestWifi? {
        struct Venue: Decodable, Sendable { let guestWifi: VenueGuestWifi? }
        struct Venues: Decodable, Sendable { let venue: Venue? }
        struct Response: Decodable, Sendable { let venues: Venues }
        let response = try await session.graphQL("""
            query VelvetGuestWifi($id: ID!) { venues { venue(id: $id) { guestWifi { \(Self.guestWifiFields) } } } }
            """, variables: ["id": .string(venueID)], as: Response.self)
        return response.venues.venue?.guestWifi
    }

    /// Sets the venue's guest Wi-Fi. A nil `password` keeps the one it has; an open network keeps none. Venue
    /// managers may. Answers the network as saved.
    public func setGuestWifi(venueID: String, ssid: String, password: String?, security: VenueGuestWifi.Security,
                             hidden: Bool, shown: Bool) async throws -> VenueGuestWifi? {
        var wifi: [String: GraphQLValue] = [
            "ssid": .string(ssid.trimmingCharacters(in: .whitespacesAndNewlines)), "security": .string(security.rawValue),
            "hidden": .bool(hidden), "shown": .bool(shown),
        ]
        if security.hasPassword, let password { wifi["password"] = .string(password) }
        return try await updateGuestWifi(venueID: venueID, wifi)
    }

    /// Turns showing the venue's guest Wi-Fi on its screens on or off, leaving the network as it is.
    public func showGuestWifi(venueID: String, _ shown: Bool) async throws -> VenueGuestWifi? {
        try await updateGuestWifi(venueID: venueID, ["shown": .bool(shown)])
    }

    /// Removes the venue's guest Wi-Fi.
    public func removeGuestWifi(venueID: String) async throws {
        _ = try await updateGuestWifi(venueID: venueID, ["ssid": .string("")])
    }

    private func updateGuestWifi(venueID: String, _ wifi: [String: GraphQLValue]) async throws -> VenueGuestWifi? {
        struct Venue: Decodable, Sendable { let guestWifi: VenueGuestWifi? }
        struct Payload: Decodable, Sendable { let venue: Venue }
        struct Response: Decodable, Sendable { let updateVenue: Payload }
        let variables: [String: GraphQLValue] = [
            "input": .object(["id": .string(venueID), "venue": .object(["guestWifi": .object(wifi)])]),
        ]
        return try await session.graphQL("""
            mutation VelvetGuestWifi($input: VenueUpdateInput!) {
              updateVenue(input: $input) { venue { guestWifi { \(Self.guestWifiFields) } } }
            }
            """, variables: variables, as: Response.self).updateVenue.venue.guestWifi
    }
}
