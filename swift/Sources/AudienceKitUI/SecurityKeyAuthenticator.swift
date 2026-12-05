#if canImport(AuthenticationServices) && os(iOS)
import AudienceCore
import AuthenticationServices
import UIKit

/// Security keys (a YubiKey over NFC, Lightning or USB-C) through `ASAuthorizationSecurityKeyPublicKeyCredentialProvider`
/// (iOS 15.0+). The relying party is the audience's host, which the app must list as a `webcredentials:` associated
/// domain. iOS shows its own sheet asking the person to tap or plug in the key.
@available(iOS 15.0, *)
public final class ASSecurityKeyAuthenticator: NSObject, SecurityKeyAuthenticator, @unchecked Sendable {
    override public init() {}

    public func register(relyingParty: String, challenge: Data, userName: String) async throws
        -> SecurityKeyRegistration
    {
        let provider = ASAuthorizationSecurityKeyPublicKeyCredentialProvider(relyingPartyIdentifier: relyingParty)
        let request = provider.createCredentialRegistrationRequest(
            challenge: challenge, displayName: userName, name: userName, userID: Data(UUID().uuidString.utf8)
        )
        request.credentialParameters = [ASAuthorizationPublicKeyCredentialParameters(algorithm: .ES256)]
        request.attestationPreference = .direct
        return try await perform(request) { credential in
            guard let registration = credential as? ASAuthorizationSecurityKeyPublicKeyCredentialRegistration,
                  let attestationObject = registration.rawAttestationObject
            else { throw ASAuthorizationError(.failed) }
            return SecurityKeyRegistration(credentialID: registration.credentialID,
                                           attestationObject: attestationObject,
                                           clientDataJSON: registration.rawClientDataJSON)
        }
    }

    public func assert(relyingParty: String, challenge: Data, credentialID: Data) async throws
        -> SecurityKeyAssertion
    {
        let provider = ASAuthorizationSecurityKeyPublicKeyCredentialProvider(relyingPartyIdentifier: relyingParty)
        let request = provider.createCredentialAssertionRequest(challenge: challenge)
        request.allowedCredentials = [ASAuthorizationSecurityKeyPublicKeyCredentialDescriptor(
            credentialID: credentialID, transports: ASAuthorizationSecurityKeyPublicKeyCredentialDescriptor.Transport.allSupported
        )]
        return try await perform(request) { credential in
            guard let assertion = credential as? ASAuthorizationSecurityKeyPublicKeyCredentialAssertion else {
                throw ASAuthorizationError(.failed)
            }
            return SecurityKeyAssertion(credentialID: assertion.credentialID,
                                        authenticatorData: assertion.rawAuthenticatorData,
                                        clientDataJSON: assertion.rawClientDataJSON, signature: assertion.signature)
        }
    }

    /// Runs the request on the main actor and turns its credential into a Sendable value there, so the
    /// non-Sendable `ASAuthorizationCredential` never leaves the main actor (Swift 6 region isolation).
    @MainActor
    private func perform<Value: Sendable>(
        _ request: ASAuthorizationRequest,
        unpack: @Sendable (ASAuthorizationCredential) throws -> Value
    ) async throws -> Value {
        let credential = try await authorize(request)
        return try unpack(credential)
    }

    @MainActor
    private func authorize(_ request: ASAuthorizationRequest) async throws -> ASAuthorizationCredential {
        let controller = ASAuthorizationController(authorizationRequests: [request])
        let delegate = Delegate()
        controller.delegate = delegate
        controller.presentationContextProvider = delegate
        return try await withCheckedThrowingContinuation { continuation in
            delegate.continuation = continuation
            controller.performRequests()
            // The controller holds its delegate weakly: keep it until the request finishes.
            objc_setAssociatedObject(controller, &Delegate.key, delegate, .OBJC_ASSOCIATION_RETAIN)
            withExtendedLifetime(controller) {}
        }
    }

    private final class Delegate: NSObject, ASAuthorizationControllerDelegate,
        ASAuthorizationControllerPresentationContextProviding
    {
        nonisolated(unsafe) static var key = 0
        var continuation: CheckedContinuation<ASAuthorizationCredential, Error>?

        func authorizationController(controller _: ASAuthorizationController,
                                     didCompleteWithAuthorization authorization: ASAuthorization)
        {
            continuation?.resume(returning: authorization.credential)
            continuation = nil
        }

        func authorizationController(controller _: ASAuthorizationController, didCompleteWithError error: Error) {
            continuation?.resume(throwing: error)
            continuation = nil
        }

        func presentationAnchor(for _: ASAuthorizationController) -> ASPresentationAnchor {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? ASPresentationAnchor()
        }
    }
}
@available(iOS 15.0, *)
extension TrustedDeviceAttestor {
    /// App Attest, with a Secure Enclave certificate or a security key (YubiKey) once the member enrolls one. Pass it
    /// as the session's `deviceAttestor` to offer security keys; the default attestor offers certificates only.
    public static var withSecurityKeys: TrustedDeviceAttestor {
        TrustedDeviceAttestor(fallback: AppAttestAttestor.appAttestDefault, key: SecureEnclaveTrustedDeviceKey(),
                              securityKey: ASSecurityKeyAuthenticator())
    }
}
#endif
