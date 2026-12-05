import Foundation
import Testing
@testable import AudienceCore
@testable import AudienceKit

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A stand-in for the Secure Enclave key: a fixed public point and signatures that say what they signed.
private final class FakeTrustedKey: TrustedDeviceKey, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var signed: [Data] = []
    private(set) var deletes = 0

    func publicKey() throws -> Data { Data([0x04] + [UInt8](repeating: 7, count: 64)) }

    func sign(_ data: Data) throws -> Data {
        lock.withLock { signed.append(data) }
        return Data("sig:".utf8) + data.prefix(8)
    }

    func delete() { lock.withLock { deletes += 1 } }
}

private final class FakeSecurityKey: SecurityKeyAuthenticator, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var challenges: [Data] = []

    func register(relyingParty _: String, challenge: Data, userName _: String) async throws -> SecurityKeyRegistration {
        lock.withLock { challenges.append(challenge) }
        return SecurityKeyRegistration(credentialID: Data([1, 2, 3]), attestationObject: Data([9]),
                                       clientDataJSON: Data(#"{"type":"webauthn.create"}"#.utf8))
    }

    func assert(relyingParty _: String, challenge: Data, credentialID: Data) async throws -> SecurityKeyAssertion {
        lock.withLock { challenges.append(challenge) }
        return SecurityKeyAssertion(credentialID: credentialID, authenticatorData: Data([5]),
                                    clientDataJSON: Data(#"{"type":"webauthn.get"}"#.utf8), signature: Data([6]))
    }
}

private final class MemoryTrustStore: TrustedDeviceStore, @unchecked Sendable {
    private let lock = NSLock()
    private var credential: TrustedDeviceCredential?
    func load() -> TrustedDeviceCredential? { lock.withLock { credential } }
    func save(_ credential: TrustedDeviceCredential?) { lock.withLock { self.credential = credential } }
}

/// App Attest stand-in that this device can't use, like a jailbroken phone failing it.
private struct NoAppAttest: DeviceAttestor {
    func unsupportedReason() async -> String? { "unsupported" }
    func attest(challenge _: String) async throws -> DeviceAttestation { .unsupported(platform: "ios", reason: "unsupported") }
    func forgetKey() async {}
}

private let device = DeviceDescription(identifier: "device-1")

private func tokenJSON(_ request: RecordedRequest) -> String {
    let base = "\(request.url.scheme!)://\(request.url.host!)"
    return #"{"token":"jwt-1","userId":"u-1","audienceId":"a-1","role":"member","endpoint":"\#(base)/v1/audiences/a-1/graphql","venueDeviceId":null,"expiresAt":null}"#
}

private func client(_ stub: Stub, attestor: TrustedDeviceAttestor) -> AudienceKitClient {
    let configuration = AudienceKitConfiguration(baseURL: stub.baseURL, host: "hotmess.social", audienceID: "a-1")
    return AudienceKitClient(configuration: configuration, credentialStore: InMemoryCredentialStore(),
                             session: stub.session, deviceAttestor: attestor)
}

private let certificate = Data([0x30, 0x82, 0x01, 0x00, 0xAB])

@Suite struct TrustedDeviceTests {
    @Test func enrollsACertificateAndSignsSignInChallengesWithIt() async throws {
        let stub = Stub { request in
            switch request.path {
            case "/v1/token/attestation":
                return .json(status: 200, body: #"{"challenge":"chal-1","expiresAt":"2026-12-05T00:00:00Z","mode":"enforce"}"#)
            case "/v1/token/trust":
                return .json(status: 200, body: #"{"kind":"certificate","label":"Sam's iPhone","expiresAt":"2028-12-05T00:00:00Z","certificate":"\#(certificate.base64EncodedString())","caCertificate":"AA=="}"#)
            default:
                return .json(status: 200, body: tokenJSON(request))
            }
        }
        let key = FakeTrustedKey()
        let store = MemoryTrustStore()
        let attestor = TrustedDeviceAttestor(fallback: NoAppAttest(), key: key, store: store)
        let session = client(stub, attestor: attestor)
        #expect(await attestor.unsupportedReason() == "unsupported")

        let enrollment = try await session.enrollTrustedDevice(code: "ABCD-EFGH-JKLM-NPQR")

        #expect(enrollment.kind == "certificate")
        #expect(store.load() == .certificate(certificate))
        let trust = try #require(stub.requests.first { $0.path == "/v1/token/trust" })
        let body = try trust.jsonBody()
        #expect(body["code"] as? String == "ABCD-EFGH-JKLM-NPQR")
        #expect(body["host"] as? String == "hotmess.social")
        let encoded = try #require(body["csr"] as? String)
        let csr = try #require(Data(base64Encoded: encoded))
        #expect(csr.first == 0x30)
        #expect(csr.range(of: try key.publicKey()) != nil)
        #expect(await attestor.unsupportedReason() == nil)

        try await session.signIn(appleIdentityToken: "apple-jwt", device: device)

        let signIn = try #require(stub.requests.first { $0.path == "/v1/token/apple" })
        let proof = try #require(try signIn.jsonBody()["attestation"] as? [String: Any])
        #expect(proof["platform"] as? String == "certificate")
        #expect(proof["challenge"] as? String == "chal-1")
        #expect(proof["certificate"] as? String == certificate.base64EncodedString())
        #expect(proof["signature"] as? String == (Data("sig:".utf8) + Data("chal-1".utf8)).base64EncodedString())
        #expect(key.signed.last == Data("chal-1".utf8))
    }

    @Test func enrollsASecurityKeyAndSignsWithIt() async throws {
        let stub = Stub { request in
            switch request.path {
            case "/v1/token/attestation":
                return .json(status: 200, body: #"{"challenge":"AQID","expiresAt":"2026-12-05T00:00:00Z","mode":"enforce"}"#)
            case "/v1/token/trust":
                return .json(status: 200, body: #"{"kind":"webauthn","credentialId":"AQID","rpId":"hotmess.social"}"#)
            default:
                return .json(status: 200, body: tokenJSON(request))
            }
        }
        let securityKey = FakeSecurityKey()
        let store = MemoryTrustStore()
        let attestor = TrustedDeviceAttestor(fallback: NoAppAttest(), key: nil, securityKey: securityKey, store: store)
        let session = client(stub, attestor: attestor)

        try await session.enrollTrustedDevice(code: "CODE", securityKey: true)

        #expect(store.load() == .securityKey(credentialID: Data([1, 2, 3]), relyingParty: "hotmess.social"))
        let body = try #require(stub.requests.first { $0.path == "/v1/token/trust" }).jsonBody()
        let webauthn = try #require(body["webauthn"] as? [String: Any])
        #expect(webauthn["rp_id"] as? String == "hotmess.social")
        #expect(webauthn["challenge"] as? String == "AQID")
        #expect(webauthn["credential_id"] as? String == "AQID")
        // The WebAuthn challenge is the API's challenge decoded from Base64url.
        #expect(securityKey.challenges.first == Data([1, 2, 3]))

        try await session.signIn(appleIdentityToken: "apple-jwt", device: device)

        let request = try #require(stub.requests.first { $0.path == "/v1/token/apple" })
        let proof = try #require(try request.jsonBody()["attestation"] as? [String: Any])
        #expect(proof["platform"] as? String == "webauthn")
        #expect(proof["credential_id"] as? String == "AQID")
        #expect(proof["authenticator_data"] as? String == "BQ")
        #expect(proof["signature"] as? String == "Bg")
    }

    @Test func fallsBackToAppAttestUntilEnrolledAndAfterForgetting() async throws {
        let store = MemoryTrustStore()
        let key = FakeTrustedKey()
        let attestor = TrustedDeviceAttestor(fallback: NoAppAttest(), key: key, store: store)
        #expect(try await attestor.attest(challenge: "c").unsupported == true)

        store.save(.certificate(certificate))
        #expect(try await attestor.attest(challenge: "c").platform == "certificate")
        await attestor.forgetKey()
        #expect(store.load() != nil)

        await attestor.forgetTrustedDevice()
        #expect(store.load() == nil)
        #expect(key.deletes == 1)
        #expect(try await attestor.attest(challenge: "c").unsupported == true)
    }

    @Test func reportsAWrongCodeAsAFailedSignIn() async throws {
        let stub = Stub { _ in
            .json(status: 422, body: #"{"error":"INVALID","message":"That trusted-device code isn't valid here any more.","reason":"trust_code_invalid"}"#)
        }
        let attestor = TrustedDeviceAttestor(fallback: nil, key: FakeTrustedKey(), store: MemoryTrustStore())
        let session = client(stub, attestor: attestor)

        await #expect(throws: AudienceKitError.signInFailed(message: "That trusted-device code isn't valid here any more.")) {
            try await session.enrollTrustedDevice(code: "WRONG")
        }
    }

    @Test func writesDEROIDsAndLongLengths() {
        #expect(DER.oid([1, 2, 840, 10045, 2, 1]) == Data([0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01]))
        let long = DER.element(0x04, Data(repeating: 0, count: 300))
        #expect(long.prefix(4) == Data([0x04, 0x82, 0x01, 0x2C]))
        #expect(Base64URL.encode(Data([0xFB, 0xFF])) == "-_8")
        #expect(Base64URL.decode("-_8") == Data([0xFB, 0xFF]))
    }
}
