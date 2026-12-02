import Foundation
import AudienceCore
import StaffKitCore

// How a venue's boards are laid out and how its screens look (audience_kit_api doc/VENUE_DISPLAYS.md, "Layouts and
// venue themes"; Rick 2026-11-30: "left or right side chat and a few different board layouts so they dont all look the
// same at every venue", "theme colors per venue", "venue logo / overlays", "a custom layout editor").
//
// These are read in their own query (`venueScreenLook`), not with the display: a server from before them would turn
// the whole display away. A screen reads its look when its display arrives or changes (a theme or layout change tells
// every screen at the venue) and keeps the usual look when the read fails.

/// How a board is laid out (`BoardLayout`).
public enum StaffBoardLayout: String, Codable, Sendable, CaseIterable, Identifiable {
    case classic = "CLASSIC"
    case timeline = "TIMELINE"
    case spotlight = "SPOTLIGHT"
    case custom = "CUSTOM"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .classic: "Classic"
        case .timeline: "Timeline"
        case .spotlight: "Spotlight"
        case .custom: "Custom"
        }
    }

    public var summary: String {
        switch self {
        case .classic: "The lineup beside the chat"
        case .timeline: "The night as cards across the top, a wide chat below"
        case .spotlight: "Who’s on now, large, with chat along the bottom"
        case .custom: "One of the venue’s own layouts"
        }
    }
}

/// Which side of a board the chat sits on (`ChatSide`).
public enum StaffChatSide: String, Codable, Sendable, CaseIterable, Identifiable {
    case left = "LEFT"
    case right = "RIGHT"

    public var id: String { rawValue }
    public var title: String { self == .left ? "Left" : "Right" }
}

/// How a venue's screens look (`ScreenTheme`). Nil colours mean the screens' usual look.
public struct StaffScreenTheme: Codable, Sendable, Hashable {
    /// A type style each app maps to fonts it has (`ScreenFont`).
    public enum Font: String, Codable, Sendable, CaseIterable, Identifiable {
        case system = "SYSTEM", rounded = "ROUNDED", serif = "SERIF", condensed = "CONDENSED", mono = "MONO"
        case display = "DISPLAY"

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .system: "Standard"
            case .rounded: "Rounded"
            case .serif: "Serif"
            case .condensed: "Condensed"
            case .mono: "Typewriter"
            case .display: "Bold display"
            }
        }
    }

    /// Where the logo goes (`ScreenCorner`).
    public enum Corner: String, Codable, Sendable, CaseIterable, Identifiable {
        case topLeft = "TOP_LEFT", topRight = "TOP_RIGHT", bottomLeft = "BOTTOM_LEFT", bottomRight = "BOTTOM_RIGHT"

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .topLeft: "Top left"
            case .topRight: "Top right"
            case .bottomLeft: "Bottom left"
            case .bottomRight: "Bottom right"
            }
        }

        public var isTop: Bool { self == .topLeft || self == .topRight }
        public var isLeading: Bool { self == .topLeft || self == .bottomLeft }
    }

    /// "#rrggbb" or nil.
    public var accentColor: String?
    public var secondColor: String?
    public var backgroundColor: String?
    public var textColor: String?
    public var font: Font
    public var logoUrl: String?
    public var logoCorner: Corner
    public var overlayUrl: String?
    /// Whether the venue set anything.
    public var custom: Bool

    public init(accentColor: String? = nil, secondColor: String? = nil, backgroundColor: String? = nil,
                textColor: String? = nil, font: Font = .system, logoUrl: String? = nil,
                logoCorner: Corner = .topRight, overlayUrl: String? = nil, custom: Bool = false) {
        self.accentColor = accentColor; self.secondColor = secondColor; self.backgroundColor = backgroundColor
        self.textColor = textColor; self.font = font; self.logoUrl = logoUrl; self.logoCorner = logoCorner
        self.overlayUrl = overlayUrl; self.custom = custom
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accentColor = try c.decodeIfPresent(String.self, forKey: .accentColor)
        secondColor = try c.decodeIfPresent(String.self, forKey: .secondColor)
        backgroundColor = try c.decodeIfPresent(String.self, forKey: .backgroundColor)
        textColor = try c.decodeIfPresent(String.self, forKey: .textColor)
        font = (try c.decodeIfPresent(String.self, forKey: .font)).flatMap(Font.init) ?? .system
        logoUrl = try c.decodeIfPresent(String.self, forKey: .logoUrl)
        logoCorner = (try c.decodeIfPresent(String.self, forKey: .logoCorner)).flatMap(Corner.init) ?? .topRight
        overlayUrl = try c.decodeIfPresent(String.self, forKey: .overlayUrl)
        custom = try c.decodeIfPresent(Bool.self, forKey: .custom) ?? false
    }

    /// The usual look.
    public static let standard = StaffScreenTheme()

    /// A "#rrggbb" colour as red, green and blue from 0 to 1, or nil when it isn't one.
    public static func rgb(_ hex: String?) -> (red: Double, green: Double, blue: Double)? {
        guard var text = hex?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        return (Double((value >> 16) & 0xFF) / 255, Double((value >> 8) & 0xFF) / 255, Double(value & 0xFF) / 255)
    }

    /// Whether dark text reads better than light on this colour (relative luminance over about 0.45).
    public static func prefersDarkText(on hex: String?) -> Bool {
        guard let (r, g, b) = rgb(hex) else { return false }
        func linear(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b) > 0.45
    }
}

/// One of a venue's own board layouts (`ScreenLayout`): blocks on a grid over a 16:9 screen.
public struct StaffScreenLayout: Codable, Sendable, Hashable, Identifiable {
    /// What a block shows (`ScreenBlockKind`).
    public enum Kind: String, Codable, Sendable, CaseIterable, Identifiable {
        case lineup = "LINEUP", chat = "CHAT", code = "CODE", nowPlaying = "NOW_PLAYING", logo = "LOGO"
        case clock = "CLOCK", spotlight = "SPOTLIGHT", posters = "POSTERS"

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .lineup: "Lineup"
            case .chat: "Chat"
            case .code: "QR code"
            case .nowPlaying: "Now playing"
            case .logo: "Logo"
            case .clock: "Clock"
            case .spotlight: "On stage"
            case .posters: "Posters"
            }
        }

        /// An SF Symbol for the editor's palette.
        public var symbol: String {
            switch self {
            case .lineup: "list.bullet.rectangle"
            case .chat: "bubble.left.and.bubble.right"
            case .code: "qrcode"
            case .nowPlaying: "music.note"
            case .logo: "seal"
            case .clock: "clock"
            case .spotlight: "star.circle"
            case .posters: "photo.on.rectangle"
            }
        }

        /// The size a block starts at when dropped on the grid, in cells.
        public var startingSize: (w: Int, h: Int) {
            switch self {
            case .lineup: (5, 5)
            case .chat: (4, 6)
            case .code: (2, 2)
            case .nowPlaying: (4, 2)
            case .logo: (2, 1)
            case .clock: (3, 1)
            case .spotlight: (6, 4)
            case .posters: (4, 4)
            }
        }
    }

    public struct Block: Codable, Sendable, Hashable, Identifiable {
        public var type: Kind
        public var x: Int
        public var y: Int
        public var w: Int
        public var h: Int

        /// Blocks never overlap, so a block's corner names it.
        public var id: String { "\(x),\(y)" }

        public init(type: Kind, x: Int, y: Int, w: Int, h: Int) {
            self.type = type; self.x = x; self.y = y; self.w = w; self.h = h
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            // A block this build doesn't know shows the posters, the least harmful stand-in.
            type = Kind(rawValue: try c.decode(String.self, forKey: .type)) ?? .posters
            x = try c.decode(Int.self, forKey: .x); y = try c.decode(Int.self, forKey: .y)
            w = try c.decode(Int.self, forKey: .w); h = try c.decode(Int.self, forKey: .h)
        }

        public func overlaps(_ other: Block) -> Bool {
            x < other.x + other.w && other.x < x + w && y < other.y + other.h && other.y < y + h
        }

        var input: GraphQLValue {
            .object(["type": .string(type.rawValue), "x": .int(x), "y": .int(y), "w": .int(w), "h": .int(h)])
        }
    }

    public static let columnRange = 4...24
    public static let rowRange = 3...16

    public let id: String
    public var name: String
    public var columns: Int
    public var rows: Int
    public var blocks: [Block]

    public init(id: String, name: String, columns: Int = 12, rows: Int = 8, blocks: [Block] = StaffScreenLayout.starting) {
        self.id = id; self.name = name; self.columns = columns; self.rows = rows; self.blocks = blocks
    }

    /// What a new layout starts as, the API's default: lineup on the left, chat on the right.
    public static let starting: [Block] = [
        Block(type: .logo, x: 0, y: 0, w: 2, h: 1), Block(type: .clock, x: 2, y: 0, w: 5, h: 1),
        Block(type: .lineup, x: 0, y: 1, w: 7, h: 5), Block(type: .code, x: 0, y: 6, w: 2, h: 2),
        Block(type: .nowPlaying, x: 2, y: 6, w: 5, h: 2), Block(type: .chat, x: 7, y: 0, w: 5, h: 8),
    ]

    /// Why the server would turn these blocks away, or nil when they're fine (the same rules: on the grid, no
    /// overlaps, one code at most).
    public func problem() -> String? {
        if blocks.isEmpty { return "Add at least one block." }
        if blocks.filter({ $0.type == .code }).count > 1 { return "Only one QR code per screen." }
        for block in blocks where block.w < 1 || block.h < 1 || block.x < 0 || block.y < 0
            || block.x + block.w > columns || block.y + block.h > rows {
            return "\(block.type.title) goes off the grid."
        }
        for (i, a) in blocks.enumerated() {
            for b in blocks[(i + 1)...] where a.overlaps(b) { return "\(a.type.title) and \(b.type.title) overlap." }
        }
        return nil
    }

    /// Whether a block could sit here: on the grid and clear of every other block (`ignoring` the one being moved).
    public func fits(_ block: Block, ignoring index: Int? = nil) -> Bool {
        guard block.x >= 0, block.y >= 0, block.w >= 1, block.h >= 1, block.x + block.w <= columns,
              block.y + block.h <= rows else { return false }
        return !blocks.enumerated().contains { $0.offset != index && $0.element.overlaps(block) }
    }

    /// The first spot a block of this size fits, top left first, or nil when the grid has no room.
    public func firstSpot(for kind: Kind) -> Block? {
        let start = kind.startingSize
        // Its starting size, then smaller, down to one cell.
        for shrink in 0..<max(start.w, start.h) {
            let w = max(1, start.w - shrink), h = max(1, start.h - shrink)
            for y in 0..<rows {
                for x in 0..<columns {
                    let block = Block(type: kind, x: x, y: y, w: w, h: h)
                    if fits(block) { return block }
                }
            }
        }
        return nil
    }
}

/// Everything a screen needs for its look: the theme, its board entries' layout and chat side, and the custom layouts
/// they draw.
public struct StaffScreenLook: Sendable, Hashable {
    public struct BoardStyle: Codable, Sendable, Hashable {
        public var layout: StaffBoardLayout
        public var chatSide: StaffChatSide
        public var layoutId: String?

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            layout = (try c.decodeIfPresent(String.self, forKey: .layout)).flatMap(StaffBoardLayout.init) ?? .classic
            chatSide = (try c.decodeIfPresent(String.self, forKey: .chatSide)).flatMap(StaffChatSide.init) ?? .right
            layoutId = try c.decodeIfPresent(String.self, forKey: .layoutId)
        }

        public init(layout: StaffBoardLayout = .classic, chatSide: StaffChatSide = .right, layoutId: String? = nil) {
            self.layout = layout; self.chatSide = chatSide; self.layoutId = layoutId
        }
    }

    public var theme: StaffScreenTheme
    /// The venue's own layouts.
    public var layouts: [StaffScreenLayout]
    /// The display's ranking entries' styles, in ranking order.
    public var styles: [BoardStyle]

    public init(theme: StaffScreenTheme = .standard, layouts: [StaffScreenLayout] = [], styles: [BoardStyle] = []) {
        self.theme = theme; self.layouts = layouts; self.styles = styles
    }

    public static let standard = StaffScreenLook()

    public func layout(id: String?) -> StaffScreenLayout? { id.flatMap { id in layouts.first { $0.id == id } } }
}

extension Array where Element == StaffVenueDisplay.Entry {
    /// The entries with each one's layout and chat side from `styles` (by position), marked as read from the server.
    public func applying(_ styles: [StaffScreenLook.BoardStyle]) -> [StaffVenueDisplay.Entry] {
        var entries = self
        for index in entries.indices where index < styles.count {
            entries[index].layout = styles[index].layout
            entries[index].chatSide = styles[index].chatSide
            entries[index].layoutId = styles[index].layoutId
            entries[index].styled = true
        }
        return entries
    }
}

extension StaffVenueDisplay {
    /// The display with each ranking entry's layout and chat side from its look (matched by position, as both come
    /// from the same ranking).
    public func applying(_ look: StaffScreenLook) -> StaffVenueDisplay {
        var display = self
        display.ranking = ranking.applying(look.styles)
        return display
    }

}

extension VenueManagementClient {
    static let screenThemeFields = "accentColor secondColor backgroundColor textColor font logoUrl logoCorner overlayUrl custom"
    static let screenLayoutFields = "id name columns rows blocks { type x y w h }"

    /// A screen's look: the venue's theme and layouts, and (with `displayID`) that display's board styles. Throws on a
    /// server from before themes; a screen keeps ``StaffScreenLook/standard`` then.
    public func venueScreenLook(venueID: String, displayID: String? = nil) async throws -> StaffScreenLook {
        struct Display: Decodable, Sendable { let id: String; let ranking: [StaffScreenLook.BoardStyle] }
        struct Venue: Decodable, Sendable {
            let screenTheme: StaffScreenTheme?
            let screenLayouts: [StaffScreenLayout]
            let displays: [Display]
        }
        struct Venues: Decodable, Sendable { let venue: Venue? }
        struct Response: Decodable, Sendable { let venues: Venues }
        let response = try await session.graphQL("""
            query StaffVenueScreenLook($id: ID!) { venues { venue(id: $id) { \
            screenTheme { \(Self.screenThemeFields) } screenLayouts { \(Self.screenLayoutFields) } \
            displays { id ranking { layout chatSide layoutId } } } } }
            """, variables: ["id": .string(venueID)], as: Response.self)
        guard let venue = response.venues.venue else { return .standard }
        let styles = displayID.flatMap { id in venue.displays.first { $0.id == id }?.ranking } ?? []
        return StaffScreenLook(theme: venue.screenTheme ?? .standard, layouts: venue.screenLayouts, styles: styles)
    }

    /// Whether the venue has an unanswered (open) safety alert right now (including practice alerts), for screens
    /// drawing the discreet lower-right corner highlight. Asked on its own so a server from before the field leaves
    /// the display and theme working.
    public func venueOpenSafetyAlert(venueID: String) async throws -> Bool {
        struct Venue: Decodable, Sendable { let openSafetyAlert: Bool }
        struct Venues: Decodable, Sendable { let venue: Venue? }
        struct Response: Decodable, Sendable { let venues: Venues }
        let response = try await session.graphQL("""
            query StaffVenueOpenSafetyAlert($id: ID!) { venues { venue(id: $id) { openSafetyAlert } } }
            """, variables: ["id": .string(venueID)], as: Response.self)
        return response.venues.venue?.openSafetyAlert ?? false
    }

    /// The board styles of a screen group's ranking, for an editor showing a group.
    public func venueDisplayGroupStyles(venueID: String, groupID: String) async throws -> [StaffScreenLook.BoardStyle] {
        struct Group: Decodable, Sendable { let id: String; let ranking: [StaffScreenLook.BoardStyle] }
        struct Venue: Decodable, Sendable { let displayGroups: [Group] }
        struct Venues: Decodable, Sendable { let venue: Venue? }
        struct Response: Decodable, Sendable { let venues: Venues }
        let response = try await session.graphQL("""
            query StaffVenueGroupStyles($id: ID!) { venues { venue(id: $id) { displayGroups { id ranking { layout chatSide layoutId } } } } }
            """, variables: ["id": .string(venueID)], as: Response.self)
        return response.venues.venue?.displayGroups.first { $0.id == groupID }?.ranking ?? []
    }

    /// What to change in a venue's theme (nil leaves a field; an empty string clears a colour, the logo or overlay).
    public struct ScreenThemeChange: Sendable {
        public var accentColor: String?
        public var secondColor: String?
        public var backgroundColor: String?
        public var textColor: String?
        public var font: StaffScreenTheme.Font?
        public var logoCorner: StaffScreenTheme.Corner?
        /// An https URL, an image as a data: URI, or "" for the venue's own picture.
        public var logo: String?
        /// An https URL, an image as a data: URI, or "" for none.
        public var overlay: String?

        public init(accentColor: String? = nil, secondColor: String? = nil, backgroundColor: String? = nil,
                    textColor: String? = nil, font: StaffScreenTheme.Font? = nil,
                    logoCorner: StaffScreenTheme.Corner? = nil, logo: String? = nil, overlay: String? = nil) {
            self.accentColor = accentColor; self.secondColor = secondColor; self.backgroundColor = backgroundColor
            self.textColor = textColor; self.font = font; self.logoCorner = logoCorner; self.logo = logo
            self.overlay = overlay
        }

        var input: [String: GraphQLValue] {
            var input: [String: GraphQLValue] = [:]
            let strings: [(String, String?)] = [("accentColor", accentColor), ("secondColor", secondColor),
                                                ("backgroundColor", backgroundColor), ("textColor", textColor),
                                                ("logo", logo), ("overlay", overlay)]
            for (key, value) in strings { if let value { input[key] = .string(value) } }
            if let font { input["font"] = .string(font.rawValue) }
            if let logoCorner { input["logoCorner"] = .string(logoCorner.rawValue) }
            return input
        }
    }

    /// Changes how the venue's screens look; every screen there follows.
    @discardableResult
    public func saveVenueScreenTheme(venueID: String, _ change: ScreenThemeChange) async throws -> StaffScreenTheme {
        struct Payload: Decodable, Sendable { let theme: StaffScreenTheme }
        struct Response: Decodable, Sendable { let saveVenueScreenTheme: Payload }
        var input = change.input
        input["venueId"] = .string(venueID)
        let response = try await session.graphQL("""
            mutation StaffVenueScreenThemeSave($input: VenueScreenThemeSaveInput!) {
              saveVenueScreenTheme(input: $input) { theme { \(Self.screenThemeFields) } }
            }
            """, variables: ["input": .object(input)], as: Response.self)
        return response.saveVenueScreenTheme.theme
    }

    /// Makes a layout at the venue (`id` nil; blocks nil starts it as the lineup beside the chat) or changes one.
    @discardableResult
    public func saveVenueScreenLayout(id: String? = nil, venueID: String? = nil, name: String? = nil,
                                      columns: Int? = nil, rows: Int? = nil,
                                      blocks: [StaffScreenLayout.Block]? = nil) async throws -> StaffScreenLayout {
        struct Payload: Decodable, Sendable { let layout: StaffScreenLayout }
        struct Response: Decodable, Sendable { let saveVenueScreenLayout: Payload }
        var input: [String: GraphQLValue] = [:]
        if let id { input["id"] = .string(id) }
        if let venueID { input["venueId"] = .string(venueID) }
        if let name { input["name"] = .string(name) }
        if let columns { input["columns"] = .int(columns) }
        if let rows { input["rows"] = .int(rows) }
        if let blocks { input["blocks"] = .array(blocks.map(\.input)) }
        let response = try await session.graphQL("""
            mutation StaffVenueScreenLayoutSave($input: VenueScreenLayoutSaveInput!) {
              saveVenueScreenLayout(input: $input) { layout { \(Self.screenLayoutFields) } }
            }
            """, variables: ["input": .object(input)], as: Response.self)
        return response.saveVenueScreenLayout.layout
    }

    /// Deletes a layout; boards that drew it go back to Classic.
    public func deleteVenueScreenLayout(id: String) async throws {
        struct Payload: Decodable, Sendable { let id: String }
        struct Response: Decodable, Sendable { let deleteVenueScreenLayout: Payload }
        _ = try await session.graphQL("""
            mutation StaffVenueScreenLayoutDelete($id: ID!) { deleteVenueScreenLayout(input: { id: $id }) { id } }
            """, variables: ["id": .string(id)], as: Response.self)
    }
}
