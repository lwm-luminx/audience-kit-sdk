import Foundation

/// RSA blind signatures: RFC 9474's RSABSSA-SHA384-PSS-Deterministic, the Privacy Pass scheme, which loyalty tokens
/// use (``LoyaltyWallet``). The phone blinds a message, the server signs the blinded value without being able to read
/// it, and the phone unblinds the answer into an ordinary RSA-PSS signature. What the server signed and the signature
/// it later sees can't be matched, even by the server.
///
/// Only the public operations are here; a phone never holds a signing key.
public enum BlindRSA {
    static let saltLength = 48

    public enum Failure: Error, Sendable, Equatable {
        /// The key isn't a DER SubjectPublicKeyInfo holding an RSA key.
        case badKey
        /// The signer's answer was the wrong size or didn't verify: nothing usable came back.
        case badSignature
    }

    /// An RSA public key.
    public struct PublicKey: Sendable, Equatable {
        let modulus: BigUInt
        let exponent: BigUInt

        /// Bytes in the modulus, and so in every blinded message and signature: 256 for RSA-2048.
        public var size: Int { (modulus.bitWidth + 7) / 8 }

        /// From the DER SubjectPublicKeyInfo the API serves as Base64 (`LoyaltyKey.publicKey`).
        public init(spki: Data) throws {
            var reader = DERReader(Array(spki))
            guard var outer = reader.sequence(), outer.sequence() != nil, let bits = outer.bitString() else {
                throw Failure.badKey
            }
            var inner = DERReader(bits)
            guard var key = inner.sequence(), let modulus = key.integer(), let exponent = key.integer(),
                  modulus.bitWidth >= 2048, modulus.bit(0), exponent.bitWidth > 1
            else { throw Failure.badKey }
            self.modulus = modulus
            self.exponent = exponent
        }

        /// From its Base64 form.
        public init(base64 spki: String) throws {
            guard let data = Data(base64Encoded: spki) else { throw Failure.badKey }
            try self.init(spki: data)
        }
    }

    /// A message on its way to being signed: ``blinded`` goes to the signer, and the rest stays on the phone until
    /// ``finalize(_:blindSignature:)``.
    public struct Pending: Sendable {
        public let key: PublicKey
        public let message: Data
        /// What the signer signs: one modulus-sized number that tells it nothing about ``message``.
        public let blinded: Data
        let inverse: BigUInt
    }

    /// Blinds `message` for `key`'s holder to sign.
    public static func blind(_ message: Data, for key: PublicKey) -> Pending {
        while true {
            let salt = randomBytes(saltLength)
            let random = BigUInt(randomBytes(key.size)).mod(key.modulus)
            if let pending = blind(message, for: key, random: random, salt: salt) { return pending }
        }
    }

    /// Blinding with the randomness given, for test vectors. Nil when `random` has no inverse (never, in practice).
    static func blind(_ message: Data, for key: PublicKey, random: BigUInt, salt: Data) -> Pending? {
        guard random > .one, let inverse = random.inverse(mod: key.modulus) else { return nil }
        let encoded = BigUInt(emsaPSSEncode(message, bits: key.modulus.bitWidth - 1, salt: salt))
        let blinded = encoded.multiplied(by: random.power(key.exponent, mod: key.modulus), mod: key.modulus)
        guard let bytes = blinded.bytes(count: key.size) else { return nil }
        return Pending(key: key, message: message, blinded: bytes, inverse: inverse)
    }

    /// Unblinds the signer's answer into the signature of the pending message, and checks it is one.
    public static func finalize(_ pending: Pending, blindSignature: Data) throws -> Data {
        let key = pending.key
        guard blindSignature.count == key.size else { throw Failure.badSignature }
        let unblinded = BigUInt(blindSignature).multiplied(by: pending.inverse, mod: key.modulus)
        guard let signature = unblinded.bytes(count: key.size), verify(signature, of: pending.message, key: key)
        else { throw Failure.badSignature }
        return signature
    }

    /// Whether `signature` is `key`'s RSASSA-PSS signature (SHA-384, MGF1-SHA-384, 48-byte salt) of `message`.
    public static func verify(_ signature: Data, of message: Data, key: PublicKey) -> Bool {
        guard signature.count == key.size else { return false }
        let value = BigUInt(signature)
        guard value < key.modulus else { return false }
        let bits = key.modulus.bitWidth - 1
        guard let encoded = value.power(key.exponent, mod: key.modulus).bytes(count: (bits + 7) / 8) else {
            return false
        }
        return emsaPSSVerify(message, encoded: encoded, bits: bits)
    }

    // MARK: - EMSA-PSS (RFC 8017 9.1)

    static func emsaPSSEncode(_ message: Data, bits: Int, salt: Data) -> Data {
        let length = (bits + 7) / 8
        let hashed = SHA384.hash(Data(count: 8) + SHA384.hash(message) + salt)
        let data = Data(count: length - salt.count - hashed.count - 2) + Data([0x01]) + salt
        var masked = xor(data, mgf1(hashed, length: data.count))
        masked[masked.startIndex] &= UInt8(0xff >> (8 * length - bits))
        return masked + hashed + Data([0xbc])
    }

    static func emsaPSSVerify(_ message: Data, encoded: Data, bits: Int) -> Bool {
        let length = (bits + 7) / 8
        let hashSize = SHA384.digestSize
        guard encoded.count == length, length >= hashSize + saltLength + 2, encoded.last == 0xbc else { return false }
        let bytes = [UInt8](encoded)
        let maskedData = Data(bytes[0 ..< length - hashSize - 1])
        let hashed = Data(bytes[(length - hashSize - 1) ..< (length - 1)])
        let topMask = UInt8(0xff >> (8 * length - bits))
        guard bytes[0] & ~topMask == 0 else { return false }
        var data = [UInt8](xor(maskedData, mgf1(hashed, length: maskedData.count)))
        data[0] &= topMask
        let padding = data.count - saltLength - 1
        guard data[0 ..< padding].allSatisfy({ $0 == 0 }), data[padding] == 0x01 else { return false }
        let salt = Data(data[(padding + 1)...])
        return SHA384.hash(Data(count: 8) + SHA384.hash(message) + salt) == hashed
    }

    static func mgf1(_ seed: Data, length: Int) -> Data {
        var out = Data()
        var counter: UInt32 = 0
        while out.count < length {
            let suffix = Data([UInt8(counter >> 24), UInt8((counter >> 16) & 0xff), UInt8((counter >> 8) & 0xff),
                               UInt8(counter & 0xff)])
            out.append(SHA384.hash(seed + suffix))
            counter += 1
        }
        return Data(out.prefix(length))
    }

    static func xor(_ left: Data, _ right: Data) -> Data {
        Data(zip([UInt8](left), [UInt8](right)).map { $0 ^ $1 })
    }

    static func randomBytes(_ count: Int) -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0 ..< count).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }
}

/// Just enough DER to read an RSA SubjectPublicKeyInfo.
struct DERReader {
    private let bytes: [UInt8]
    private var position = 0

    init(_ bytes: [UInt8]) { self.bytes = bytes }

    private mutating func element(tag: UInt8) -> [UInt8]? {
        guard position + 2 <= bytes.count, bytes[position] == tag else { return nil }
        var length = Int(bytes[position + 1])
        var cursor = position + 2
        if length & 0x80 != 0 {
            let count = length & 0x7f
            guard count >= 1, count <= 4, cursor + count <= bytes.count else { return nil }
            length = bytes[cursor ..< cursor + count].reduce(0) { ($0 << 8) | Int($1) }
            cursor += count
        }
        guard cursor + length <= bytes.count else { return nil }
        position = cursor + length
        return Array(bytes[cursor ..< cursor + length])
    }

    mutating func sequence() -> DERReader? { element(tag: 0x30).map(DERReader.init) }

    /// A bit string's bytes, when it has no unused bits.
    mutating func bitString() -> [UInt8]? {
        guard let content = element(tag: 0x03), content.first == 0 else { return nil }
        return Array(content.dropFirst())
    }

    mutating func integer() -> BigUInt? {
        guard let content = element(tag: 0x02), let first = content.first, first & 0x80 == 0 else { return nil }
        return BigUInt(Data(content))
    }
}
