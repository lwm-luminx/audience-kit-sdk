import Foundation

// Room drawings (audience_kit_api doc/ROOM_DRAWINGS.md, Rick 2026-11-30): a free prize drawing for the people at a
// venue tonight. Staff open and draw it from Velvet, guests enter from Hot Mess while they're there (one entry each,
// no purchase needed), and the venue's screens show the prize, the count, the countdown and then the winner by first
// name and last initial. The API picks the winner, so every screen and phone agree.

/// A room drawing as the API sends it (`RoomDrawing`), for guests, staff and screens alike.
public struct RoomDrawing: Decodable, Sendable, Hashable, Identifiable {
    /// The API's `RoomDrawingState` values.
    public static let open = "OPEN", drawn = "DRAWN", closed = "CLOSED"

    public let id: String
    /// What the winner gets: "A bottle of bubbly".
    public let prize: String
    /// How the winner claims it: "Show this at the bar".
    public let claimNote: String?
    /// When staff said they'd draw, for the countdown; staff still press Draw.
    public let drawsAt: String?
    /// OPEN, DRAWN or CLOSED.
    public let state: String
    public let entryCount: Int
    /// The winner as the screens show them: "Jamie R.". Nil before the draw.
    public let winnerName: String?
    /// The screens' one code: the venue's drawing in Hot Mess.
    public let enterURL: String?
    /// Whether the viewer has entered; false for staff and screens.
    public let entered: Bool
    /// Whether the viewer won, so their app shows the winner card.
    public let won: Bool
    public let drawnAt: String?

    enum CodingKeys: String, CodingKey {
        case id, prize, claimNote, drawsAt, state, entryCount, winnerName, entered, won, drawnAt
        case enterURL = "enterUrl"
    }

    public init(id: String, prize: String, claimNote: String? = nil, drawsAt: String? = nil,
                state: String = RoomDrawing.open, entryCount: Int = 0, winnerName: String? = nil,
                enterURL: String? = nil, entered: Bool = false, won: Bool = false, drawnAt: String? = nil) {
        self.id = id; self.prize = prize; self.claimNote = claimNote; self.drawsAt = drawsAt; self.state = state
        self.entryCount = entryCount; self.winnerName = winnerName; self.enterURL = enterURL; self.entered = entered
        self.won = won; self.drawnAt = drawnAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        prize = try c.decode(String.self, forKey: .prize)
        claimNote = try c.decodeIfPresent(String.self, forKey: .claimNote)
        drawsAt = try c.decodeIfPresent(String.self, forKey: .drawsAt)
        state = try c.decodeIfPresent(String.self, forKey: .state) ?? Self.open
        entryCount = try c.decodeIfPresent(Int.self, forKey: .entryCount) ?? 0
        winnerName = try c.decodeIfPresent(String.self, forKey: .winnerName)
        enterURL = try c.decodeIfPresent(String.self, forKey: .enterURL)
        entered = try c.decodeIfPresent(Bool.self, forKey: .entered) ?? false
        won = try c.decodeIfPresent(Bool.self, forKey: .won) ?? false
        drawnAt = try c.decodeIfPresent(String.self, forKey: .drawnAt)
    }

    /// Taking entries.
    public var isOpen: Bool { state == Self.open }
    /// A winner is up (staff may draw again).
    public var isDrawn: Bool { state == Self.drawn }
    public var isClosed: Bool { state == Self.closed }
    /// When the draw is due, for the countdown; nil without a set time.
    public var drawDate: Date? { drawsAt.flatMap(ISO8601.date(from:)) }

    /// Seconds left until the set draw time at `now` (never below zero); nil without one.
    public func secondsLeft(at now: Date = Date()) -> TimeInterval? {
        drawDate.map { max(0, $0.timeIntervalSince(now)) }
    }

    /// "1 entry", "24 entries".
    public var entriesLabel: String { entryCount == 1 ? "1 entry" : "\(entryCount) entries" }

    /// "12:04" or "1:02:04" left, or "Drawing soon" once the time has passed; nil without a set time.
    public func countdownLabel(at now: Date = Date()) -> String? {
        guard let left = secondsLeft(at: now) else { return nil }
        if left <= 0 { return "Drawing soon" }
        let total = Int(left.rounded(.up))
        let (hours, minutes, seconds) = (total / 3600, total % 3600 / 60, total % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
                         : String(format: "%d:%02d", minutes, seconds)
    }

    /// How the winner claims it, with a default when staff left it blank.
    public var claimLabel: String {
        if let claimNote, !claimNote.isEmpty { return claimNote }
        return "Show your phone to staff to claim it."
    }

    /// The fields every client asks for.
    public static let roomDrawingFields = "id prize claimNote drawsAt state entryCount winnerName enterUrl entered won drawnAt"
}
