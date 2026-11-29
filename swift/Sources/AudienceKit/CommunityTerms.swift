import AudienceCore
import Foundation

/// The words an app shows before someone's first chat message: the community terms they agree to (API
/// `acceptTerms`, which the server's TermsGate requires before anyone posts). The same words on iOS and Android
/// (`CommunityTermsCopy` there).
public enum CommunityTermsCopy {
    public static let title = "Community terms"

    /// The summary shown above the agree button, naming the app ("Tonight").
    public static func body(appName: String) -> String {
        """
        Before you chat in \(appName), agree to the community terms. There's no room here for harassment, hate, \
        threats, sexual content involving minors, or anything illegal. Venue staff and automatic moderation remove \
        posts that break the terms, and remove people who keep breaking them. You can report a message or block \
        someone at any time.
        """
    }

    /// The full terms of use.
    public static let termsURL = URL(string: "https://audiencekit.com/terms/")!
    public static let readTerms = "Read the full terms"
    public static let accept = "I agree"
    public static let decline = "Not now"
}

private struct TermsStateResponse: Decodable, Sendable {
    struct Me: Decodable, Sendable { let termsAcceptedAt: String? }
    let me: Me?
}

private struct TermsAcceptResponse: Decodable, Sendable {
    struct Payload: Decodable, Sendable { let termsAcceptedAt: String }
    let acceptTerms: Payload
}

extension AudienceKitClient {
    /// Whether the signed-in user has agreed to the community terms. False for a guest or nobody signed in.
    public func termsAccepted() async throws -> Bool {
        try await graphQL("query TermsState { me { termsAcceptedAt } }", operationName: "TermsState",
                          as: TermsStateResponse.self).me?.termsAcceptedAt != nil
    }

    /// Records that the signed-in user agreed to the community terms (``CommunityTermsCopy``). Safe to call again.
    public func acceptTerms() async throws {
        _ = try await graphQL("mutation TermsAccept { acceptTerms(input: {}) { termsAcceptedAt } }",
                              operationName: "TermsAccept", as: TermsAcceptResponse.self)
    }
}

extension AudienceKitError {
    /// Whether the API refused a post because the user hasn't agreed to the community terms yet: `FORBIDDEN` with
    /// reason `terms_not_accepted`. Show ``CommunityTermsCopy``, call ``AudienceSession/acceptTerms()``, then retry.
    public var isTermsRequired: Bool {
        guard code == Code.forbidden, case let .string(reason)? = errors.first?.extensions?["reason"] else {
            return false
        }
        return reason == "terms_not_accepted"
    }
}
