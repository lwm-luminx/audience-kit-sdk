#if os(macOS) && canImport(AuthenticationServices)
import AppKit
import AuthenticationServices

/// Facebook sign-in for the management apps on the Mac (Arbiter, Velvet): the same OAuth dialog as on iOS, in a web
/// authentication session, redirecting to fb<app ID>://authorize/ with a code for the API to exchange
/// (``AudienceManagementSession/signIn(code:redirectURI:device:)``). There's no Facebook app to switch to, and the
/// session takes its own redirect, so the app registers no URL scheme for it.
///
/// ``forLinkingPages(platform:)`` opens it with the publishing configuration for linking a Page to post as
/// (``SocialAccountsClient/linkFacebook(_:code:redirectURI:facebookAppID:pageID:)``), not ephemeral, so it reuses the
/// browser's Facebook sign-in: a venue's computer is often signed in to the venue's Page already.
@MainActor
public final class FacebookSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    public struct Credential: Sendable {
        public let code: String
        public let redirectURI: String
    }

    public let platform: ManagementPlatform
    /// This app's own URL scheme, carried in the state as on iOS.
    public let ownScheme: String?
    /// The Login for Business configuration the dialog opens with: the platform's sign-in one unless another is given,
    /// such as ``ManagementPlatform/facebookPublishLoginConfigurationID`` for linking a Page to post as.
    public let configurationID: String
    /// Whether the web session keeps no cookies: true for signing in, false for linking, which reuses the browser's
    /// Facebook sign-in.
    public let ephemeral: Bool
    private var session: ASWebAuthenticationSession?

    public init(platform: ManagementPlatform,
                ownScheme: String? = Bundle.main.object(forInfoDictionaryKey: "AudienceKitURLScheme") as? String,
                configurationID: String? = nil, ephemeral: Bool = true) {
        self.platform = platform
        self.ownScheme = ownScheme
        self.configurationID = configurationID ?? platform.facebookLoginConfigurationID
        self.ephemeral = ephemeral
    }

    /// Facebook sign-in with the platform's publishing configuration, for linking a Page and its Instagram account;
    /// nil where it has none. Same API as on iOS.
    public static func forLinkingPages(platform: ManagementPlatform) -> FacebookSignIn? {
        platform.facebookPublishLoginConfigurationID.map {
            FacebookSignIn(platform: platform, configurationID: $0, ephemeral: false)
        }
    }

    public func signIn() async throws -> Credential {
        let flow = FacebookOAuth(appID: platform.facebookAppID, configurationID: configurationID,
                                 returnScheme: ownScheme)
        return try await withCheckedThrowingContinuation { continuation in
            // A session that fails to start can still call its completion, so only the first outcome counts.
            var finished = false
            let finish: @MainActor (Result<Credential, Error>) -> Void = { result in
                guard !finished else { return }
                finished = true
                continuation.resume(with: result)
            }
            let session = ASWebAuthenticationSession(url: flow.authorizationURL,
                                                     callbackURLScheme: "fb\(platform.facebookAppID)") { [weak self] callback, error in
                Task { @MainActor in
                    self?.session = nil
                    if let error { finish(.failure(error)); return }
                    finish(Result {
                        guard let callback else { throw FacebookOAuth.OAuthError.invalidCallback }
                        return Credential(code: try flow.code(from: callback), redirectURI: flow.redirectURI)
                    })
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = ephemeral
            self.session = session
            if !session.start() {
                self.session = nil
                finish(.failure(FacebookOAuth.OAuthError.invalidCallback))
            }
        }
    }

    /// The web session takes its own redirect, so an opened URL is never one: always false. Here so apps call the
    /// same API on both platforms.
    public func handle(_ url: URL) -> Bool { false }

    public func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        NSApplication.shared.keyWindow ?? NSApplication.shared.windows.first ?? ASPresentationAnchor()
    }
}
#endif
