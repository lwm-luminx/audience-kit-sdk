@testable import AudienceKit
import Foundation
#if canImport(Security)
import Security
#endif

/// The server's half of blind RSA, for tests: signs a blinded value with the vectors' private key (LoyaltyVectors).
///
/// It must be quick. The fake servers sign inside each stubbed request, and the plain `power` with the full private
/// exponent took 46-90 s per signature in a debug build: the loyalty card tests timed out on their own, and run in
/// parallel they held up the shared stub until about 50 other tests timed out too (M4, 2026-12-04). Apple platforms
/// use Security's raw RSA, which takes milliseconds. Elsewhere it uses the CRT parts, about four times faster than the
/// plain exponent.
enum LoyaltyTestServer {
    static let size = 256

    static func sign(_ blinded: Data) -> Data {
        #if canImport(Security)
        if let signed = securitySign(blinded) { return signed }
        #endif
        return crtSign(blinded)
    }

    static func sign(base64 blinded: String) -> String {
        sign(Data(base64Encoded: blinded) ?? Data()).base64EncodedString()
    }

    #if canImport(Security)
    // SecKey isn't Sendable; the key is created once and only read, and Security's key objects are thread-safe.
    nonisolated(unsafe) private static let privateKey: SecKey? = {
        guard let data = Data(base64Encoded: LoyaltyVectors.privateKeyPKCS1) else { return nil }
        let attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPrivate,
                                           kSecAttrKeySizeInBits: size * 8]
        return SecKeyCreateWithData(data as CFData, attributes as CFDictionary, nil)
    }()

    private static func securitySign(_ blinded: Data) -> Data? {
        guard let key = privateKey, blinded.count <= size else { return nil }
        // Raw RSA takes exactly one block: the value left-padded with zeros.
        let block = Data(repeating: 0, count: size - blinded.count) + blinded
        return SecKeyCreateSignature(key, .rsaSignatureRaw, block as CFData, nil) as Data?
    }
    #endif

    private static let p = hex(LoyaltyVectors.primePHex)
    private static let q = hex(LoyaltyVectors.primeQHex)
    private static let dP = hex(LoyaltyVectors.exponentPHex)
    private static let dQ = hex(LoyaltyVectors.exponentQHex)
    private static let qInverse = hex(LoyaltyVectors.coefficientHex)

    /// m = c^d mod pq, by the Chinese remainder theorem (Garner): two half-size powers instead of one full one.
    static func crtSign(_ blinded: Data) -> Data {
        let value = BigUInt(blinded)
        let mP = value.power(dP, mod: p)
        let mQ = value.power(dQ, mod: q)
        let difference = (mP + p - mQ.mod(p)).mod(p)
        let h = difference.multiplied(by: qInverse, mod: p)
        return (mQ + h * q).bytes(count: size)!
    }

    private static func hex(_ text: String) -> BigUInt {
        var bytes: [UInt8] = []
        var digits = Array(text)
        if digits.count % 2 == 1 { digits.insert("0", at: 0) }
        for index in stride(from: 0, to: digits.count, by: 2) {
            bytes.append(UInt8(String(digits[index ... index + 1]), radix: 16)!)
        }
        return BigUInt(Data(bytes))
    }
}
