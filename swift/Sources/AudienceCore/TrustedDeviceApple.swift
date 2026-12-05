import Foundation

#if canImport(Security) && (os(iOS) || os(macOS) || os(visionOS))
import Security

/// A P-256 key in the Secure Enclave for a trusted-device certificate (``TrustedDeviceKey``). It's created
/// non-exportable and only usable on this device (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`), so neither a
/// backup nor a jailbreak tweak can carry it to another phone. Simulators have no Secure Enclave: there the key is a
/// software key in the keychain, good for development only.
public struct SecureEnclaveTrustedDeviceKey: TrustedDeviceKey {
    private let tag: Data

    public init(tag: String = "com.audiencekit.trustedDeviceKey") {
        self.tag = Data(tag.utf8)
    }

    public func publicKey() throws -> Data {
        let privateKey = try existingKey() ?? makeKey()
        guard let publicKey = SecKeyCopyPublicKey(privateKey) else { throw Self.failure("no public key") }
        var error: Unmanaged<CFError>?
        guard let data = SecKeyCopyExternalRepresentation(publicKey, &error) as Data? else {
            throw error?.takeRetainedValue() ?? Self.failure("public key unreadable")
        }
        return data
    }

    public func sign(_ data: Data) throws -> Data {
        guard let privateKey = try existingKey() else { throw Self.failure("no trusted-device key") }
        var error: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(privateKey, .ecdsaSignatureMessageX962SHA256, data as CFData,
                                                    &error) as Data?
        else { throw error?.takeRetainedValue() ?? Self.failure("signing failed") }
        return signature
    }

    public func delete() {
        SecItemDelete([kSecClass: kSecClassKey, kSecAttrApplicationTag: tag] as CFDictionary)
    }

    private func existingKey() throws -> SecKey? {
        let query: [CFString: Any] = [kSecClass: kSecClassKey, kSecAttrApplicationTag: tag,
                                      kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecReturnRef: true]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let item else { throw Self.failure("keychain status \(status)") }
        return (item as! SecKey) // swiftlint:disable:this force_cast
    }

    private func makeKey() throws -> SecKey {
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
                                                           .privateKeyUsage, &error)
        else { throw error?.takeRetainedValue() ?? Self.failure("access control") }
        var attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits: 256,
            kSecPrivateKeyAttrs: [kSecAttrIsPermanent: true, kSecAttrApplicationTag: tag,
                                  kSecAttrAccessControl: access] as [CFString: Any],
        ]
        #if !targetEnvironment(simulator)
        attributes[kSecAttrTokenID] = kSecAttrTokenIDSecureEnclave
        #endif
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            throw error?.takeRetainedValue() ?? Self.failure("key creation failed")
        }
        return key
    }

    private static func failure(_ detail: String) -> Error {
        NSError(domain: "AudienceKit.TrustedDevice", code: 1, userInfo: [NSLocalizedDescriptionKey: detail])
    }
}
#endif
