import Foundation

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Proof that a sign-in comes from the audience's genuine app on a genuine device, sent with every sign-in as
/// `attestation` (the API's doc/DEVICE_ATTESTATION.md). On iOS it's App Attest (``AppAttestAttestor``); the Android
/// SDK sends Play Integrity. Each audience decides whether the API only records it or refuses sign-ins without it.
public struct DeviceAttestation: Codable, Sendable, Hashable {
    /// `ios` or `android`; `certificate` or `webauthn` for a trusted device (``TrustedDeviceAttestor``).
    public var platform: String
    /// The one-use challenge from `POST /v1/token/attestation` this proof covers.
    public var challenge: String?
    /// App Attest: the key's identifier, as `DCAppAttestService.generateKey()` returned it.
    public var keyID: String?
    /// App Attest: the attestation object of a new key, Base64.
    public var attestation: String?
    /// App Attest: an assertion signed with a key the API already knows, Base64.
    public var assertion: String?
    /// Play Integrity: the app's package name and the integrity token.
    public var packageName: String?
    public var token: String?
    /// The device can't attest (a simulator, an older OS, the service failing); ``reason`` says why.
    public var unsupported: Bool?
    public var reason: String?
    /// Trusted device, `certificate`: the certificate the audience issued, Base64 DER.
    public var certificate: String?
    /// Trusted device: the signature over the challenge (ECDSA for `certificate`; the WebAuthn assertion signature for
    /// `webauthn`), Base64.
    public var signature: String?
    /// Trusted device, `webauthn`: the security key's credential ID, authenticator data and client data, Base64url.
    public var credentialID: String?
    public var authenticatorData: String?
    public var clientDataJSON: String?

    public init(platform: String, challenge: String? = nil, keyID: String? = nil, attestation: String? = nil,
                assertion: String? = nil, packageName: String? = nil, token: String? = nil,
                unsupported: Bool? = nil, reason: String? = nil, certificate: String? = nil,
                signature: String? = nil, credentialID: String? = nil, authenticatorData: String? = nil,
                clientDataJSON: String? = nil)
    {
        self.platform = platform
        self.challenge = challenge
        self.keyID = keyID
        self.attestation = attestation
        self.assertion = assertion
        self.packageName = packageName
        self.token = token
        self.unsupported = unsupported
        self.reason = reason
        self.certificate = certificate
        self.signature = signature
        self.credentialID = credentialID
        self.authenticatorData = authenticatorData
        self.clientDataJSON = clientDataJSON
    }

    /// A device that can't attest, and why (a short word: `simulator`, `unsupported`, `attest_failed`…).
    public static func unsupported(platform: String, reason: String) -> DeviceAttestation {
        DeviceAttestation(platform: platform, unsupported: true, reason: reason)
    }

    enum CodingKeys: String, CodingKey {
        case platform, challenge, attestation, assertion, token, unsupported, reason, certificate, signature
        case keyID = "key_id"
        case packageName = "package_name"
        case credentialID = "credential_id"
        case authenticatorData = "authenticator_data"
        case clientDataJSON = "client_data_json"
    }
}

/// What a login screen shows when this device can't prove it is genuine (no App Attest on iOS, no Play Integrity on
/// Android), so nobody finds out only when a sign-in fails. ``AudienceSession/deviceAttestationNotice(host:)`` builds
/// it from what the device can do and what the audience requires.
public struct DeviceAttestationNotice: Sendable, Hashable {
    /// Why the device can't attest, a short word: `simulator`, `unsupported`, `no_attestor`.
    public let reason: String
    /// Whether the audience refuses sign-ins without attestation. When true, signing in on this device will fail.
    public let blocksSignIn: Bool
    /// A short heading for the warning.
    public let title: String
    /// What to tell the person, from the API when it sent a warning.
    public let message: String

    public init(reason: String, blocksSignIn: Bool, message: String? = nil) {
        self.reason = reason
        self.blocksSignIn = blocksSignIn
        title = blocksSignIn ? "Sign-in is blocked on this device" : "This device can't be verified"
        self.message = message ?? Self.defaultMessage(blocksSignIn: blocksSignIn)
    }

    /// The same words the API sends, for when it couldn't be reached.
    public static func defaultMessage(blocksSignIn: Bool) -> String {
        let cause = "This device can't prove it's a genuine phone running the real app "
            + "(Apple's App Attest or Google's Play Integrity isn't available on it)"
        return blocksSignIn ? cause + ", so sign-in is blocked here. Try another phone."
            : cause + ". You can still sign in for now."
    }
}

/// `deviceAttestation` in `GET /v1/token/methods`: whether the audience checks devices, and what to say to one that
/// can't attest.
struct DeviceAttestationPolicy: Decodable, Sendable {
    struct Policy: Decodable, Sendable {
        let mode: String
        let required: Bool?
        let warning: String?
    }

    let deviceAttestation: Policy?
}

/// Signs a sign-in challenge on this device. ``AudienceSession`` asks for a challenge, hands it here and sends the
/// result with the sign-in; when the API says it doesn't know the key, it calls ``forgetKey()`` and tries once more.
public protocol DeviceAttestor: Sendable {
    /// Why this device can't attest at all (`simulator`, `unsupported`), or nil when it can. When it can't, the
    /// sign-in says so without asking the API for a challenge.
    func unsupportedReason() async -> String?
    /// Proof over `challenge`. Throwing, or answering ``DeviceAttestation/unsupported(platform:reason:)``, signs in
    /// without proof, which an audience that enforces attestation refuses.
    func attest(challenge: String) async throws -> DeviceAttestation
    /// Forgets the key, so the next ``attest(challenge:)`` makes and attests a new one.
    func forgetKey() async
}

/// `POST /v1/token/attestation`'s answer.
struct AttestationChallenge: Decodable, Sendable {
    var challenge: String
    /// `off`, `report` or `enforce`; absent from older APIs.
    var mode: String?
}

extension AudienceSession {
    /// Adds `attestation` to a sign-in body when the session has an attestor and the audience checks attestation.
    /// Never fails the sign-in: when anything goes wrong it sends why, and the API decides.
    func attested(_ body: Data) async -> Data {
        guard let attestor = deviceAttestor,
              var object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        else { return body }

        let proof: DeviceAttestation
        if let reason = await attestor.unsupportedReason() {
            proof = .unsupported(platform: Self.attestationPlatform, reason: reason)
        } else {
            do {
                guard let challenge = try await attestationChallenge(), challenge.mode != "off" else { return body }
                proof = try await attestor.attest(challenge: challenge.challenge)
            } catch {
                proof = .unsupported(platform: Self.attestationPlatform, reason: "attest_failed")
            }
        }
        guard let encoded = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(proof)) else { return body }
        object["attestation"] = encoded
        return (try? JSONSerialization.data(withJSONObject: object)) ?? body
    }

    /// A fresh challenge for this audience's host; nil when the API doesn't offer attestation (an older API).
    private func attestationChallenge() async throws -> AttestationChallenge? {
        var body: [String: String] = [:]
        if let host = configuration.host { body["host"] = host }
        let request = APIRequest(method: "POST", path: "/v1/token/attestation",
                                 body: try JSONEncoder().encode(body), authenticated: false)
        let (data, response) = try await perform(request)
        guard (200 ..< 300).contains(response.statusCode) else { return nil }
        return try JSONDecoder().decode(AttestationChallenge.self, from: data)
    }

    /// The Swift SDK attests with App Attest; the Kotlin SDK sends `android`.
    static var attestationPlatform: String { "ios" }
}
