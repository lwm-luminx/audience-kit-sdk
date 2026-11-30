import Foundation

// Loyalty's arithmetic, kept inside the SDK so it has no outside dependency and runs the same on Apple platforms and
// Linux: SHA-384 (FIPS 180-4), HMAC over it, and unsigned big numbers sized for RSA-2048's public operations. None of
// it handles a private key: a phone only ever blinds, unblinds and verifies (see BlindRSA).

/// SHA-384 and HMAC-SHA-384.
enum SHA384 {
    static let blockSize = 128
    static let digestSize = 48

    private static let k: [UInt64] = [
        0x428a2f98d728ae22, 0x7137449123ef65cd, 0xb5c0fbcfec4d3b2f, 0xe9b5dba58189dbbc,
        0x3956c25bf348b538, 0x59f111f1b605d019, 0x923f82a4af194f9b, 0xab1c5ed5da6d8118,
        0xd807aa98a3030242, 0x12835b0145706fbe, 0x243185be4ee4b28c, 0x550c7dc3d5ffb4e2,
        0x72be5d74f27b896f, 0x80deb1fe3b1696b1, 0x9bdc06a725c71235, 0xc19bf174cf692694,
        0xe49b69c19ef14ad2, 0xefbe4786384f25e3, 0x0fc19dc68b8cd5b5, 0x240ca1cc77ac9c65,
        0x2de92c6f592b0275, 0x4a7484aa6ea6e483, 0x5cb0a9dcbd41fbd4, 0x76f988da831153b5,
        0x983e5152ee66dfab, 0xa831c66d2db43210, 0xb00327c898fb213f, 0xbf597fc7beef0ee4,
        0xc6e00bf33da88fc2, 0xd5a79147930aa725, 0x06ca6351e003826f, 0x142929670a0e6e70,
        0x27b70a8546d22ffc, 0x2e1b21385c26c926, 0x4d2c6dfc5ac42aed, 0x53380d139d95b3df,
        0x650a73548baf63de, 0x766a0abb3c77b2a8, 0x81c2c92e47edaee6, 0x92722c851482353b,
        0xa2bfe8a14cf10364, 0xa81a664bbc423001, 0xc24b8b70d0f89791, 0xc76c51a30654be30,
        0xd192e819d6ef5218, 0xd69906245565a910, 0xf40e35855771202a, 0x106aa07032bbd1b8,
        0x19a4c116b8d2d0c8, 0x1e376c085141ab53, 0x2748774cdf8eeb99, 0x34b0bcb5e19b48a8,
        0x391c0cb3c5c95a63, 0x4ed8aa4ae3418acb, 0x5b9cca4f7763e373, 0x682e6ff3d6b2b8a3,
        0x748f82ee5defb2fc, 0x78a5636f43172f60, 0x84c87814a1f0ab72, 0x8cc702081a6439ec,
        0x90befffa23631e28, 0xa4506cebde82bde9, 0xbef9a3f7b2c67915, 0xc67178f2e372532b,
        0xca273eceea26619c, 0xd186b8c721c0c207, 0xeada7dd6cde0eb1e, 0xf57d4f7fee6ed178,
        0x06f067aa72176fba, 0x0a637dc5a2c898a6, 0x113f9804bef90dae, 0x1b710b35131c471b,
        0x28db77f523047d84, 0x32caab7b40c72493, 0x3c9ebe0a15c9bebc, 0x431d67c49c100d4c,
        0x4cc5d4becb3e42b6, 0x597f299cfc657e2a, 0x5fcb6fab3ad6faec, 0x6c44198c4a475817,
    ]

    private static let initial: [UInt64] = [
        0xcbbb9d5dc1059ed8, 0x629a292a367cd507, 0x9159015a3070dd17, 0x152fecd8f70e5939,
        0x67332667ffc00b31, 0x8eb44a8768581511, 0xdb0c2e0d64f98fa7, 0x47b5481dbefa4fa4,
    ]

    static func hash(_ message: Data) -> Data {
        var state = initial
        var padded = [UInt8](message)
        let bits = UInt64(padded.count) * 8
        padded.append(0x80)
        while padded.count % blockSize != blockSize - 16 { padded.append(0) }
        padded.append(contentsOf: [UInt8](repeating: 0, count: 8))
        for shift in stride(from: 56, through: 0, by: -8) { padded.append(UInt8((bits >> UInt64(shift)) & 0xff)) }

        var w = [UInt64](repeating: 0, count: 80)
        for block in stride(from: 0, to: padded.count, by: blockSize) {
            for i in 0 ..< 16 {
                var word: UInt64 = 0
                for byte in 0 ..< 8 { word = (word << 8) | UInt64(padded[block + i * 8 + byte]) }
                w[i] = word
            }
            for i in 16 ..< 80 {
                let s0 = rotr(w[i - 15], 1) ^ rotr(w[i - 15], 8) ^ (w[i - 15] >> 7)
                let s1 = rotr(w[i - 2], 19) ^ rotr(w[i - 2], 61) ^ (w[i - 2] >> 6)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }
            var a = state[0], b = state[1], c = state[2], d = state[3]
            var e = state[4], f = state[5], g = state[6], h = state[7]
            for i in 0 ..< 80 {
                let s1 = rotr(e, 14) ^ rotr(e, 18) ^ rotr(e, 41)
                let choice = (e & f) ^ (~e & g)
                let t1 = h &+ s1 &+ choice &+ k[i] &+ w[i]
                let s0 = rotr(a, 28) ^ rotr(a, 34) ^ rotr(a, 39)
                let majority = (a & b) ^ (a & c) ^ (b & c)
                let t2 = s0 &+ majority
                h = g; g = f; f = e; e = d &+ t1
                d = c; c = b; b = a; a = t1 &+ t2
            }
            state[0] = state[0] &+ a; state[1] = state[1] &+ b; state[2] = state[2] &+ c; state[3] = state[3] &+ d
            state[4] = state[4] &+ e; state[5] = state[5] &+ f; state[6] = state[6] &+ g; state[7] = state[7] &+ h
        }

        var digest = Data(capacity: digestSize)
        for word in state.prefix(6) {
            for shift in stride(from: 56, through: 0, by: -8) { digest.append(UInt8((word >> UInt64(shift)) & 0xff)) }
        }
        return digest
    }

    static func hmac(key: Data, message: Data) -> Data {
        var block = [UInt8](key.count > blockSize ? hash(key) : key)
        block.append(contentsOf: [UInt8](repeating: 0, count: blockSize - block.count))
        let inner = Data(block.map { $0 ^ 0x36 }) + message
        return hash(Data(block.map { $0 ^ 0x5c }) + hash(inner))
    }

    private static func rotr(_ value: UInt64, _ count: UInt64) -> UInt64 {
        (value >> count) | (value << (64 - count))
    }
}

/// An unsigned big number: 32-bit limbs, least significant first, with no leading zero limbs.
struct BigUInt: Equatable, Comparable, Sendable {
    private(set) var limbs: [UInt32]

    static let zero = BigUInt(limbs: [])
    static let one = BigUInt(limbs: [1])

    init(limbs: [UInt32]) {
        var trimmed = limbs
        while trimmed.last == 0 { trimmed.removeLast() }
        self.limbs = trimmed
    }

    /// From big-endian bytes.
    init(_ bytes: Data) {
        var limbs: [UInt32] = []
        var index = bytes.count
        let raw = [UInt8](bytes)
        while index > 0 {
            var limb: UInt32 = 0
            for offset in 0 ..< 4 where index - 1 - offset >= 0 {
                limb |= UInt32(raw[index - 1 - offset]) << UInt32(8 * offset)
            }
            limbs.append(limb)
            index -= 4
        }
        self.init(limbs: limbs)
    }

    /// Big-endian bytes, left-padded with zeros to `count`; nil when it doesn't fit.
    func bytes(count: Int) -> Data? {
        guard (bitWidth + 7) / 8 <= count else { return nil }
        var out = [UInt8](repeating: 0, count: count)
        for (index, limb) in limbs.enumerated() {
            for offset in 0 ..< 4 {
                let position = count - 1 - (index * 4 + offset)
                if position >= 0 { out[position] = UInt8((limb >> UInt32(8 * offset)) & 0xff) }
            }
        }
        return Data(out)
    }

    var isZero: Bool { limbs.isEmpty }

    var bitWidth: Int {
        guard let top = limbs.last else { return 0 }
        return limbs.count * 32 - top.leadingZeroBitCount
    }

    func bit(_ index: Int) -> Bool {
        let limb = index / 32
        return limb < limbs.count && (limbs[limb] >> UInt32(index % 32)) & 1 == 1
    }

    static func < (left: BigUInt, right: BigUInt) -> Bool {
        if left.limbs.count != right.limbs.count { return left.limbs.count < right.limbs.count }
        for index in stride(from: left.limbs.count - 1, through: 0, by: -1) where left.limbs[index] != right.limbs[index] {
            return left.limbs[index] < right.limbs[index]
        }
        return false
    }

    static func + (left: BigUInt, right: BigUInt) -> BigUInt {
        var out = [UInt32]()
        out.reserveCapacity(max(left.limbs.count, right.limbs.count) + 1)
        var carry: UInt64 = 0
        for index in 0 ..< max(left.limbs.count, right.limbs.count) {
            let sum = UInt64(index < left.limbs.count ? left.limbs[index] : 0)
                + UInt64(index < right.limbs.count ? right.limbs[index] : 0) + carry
            out.append(UInt32(sum & 0xffff_ffff))
            carry = sum >> 32
        }
        if carry > 0 { out.append(UInt32(carry)) }
        return BigUInt(limbs: out)
    }

    /// `left - right`; `right` must not be the greater.
    static func - (left: BigUInt, right: BigUInt) -> BigUInt {
        precondition(right <= left, "BigUInt subtraction would go below zero")
        var out = left.limbs
        var borrow: Int64 = 0
        for index in 0 ..< out.count {
            var difference = Int64(out[index]) - (index < right.limbs.count ? Int64(right.limbs[index]) : 0) - borrow
            borrow = difference < 0 ? 1 : 0
            if difference < 0 { difference += 1 << 32 }
            out[index] = UInt32(difference)
        }
        return BigUInt(limbs: out)
    }

    static func * (left: BigUInt, right: BigUInt) -> BigUInt {
        if left.isZero || right.isZero { return .zero }
        var out = [UInt32](repeating: 0, count: left.limbs.count + right.limbs.count)
        for (i, a) in left.limbs.enumerated() {
            var carry: UInt64 = 0
            for (j, b) in right.limbs.enumerated() {
                let product = UInt64(a) * UInt64(b) + UInt64(out[i + j]) + carry
                out[i + j] = UInt32(product & 0xffff_ffff)
                carry = product >> 32
            }
            out[i + right.limbs.count] = UInt32(carry)
        }
        return BigUInt(limbs: out)
    }

    /// Quotient and remainder (Knuth's algorithm D). `divisor` must not be zero.
    func dividedBy(_ divisor: BigUInt) -> (quotient: BigUInt, remainder: BigUInt) {
        precondition(!divisor.isZero, "BigUInt division by zero")
        if self < divisor { return (.zero, self) }
        if divisor.limbs.count == 1 { return dividedBy(limb: divisor.limbs[0]) }

        let shift = UInt32(divisor.limbs.last!.leadingZeroBitCount)
        let v = divisor.shiftedLeft(shift).limbs
        var u = shiftedLeft(shift).limbs
        if u.count == limbs.count { u.append(0) }
        let n = v.count
        let m = u.count - n - 1
        var q = [UInt32](repeating: 0, count: m + 1)
        let base: UInt64 = 1 << 32

        for j in stride(from: m, through: 0, by: -1) {
            let numerator = (UInt64(u[j + n]) << 32) | UInt64(u[j + n - 1])
            var qhat = numerator / UInt64(v[n - 1])
            var rhat = numerator % UInt64(v[n - 1])
            while qhat >= base || qhat * UInt64(v[n - 2]) > (rhat << 32) + UInt64(u[j + n - 2]) {
                qhat -= 1
                rhat += UInt64(v[n - 1])
                if rhat >= base { break }
            }
            var borrow: Int64 = 0
            var carry: UInt64 = 0
            for i in 0 ..< n {
                let product = qhat * UInt64(v[i]) + carry
                carry = product >> 32
                let difference = Int64(u[i + j]) - borrow - Int64(product & 0xffff_ffff)
                u[i + j] = UInt32(truncatingIfNeeded: difference)
                borrow = difference < 0 ? 1 : 0
            }
            let difference = Int64(u[j + n]) - borrow - Int64(carry)
            u[j + n] = UInt32(truncatingIfNeeded: difference)
            if difference < 0 {
                qhat -= 1
                var addCarry: UInt64 = 0
                for i in 0 ..< n {
                    let sum = UInt64(u[i + j]) + UInt64(v[i]) + addCarry
                    u[i + j] = UInt32(sum & 0xffff_ffff)
                    addCarry = sum >> 32
                }
                u[j + n] = UInt32(truncatingIfNeeded: UInt64(u[j + n]) + addCarry)
            }
            q[j] = UInt32(qhat)
        }
        let remainder = BigUInt(limbs: Array(u[0 ..< n])).shiftedRight(shift)
        return (BigUInt(limbs: q), remainder)
    }

    private func dividedBy(limb: UInt32) -> (quotient: BigUInt, remainder: BigUInt) {
        var q = [UInt32](repeating: 0, count: limbs.count)
        var remainder: UInt64 = 0
        for index in stride(from: limbs.count - 1, through: 0, by: -1) {
            let current = (remainder << 32) | UInt64(limbs[index])
            q[index] = UInt32(current / UInt64(limb))
            remainder = current % UInt64(limb)
        }
        return (BigUInt(limbs: q), BigUInt(limbs: [UInt32(remainder)]))
    }

    /// Shifted left by fewer than 32 bits.
    private func shiftedLeft(_ count: UInt32) -> BigUInt {
        guard count > 0 else { return self }
        var out = [UInt32](repeating: 0, count: limbs.count + 1)
        for (index, limb) in limbs.enumerated() {
            out[index] |= limb << count
            out[index + 1] = limb >> (32 - count)
        }
        return BigUInt(limbs: out)
    }

    /// Shifted right by fewer than 32 bits.
    private func shiftedRight(_ count: UInt32) -> BigUInt {
        guard count > 0 else { return self }
        var out = [UInt32](repeating: 0, count: limbs.count)
        for index in 0 ..< limbs.count {
            out[index] = limbs[index] >> count
            if index + 1 < limbs.count { out[index] |= limbs[index + 1] << (32 - count) }
        }
        return BigUInt(limbs: out)
    }

    func mod(_ modulus: BigUInt) -> BigUInt { dividedBy(modulus).remainder }

    func multiplied(by other: BigUInt, mod modulus: BigUInt) -> BigUInt { (self * other).mod(modulus) }

    /// `self ^ exponent mod modulus`, by squaring.
    func power(_ exponent: BigUInt, mod modulus: BigUInt) -> BigUInt {
        var result = BigUInt.one.mod(modulus)
        let base = mod(modulus)
        for index in stride(from: exponent.bitWidth - 1, through: 0, by: -1) {
            result = result.multiplied(by: result, mod: modulus)
            if exponent.bit(index) { result = result.multiplied(by: base, mod: modulus) }
        }
        return result
    }

    /// The inverse of `self` mod `modulus` (extended Euclid), or nil when they share a factor.
    func inverse(mod modulus: BigUInt) -> BigUInt? {
        var r0 = modulus, r1 = mod(modulus)
        // t0 and t1 as sign and magnitude: the coefficients of `self`.
        var t0 = (negative: false, value: BigUInt.zero), t1 = (negative: false, value: BigUInt.one)
        while !r1.isZero {
            let (quotient, remainder) = r0.dividedBy(r1)
            let product = quotient * t1.value
            let next: (negative: Bool, value: BigUInt)
            if t0.negative == t1.negative {
                // t0 - q*t1 with like signs: the magnitudes subtract.
                next = product <= t0.value ? (t0.negative, t0.value - product) : (!t0.negative, product - t0.value)
            } else {
                next = (t0.negative, t0.value + product)
            }
            (r0, r1) = (r1, remainder)
            (t0, t1) = (t1, next)
        }
        guard r0 == .one else { return nil }
        let reduced = t0.value.mod(modulus)
        return t0.negative && !reduced.isZero ? modulus - reduced : reduced
    }
}
