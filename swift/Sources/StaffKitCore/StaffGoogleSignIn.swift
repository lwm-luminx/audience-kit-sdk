#if canImport(AuthenticationServices) && (os(iOS) || os(macOS))
import AudienceCore
import AuthenticationServices
import Foundation
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Sign in with Google for the staff apps, without Google's SDK: Google's consent page in a web authentication session
/// (``GoogleOAuthClient``, PKCE), then ``AudienceManagementSession/signIn(google:callbackURL:device:)`` trades the code
/// for Google's ID token and that for an AudienceKit session on the platform (`POST /v1/token/google`). The API matches
/// an existing account by the Google account's verified email, as Hot Mess and the Android staff apps do.
@MainActor
public final class StaffGoogleSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    /// AudienceKit's Google Cloud project: the iOS client (which macOS uses too; its redirect is the reversed client
    /// ID, caught by the session) and the web client the API accepts ID tokens for. An app can pass its own.
    public static let defaultClient = GoogleOAuthClient(
        clientID: "689253921795-j34inahsr2m1vjnn4nq86t9tbbdnioek.apps.googleusercontent.com",
        serverClientID: "689253921795-pt1trs3ss1fk61jmnoce5425m5t8pt7d.apps.googleusercontent.com")

    public let client: GoogleOAuthClient
    private let web = WebAuthenticationRun()

    public init(client: GoogleOAuthClient = StaffGoogleSignIn.defaultClient) {
        self.client = client
    }

    /// Opens Google's page and returns its redirect for ``AudienceManagementSession/signIn(google:callbackURL:device:)``;
    /// nil when the person closed it.
    public func authorize() async throws -> (authorization: GoogleAuthorization, callbackURL: URL)? {
        let authorization = client.authorization()
        do {
            let callback = try await web.callback(from: authorization.authorizeURL, callbackScheme: client.callbackScheme,
                                                  ephemeral: true, presenter: self)
            return (authorization, callback)
        } catch where error.isWebAuthenticationCancel {
            return nil
        }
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
