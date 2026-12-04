import Foundation

/// The browser half of linking a Mastodon account for posting (the API's `startSocialMastodon` and
/// `/v1/social/mastodon/callback`): the person signs in on their own Mastodon server and allows AudienceKit to post,
/// the API keeps the token, and the session ends at `audiencekit-social://mastodon` with the linked handle
/// (``handle(from:)``). No app review on any server, so it works for everyone.
public enum MastodonLink {
    public enum LinkError: Error, LocalizedError, Equatable {
        /// They cancelled, or didn't allow AudienceKit on their server.
        case declined
        /// The API couldn't finish linking; its reason, when it gave one.
        case failed(String?)
        case invalidCallback

        public var errorDescription: String? {
            switch self {
            case .declined: "Mastodon linking was cancelled."
            case .failed(let reason): reason ?? "Mastodon linking didn’t finish. Try again."
            case .invalidCallback: "Mastodon linking didn’t finish. Try again."
            }
        }
    }

    /// The scheme the API's callback comes back on.
    public static let callbackScheme = "audiencekit-social"

    /// The linked handle (name@server) in the API's callback, or why there is none.
    public static func handle(from callback: URL) throws -> String {
        guard callback.scheme == callbackScheme,
              let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems
        else { throw LinkError.invalidCallback }
        let value = { (name: String) in items.first(where: { $0.name == name })?.value.flatMap { $0.isEmpty ? nil : $0 } }
        if let handle = value("handle") { return handle }
        if value("error") == "access_denied" { throw LinkError.declined }
        if value("error") != nil { throw LinkError.failed(value("error_description")) }
        throw LinkError.invalidCallback
    }
}

#if canImport(AuthenticationServices) && (os(iOS) || os(macOS))
import AuthenticationServices
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Runs a Mastodon server's sign-in page (from ``SocialAccountsClient``'s `mastodonAuthorizationURL`) in a web
/// authentication session and returns the handle the API linked. The session catches the `audiencekit-social`
/// callback itself, so the apps register no URL scheme for it. Not ephemeral: people are often already signed in to
/// their server in Safari.
@MainActor
public final class MastodonSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    private let web = WebAuthenticationRun()

    public override init() { super.init() }

    public func link(authorizationURL: URL) async throws -> String {
        let callback: URL
        do {
            callback = try await web.callback(from: authorizationURL, callbackScheme: MastodonLink.callbackScheme,
                                              ephemeral: false, presenter: self)
        } catch is WebAuthenticationRun.Failure {
            throw MastodonLink.LinkError.invalidCallback
        } catch where error.isWebAuthenticationCancel {
            throw MastodonLink.LinkError.declined
        }
        return try MastodonLink.handle(from: callback)
    }

    public func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        #if canImport(UIKit)
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow) ?? ASPresentationAnchor()
        #else
        NSApplication.shared.keyWindow ?? NSApplication.shared.windows.first ?? ASPresentationAnchor()
        #endif
    }
}
#endif
