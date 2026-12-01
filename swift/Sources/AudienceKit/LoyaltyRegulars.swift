import AudienceCore
import Foundation

#if canImport(CryptoKit)
import CryptoKit
#endif
#if canImport(Security)
import Security
#endif

// Regulars by beacon (the API's doc/LOYALTY.md, "Regulars by beacon" and "Countersigns"): a guest proves they are a
// regular and nobody keeps track of their visits. A phone in the venue trades the presence beacon's frame, a tap on
// the bar's tag, or both, for a blind-signed visit token under a key that changes every week. Visits from enough
// different weeks trade for one-time passes, and staff scan a pass like a reward.
//
// So that neither a visit nor a pass can be handed to another phone, each is tied to a key made here that can't be
// copied out (LoyaltyHolderKeys): the token's nonce is a hash of the public key, and spending the token takes a
// signature from the private one. One key per token, used once, so two tokens share nothing. The same as the Kotlin
// SDK's LoyaltyRegulars.kt.

/// Makes and uses the keys that tie a visit or a pass to this phone: P-256 keys that can't leave it
/// (``SecureEnclaveLoyaltyKeys`` on Apple devices).
public protocol LoyaltyHolderKeys: Sendable {
    /// Makes a new key, kept under `name`. Returns its public key as 65 bytes: 0x04, X, Y.
    func makeKey(named name: String) throws -> Data
    /// The key's ECDSA signature over the SHA-256 of `message`, DER encoded.
    func sign(_ message: Data, keyNamed name: String) throws -> Data
    /// Forgets a key once its token is spent or gone.
    func removeKey(named name: String)
}

/// A visit or a pass with the key it was made for.
public struct LoyaltyHeldToken: Codable, Sendable, Hashable {
    /// The token, as ``LoyaltyToken/text``.
    public var token: String
    /// The name its key is kept under in ``LoyaltyHolderKeys``.
    public var keyName: String
    /// The key's public half, 65 bytes.
    public var publicKey: Data
}

/// A trade of visits for passes that hasn't been answered yet: kept so a dropped connection asks again with the same
/// request (the server answers the same request the same way, and nothing more).
public struct LoyaltyPendingRegular: Codable, Sendable, Hashable {
    struct Blank: Codable, Sendable, Hashable {
        var keyName: String
        var publicKey: Data
        var nonce: Data
        var blinded: Data
        var inverse: Data
    }

    var keyID: String
    var visits: [LoyaltyHeldToken]
    var blanks: [Blank]
}

/// A tap on a venue's tag: what the tag put in its link, which is different for every tap and works once.
public struct LoyaltyTap: Sendable, Hashable {
    /// The tag's ID and tap counter, sealed: 32 hex characters.
    public let picc: String
    /// The tag's signature over that tap: 16 hex characters.
    public let cmac: String

    public init?(picc: String, cmac: String) {
        guard picc.count == 32, cmac.count == 16, (picc + cmac).allSatisfy(\.isHexDigit) else { return nil }
        self.picc = picc.lowercased()
        self.cmac = cmac.lowercased()
    }

    /// Reads the link the phone got from the tag (`https://audiencekit.com/t?p=…&c=…`); nil when it isn't one.
    public init?(url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String { items.first { $0.name == name }?.value ?? "" }
        self.init(picc: value("p"), cmac: value("c"))
    }
}

/// How far along a guest is toward being a regular, as this phone holds it.
public struct LoyaltyRegularStanding: Sendable, Hashable {
    public let program: LoyaltyProgram
    /// Different weeks with a visit that still counts.
    public let weeks: Int
    /// Passes held and not yet shown.
    public let passes: Int

    /// Whether there are visits in enough different weeks to become a regular.
    public var canBecomeRegular: Bool {
        guard let needed = program.regularWeeks else { return false }
        return weeks >= needed
    }
}

enum LoyaltyHolder {
    static let passPrefix = "AKP1."
    static let tradeContext = Data("audiencekit-loyalty-trade-v1".utf8) + Data([0])
    static let showContext = Data("audiencekit-loyalty-show-v1".utf8) + Data([0])
    static let step: TimeInterval = 30
    /// Passes asked for in one trade: the most the server gives.
    static let passes = 8

    /// A token's nonce for the key it is tied to: the first 32 bytes of the SHA-384 of the public key.
    static func nonce(publicKey: Data) -> Data { SHA384.hash(publicKey).prefix(LoyaltyToken.nonceSize) }

    /// What each visit signs when visits are traded: the program and the passes asked for.
    static func tradeMessage(programID: String, blinded: [Data]) -> Data {
        let joined = blinded.map { $0.base64EncodedString() }.joined(separator: ".")
        return tradeContext + Data(programID.lowercased().utf8) + Data([0]) + SHA384.hash(Data(joined.utf8))
    }

    /// What a pass signs when it is shown: itself and the half-minute.
    static func showMessage(nonce: Data, step: UInt32) -> Data {
        showContext + nonce + withUnsafeBytes(of: step.bigEndian) { Data($0) }
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

extension LoyaltyTokenService {
    func visit(programID: String, venueID: String, beaconFrame: Data?, tap: LoyaltyTap?, blinded: Data) async throws
        -> (keyID: String, blindSignature: Data)
    {
        var body: [String: Any] = ["program_id": programID, "venue_id": venueID,
                                   "blinded": blinded.base64EncodedString()]
        if let beaconFrame { body["proof"] = beaconFrame.base64EncodedString() }
        if let tap { body["tap"] = ["picc": tap.picc, "cmac": tap.cmac] }
        let (keyID, signatures) = try await postForSignatures("v1/loyalty/visits", body)
        guard let signature = signatures.first else { throw LoyaltyError.badResponse }
        return (keyID, signature)
    }

    func regulars(programID: String, visits: [[String: String]], blinded: [Data]) async throws
        -> (keyID: String, signatures: [Data])
    {
        try await postForSignatures("v1/loyalty/regulars", ["program_id": programID, "visits": visits,
                                                            "blinded": blinded.map { $0.base64EncodedString() }])
    }
}

extension LoyaltyWallet {
    /// Where the guest stands toward being a regular at `program`.
    public func regularStanding(for program: LoyaltyProgram) throws -> LoyaltyRegularStanding {
        let holdings = try store.holdings(programID: program.id)
        return LoyaltyRegularStanding(program: program, weeks: weeks(of: holdings.visits, in: program).count,
                                      passes: counted(holdings.passes, in: program).count)
    }

    /// Earns a visit at one of the program's venues. Bring what the program's ``LoyaltyProgram/regularProof`` asks
    /// for: the presence beacon's frame as just heard, a tap on the venue's tag, or both. A second visit in the same
    /// week adds nothing, so it is safe to call whenever the guest is there.
    @discardableResult
    public func collectVisit(program: LoyaltyProgram, venueID: String, beaconFrame: Data? = nil,
                             tap: LoyaltyTap? = nil) async throws -> LoyaltyRegularStanding
    {
        guard let holderKeys else { throw LoyaltyError.noHolderKeys }
        guard let proof = program.regularProof,
              proof == .tap || beaconFrame != nil, proof == .beacon || tap != nil
        else { throw LoyaltyError.noProof }
        guard let issuing = program.issuingKey(.visit) else { throw LoyaltyError.noKey }
        var holdings = try store.holdings(programID: program.id)
        // This week's visit is already held: don't spend a tap on another.
        if holdings.visits.contains(where: { LoyaltyToken($0.token)?.keyID == issuing.id.lowercased() }) {
            return try regularStanding(for: program)
        }

        let keyName = "visit-" + UUID().uuidString.lowercased()
        let publicKey = try holderKeys.makeKey(named: keyName)
        do {
            let (key, nonce, pending) = try blindToken(program, .visit,
                                                       nonce: LoyaltyHolder.nonce(publicKey: publicKey))
            let answer = try await service.visit(programID: program.id, venueID: venueID,
                                                 beaconFrame: proof == .tap ? nil : beaconFrame,
                                                 tap: proof == .beacon ? nil : tap, blinded: pending.blinded)
            let token = try finish(pending, key: key, nonce: nonce, answer: answer)
            holdings.visits.append(LoyaltyHeldToken(token: token.text, keyName: keyName, publicKey: publicKey))
            try store.save(holdings, programID: program.id)
        } catch {
            holderKeys.removeKey(named: keyName)
            throw error
        }
        return try regularStanding(for: program)
    }

    /// Trades visits from enough different weeks for a regular's passes. Safe to call again after a failed attempt:
    /// an unfinished trade is sent again as it was.
    @discardableResult
    public func becomeRegular(program: LoyaltyProgram) async throws -> LoyaltyRegularStanding {
        guard let holderKeys else { throw LoyaltyError.noHolderKeys }
        var holdings = try store.holdings(programID: program.id)
        let trade: LoyaltyPendingRegular
        if let unfinished = holdings.pendingRegular {
            trade = unfinished
        } else {
            guard let needed = program.regularWeeks else { throw LoyaltyError.noProof }
            let visits = Array(weeks(of: holdings.visits, in: program).prefix(needed))
            guard visits.count == needed else { throw LoyaltyError.notEnoughVisits }
            trade = try LoyaltyPendingRegular(keyID: (program.issuingKey(.regular)?.id ?? "").lowercased(),
                                              visits: visits, blanks: blanks(program, holderKeys))
            holdings.pendingRegular = trade
            try store.save(holdings, programID: program.id)
        }

        let blinded = trade.blanks.map(\.blinded)
        let message = LoyaltyHolder.tradeMessage(programID: program.id, blinded: blinded)
        let signed = try trade.visits.map { visit in
            try ["token": visit.token, "key": visit.publicKey.base64EncodedString(),
                 "signature": holderKeys.sign(message, keyNamed: visit.keyName).base64EncodedString()]
        }
        let answer: (keyID: String, signatures: [Data])
        do {
            answer = try await service.regulars(programID: program.id, visits: signed, blinded: blinded)
        } catch let refusal as LoyaltyRefusal {
            // The server will never sign this trade: drop it, and drop visits it says are used up or lapsed.
            holdings.pendingRegular = nil
            trade.blanks.forEach { holderKeys.removeKey(named: $0.keyName) }
            if ["spent", "expired", "not_holder"].contains(refusal.reason) { forget(trade.visits, in: &holdings) }
            try store.save(holdings, programID: program.id)
            throw refusal
        }

        guard let key = program.keys.first(where: { $0.id.lowercased() == trade.keyID }),
              let publicKey = try? BlindRSA.PublicKey(base64: key.publicKey),
              answer.signatures.count == trade.blanks.count
        else { throw LoyaltyError.badResponse }
        let passes = try zip(trade.blanks, answer.signatures).map { blank, signature in
            guard let message = LoyaltyToken.message(keyID: trade.keyID, nonce: blank.nonce) else {
                throw LoyaltyError.noKey
            }
            let pending = BlindRSA.Pending(key: publicKey, message: message, blinded: blank.blinded,
                                           inverse: BigUInt(blank.inverse))
            let token = try finish(pending, key: key, nonce: blank.nonce, answer: (answer.keyID, signature))
            return LoyaltyHeldToken(token: token.text, keyName: blank.keyName, publicKey: blank.publicKey)
        }

        holdings.pendingRegular = nil
        forget(trade.visits, in: &holdings)
        holdings.passes.append(contentsOf: passes)
        try store.save(holdings, programID: program.id)
        return try regularStanding(for: program)
    }

    /// The next pass as the text to show staff as a QR code, or nil when there is none. The text is good for about
    /// a minute: draw it again every 30 seconds while it is on screen. Call ``removePass(_:program:)`` with it once
    /// staff have scanned it.
    public func passToShow(program: LoyaltyProgram, at date: Date = Date()) throws -> String? {
        guard let holderKeys else { throw LoyaltyError.noHolderKeys }
        guard let pass = try counted(store.holdings(programID: program.id).passes, in: program).first,
              let token = LoyaltyToken(pass.token)
        else { return nil }
        let step = UInt32(date.timeIntervalSince1970 / LoyaltyHolder.step)
        let signature = try holderKeys.sign(LoyaltyHolder.showMessage(nonce: token.nonce, step: step),
                                            keyNamed: pass.keyName)
        return LoyaltyHolder.passPrefix + [String(pass.token.dropFirst(LoyaltyToken.prefix.count)),
                                           LoyaltyHolder.base64URL(pass.publicKey), String(step),
                                           LoyaltyHolder.base64URL(signature)].joined(separator: ".")
    }

    /// Forgets the pass behind `shown` (from ``passToShow(program:at:)``) once staff have scanned it.
    public func removePass(_ shown: String, program: LoyaltyProgram) throws {
        var holdings = try store.holdings(programID: program.id)
        let body = shown.dropFirst(LoyaltyHolder.passPrefix.count).split(separator: ".").first.map(String.init) ?? ""
        let gone = holdings.passes.filter { $0.token == LoyaltyToken.prefix + body }
        gone.forEach { holderKeys?.removeKey(named: $0.keyName) }
        holdings.passes.removeAll { gone.contains($0) }
        try store.save(holdings, programID: program.id)
    }

    /// Held tokens the program's current keys still honor.
    private func counted(_ held: [LoyaltyHeldToken], in program: LoyaltyProgram) -> [LoyaltyHeldToken] {
        let honored = Set(honored(held.map(\.token), by: program))
        return held.filter { honored.contains($0.token) }
    }

    /// One visit from each week that still counts: each week has its own key.
    private func weeks(of visits: [LoyaltyHeldToken], in program: LoyaltyProgram) -> [LoyaltyHeldToken] {
        var seen = Set<String>()
        return counted(visits, in: program).filter { visit in
            guard let keyID = LoyaltyToken(visit.token)?.keyID else { return false }
            return seen.insert(keyID).inserted
        }
    }

    private func blanks(_ program: LoyaltyProgram, _ holderKeys: any LoyaltyHolderKeys) throws
        -> [LoyaltyPendingRegular.Blank]
    {
        try (0 ..< LoyaltyHolder.passes).map { _ in
            let keyName = "pass-" + UUID().uuidString.lowercased()
            let publicKey = try holderKeys.makeKey(named: keyName)
            let (_, nonce, pending) = try blindToken(program, .regular,
                                                     nonce: LoyaltyHolder.nonce(publicKey: publicKey))
            guard let inverse = pending.inverse.bytes(count: pending.key.size) else { throw LoyaltyError.noKey }
            return LoyaltyPendingRegular.Blank(keyName: keyName, publicKey: publicKey, nonce: nonce,
                                               blinded: pending.blinded, inverse: inverse)
        }
    }

    private func forget(_ visits: [LoyaltyHeldToken], in holdings: inout LoyaltyHoldings) {
        visits.forEach { holderKeys?.removeKey(named: $0.keyName) }
        holdings.visits.removeAll { visits.contains($0) }
    }
}

#if canImport(CryptoKit) && canImport(Security)

/// Keys made in the Secure Enclave, which never gives up the private half: on a device without one (the Simulator)
/// they are ordinary Keychain keys. Each is kept in the Keychain under its name, for this device only.
public struct SecureEnclaveLoyaltyKeys: LoyaltyHolderKeys {
    private let service: String

    /// `service` is the Keychain service the keys are filed under.
    public init(service: String = "com.audiencekit.loyalty.holder") {
        self.service = service
    }

    public func makeKey(named name: String) throws -> Data {
        let stored: Data
        let publicKey: Data
        if SecureEnclave.isAvailable {
            let key = try SecureEnclave.P256.Signing.PrivateKey()
            (stored, publicKey) = (key.dataRepresentation, key.publicKey.x963Representation)
        } else {
            let key = P256.Signing.PrivateKey()
            (stored, publicKey) = (key.rawRepresentation, key.publicKey.x963Representation)
        }
        var item = query(name)
        SecItemDelete(item as CFDictionary)
        item[kSecValueData as String] = stored
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        return publicKey
    }

    public func sign(_ message: Data, keyNamed name: String) throws -> Data {
        var item = query(name)
        item[kSecReturnData as String] = true
        var found: CFTypeRef?
        let status = SecItemCopyMatching(item as CFDictionary, &found)
        guard status == errSecSuccess, let stored = found as? Data else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        if SecureEnclave.isAvailable {
            return try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: stored)
                .signature(for: message).derRepresentation
        }
        return try P256.Signing.PrivateKey(rawRepresentation: stored).signature(for: message).derRepresentation
    }

    public func removeKey(named name: String) {
        SecItemDelete(query(name) as CFDictionary)
    }

    private func query(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: name]
    }
}

#endif
