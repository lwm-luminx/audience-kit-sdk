import Foundation
import Testing
@testable import StaffKitCore
@testable import StaffKitServices

// Board layouts, chat side and venue screen themes (audience_kit_api doc/VENUE_DISPLAYS.md, "Layouts and venue themes").

@Test func boardEntriesSendALayoutOnlyWhenOneIsSet() {
    let plain = StaffVenueDisplay.Entry(type: .board, photos: true).input
    #expect(plain == .object(["type": .string("BOARD"), "photos": .bool(true), "chatSize": .string("MEDIUM")]))
    let custom = StaffVenueDisplay.Entry(type: .board, layout: .custom, chatSide: .left, layoutId: "L1").input
    #expect(custom == .object(["type": .string("BOARD"), "photos": .bool(false), "chatSize": .string("MEDIUM"),
                               "layout": .string("CUSTOM"), "chatSide": .string("LEFT"), "layoutId": .string("L1")]))
}

@Test func unknownLayoutsDrawClassicOnTheRight() throws {
    let json = Data(#"[{"type":"BOARD","layout":"MOSAIC","chatSide":"MIDDLE"},{"type":"BOARD","layout":"SPOTLIGHT","chatSide":"LEFT"}]"#.utf8)
    let entries = try JSONDecoder().decode([StaffVenueDisplay.Entry].self, from: json)
    #expect(entries.map(\.layout) == [.classic, .spotlight])
    #expect(entries.map(\.chatSide) == [.right, .left])
}

@Test func aLookAppliesToTheDisplaysRankingByPosition() {
    let display = StaffVenueDisplay(id: "D", name: "Bar TV")
    let look = StaffScreenLook(styles: [.init(), .init(layout: .timeline, chatSide: .left)])
    let shown = display.applying(look)
    #expect(shown.ranking.map(\.layout) == [.classic, .timeline])
    #expect(shown.ranking[1].chatSide == .left)
}

@Test func layoutsFollowTheServersRules() {
    var layout = StaffScreenLayout(id: "L", name: "Mine")
    #expect(layout.problem() == nil)
    layout.blocks.append(.init(type: .code, x: 10, y: 6, w: 2, h: 2))
    #expect(layout.problem() == "Only one QR code per screen.")
    layout.blocks.removeLast()
    layout.blocks.append(.init(type: .posters, x: 11, y: 7, w: 2, h: 1))
    #expect(layout.problem() == "Posters goes off the grid.")
    layout.blocks = [.init(type: .chat, x: 0, y: 0, w: 4, h: 4), .init(type: .lineup, x: 3, y: 3, w: 2, h: 2)]
    #expect(layout.problem() == "Chat and Lineup overlap.")
}

@Test func aNewBlockFindsRoomOrShrinks() {
    var layout = StaffScreenLayout(id: "L", name: "Mine", columns: 4, rows: 3, blocks: [.init(type: .chat, x: 0, y: 0, w: 3, h: 3)])
    let spot = layout.firstSpot(for: .lineup)
    #expect(spot == .init(type: .lineup, x: 3, y: 0, w: 1, h: 1))
    layout.blocks.append(.init(type: .code, x: 3, y: 0, w: 1, h: 3))
    #expect(layout.firstSpot(for: .clock) == nil)
}

@Test func themesReadColoursAndPickReadableText() throws {
    let theme = try JSONDecoder().decode(StaffScreenTheme.self, from: Data(##"{"accentColor":"#ffb347","font":"NEW","logoCorner":"BOTTOM_LEFT","custom":true}"##.utf8))
    #expect(theme.font == .system)
    #expect(theme.logoCorner == .bottomLeft)
    #expect(StaffScreenTheme.rgb("#ff0000")?.red == 1)
    #expect(StaffScreenTheme.rgb("#ff0000")?.green == 0)
    #expect(StaffScreenTheme.rgb("pink") == nil)
    #expect(StaffScreenTheme.prefersDarkText(on: "#f5f5dc"))
    #expect(!StaffScreenTheme.prefersDarkText(on: "#101018"))
}

@Test func entriesReadFromTheServerAlwaysSendTheirLayout() {
    let read = [StaffVenueDisplay.Entry(type: .board)].applying([.init()])
    #expect(read[0].styled)
    guard case .object(let fields) = read[0].input else { Issue.record("not an object"); return }
    #expect(fields["layout"] == .string("CLASSIC"))
    #expect(fields["chatSide"] == .string("RIGHT"))
}
