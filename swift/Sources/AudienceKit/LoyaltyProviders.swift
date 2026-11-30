import Foundation

#if canImport(Security)
import Security
#endif

// The seam between an app and whatever runs a venue's loyalty program (the API's doc/LOYALTY.md). An app asks
// LoyaltyProviders for a program's provider and shows what it answers; it doesn't know whether that is AudienceKit's
// blind tokens, the venue's own plastic card, or a vendor. Whichever it is, AudienceKit's servers are told nothing
// about the guest. The same as the Kotlin SDK's LoyaltyProviders.kt.

/// What to draw for the guest to show at the bar.
public enum LoyaltyPresentation: Sendable, Hashable {
    /// A QR code of this text.
    case qr(String)
    /// The venue's own card number, drawn in `format` (code128, code39, ean13, qr, pdf417 or text).
    case barcode(String, format: String)
    /// Nothing to show yet.
    case none
}

/// What a card looks like right now, whoever keeps it.
public struct LoyaltyCardState: Sendable, Hashable {
    /// Progress toward a reward, when the program counts: stamps held and stamps needed.
    public var progress: (held: Int, needed: Int)? {
        guard let held, let needed else { return nil }
        return (held, needed)
    }

    var held: Int?
    var needed: Int?
    /// Whether the guest has joined: holds a stamp, saved their card number, or enrolled with the vendor.
    public var enrolled: Bool
    public var presentation: LoyaltyPresentation

    public init(held: Int? = nil, needed: Int? = nil, enrolled: Bool, presentation: LoyaltyPresentation) {
        self.held = held
        self.needed = needed
        self.enrolled = enrolled
        self.presentation = presentation
    }
}

/// One way of running a loyalty program. Implement it to add a vendor: the adapter talks to the vendor itself,
/// identifying the guest only by ``PairwisePseudonym/id(programID:)``, and nothing passes through AudienceKit.
public protocol LoyaltyProvider: Sendable {
    /// The card as it stands.
    func state(of program: LoyaltyProgram) async throws -> LoyaltyCardState
    /// Takes what the guest scanned or typed (a stamp code, their card's number, a vendor's code).
    func accept(_ input: String, for program: LoyaltyProgram) async throws -> LoyaltyCardState
}

/// The providers an app has, by program. AudienceKit's tokens and the venue's own card are built in; register a
/// vendor's adapter under the key its programs carry (``LoyaltyProgram/vendor``).
public struct LoyaltyProviders: Sendable {
    private let wallet: LoyaltyWallet
    private let cards: LoyaltyCardNumbers
    private var vendors: [String: any LoyaltyProvider] = [:]

    public init(wallet: LoyaltyWallet, cards: LoyaltyCardNumbers) {
        self.wallet = wallet
        self.cards = cards
    }

    /// Adds a vendor's adapter.
    public mutating func register(_ provider: any LoyaltyProvider, vendor: String) {
        vendors[vendor] = provider
    }

    /// The provider for `program`; nil when this app has none for it (an unknown provider or vendor).
    public func provider(for program: LoyaltyProgram) -> (any LoyaltyProvider)? {
        switch program.provider {
        case .audienceKit: TokenLoyaltyProvider(wallet: wallet)
        case .card: CardLoyaltyProvider(cards: cards)
        case .external: program.vendor.flatMap { vendors[$0] }
        case nil: nil
        }
    }
}

/// AudienceKit's blind tokens, as a ``LoyaltyProvider``. ``LoyaltyWallet`` has the rest (claiming a reward).
public struct TokenLoyaltyProvider: LoyaltyProvider {
    let wallet: LoyaltyWallet

    public init(wallet: LoyaltyWallet) { self.wallet = wallet }

    public func state(of program: LoyaltyProgram) async throws -> LoyaltyCardState {
        try Self.state(await wallet.card(for: program))
    }

    /// `input` is the stamp code staff showed.
    public func accept(_ input: String, for program: LoyaltyProgram) async throws -> LoyaltyCardState {
        try Self.state(await wallet.collectStamp(code: input, program: program))
    }

    static func state(_ card: LoyaltyCard) -> LoyaltyCardState {
        LoyaltyCardState(held: card.stamps, needed: card.program.stampsRequired,
                         enrolled: card.stamps > 0 || !card.rewards.isEmpty,
                         presentation: card.rewards.first.map { .qr($0) } ?? .none)
    }
}

/// The venue's own card: the number the guest scanned off it, kept on the phone and drawn at the bar.
public struct CardLoyaltyProvider: LoyaltyProvider {
    let cards: LoyaltyCardNumbers

    public init(cards: LoyaltyCardNumbers) { self.cards = cards }

    public func state(of program: LoyaltyProgram) async throws -> LoyaltyCardState {
        Self.state(try cards.number(programID: program.id), program)
    }

    /// `input` is the card's number; empty forgets it.
    public func accept(_ input: String, for program: LoyaltyProgram) async throws -> LoyaltyCardState {
        let number = input.trimmingCharacters(in: .whitespacesAndNewlines)
        try cards.setNumber(number.isEmpty ? nil : number, programID: program.id)
        return Self.state(number.isEmpty ? nil : number, program)
    }

    static func state(_ number: String?, _ program: LoyaltyProgram) -> LoyaltyCardState {
        LoyaltyCardState(enrolled: number != nil,
                         presentation: number.map { .barcode($0, format: program.barcodeFormat ?? "code128") } ?? .none)
    }
}

/// The numbers of the venues' own cards this guest saved, by program, in a ``LoyaltySecretStore``.
public struct LoyaltyCardNumbers: Sendable {
    let secrets: any LoyaltySecretStore

    public init(secrets: any LoyaltySecretStore) { self.secrets = secrets }

    public func number(programID: String) throws -> String? {
        try secrets.data(for: "card:\(programID)").flatMap { String(data: $0, encoding: .utf8) }
    }

    public func setNumber(_ number: String?, programID: String) throws {
        try secrets.set(number.map { Data($0.utf8) }, for: "card:\(programID)")
    }
}

/// An ID for this guest that is stable for one program and unrelated at every other: HMAC-SHA-384 of the program's
/// ID under a random secret that is made on this phone and never leaves it. A vendor adapter gives it to the vendor
/// in place of a name, phone number or AudienceKit user ID. Two programs can't compare notes, and AudienceKit, which
/// never sees the secret or the IDs, has nothing to join.
public struct PairwisePseudonym: Sendable {
    static let secretName = "pseudonym-secret"
    let secrets: any LoyaltySecretStore

    public init(secrets: any LoyaltySecretStore) { self.secrets = secrets }

    /// The guest's ID at `programID`: 32 bytes as 64 hex characters.
    public func id(programID: String) throws -> String {
        let mac = SHA384.hmac(key: try secret(), message: Data("loyalty:\(programID.lowercased())".utf8))
        return mac.prefix(32).map { String(format: "%02x", $0) }.joined()
    }

    /// Makes every ID new: the guest leaves every vendor program at once, as far as the vendors can tell.
    public func reset() throws {
        try secrets.set(nil, for: Self.secretName)
    }

    private func secret() throws -> Data {
        if let existing = try secrets.data(for: Self.secretName), existing.count >= 32 { return existing }
        let fresh = BlindRSA.randomBytes(32)
        try secrets.set(fresh, for: Self.secretName)
        return fresh
    }
}

/// Small secrets kept on the phone, by name: ``KeychainLoyaltyStore`` on Apple platforms.
public protocol LoyaltySecretStore: Sendable {
    func data(for name: String) throws -> Data?
    /// Nil removes it.
    func set(_ data: Data?, for name: String) throws
}

extension LoyaltySecretStore {
    /// The same store, holding ``LoyaltyWallet``'s tokens too.
    public var tokens: any LoyaltyTokenStore { SecretBackedTokenStore(secrets: self) }
}

struct SecretBackedTokenStore: LoyaltyTokenStore {
    let secrets: any LoyaltySecretStore

    func holdings(programID: String) throws -> LoyaltyHoldings {
        guard let data = try secrets.data(for: "tokens:\(programID)") else { return LoyaltyHoldings() }
        return (try? JSONDecoder().decode(LoyaltyHoldings.self, from: data)) ?? LoyaltyHoldings()
    }

    func save(_ holdings: LoyaltyHoldings, programID: String) throws {
        try secrets.set(JSONEncoder().encode(holdings), for: "tokens:\(programID)")
    }
}

/// Keeps secrets in memory: for tests and previews.
public final class InMemoryLoyaltySecretStore: LoyaltySecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String: Data] = [:]

    public init() {}

    public func data(for name: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return stored[name]
    }

    public func set(_ data: Data?, for name: String) {
        lock.lock()
        defer { lock.unlock() }
        stored[name] = data
    }
}

#if canImport(Security)
/// Loyalty's secrets in the Keychain: tokens, saved card numbers and the pseudonym secret. By default they stay on
/// this device and out of backups, so a new phone starts with empty cards; `synchronizable` puts them in the guest's
/// own iCloud Keychain instead, which Apple can't read and AudienceKit never sees.
public struct KeychainLoyaltyStore: LoyaltySecretStore {
    public struct Failure: Error, Sendable, Equatable { public let status: Int32 }

    let service: String
    let synchronizable: Bool

    public init(service: String = "com.audiencekit.loyalty", synchronizable: Bool = false) {
        self.service = service
        self.synchronizable = synchronizable
    }

    private func query(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: name, kSecAttrSynchronizable as String: synchronizable]
    }

    public func data(for name: String) throws -> Data? {
        var query = query(name)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw Failure(status: status) }
        return result as? Data
    }

    public func set(_ data: Data?, for name: String) throws {
        let query = query(name)
        guard let data else {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
            return
        }
        let accessible = synchronizable ? kSecAttrAccessibleAfterFirstUnlock
            : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = accessible
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }
}
#endif
