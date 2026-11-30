import Foundation

// A guest's side of food and drink pickup (audience_kit_api doc/PICKUP_ORDERS.md, Rick 2026-11-30): they follow the
// number on their receipt in the app, the venue's screens name the order for them (first name and initial), and they
// get a push when staff (or the venue's POS) mark it ready. The staff side is StaffKitServices' VenuePickupOrder.

/// An order the signed-in guest follows at a venue (`Venue.myPickupOrders`, `followPickupOrder`).
public struct PickupOrder: Decodable, Sendable, Hashable, Identifiable {
    public enum Status: String, Decodable, Sendable {
        /// They follow a number staff haven't started yet: it's off the screens until staff do.
        case waiting
        case making, ready, collected, canceled
    }

    /// The push for a ready order carries `kind: pickup_ready`, `venue_id` and `pickup_order_id`.
    public static let readyPushKind = "pickup_ready"

    public let id: String
    /// The number on their receipt, e.g. "42".
    public let number: String
    /// How the screens name it: "Jamie R." or a table.
    public let label: String?
    /// A few words on what it is, e.g. "2 drinks".
    public let items: String?
    /// Where to collect it; nil means the bar.
    public let pickupPoint: String?
    public let status: Status
    public let readyAt: Date?
    public let createdAt: Date?

    public init(id: String, number: String, label: String? = nil, items: String? = nil, pickupPoint: String? = nil,
                status: Status = .waiting, readyAt: Date? = nil, createdAt: Date? = nil) {
        self.id = id; self.number = number; self.label = label; self.items = items; self.pickupPoint = pickupPoint
        self.status = status; self.readyAt = readyAt; self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey { case id, number, label, items, pickupPoint, status, readyAt, createdAt }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        number = try c.decode(String.self, forKey: .number)
        label = try c.decodeIfPresent(String.self, forKey: .label)
        items = try c.decodeIfPresent(String.self, forKey: .items)
        pickupPoint = try c.decodeIfPresent(String.self, forKey: .pickupPoint)
        status = (try? c.decode(Status.self, forKey: .status)) ?? .making
        readyAt = (try c.decodeIfPresent(String.self, forKey: .readyAt)).flatMap(Self.date)
        createdAt = (try c.decodeIfPresent(String.self, forKey: .createdAt)).flatMap(Self.date)
    }

    /// Still to collect: waiting, being made, or ready.
    public var isOpen: Bool { status == .waiting || status == .making || status == .ready }

    /// Where to pick it up, for "Pick it up at the main bar".
    public var pickupPlace: String { pickupPoint.flatMap { $0.isEmpty ? nil : $0 } ?? "the bar" }

    /// One line on where it's at: "Waiting for the bar to start it", "Being made", "Ready at the bar".
    public var statusLine: String {
        switch status {
        case .waiting: return "Waiting for the bar to start it"
        case .making: return "Being made"
        case .ready: return "Ready! Pick it up at \(pickupPlace)"
        case .collected: return "Collected"
        case .canceled: return "Canceled"
        }
    }

    /// An order number as a guest types or scans it: "#42 " -> "42"; nil when there's nothing to follow. The API
    /// does the same, so this only keeps the button honest.
    public static func normalizedNumber(_ text: String) -> String? {
        var number = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if number.hasPrefix("#") { number.removeFirst() }
        number = number.trimmingCharacters(in: .whitespaces).uppercased()
        return number.isEmpty || number.count > 12 ? nil : number
    }

    static func date(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }

    public static let pickupOrderFields = "id number label items pickupPoint status readyAt createdAt"
}
