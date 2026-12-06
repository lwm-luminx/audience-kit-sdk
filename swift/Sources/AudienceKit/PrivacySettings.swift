import AudienceCore
import Foundation

// Privacy settings: what a person shows other people, account-wide (the API's doc/PRIVACY_SETTINGS.md). Four explicit
// settings, one level that sets them all, private by default for new accounts, and nudges that invite someone to share
// a little more only when it gets them something. Not the same as PrivacyChoices, which are about data per audience.
// The API enforces every setting; the apps only show them.

/// How much someone shows, as one choice that sets all four settings. New accounts start at ``onlyMe``.
public enum PrivacyLevel: String, Codable, Sendable, CaseIterable {
    case onlyMe = "ONLY_ME"
    case friends = "FRIENDS"
    case community = "COMMUNITY"
    /// Any other mix. Never chosen directly.
    case custom = "CUSTOM"

    /// The three a person picks from, most private first.
    public static let choices: [PrivacyLevel] = [.onlyMe, .friends, .community]

    public init(from decoder: Decoder) throws {
        self = PrivacyLevel(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .custom
    }
}

/// Who sees someone by name on an event's going list. The event's staff always do, and the count always includes them.
public enum RSVPVisibility: String, Codable, Sendable, CaseIterable {
    case onlyMe = "ONLY_ME"
    case friends = "FRIENDS"
    case community = "COMMUNITY"

    public init(from decoder: Decoder) throws {
        self = RSVPVisibility(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .onlyMe
    }
}

/// How people who aren't their friends see their name. Friends, staff and they themself always see it in full.
public enum NameDisplay: String, Codable, Sendable, CaseIterable {
    case firstName = "FIRST_NAME"
    case firstNameAndInitial = "FIRST_NAME_AND_INITIAL"

    public init(from decoder: Decoder) throws {
        self = NameDisplay(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .firstName
    }
}

/// An invitation to share a little more. Show one at a time, where it fits, with "Not now" as easy as yes.
public enum PrivacyNudge: String, Codable, Sendable, CaseIterable {
    /// Never chose their settings: show the levels. Me tab or the Now screen.
    case review = "REVIEW"
    /// Hidden at venues, has friends. Where friends out would show.
    case showAtVenues = "SHOW_AT_VENUES"
    /// Going to an event soon, named to nobody, has friends. On the event, after an RSVP.
    case rsvpFriends = "RSVP_FRIENDS"
    /// Has a photo, chat shows initials. In chat.
    case chatPhoto = "CHAT_PHOTO"
}

/// What the signed-in person shows other people, and the nudges to offer them.
public struct PrivacySettings: Sendable, Hashable, Decodable {
    public var level: PrivacyLevel
    /// "Show me at venues": friends see where they are out and rooms see them in chat. Off, they see nobody either.
    public var showAtVenues: Bool
    public var rsvpVisibility: RSVPVisibility
    public var nameDisplay: NameDisplay
    /// A small photo in chat; false shows initials.
    public var chatPhoto: Bool
    /// When they last chose; nil when they never have.
    public var reviewedAt: Date?
    /// Most useful first. Unknown nudges from a newer API are left out.
    public var nudges: [PrivacyNudge]

    public init(level: PrivacyLevel = .onlyMe, showAtVenues: Bool = false, rsvpVisibility: RSVPVisibility = .onlyMe,
                nameDisplay: NameDisplay = .firstName, chatPhoto: Bool = false, reviewedAt: Date? = nil,
                nudges: [PrivacyNudge] = [])
    {
        self.level = level
        self.showAtVenues = showAtVenues
        self.rsvpVisibility = rsvpVisibility
        self.nameDisplay = nameDisplay
        self.chatPhoto = chatPhoto
        self.reviewedAt = reviewedAt
        self.nudges = nudges
    }

    /// Before the API answers: everything private, nothing to nudge.
    public static let `private` = PrivacySettings()

    enum CodingKeys: String, CodingKey {
        case level, showAtVenues, rsvpVisibility, nameDisplay, chatPhoto, reviewedAt, nudges
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        level = try c.decodeIfPresent(PrivacyLevel.self, forKey: .level) ?? .custom
        showAtVenues = try c.decodeIfPresent(Bool.self, forKey: .showAtVenues) ?? false
        rsvpVisibility = try c.decodeIfPresent(RSVPVisibility.self, forKey: .rsvpVisibility) ?? .onlyMe
        nameDisplay = try c.decodeIfPresent(NameDisplay.self, forKey: .nameDisplay) ?? .firstName
        chatPhoto = try c.decodeIfPresent(Bool.self, forKey: .chatPhoto) ?? false
        reviewedAt = try? c.decodeIfPresent(Date.self, forKey: .reviewedAt)
        nudges = (try c.decodeIfPresent([String].self, forKey: .nudges) ?? []).compactMap(PrivacyNudge.init(rawValue:))
    }

    /// The first nudge of `allowed`, for a place that shows only some (an event screen shows ``PrivacyNudge/rsvpFriends``).
    public func nudge(in allowed: Set<PrivacyNudge>) -> PrivacyNudge? {
        nudges.first(where: allowed.contains)
    }
}

/// The words every app shows for its privacy settings (`PrivacySettingsCopy` on Android too).
public enum PrivacySettingsCopy {
    public static let title = "What people see"

    public static func intro(appName: String) -> String {
        """
        You choose how much \(appName) shows other people. Everything starts private. Turning something on or off \
        takes effect right away, and nobody is told when you change it.
        """
    }

    public static func levelLabel(_ level: PrivacyLevel) -> String {
        switch level {
        case .onlyMe: "Only me"
        case .friends: "Friends"
        case .community: "Community"
        case .custom: "Your own mix"
        }
    }

    public static func levelDetail(_ level: PrivacyLevel) -> String {
        switch level {
        case .onlyMe:
            "Nobody sees where you are or which events you're going to. Strangers see your first name, and initials in chat."
        case .friends:
            "Friends see where you're out and which events you're going to, and you see where they are. Strangers still see only your first name."
        case .community:
            "Everyone signed in sees you're going, your first name and last initial, and a small photo in chat. Friends see where you're out."
        case .custom:
            "You picked each setting below yourself."
        }
    }

    public static func levelSymbol(_ level: PrivacyLevel) -> String {
        switch level {
        case .onlyMe: "lock.fill"
        case .friends: "person.2.fill"
        case .community: "person.3.fill"
        case .custom: "slider.horizontal.3"
        }
    }

    public static let showAtVenues = "Show me at venues"
    public static let showAtVenuesDetail =
        "Friends see which venue you're at, and the room sees you in chat. While it's off, you don't see anyone else either."
    public static let rsvpVisibility = "Who sees I'm going"
    public static let rsvpVisibilityDetail =
        "Venues always see who's coming, and you're always counted. This is who sees your name on the list."
    public static let nameDisplay = "My name to strangers"
    public static let nameDisplayDetail = "Friends always see your full name."
    public static let chatPhoto = "Small photo in chat"
    public static let chatPhotoDetail = "Off shows your initials instead. Friends see your photo either way."

    public static func rsvpLabel(_ visibility: RSVPVisibility) -> String {
        switch visibility {
        case .onlyMe: "Only me"
        case .friends: "Friends"
        case .community: "Community"
        }
    }

    public static func nameLabel(_ display: NameDisplay, example: String = "Aurora B.") -> String {
        switch display {
        case .firstName: example.split(separator: " ").first.map(String.init) ?? example
        case .firstNameAndInitial: example
        }
    }

    public static func nudgeTitle(_ nudge: PrivacyNudge) -> String {
        switch nudge {
        case .review: "Choose what people see"
        case .showAtVenues: "See which friends are out"
        case .rsvpFriends: "Let friends know you're going"
        case .chatPhoto: "Help the room recognize you"
        }
    }

    public static func nudgeBody(_ nudge: PrivacyNudge, appName: String) -> String {
        switch nudge {
        case .review:
            "\(appName) keeps you private unless you say otherwise. Take a look at what you can share, and what it gets you."
        case .showAtVenues:
            "Turn on Show me at venues to see where your friends are tonight. Only friends see where you are, and you can turn it off any time."
        case .rsvpFriends:
            "Friends who can see you're going are more likely to come too. Only your friends will see it."
        case .chatPhoto:
            "Show a small copy of your photo next to your messages. Strangers never get the full photo."
        }
    }

    public static func nudgeAction(_ nudge: PrivacyNudge) -> String {
        switch nudge {
        case .review: "Take a look"
        case .showAtVenues: "Show me to friends"
        case .rsvpFriends: "Show friends"
        case .chatPhoto: "Show my photo"
        }
    }

    public static func nudgeSymbol(_ nudge: PrivacyNudge) -> String {
        switch nudge {
        case .review: "hand.raised.fill"
        case .showAtVenues: "mappin.and.ellipse"
        case .rsvpFriends: "calendar.badge.checkmark"
        case .chatPhoto: "person.crop.circle"
        }
    }

    public static let notNow = "Not now"
}

extension Queries {
    static let privacySettingsFields = "level showAtVenues rsvpVisibility nameDisplay chatPhoto reviewedAt nudges"

    static let privacySettings = """
    query PrivacySettings { me { privacySettings { \(privacySettingsFields) } } }
    """

    static let updatePrivacySettings = """
    mutation UpdatePrivacySettings($level: PrivacyLevel, $showAtVenues: Boolean, $rsvpVisibility: RSVPVisibility,
                                   $nameDisplay: NameDisplay, $chatPhoto: Boolean) {
      updatePrivacySettings(input: { level: $level, showAtVenues: $showAtVenues, rsvpVisibility: $rsvpVisibility,
                                     nameDisplay: $nameDisplay, chatPhoto: $chatPhoto }) {
        privacySettings { \(privacySettingsFields) }
      }
    }
    """

    static let dismissPrivacyNudge = """
    mutation DismissPrivacyNudge($nudge: PrivacyNudge!) {
      dismissPrivacyNudge(input: { nudge: $nudge }) { privacySettings { \(privacySettingsFields) } }
    }
    """
}

struct PrivacySettingsResponse: Decodable, Sendable {
    struct Me: Decodable, Sendable { var privacySettings: PrivacySettings? }
    var me: Me?
}

struct UpdatePrivacySettingsResponse: Decodable, Sendable {
    struct Payload: Decodable, Sendable { var privacySettings: PrivacySettings? }
    var updatePrivacySettings: Payload?
    var dismissPrivacyNudge: Payload?
}

/// The API didn't answer with privacy settings (an older API, or signed out).
public struct PrivacySettingsUnavailable: Error, Sendable {}

extension AudienceSession {
    /// What the signed-in person shows other people, and the nudges to offer.
    public func privacySettings() async throws -> PrivacySettings {
        let response = try await graphQL(Queries.privacySettings, operationName: "PrivacySettings",
                                         as: PrivacySettingsResponse.self, cachePolicy: .networkOnly)
        guard let settings = response.me?.privacySettings else { throw PrivacySettingsUnavailable() }
        return settings
    }

    /// Changes what's given; nil leaves a setting as it is. A level sets all four, and a setting given with it wins.
    @discardableResult
    public func updatePrivacySettings(level: PrivacyLevel? = nil, showAtVenues: Bool? = nil,
                                      rsvpVisibility: RSVPVisibility? = nil, nameDisplay: NameDisplay? = nil,
                                      chatPhoto: Bool? = nil) async throws -> PrivacySettings
    {
        precondition(level != .custom, "CUSTOM is not a level to choose")
        let variables: [String: GraphQLValue] = [
            "level": level.map { .string($0.rawValue) } ?? .null,
            "showAtVenues": showAtVenues.map { .bool($0) } ?? .null,
            "rsvpVisibility": rsvpVisibility.map { .string($0.rawValue) } ?? .null,
            "nameDisplay": nameDisplay.map { .string($0.rawValue) } ?? .null,
            "chatPhoto": chatPhoto.map { .bool($0) } ?? .null,
        ]
        let response = try await graphQL(Queries.updatePrivacySettings, variables: variables,
                                         operationName: "UpdatePrivacySettings",
                                         as: UpdatePrivacySettingsResponse.self)
        guard let settings = response.updatePrivacySettings?.privacySettings else {
            throw PrivacySettingsUnavailable()
        }
        return settings
    }

    /// "Not now": hides the nudge for 30 days, and for good after the third time. Returns the settings with the
    /// nudges left.
    @discardableResult
    public func dismissPrivacyNudge(_ nudge: PrivacyNudge) async throws -> PrivacySettings {
        let response = try await graphQL(Queries.dismissPrivacyNudge, variables: ["nudge": .string(nudge.rawValue)],
                                         operationName: "DismissPrivacyNudge",
                                         as: UpdatePrivacySettingsResponse.self)
        guard let settings = response.dismissPrivacyNudge?.privacySettings else { throw PrivacySettingsUnavailable() }
        return settings
    }

    /// What turning a nudge on does: one call, the smallest step that gets them what the nudge offers.
    @discardableResult
    public func acceptPrivacyNudge(_ nudge: PrivacyNudge) async throws -> PrivacySettings {
        switch nudge {
        case .review: try await privacySettings()
        case .showAtVenues: try await updatePrivacySettings(showAtVenues: true)
        case .rsvpFriends: try await updatePrivacySettings(rsvpVisibility: .friends)
        case .chatPhoto: try await updatePrivacySettings(chatPhoto: true)
        }
    }
}
