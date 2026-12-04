#if canImport(AuthenticationServices) && (os(iOS) || os(macOS))
import AuthenticationServices
import Foundation

/// One web authentication session (`ASWebAuthenticationSession`) run to the URL it calls back with: the sign-ins'
/// shared plumbing (Facebook, Instagram, Mastodon, Google, and Velvet for Mac's Apple sign-in in the browser).
///
/// The session calls its completion on a queue of its own; on the Mac that is the SafariLaunchAgent XPC connection's
/// queue. A completion closure written inside a `@MainActor` type is main-actor isolated, and Swift checks that on
/// entry, so it trapped there (`EXC_BREAKPOINT` in `dispatch_assert_queue`: Velvet 1.0 (1648) crashed this way when
/// Apple's sign-in came back). The handler here is made outside the main actor, captures only Sendable values, and
/// resumes the waiting sign-in once; a session that fails to start and then calls its completion too is ignored.
@MainActor
public final class WebAuthenticationRun {
    public enum Failure: Error, Sendable {
        /// The session didn't start (no window to present from, or another one is up).
        case couldNotStart
        /// The session ended with neither a URL nor an error.
        case noCallback
    }

    private var session: ASWebAuthenticationSession?

    public init() {}

    /// Opens `url` and returns the callback URL with `callbackScheme`. Throws the session's own error (such as
    /// `ASWebAuthenticationSessionError.canceledLogin` when the person closes the page) or a ``Failure``.
    public func callback(from url: URL, callbackScheme: String, ephemeral: Bool,
                         presenter: ASWebAuthenticationPresentationContextProviding) async throws -> URL {
        defer { session = nil }
        return try await withCheckedThrowingContinuation { continuation in
            let once = ResumeOnce(continuation)
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: callbackScheme,
                                                     completionHandler: Self.completion(once))
            session.presentationContextProvider = presenter
            session.prefersEphemeralWebBrowserSession = ephemeral
            self.session = session
            if !session.start() { once.resume(.failure(Failure.couldNotStart)) }
        }
    }

    /// The session's completion, made outside the main actor so it carries no isolation to check.
    nonisolated static func completion(_ once: ResumeOnce) -> @Sendable (URL?, Error?) -> Void {
        { url, error in
            if let error {
                once.resume(.failure(error))
            } else if let url {
                once.resume(.success(url))
            } else {
                once.resume(.failure(Failure.noCallback))
            }
        }
    }

    /// A continuation resumed at most once, from any thread.
    final class ResumeOnce: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<URL, Error>?

        init(_ continuation: CheckedContinuation<URL, Error>) { self.continuation = continuation }

        func resume(_ result: Result<URL, Error>) {
            lock.lock()
            let waiting = continuation
            continuation = nil
            lock.unlock()
            waiting?.resume(with: result)
        }
    }
}

extension Error {
    /// Whether this is the person closing a web authentication session's page.
    public var isWebAuthenticationCancel: Bool {
        (self as? ASWebAuthenticationSessionError)?.code == .canceledLogin
    }
}
#endif
