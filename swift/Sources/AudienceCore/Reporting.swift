import Foundation

/// What `reportContent` (AudienceKit's ``AudienceSession`` extension, or StaffKit's ``AudienceManagementSession``) reports: the API's `ReportTarget`. Chat needs `message`
/// (a message's frame id) and `person` (a member's user id, as chat gives it).
public enum ReportTarget: String, Sendable, CaseIterable {
    case message = "MESSAGE"
    case person = "PERSON"
    case photo = "PHOTO"
    case ping = "PING"
    /// A line in a Ping or Quickie chat (``PrivateChatMessage/id``); the line and the ones before it are kept with the
    /// report, as the chat is deleted when it closes.
    case privateMessage = "PRIVATE_MESSAGE"
    case post = "POST"
    case postComment = "POST_COMMENT"
    case venue = "VENUE"
}

/// What happened to a report: whether it was filed, and whether the person behind it is now blocked.
public struct ReportResult: Decodable, Sendable, Hashable {
    public let reported: Bool
    public let blocked: Bool

    public init(reported: Bool = false, blocked: Bool = false) {
        self.reported = reported
        self.blocked = blocked
    }
}

/// The words around reporting and blocking, shared with Android so both apps say the same thing.
public enum ReportCopy {
    public static let reportMessage = "Report message"
    public static let blockPerson = "Block"
    public static let reportTitle = "Report this message?"
    public static let reportDetail = "The audience's admins will look at it. You can block the sender too, so you "
        + "stop seeing each other's messages."
    public static let alsoBlock = "Also block the sender"
    public static let blockTitle = "Block this person?"
    public static let blockDetail = "You'll stop seeing each other's messages. You can unblock them later."
    public static let reported = "Thanks. The admins will look at it."
    public static let blocked = "Blocked."
    public static let reportComment = "Report comment"
    public static let reportCommentTitle = "Report this comment?"
    public static let reportCommentDetail = "The audience's admins will look at it within 24 hours. You can block the "
        + "author too, so you stop seeing each other's comments and messages."
    public static let alsoBlockAuthor = "Also block the author"
    public static let reportPost = "Report post"
    public static let reportPhoto = "Report photo"
    public static let reportPerson = "Report person"
    /// "Block Casey K.": a menu item naming who it blocks.
    public static func block(_ name: String) -> String { "Block \(name)" }
    /// What to announce after a report: ``reported``, plus who's now blocked when the report blocked them too
    /// ("Casey K. is blocked."; an empty name gives "They're blocked.").
    public static func reportedAnnouncement(blocked name: String?) -> String {
        guard let name else { return reported }
        return name.isEmpty ? "\(reported) They’re blocked." : "\(reported) \(name) is blocked."
    }
    /// The reason for an intimate image shared without the consent of the person in it. The API gives a report
    /// with this reason a 48-hour deadline (the US Take It Down Act), so keep the wording.
    public static let intimateImage = "Intimate image shared without consent"
    public static let reasons = [
        "Spam", "Harassment or hate", "Sexual content", intimateImage, "Scam or fraud", "Other",
    ]
}
