import Foundation

/// The browser half of linking a Threads profile for posting (the API's `startSocialThreads` and
/// `/v1/social/threads/callback`): the person signs in to Threads and allows AudienceKit to post, the API keeps the
/// token, and the session ends at `audiencekit-social://threads` with the linked username (``handle(from:)``). Until
/// Meta's App Review passes, only Threads testers on AudienceKit's Threads app can link; the API's refusal says so.
public enum ThreadsLink {
    public enum LinkError: Error, LocalizedError, Equatable {
        /// They cancelled, or didn't allow AudienceKit to post.
        case declined
        /// The API couldn't finish linking; its reason, when it gave one.
        case failed(String?)
        case invalidCallback

        public var errorDescription: String? {
            switch self {
            case .declined: "Threads linking was cancelled."
            case .failed(let reason): reason ?? "Threads linking didn’t finish. Try again."
            case .invalidCallback: "Threads linking didn’t finish. Try again."
            }
        }
    }

    /// The scheme the API's callback comes back on (the same as Mastodon's).
    public static let callbackScheme = "audiencekit-social"

    /// The linked username in the API's callback, or why there is none.
    public static func handle(from callback: URL) throws -> String {
        guard callback.scheme == callbackScheme, callback.host == "threads",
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

/// Runs Threads' sign-in page (from ``SocialAccountsClient``'s `threadsAuthorizationURL`) in a web authentication
/// session and returns the username the API linked. The session catches the `audiencekit-social` callback itself, so
/// the apps register no URL scheme for it. Not ephemeral: people are often already signed in to Threads in Safari.
@MainActor
public final class ThreadsSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    private let web = WebAuthenticationRun()

    public override init() { super.init() }

    public func link(authorizationURL: URL) async throws -> String {
        let callback: URL
        do {
            callback = try await web.callback(from: authorizationURL, callbackScheme: ThreadsLink.callbackScheme,
                                              ephemeral: false, presenter: self)
        } catch is WebAuthenticationRun.Failure {
            throw ThreadsLink.LinkError.invalidCallback
        } catch where error.isWebAuthenticationCancel {
            throw ThreadsLink.LinkError.declined
        }
        return try ThreadsLink.handle(from: callback)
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
