import Foundation

/// A guest sign-in to the general app (``AudienceSession/signInAsGuest(device:)``).
public struct GuestSignIn: Sendable, Hashable {
    /// The guest's session, stored and in use.
    public let credential: Credential
    /// The demo room, and where to pretend the guest is when they're at no venue. Nil before the demo exists.
    public let demo: GuestDemo?

    public init(credential: Credential, demo: GuestDemo?) {
        self.credential = credential
        self.demo = demo
    }
}

/// The general app's demo room (The Review Room) and the point the app reports to be in it.
public struct GuestDemo: Codable, Sendable, Hashable {
    public let venueId: String
    public let latitude: Double
    public let longitude: Double

    public init(venueId: String, latitude: Double, longitude: Double) {
        self.venueId = venueId
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// What a scanned QR code names, and where to open it (``AudienceSession/scannedCode(_:)``).
public struct ScannedCode: Codable, Sendable, Hashable {
    /// Where the app should open it.
    public enum Destination: String, Codable, Sendable {
        /// Open it here: the venue is in the general app.
        case tonight
        /// Send them to the venue's own audience app (``ScannedCode/audience``).
        case audienceApp = "audience_app"
        /// Open ``ScannedCode/webUrl`` in the browser.
        case web
    }

    /// The audience app a venue belongs to, with its store pages.
    public struct AudienceApp: Codable, Sendable, Hashable {
        public let name: String
        public let subdomain: String
        public let iosBundleId: String?
        public let appStoreUrl: URL?
        public let androidPackage: String?
        public let playStoreUrl: URL?
    }

    /// `venue`, `event` or `help` (a safety poster).
    public let kind: String
    public let venueId: String?
    public let eventId: String?
    /// A safety poster's code: open the venue's Need help with it.
    public let helpCode: String?
    public let opensIn: Destination
    /// Whether the general app lists the venue, so "Continue here" can be offered beside ``audience``.
    public let listedInTonight: Bool
    public let webUrl: URL
    public let audience: AudienceApp?
}

extension AudienceKitError {
    /// Whether the API refused a guest (``AudienceSession/signInAsGuest(device:)``) something that needs an account:
    /// `FORBIDDEN` with reason `sign_in_required`. Offer sign-in.
    public var isSignInRequired: Bool {
        guard code == Code.forbidden, case let .string(reason)? = errors.first?.extensions?["reason"] else {
            return false
        }
        return reason == "sign_in_required"
    }
}
