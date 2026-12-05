import Foundation

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Trusted devices (the API's doc/DEVICE_ATTESTATION.md, "Trusted devices"): an audience admin vouches for one member
// so they can sign in from a device App Attest won't pass, such as a jailbroken iPhone. The admin gives them a
// one-time code; the app spends it once to enroll a credential that can't be copied to another phone, then signs each
// sign-in's challenge with it in place of App Attest:
// - a certificate from the audience's CA over a P-256 key made in the Secure Enclave (``TrustedDeviceKey``), or
// - a WebAuthn security key such as a YubiKey (``SecurityKeyAuthenticator``).

/// A P-256 key that never leaves the device (the Secure Enclave on Apple devices), which a trusted-device certificate
/// is issued over. ``SecureEnclaveTrustedDeviceKey`` is the real one.
public protocol TrustedDeviceKey: Sendable {
    /// The public key as an uncompressed X9.63 point (`04 ‖ X ‖ Y`, 65 bytes), making the key first if there's none.
    func publicKey() throws -> Data
    /// An ECDSA P-256 SHA-256 signature over `data`, DER encoded (X9.62), as `SecKeyCreateSignature` makes.
    func sign(_ data: Data) throws -> Data
    /// Deletes the key, so the next ``publicKey()`` makes a new one.
    func delete()
}

/// A WebAuthn authenticator the app talks to (a YubiKey over NFC, Lightning or USB-C, or another security key).
/// ``ASSecurityKeyAuthenticator`` is the iOS one; apps can bring their own.
public protocol SecurityKeyAuthenticator: Sendable {
    /// Registers a new credential for `relyingParty` over `challenge` (the raw WebAuthn challenge bytes).
    func register(relyingParty: String, challenge: Data, userName: String) async throws -> SecurityKeyRegistration
    /// Signs `challenge` with the credential.
    func assert(relyingParty: String, challenge: Data, credentialID: Data) async throws -> SecurityKeyAssertion
}

public struct SecurityKeyRegistration: Sendable, Hashable {
    public var credentialID: Data
    public var attestationObject: Data
    public var clientDataJSON: Data

    public init(credentialID: Data, attestationObject: Data, clientDataJSON: Data) {
        self.credentialID = credentialID
        self.attestationObject = attestationObject
        self.clientDataJSON = clientDataJSON
    }
}

public struct SecurityKeyAssertion: Sendable, Hashable {
    public var credentialID: Data
    public var authenticatorData: Data
    public var clientDataJSON: Data
    public var signature: Data

    public init(credentialID: Data, authenticatorData: Data, clientDataJSON: Data, signature: Data) {
        self.credentialID = credentialID
        self.authenticatorData = authenticatorData
        self.clientDataJSON = clientDataJSON
        self.signature = signature
    }
}

/// What a trusted device enrolled: kept by a ``TrustedDeviceStore``. Nothing in it is secret: the certificate is
/// useless without the Secure Enclave key, and the security key holds its own private key.
public enum TrustedDeviceCredential: Codable, Sendable, Hashable {
    /// The certificate the audience issued, DER.
    case certificate(Data)
    /// A WebAuthn credential on a security key for the relying party (one of the audience's hosts).
    case securityKey(credentialID: Data, relyingParty: String)
}

/// Where ``TrustedDeviceAttestor`` keeps what the device enrolled.
public protocol TrustedDeviceStore: Sendable {
    func load() -> TrustedDeviceCredential?
    func save(_ credential: TrustedDeviceCredential?)
}

/// Keeps the enrolled credential in `UserDefaults`, which a backup carries to another phone: there the certificate
/// can't sign (the Secure Enclave key stays behind), the API refuses it, and the member asks for a new code.
public struct UserDefaultsTrustedDeviceStore: TrustedDeviceStore, @unchecked Sendable {
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = "com.audiencekit.trustedDevice") {
        self.defaults = defaults
        self.key = key
    }

    public func load() -> TrustedDeviceCredential? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(TrustedDeviceCredential.self, from: $0) }
    }

    public func save(_ credential: TrustedDeviceCredential?) {
        if let credential, let data = try? JSONEncoder().encode(credential) {
            defaults.set(data, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}

/// `POST /v1/token/trust`'s answer.
public struct TrustedDeviceEnrollment: Decodable, Sendable, Hashable {
    /// `certificate` or `webauthn`.
    public var kind: String
    /// What the admin called it.
    public var label: String?
    /// When the credential stops counting.
    public var expiresAt: String?
}

/// Device attestation that prefers a trusted-device credential when this device has enrolled one, and otherwise
/// asks the usual attestor (App Attest). ``AudienceSession`` uses one wrapping App Attest by default on iOS, so an app
/// only has to offer a place to enter the code (``AudienceSession/enrollTrustedDevice(code:)``).
public actor TrustedDeviceAttestor: DeviceAttestor {
    private let fallback: (any DeviceAttestor)?
    private let key: (any TrustedDeviceKey)?
    private let securityKey: (any SecurityKeyAuthenticator)?
    private let store: any TrustedDeviceStore

    public init(fallback: (any DeviceAttestor)?, key: (any TrustedDeviceKey)?,
                securityKey: (any SecurityKeyAuthenticator)? = nil,
                store: any TrustedDeviceStore = UserDefaultsTrustedDeviceStore())
    {
        self.fallback = fallback
        self.key = key
        self.securityKey = securityKey
        self.store = store
    }

    /// What this device has enrolled, if anything.
    public var credential: TrustedDeviceCredential? { store.load() }

    public func unsupportedReason() async -> String? {
        if usableCredential() != nil { return nil }
        guard let fallback else { return "no_attestor" }
        return await fallback.unsupportedReason()
    }

    public func attest(challenge: String) async throws -> DeviceAttestation {
        switch usableCredential() {
        case let .certificate(certificate)?:
            guard let key else { break }
            let signature = try key.sign(Data(challenge.utf8))
            return DeviceAttestation(platform: "certificate", challenge: challenge,
                                     certificate: certificate.base64EncodedString(),
                                     signature: signature.base64EncodedString())
        case let .securityKey(credentialID, relyingParty)?:
            guard let securityKey else { break }
            let assertion = try await securityKey.assert(relyingParty: relyingParty,
                                                         challenge: Base64URL.decode(challenge) ?? Data(challenge.utf8),
                                                         credentialID: credentialID)
            return DeviceAttestation(platform: "webauthn", challenge: challenge,
                                     signature: Base64URL.encode(assertion.signature),
                                     credentialID: Base64URL.encode(assertion.credentialID),
                                     authenticatorData: Base64URL.encode(assertion.authenticatorData),
                                     clientDataJSON: Base64URL.encode(assertion.clientDataJSON))
        case nil:
            break
        }
        guard let fallback else { return .unsupported(platform: AudienceSession.attestationPlatform, reason: "no_attestor") }
        return try await fallback.attest(challenge: challenge)
    }

    /// Forgets the App Attest key. The trusted-device credential stays: only ``forgetTrustedDevice()`` drops it.
    public func forgetKey() async {
        await fallback?.forgetKey()
    }

    /// Drops the enrolled credential (and the Secure Enclave key), so sign-ins use App Attest again.
    public func forgetTrustedDevice() {
        store.save(nil)
        key?.delete()
    }

    /// A CSR over a fresh device key, Base64 DER, for enrolling a certificate.
    func certificateSigningRequest() throws -> String {
        guard let key else { throw AudienceKitError.signInFailed(message: "This device has no secure key to enroll") }
        key.delete()
        let request = try CertificateSigningRequest.der(publicKey: key.publicKey(),
                                                        commonName: "AudienceKit trusted device",
                                                        sign: key.sign)
        return request.base64EncodedString()
    }

    func registerSecurityKey(relyingParty: String, challenge: String) async throws -> SecurityKeyRegistration {
        guard let securityKey else {
            throw AudienceKitError.signInFailed(message: "This app can't use a security key")
        }
        return try await securityKey.register(relyingParty: relyingParty,
                                              challenge: Base64URL.decode(challenge) ?? Data(challenge.utf8),
                                              userName: "Trusted device")
    }

    func save(_ credential: TrustedDeviceCredential) {
        store.save(credential)
    }

    /// The credential, when this attestor has what it takes to sign with it.
    private func usableCredential() -> TrustedDeviceCredential? {
        switch store.load() {
        case let .certificate(data)? where key != nil: .certificate(data)
        case let .securityKey(id, rp)? where securityKey != nil: .securityKey(credentialID: id, relyingParty: rp)
        default: nil
        }
    }
}

extension AudienceSession {
    /// Enrolls this device with the trusted-device code an audience admin issued, so this member can sign in where
    /// App Attest fails (a jailbroken iPhone). With `securityKey: false` the app makes a key in the Secure Enclave and
    /// the audience's CA issues a certificate over it; with `true` it registers a security key such as a YubiKey for
    /// the audience's host (the app needs it as a `webcredentials:` associated domain). Needs the session's
    /// ``deviceAttestor`` to be a ``TrustedDeviceAttestor``, as it is by default on iOS.
    @discardableResult
    public func enrollTrustedDevice(code: String, securityKey: Bool = false) async throws -> TrustedDeviceEnrollment {
        guard let attestor = deviceAttestor as? TrustedDeviceAttestor else {
            throw AudienceKitError.signInFailed(message: "This app doesn't support trusted devices")
        }
        var body: [String: Any] = ["code": code]
        if let host = configuration.host { body["host"] = host }
        let relyingParty = configuration.host ?? configuration.baseURL.host ?? ""
        if securityKey {
            guard let challenge = try await trustChallenge() else {
                throw AudienceKitError.signInFailed(message: "This audience doesn't support security keys")
            }
            let registration = try await attestor.registerSecurityKey(relyingParty: relyingParty, challenge: challenge)
            body["webauthn"] = ["rp_id": relyingParty, "challenge": challenge,
                                "credential_id": Base64URL.encode(registration.credentialID),
                                "attestation_object": Base64URL.encode(registration.attestationObject),
                                "client_data_json": Base64URL.encode(registration.clientDataJSON)]
            let enrollment = try await postTrust(body)
            await attestor.save(.securityKey(credentialID: registration.credentialID, relyingParty: relyingParty))
            return enrollment
        }
        body["csr"] = try await attestor.certificateSigningRequest()
        let (enrollment, data) = try await postTrustReturningData(body)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let encoded = object["certificate"] as? String, let certificate = Data(base64Encoded: encoded)
        else { throw AudienceKitError.decoding("The trusted-device answer had no certificate") }
        await attestor.save(.certificate(certificate))
        return enrollment
    }

    private func postTrust(_ body: [String: Any]) async throws -> TrustedDeviceEnrollment {
        try await postTrustReturningData(body).0
    }

    private func postTrustReturningData(_ body: [String: Any]) async throws -> (TrustedDeviceEnrollment, Data) {
        let request = APIRequest(method: "POST", path: "/v1/token/trust",
                                 body: try JSONSerialization.data(withJSONObject: body), authenticated: false)
        let (data, response) = try await perform(request)
        guard (200 ..< 300).contains(response.statusCode) else {
            throw AudienceKitError.signInFailed(message: RESTErrorBody.decode(data)?.message)
        }
        guard let enrollment = try? JSONDecoder().decode(TrustedDeviceEnrollment.self, from: data) else {
            throw AudienceKitError.decoding("The trusted-device answer was not understood")
        }
        return (enrollment, data)
    }

    private func trustChallenge() async throws -> String? {
        var body: [String: String] = [:]
        if let host = configuration.host { body["host"] = host }
        let request = APIRequest(method: "POST", path: "/v1/token/attestation",
                                 body: try JSONEncoder().encode(body), authenticated: false)
        let (data, response) = try await perform(request)
        guard (200 ..< 300).contains(response.statusCode) else { return nil }
        return try JSONDecoder().decode(AttestationChallenge.self, from: data).challenge
    }
}

/// Base64url without padding, as WebAuthn uses.
enum Base64URL {
    static func encode(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func decode(_ text: String) -> Data? {
        var standard = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        standard += String(repeating: "=", count: (4 - standard.count % 4) % 4)
        return Data(base64Encoded: standard)
    }
}

/// A PKCS #10 certificate signing request for a P-256 key, DER, built by hand so it works with a Secure Enclave key
/// (which signs but never exports) and on every platform the SDK builds for.
enum CertificateSigningRequest {
    static func der(publicKey: Data, commonName: String, sign: (Data) throws -> Data) throws -> Data {
        let info = DER.sequence([
            DER.integer(0),
            DER.sequence([DER.set([DER.sequence([DER.oid([2, 5, 4, 3]), DER.utf8(commonName)])])]),
            DER.sequence([DER.sequence([DER.oid([1, 2, 840, 10045, 2, 1]), DER.oid([1, 2, 840, 10045, 3, 1, 7])]),
                          DER.bitString(publicKey)]),
            DER.tagged(0, []),
        ])
        let signature = try sign(info)
        return DER.sequence([info, DER.sequence([DER.oid([1, 2, 840, 10045, 4, 3, 2])]), DER.bitString(signature)])
    }
}

/// Just enough DER to write a CSR.
enum DER {
    static func sequence(_ items: [Data]) -> Data { element(0x30, items.reduce(Data(), +)) }
    static func set(_ items: [Data]) -> Data { element(0x31, items.reduce(Data(), +)) }
    static func tagged(_ number: UInt8, _ items: [Data]) -> Data { element(0xA0 | number, items.reduce(Data(), +)) }
    static func integer(_ value: UInt8) -> Data { element(0x02, Data([value])) }
    static func utf8(_ text: String) -> Data { element(0x0C, Data(text.utf8)) }
    static func bitString(_ bytes: Data) -> Data { element(0x03, Data([0]) + bytes) }

    static func oid(_ arcs: [UInt]) -> Data {
        var body = Data([UInt8(arcs[0] * 40 + arcs[1])])
        for arc in arcs.dropFirst(2) {
            var chunk = [UInt8(arc & 0x7F)]
            var rest = arc >> 7
            while rest > 0 {
                chunk.insert(UInt8(rest & 0x7F) | 0x80, at: 0)
                rest >>= 7
            }
            body.append(contentsOf: chunk)
        }
        return element(0x06, body)
    }

    static func element(_ tag: UInt8, _ body: Data) -> Data {
        var out = Data([tag])
        let count = body.count
        if count < 0x80 {
            out.append(UInt8(count))
        } else {
            var length = [UInt8]()
            var rest = count
            while rest > 0 {
                length.insert(UInt8(rest & 0xFF), at: 0)
                rest >>= 8
            }
            out.append(0x80 | UInt8(length.count))
            out.append(contentsOf: length)
        }
        return out + body
    }
}
