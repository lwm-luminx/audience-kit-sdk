import Foundation

extension AudienceSession {
    /// Signs in with a token your own app issued, for an app that already has accounts: your backend signs a
    /// short-lived JWT for the signed-in person, and this trades it for an AudienceKit session and stores it
    /// (`POST /v1/token/exchange`). Nobody signs in twice.
    ///
    /// The audience must trust your issuer first (the console's Settings, App sign-in). The token carries the `iss`
    /// and `aud` set there, your stable ID for the person as `sub`, an `exp` a few minutes away and, unless the
    /// audience turned one-time tokens off, a fresh `jti`: mint a new token for every call. The account belongs to
    /// this audience alone and is found by your issuer and `sub`, never by email.
    ///
    /// A token the API refuses (expired, wrong `aud`, already used, an issuer it doesn't trust) throws
    /// ``AudienceKitError/signInRejected``.
    @discardableResult
    public func signIn(appToken: String, device: DeviceDescription) async throws -> SignInResult {
        let body = AppTokenSignInRequest(subjectToken: appToken, host: configuration.host, device: device)
        return try await signIn(path: "/v1/token/exchange", body: try JSONEncoder().encode(body), authenticated: false)
    }
}

/// `POST /v1/token/exchange`'s body.
struct AppTokenSignInRequest: Encodable {
    var subjectToken: String
    var host: String?
    var device: DeviceDescription

    enum CodingKeys: String, CodingKey {
        case subjectToken = "subject_token"
        case host
        case device
    }
}
